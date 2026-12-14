--[[
AutoMessage 2.2

Based on AutoMessager V1.0 by The BOFH (Stewarta of Nordrassil) - "Please Don't Spam!"

Repeats one or more chat messages at a fixed interval.
 - channel by alias, number or NAME (joined automatically when needed)
 - optional translation through WoWTranslate (persistent LRU cache + in-flight deduplication)
 - message rotation (sequential or random), {zone}/{name}/... variables, send limit, target checks
 - auto-pause in combat / instance / AFK
 - debug trace (/autodebug, /autolog)
]]

AutoMessage = AutoMessage or {}
local AM = AutoMessage
AM.VERSION = "2.2"
AM.CN_WORLD = "\228\184\150\231\149\140" -- Chinese World chat channel

local MAX_SLOTS         = 4     -- independent message/channel pairs
local MIN_INTERVAL      = 5     -- seconds; lower values only get you muted
local MIN_GAP           = 2     -- seconds between two sends of any slots
local MAX_LENGTH        = 255   -- bytes, the chat limit
local JOIN_TIMEOUT      = 10    -- seconds to wait for a channel join
local TRANSLATE_TIMEOUT = 30    -- seconds to wait for WoWTranslate
local TRANSLATE_RETRY   = 300   -- seconds to send untranslated after a translation failure
local CACHE_MAX         = 60    -- persistent LRU translation entries
local LOG_MAX           = 100
local FAR               = 86400

AM.MAX_SLOTS = MAX_SLOTS
AM.MAX_LENGTH = MAX_LENGTH
AM.CACHE_MAX = CACHE_MAX
AM.current = 1          -- the slot the slash commands and the settings window edit
AM.running = false      -- true while at least one slot runs
AM.lastSend = 0
AM.trCache = {}
AM.trOrder = {}
AM.trPending = {}       -- key -> { waiters = { ... } } (in-flight dedup)
AM.trReverseSynced = {} -- session set of cache keys synced back to WoWTranslate reverse cache
AM.trHits = 0
AM.trMisses = 0
AM.trSkipped = 0
AM.trFailUntil = 0
AM.isAFK = false
AM.log = {}

local function NewState()
    return { running = false, gen = 0, index = 1, sent = 0, nextTick = 0,
             waiting = false, waitDeadline = 0, join = nil, warned = nil,
             hold = nil, paused = nil, lastIdx = 0 }
end
AM.state = {}
for i = 1, MAX_SLOTS do AM.state[i] = NewState() end

-- Hoisted zero-alloc reusable buffers
local traceParts = {}
local expandValues = {}
local statusParts = {}
local joinedList = {}
local joinedPool = {}

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------
local function Trim(s)
    return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end
AM.Trim = Trim

function AM.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffAutoMessage|r " .. msg)
end

-- Debug trace: kept in memory (see /autolog), only while /autodebug is on.
function AM.Trace(a, b, c, d)
    if not AutoMessageDB or not AutoMessageDB.debug then return end
    local n = 0
    if a ~= nil then n = n + 1; traceParts[n] = tostring(a) end
    if b ~= nil then n = n + 1; traceParts[n] = tostring(b) end
    if c ~= nil then n = n + 1; traceParts[n] = tostring(c) end
    if d ~= nil then n = n + 1; traceParts[n] = tostring(d) end
    for i = n + 1, table.getn(traceParts) do traceParts[i] = nil end
    table.setn(traceParts, n)
    table.insert(AM.log, string.format("[%.1f] ", GetTime()) .. table.concat(traceParts, " "))
    if table.getn(AM.log) > LOG_MAX then table.remove(AM.log, 1) end
end
local Trace = AM.Trace

local function CopyDefaults(dst, src)
    for k, v in pairs(src) do
        if dst[k] == nil then
            if type(v) == "table" then
                dst[k] = {}
                CopyDefaults(dst[k], v)
            else
                dst[k] = v
            end
        elseif type(v) == "table" and type(dst[k]) == "table" then
            CopyDefaults(dst[k], v)
        end
    end
end

local function NewSlot()
    return { enabled = false, messages = {}, interval = 30, channel = "say",
             whisperTarget = "", translate = false, limit = 0, random = false }
end

local DEFAULTS = {
    version = 4,
    debug = false,
    button = { shown = true, x = 400, y = 300 },
    pauseCombat = false,
    pauseInstance = false,
    pauseAFK = false,
    pfuiSkin = true,
    trCache = {},
    trOrder = {},
}

function AM.Slot(n)
    return AutoMessageDB.slots[n or AM.current]
end

-- "[slot 2] " in front of messages, unless there is only slot 1 in use
function AM.Tag(n)
    n = n or AM.current
    local enabled = 0
    for i = 1, MAX_SLOTS do
        if AutoMessageDB.slots[i].enabled then enabled = enabled + 1 end
    end
    if n == 1 and enabled <= 1 then return "" end
    return "[slot " .. n .. "] "
end

-- ---------------------------------------------------------------------------
-- saved variables
-- ---------------------------------------------------------------------------
local SLOT_FIELDS = { "messages", "interval", "channel", "whisperTarget", "translate", "limit" }

function AM.Init()
    if type(AutoMessageDB) ~= "table" then AutoMessageDB = {} end
    local db = AutoMessageDB
    CopyDefaults(db, DEFAULTS)

    if type(db.slots) ~= "table" then
        -- first run of this layout: carry the old settings over into slot 1
        local first = NewSlot()
        first.enabled = true
        if db.channel ~= nil or db.messages ~= nil then
            -- AutoMessage 2.0 kept one set of fields at the top level
            for _, k in ipairs(SLOT_FIELDS) do
                if db[k] ~= nil then first[k] = db[k]; db[k] = nil end
            end
        elseif not db.migrated then
            -- AutoMessager 1.0 lived in four globals
            if type(am) == "string" and am ~= "" and am ~= "Message goes here" then
                first.messages = { am }
            end
            if tonumber(ticktime) then first.interval = tonumber(ticktime) end
            if type(channame) == "string" and channame ~= "" then first.channel = channame end
            if type(charname) == "string" and charname ~= "" and charname ~= "Trump" then
                first.whisperTarget = charname
            end
        end
        db.slots = { first }
    end
    db.migrated = true
    am, ticktime, channame, charname = nil, nil, nil, nil

    if type(db.button) ~= "table" then db.button = {} end
    db.button.x = tonumber(db.button.x) or 400
    db.button.y = tonumber(db.button.y) or 300
    if db.button.shown == nil then db.button.shown = true end

    if type(db.trCache) ~= "table" then db.trCache = {} end
    if type(db.trOrder) ~= "table" then db.trOrder = {} end
    -- Sanitize LRU order against trCache
    local cleanOrder = {}
    local seen = {}
    for i = 1, table.getn(db.trOrder) do
        local k = db.trOrder[i]
        if type(k) == "string" and type(db.trCache[k]) == "string" and not seen[k] then
            seen[k] = true
            table.insert(cleanOrder, k)
        end
    end
    for k, v in pairs(db.trCache) do
        if type(k) == "string" and type(v) == "string" and not seen[k] then
            seen[k] = true
            table.insert(cleanOrder, k)
        elseif type(v) ~= "string" then
            db.trCache[k] = nil
        end
    end
    while table.getn(cleanOrder) > CACHE_MAX do
        local oldest = table.remove(cleanOrder, 1)
        db.trCache[oldest] = nil
    end
    db.trOrder = cleanOrder
    AM.trCache = db.trCache
    AM.trOrder = db.trOrder

    for i = 1, MAX_SLOTS do
        if type(db.slots[i]) ~= "table" then db.slots[i] = NewSlot() end
        CopyDefaults(db.slots[i], NewSlot())
        if type(db.slots[i].messages) ~= "table" then db.slots[i].messages = {} end
        if type(db.slots[i].channel) ~= "string" or Trim(db.slots[i].channel) == "" then db.slots[i].channel = "say" end
        if type(db.slots[i].whisperTarget) ~= "string" then db.slots[i].whisperTarget = "" end
        local iv = tonumber(db.slots[i].interval) or 30
        if iv < MIN_INTERVAL then iv = MIN_INTERVAL end
        db.slots[i].interval = iv
        local lim = math.floor(tonumber(db.slots[i].limit) or 0)
        if lim < 0 then lim = 0 end
        db.slots[i].limit = lim
        db.slots[i].random = db.slots[i].random and true or false
    end
    db.version = 4
    Trace("init", "slot 1 messages", table.getn(db.slots[1].messages), "cached " .. table.getn(AM.trOrder))
end

-- ---------------------------------------------------------------------------
-- settings (all take an optional slot number; default: the current slot)
-- ---------------------------------------------------------------------------
local function InvalidateInFlight(n)
    local st = AM.state[n]
    st.hold = nil
    if st.waiting then
        st.gen = st.gen + 1
        st.waiting = false
        if st.running then st.nextTick = GetTime() end
    end
end

function AM.SelectSlot(n)
    if n and n >= 1 and n <= MAX_SLOTS then
        AM.current = n
        Trace("current slot", n)
        if AM.RefreshUI then AM.RefreshUI(true) end
        return true
    end
    return false
end

-- Several messages are separated by ";;".
function AM.SplitMessages(text)
    local out = {}
    local rest = text or ""
    while true do
        local s, e = string.find(rest, ";;", 1, true)
        local piece
        if s then
            piece = string.sub(rest, 1, s - 1)
            rest = string.sub(rest, e + 1)
        else
            piece = rest
        end
        piece = Trim(piece)
        if piece ~= "" then table.insert(out, piece) end
        if not s then break end
    end
    return out
end

function AM.SetMessages(text, n)
    n = n or AM.current
    local list = AM.SplitMessages(text)
    local kept = {}
    for i = 1, table.getn(list) do
        if string.len(list[i]) > MAX_LENGTH then
            AM.Print(AM.Tag(n) .. "Message " .. i .. " is longer than " .. MAX_LENGTH .. " characters and was not saved.")
        else
            table.insert(kept, list[i])
        end
    end
    AM.Slot(n).messages = kept
    AM.state[n].index = 1
    AM.state[n].lastIdx = 0
    InvalidateInFlight(n)
    Trace("messages set", n, table.getn(kept))
    if AM.RefreshUI then AM.RefreshUI() end
    return table.getn(kept)
end

function AM.GetMessagesText(n)
    return table.concat(AM.Slot(n).messages, " ;; ")
end

function AM.SetInterval(value, n)
    n = n or AM.current
    local v = tonumber(value)
    if not v then
        AM.Print("The interval must be a number of seconds.")
        return false
    end
    if v < MIN_INTERVAL then
        AM.Print("Intervals under " .. MIN_INTERVAL .. " seconds are not allowed; using " .. MIN_INTERVAL .. ".")
        v = MIN_INTERVAL
    end
    AM.Slot(n).interval = v
    Trace("interval", n, v)
    if AM.RefreshUI then AM.RefreshUI() end
    return true
end

function AM.SetChannel(value, n)
    n = n or AM.current
    local text = Trim(value or "")
    if text == "" then return false end
    AM.Slot(n).channel = text
    AM.state[n].join = nil
    InvalidateInFlight(n)
    Trace("channel", n, text)
    if AM.RefreshUI then AM.RefreshUI() end
    return true
end

function AM.SetWhisperTarget(value, n)
    AM.Slot(n).whisperTarget = Trim(value or "")
    if AM.RefreshUI then AM.RefreshUI() end
end

function AM.HasWoWTranslate()
    return WoWTranslate_PrepareOutgoing ~= nil
end

-- Returns state ("ready" | "ratelimited" | "nodll" | "missing"), detailText
function AM.GetWoWTranslateStatus()
    if not AM.HasWoWTranslate() then
        return "missing", "not found"
    end
    if WoWTranslate_API and type(WoWTranslate_API.IsAvailable) == "function" then
        if not WoWTranslate_API.IsAvailable() then
            return "nodll", "DLL not available"
        end
    end
    if WoWTranslate_API and type(WoWTranslate_API.GetRateLimitInfo) == "function" then
        local limited, secs = WoWTranslate_API.GetRateLimitInfo()
        if limited then
            return "ratelimited", "rate-limited (" .. tostring(secs or 0) .. "s)"
        end
    end
    local pair = ""
    if WoWTranslateDB then
        pair = " (" .. tostring(WoWTranslateDB.outgoingFromLang or "en") .. "->" .. tostring(WoWTranslateDB.outgoingToLang or "zh") .. ")"
    end
    local pend = ""
    if WoWTranslate_API and type(WoWTranslate_API.GetPendingCount) == "function" then
        local c = WoWTranslate_API.GetPendingCount()
        if c and c > 0 then pend = ", queue " .. c end
    end
    return "ready", "ready" .. pair .. pend
end

function AM.SetTranslate(on, n)
    n = n or AM.current
    local s = AM.Slot(n)
    if on and not AM.HasWoWTranslate() then
        AM.Print("WoWTranslate 2.2 or newer is needed for translation (not found).")
        s.translate = false
    else
        s.translate = on and true or false
        Trace("translate", n, s.translate)
    end
    AM.trFailUntil = 0
    InvalidateInFlight(n)
    if AM.RefreshUI then AM.RefreshUI() end
    return s.translate
end

function AM.SetLimit(value, n)
    local v = tonumber(value)
    if not v or v < 0 then
        AM.Print("The limit must be a number (0 = no limit).")
        return false
    end
    AM.Slot(n).limit = math.floor(v)
    if AM.RefreshUI then AM.RefreshUI() end
    return true
end

function AM.SetRandom(on, n)
    n = n or AM.current
    AM.Slot(n).random = on and true or false
    Trace("random", n, AM.Slot(n).random)
    if AM.RefreshUI then AM.RefreshUI() end
    return AM.Slot(n).random
end

-- Enabled slots take part in Start. Enabling a slot while others run starts it at once.
function AM.SetEnabled(on, n)
    n = n or AM.current
    local s = AM.Slot(n)
    s.enabled = on and true or false
    Trace("slot enabled", n, s.enabled)
    if s.enabled and AM.running and not AM.state[n].running then
        AM.StartSlot(n)
    elseif not s.enabled and AM.state[n].running then
        AM.StopSlot(n, "slot disabled")
    end
    if AM.RefreshUI then AM.RefreshUI() end
end

function AM.GetPauseReason()
    local busy = AM.Compat and AM.Compat.IsBusyTransition()
    if busy then return busy end
    local db = AutoMessageDB
    if not db then return nil end
    if db.pauseCombat and UnitAffectingCombat and UnitAffectingCombat("player") then
        return "in combat"
    end
    if db.pauseInstance and IsInInstance and IsInInstance() then
        return "in instance"
    end
    if db.pauseAFK then
        if AM.Compat then
            if AM.Compat.IsAFK() then return "AFK" end
            if AM.Compat.IsDND() then return "DND" end
        elseif AM.isAFK then
            return "AFK"
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- channels
-- ---------------------------------------------------------------------------
local ALIASES = {
    s = "SAY", say = "SAY",
    y = "YELL", yell = "YELL",
    g = "GUILD", guild = "GUILD",
    o = "OFFICER", officer = "OFFICER",
    p = "PARTY", party = "PARTY",
    r = "RAID", raid = "RAID",
    rw = "RAID_WARNING", raidwarning = "RAID_WARNING", raid_warning = "RAID_WARNING",
    bg = "BATTLEGROUND", battleground = "BATTLEGROUND",
    e = "EMOTE", emote = "EMOTE",
    w = "WHISPER", whisper = "WHISPER",
    de = "DOEMOTE", rs = "RUNSCRIPT",
}

-- Returns { kind = "SAY" | ... | "CHANNEL", id = n or nil, name = text or nil }
function AM.ParseChannel(input)
    local text = Trim(input or "")
    if text == "" then return nil end
    local low = string.lower(text)
    if low == "cnworld" then
        return { kind = "CHANNEL", name = AM.CN_WORLD }
    end
    local kind = ALIASES[low]
    if kind then return { kind = kind } end
    local n = tonumber(text)
    if n then
        if n >= 1 and n <= 10 and n == math.floor(n) then
            return { kind = "CHANNEL", id = n }
        end
        return nil
    end
    return { kind = "CHANNEL", name = text }
end

-- Joined channels as a reused list of { id =, name = }
function AM.GetJoinedChannels()
    local list = { GetChannelList() }
    local count = 0
    for i = 1, table.getn(list), 2 do
        if list[i] and list[i + 1] then
            count = count + 1
            local entry = joinedPool[count]
            if not entry then
                entry = {}
                joinedPool[count] = entry
            end
            entry.id = list[i]
            entry.name = list[i + 1]
            joinedList[count] = entry
        end
    end
    for i = count + 1, table.getn(joinedList) do joinedList[i] = nil end
    table.setn(joinedList, count)
    return joinedList
end

-- Channel number of a joined channel (by number or by name), or nil.
-- Names match case-insensitively, exactly or as a prefix ("trade" finds "Trade - City").
function AM.FindChannel(spec)
    local joined = AM.GetJoinedChannels()
    local total = table.getn(joined)
    if spec.id then
        for i = 1, total do
            if joined[i].id == spec.id then return joined[i].id end
        end
        return nil
    end
    local want = string.lower(spec.name)
    for i = 1, total do
        if string.lower(joined[i].name) == want then return joined[i].id end
    end
    local len = string.len(want)
    for i = 1, total do
        local n = string.lower(joined[i].name)
        if string.sub(n, 1, len) == want then return joined[i].id end
    end
    return nil
end

-- Can this kind of message be sent right now? (n = slot, for the whisper target)
function AM.TargetAvailable(spec, n)
    local k = spec.kind
    if k == "PARTY" then
        if GetNumPartyMembers() > 0 then return true end
        return false, "you are not in a party"
    elseif k == "RAID" or k == "RAID_WARNING" then
        if GetNumRaidMembers() > 0 then return true end
        return false, "you are not in a raid"
    elseif k == "GUILD" or k == "OFFICER" then
        if GetGuildInfo("player") then return true end
        return false, "you are not in a guild"
    elseif k == "BATTLEGROUND" then
        if AM.Compat and AM.Compat.IsInBattleground() then return true end
        return false, "you are not in a battleground"
    elseif k == "WHISPER" then
        if Trim(AM.Slot(n).whisperTarget or "") ~= "" then return true end
        return false, "no whisper target set (/autochar <name>)"
    end
    return true
end

-- Returns dest (table) or nil, state ("joining" | "failed" | "unavailable"), reason
function AM.ResolveDestination(spec, n)
    n = n or AM.current
    local st = AM.state[n]
    local k = spec.kind
    if k == "DOEMOTE" or k == "RUNSCRIPT" then return { kind = k } end
    if k == "CHANNEL" then
        local id = AM.FindChannel(spec)
        if id then
            st.join = nil
            return { kind = "CHANNEL", channel = id }
        end
        if spec.name then
            local now = GetTime()
            if not st.join or st.join.name ~= spec.name then
                Trace("joining channel", spec.name)
                AM.Print(AM.Tag(n) .. "Joining channel '" .. spec.name .. "'...")
                JoinChannelByName(spec.name)
                st.join = { name = spec.name, since = now }
                return nil, "joining"
            end
            if now - st.join.since > JOIN_TIMEOUT then
                st.join = nil
                return nil, "failed"
            end
            return nil, "joining"
        end
        return nil, "unavailable", "channel " .. spec.id .. " is not joined"
    end
    local ok, why = AM.TargetAvailable(spec, n)
    if not ok then return nil, "unavailable", why end
    if k == "WHISPER" then
        return { kind = "WHISPER", channel = Trim(AM.Slot(n).whisperTarget) }
    end
    return { kind = k }
end

-- ---------------------------------------------------------------------------
-- sending & translation cache (persistent LRU + in-flight dedup)
-- ---------------------------------------------------------------------------
-- Raw send: when WoWTranslate is loaded, bypass its outgoing hook so a message is
-- never translated twice and the "Translate" switch of AutoMessage decides.
local function RawSend(text, chatType, language, channel)
    if WoWTranslate_SendRaw then
        return WoWTranslate_SendRaw(text, chatType, language, channel)
    end
    return SendChatMessage(text, chatType, language, channel)
end

function AM.SendNow(text, dest)
    local k = dest.kind
    Trace("send", k, dest.channel, string.sub(text, 1, 30))
    AM.lastSend = GetTime()
    if k == "DOEMOTE" then
        DoEmote(text)
    elseif k == "RUNSCRIPT" then
        RunScript(text)
    elseif k == "CHANNEL" then
        RawSend(text, "CHANNEL", nil, dest.channel)
    elseif k == "WHISPER" then
        RawSend(text, "WHISPER", nil, dest.channel)
    else
        RawSend(text, k)
    end
    return true
end

local function ExpandRepl(key)
    local v = expandValues[string.lower(key)]
    if v ~= nil then return tostring(v) end
end

-- {zone} {subzone} {instance} {name} {level} {class}
function AM.Expand(text)
    if not text or not string.find(text, "{", 1, true) then return text or "" end
    expandValues.zone = GetZoneText and GetZoneText() or ""
    expandValues.subzone = GetSubZoneText and GetSubZoneText() or ""
    expandValues.instance = (AM.Compat and AM.Compat.GetInstanceName()) or expandValues.zone
    expandValues.name = UnitName("player") or ""
    expandValues.level = UnitLevel("player") or ""
    expandValues.class = (UnitClass("player")) or ""
    local out = string.gsub(text, "{(%a+)}", ExpandRepl)
    return out
end

local function TranslateSignature()
    local db = WoWTranslateDB
    if not db then return "" end
    return tostring(db.outgoingFromLang) .. ">" .. tostring(db.outgoingToLang) .. "|" ..
           tostring(db.outgoingPrefixEnabled) .. "|" .. tostring(db.outgoingPrefix)
end

local function WantTranslate(spec, n)
    if not AM.Slot(n).translate then return false end
    if not AM.HasWoWTranslate() then return false end
    if spec.kind == "DOEMOTE" or spec.kind == "RUNSCRIPT" then return false end
    return true
end

-- Skip calling WoWTranslate when the message has no translatable words outside hyperlinks
-- (e.g. pure item links, numbers, prices, symbols).
local function HasTranslatableText(text)
    local stripped = AM.Compat and AM.Compat.StripHyperlinks(text) or text
    if string.find(stripped, "[A-Za-z]") then return true end
    -- Also allow non-ASCII UTF-8 bytes (>= 128) in case user translates from another language
    if string.find(stripped, "[\128-\255]") then return true end
    return false
end

local function TouchLRU(key)
    local order = AM.trOrder
    local n = table.getn(order)
    if order[n] == key then return end
    for i = 1, n do
        if order[i] == key then
            table.remove(order, i)
            break
        end
    end
    table.insert(order, key)
end

local function CacheGet(key)
    local val = AM.trCache[key]
    if val ~= nil then
        TouchLRU(key)
    end
    return val
end

local function CacheSet(key, value)
    AM.trCache[key] = value
    TouchLRU(key)
    local order = AM.trOrder
    while table.getn(order) > CACHE_MAX do
        local oldest = table.remove(order, 1)
        AM.trCache[oldest] = nil
    end
end

local function SyncReverseCache(key, cached, original)
    if AM.trReverseSynced[key] then return end
    AM.trReverseSynced[key] = true
    if WoWTranslate_CacheSave and cached ~= original then
        pcall(WoWTranslate_CacheSave, cached, original, true)
    end
end

function AM.GetCachedTranslation(text)
    if not text or text == "" then return nil end
    local key = TranslateSignature() .. "\1" .. text
    return AM.trCache[key]
end

function AM.ClearTranslationCache()
    local count = table.getn(AM.trOrder)
    for k in pairs(AM.trCache) do AM.trCache[k] = nil end
    for i = 1, count do AM.trOrder[i] = nil end
    table.setn(AM.trOrder, 0)
    AM.trReverseSynced = {}
    AM.trHits = 0
    AM.trMisses = 0
    AM.trSkipped = 0
    Trace("cache cleared", count)
    if AM.RefreshUI then AM.RefreshUI() end
    return count
end

local function ScheduleNext(n)
    AM.state[n].nextTick = GetTime() + AM.Slot(n).interval
end

local function PickNextIndex(n, count)
    local s, st = AM.Slot(n), AM.state[n]
    if s.random and count > 1 then
        local idx = math.random(1, count)
        if idx == st.lastIdx then
            idx = math.mod(idx, count) + 1
        end
        st.lastIdx = idx
        st.index = idx
        return idx
    end
    if st.index > count then st.index = 1 end
    st.lastIdx = st.index
    return st.index
end

-- Final step: send, count, schedule the next one.
local function Deliver(n, final, spec, gen, isOnce)
    local st, s = AM.state[n], AM.Slot(n)
    if not isOnce and (not st.running or gen ~= st.gen) then
        Trace("late result dropped", n)
        return
    end
    st.waiting = false
    -- two slots never send within MIN_GAP seconds of each other (server flood control)
    local now = GetTime()
    if not isOnce and (now - AM.lastSend < MIN_GAP) then
        st.hold = { final = final, spec = spec }
        st.nextTick = AM.lastSend + MIN_GAP
        Trace("held back", n)
        return
    end
    local dest, state, why = AM.ResolveDestination(spec, n)
    if not dest then
        if state == "joining" then
            if isOnce then
                AM.Print(AM.Tag(n) .. "Joining channel '" .. tostring(spec.name) .. "'; try Send Once again in a moment.")
            else
                st.hold = { final = final, spec = spec }
                st.nextTick = now + 0.5
                Trace("waiting for join", n, spec.name)
            end
        elseif state == "failed" then
            if not isOnce then
                AM.StopSlot(n, "could not join channel '" .. tostring(spec.name) .. "'", true)
            else
                AM.Print(AM.Tag(n) .. "Could not join channel '" .. tostring(spec.name) .. "'.")
            end
        else
            if isOnce then
                AM.Print(AM.Tag(n) .. "Not sent: " .. tostring(why) .. ".")
            else
                Trace("not sent:", state, why)
                ScheduleNext(n)
            end
        end
        return
    end
    if string.len(final) > MAX_LENGTH then
        if st.warned ~= "long" or isOnce then
            AM.Print(AM.Tag(n) .. "A message is longer than " .. MAX_LENGTH .. " characters after expansion or translation; skipped.")
            st.warned = "long"
        end
        if not isOnce then
            st.index = st.index + 1
            ScheduleNext(n)
        end
        return
    end
    AM.SendNow(final, dest)
    if isOnce then
        st.index = st.index + 1
        if AM.RefreshUI then AM.RefreshUI() end
        return
    end
    st.sent = st.sent + 1
    st.index = st.index + 1
    st.warned = nil
    st.paused = nil
    local limit = s.limit or 0
    if limit > 0 and st.sent >= limit then
        AM.StopSlot(n, "limit of " .. limit .. " messages reached", true)
        return
    end
    ScheduleNext(n)
    if AM.RefreshUI then AM.RefreshUI() end
end

-- Request translation with persistent LRU cache + in-flight deduplication across slots.
local function TranslateAndDeliver(n, text, spec, gen, isOnce)
    local st = AM.state[n]
    local now = GetTime()

    if not HasTranslatableText(text) then
        AM.trSkipped = AM.trSkipped + 1
        Trace("translation skipped (no words)", n)
        Deliver(n, text, spec, gen, isOnce)
        return
    end

    local key = TranslateSignature() .. "\1" .. text
    local cached = CacheGet(key)
    if cached then
        AM.trHits = AM.trHits + 1
        SyncReverseCache(key, cached, text)
        Trace("translation from cache", n)
        Deliver(n, cached, spec, gen, isOnce)
        return
    end

    if now < AM.trFailUntil then
        Trace("translation paused, sending original", n)
        Deliver(n, text, spec, gen, isOnce)
        return
    end

    -- Respect WoWTranslate Hub v3 rate-limit backoff & DLL availability without locking out for 5m
    local wtState, wtDetail = AM.GetWoWTranslateStatus()
    if wtState ~= "ready" then
        Trace("translation skipped", n, wtDetail)
        Deliver(n, text, spec, gen, isOnce)
        return
    end

    if not isOnce then
        st.waiting = true
        st.waitDeadline = now + TRANSLATE_TIMEOUT
        st.nextTick = now + FAR
    end

    -- Deduplicate concurrent identical requests across slots
    local pending = AM.trPending[key]
    if pending then
        AM.trHits = AM.trHits + 1
        table.insert(pending.waiters, { n = n, spec = spec, gen = gen, text = text, isOnce = isOnce })
        Trace("translation deduped", n, string.sub(text, 1, 30))
        return
    end

    AM.trMisses = AM.trMisses + 1
    pending = { waiters = { { n = n, spec = spec, gen = gen, text = text, isOnce = isOnce } } }
    AM.trPending[key] = pending
    Trace("translating", n, string.sub(text, 1, 30))

    WoWTranslate_PrepareOutgoing(text, function(translated, err)
        AM.trPending[key] = nil
        if translated then
            CacheSet(key, translated)
            AM.trReverseSynced[key] = true
        else
            AM.trFailUntil = GetTime() + TRANSLATE_RETRY
        end
        for i = 1, table.getn(pending.waiters) do
            local w = pending.waiters[i]
            if w.isOnce or w.gen == AM.state[w.n].gen then
                if translated then
                    Deliver(w.n, translated, w.spec, w.gen, w.isOnce)
                else
                    AM.Print(AM.Tag(w.n) .. "Translation failed (" .. tostring(err) .. "); sending the original text.")
                    Deliver(w.n, w.text, w.spec, w.gen, w.isOnce)
                end
            end
        end
    end)
end

-- Pre-translate slot n's first message into the persistent cache without sending to chat.
function AM.PreviewTranslate(n)
    n = n or AM.current
    local s = AM.Slot(n)
    local raw = s.messages[1]
    if not raw or raw == "" then
        AM.Print(AM.Tag(n) .. "Set a message first: /automsg <text>")
        return false
    end
    local wtState, wtDetail = AM.GetWoWTranslateStatus()
    if wtState ~= "ready" then
        AM.Print(AM.Tag(n) .. "WoWTranslate is " .. wtDetail .. ".")
        return false
    end
    local text = AM.Expand(raw)
    if not HasTranslatableText(text) then
        AM.Print(AM.Tag(n) .. "Message has no translatable words outside links/numbers.")
        return false
    end
    local key = TranslateSignature() .. "\1" .. text
    local cached = CacheGet(key)
    if cached then
        AM.Print(AM.Tag(n) .. "Already cached: " .. cached)
        if AM.RefreshUI then AM.RefreshUI() end
        return true
    end
    if AM.trPending[key] then
        AM.Print(AM.Tag(n) .. "Translation already in progress...")
        return true
    end
    AM.trMisses = AM.trMisses + 1
    local pending = { waiters = {} }
    AM.trPending[key] = pending
    Trace("preview translate", n, string.sub(text, 1, 30))
    WoWTranslate_PrepareOutgoing(text, function(translated, err)
        AM.trPending[key] = nil
        if translated then
            CacheSet(key, translated)
            AM.trReverseSynced[key] = true
            AM.Print(AM.Tag(n) .. "Cached preview: " .. translated)
        else
            AM.Print(AM.Tag(n) .. "Preview translation failed (" .. tostring(err) .. ").")
        end
        for i = 1, table.getn(pending.waiters) do
            local w = pending.waiters[i]
            if w.isOnce or w.gen == AM.state[w.n].gen then
                if translated then
                    Deliver(w.n, translated, w.spec, w.gen, w.isOnce)
                else
                    Deliver(w.n, w.text, w.spec, w.gen, w.isOnce)
                end
            end
        end
        if AM.RefreshUI then AM.RefreshUI() end
    end)
    return true
end

-- Send a single message immediately from slot n without starting the loop.
function AM.SendOnce(n)
    n = n or AM.current
    local s, st = AM.Slot(n), AM.state[n]
    local count = table.getn(s.messages)
    if count == 0 then
        AM.Print(AM.Tag(n) .. "Set a message first: /automsg <text>")
        return false
    end
    local spec = AM.ParseChannel(s.channel)
    if not spec then
        AM.Print(AM.Tag(n) .. "Set a valid channel first: /autochan <say|yell|guild|party|raid|bg|w|1-10|name>")
        return false
    end
    local idx = PickNextIndex(n, count)
    local text = AM.Expand(s.messages[idx])
    if text == "" then
        AM.Print(AM.Tag(n) .. "Message is empty after variable expansion.")
        return false
    end
    if WantTranslate(spec, n) then
        TranslateAndDeliver(n, text, spec, st.gen, true)
    else
        Deliver(n, text, spec, st.gen, true)
    end
    return true
end

function AM.Step(n)
    local s, st = AM.Slot(n), AM.state[n]
    local now = GetTime()
    local count = table.getn(s.messages)
    if count == 0 then AM.StopSlot(n, "no message set"); return end
    local spec = AM.ParseChannel(s.channel)
    if not spec then AM.StopSlot(n, "channel '" .. tostring(s.channel) .. "' is not valid"); return end

    local pauseWhy = AM.GetPauseReason()
    if pauseWhy then
        if st.paused ~= pauseWhy then
            Trace("paused", n, pauseWhy)
            st.paused = pauseWhy
            if AM.RefreshUI then AM.RefreshUI() end
        end
        st.nextTick = now + 2
        return
    elseif st.paused then
        st.paused = nil
        Trace("resumed", n)
        if AM.RefreshUI then AM.RefreshUI() end
    end

    -- a result that was held back because another slot sent a moment ago
    if st.hold then
        if now - AM.lastSend < MIN_GAP then
            st.nextTick = AM.lastSend + MIN_GAP
            return
        end
        local h = st.hold
        st.hold = nil
        Deliver(n, h.final, h.spec, st.gen)
        return
    end
    if now - AM.lastSend < MIN_GAP then
        st.nextTick = AM.lastSend + MIN_GAP
        return
    end

    local dest, state, why = AM.ResolveDestination(spec, n)
    if not dest then
        if state == "joining" then
            st.nextTick = now + 0.5
        elseif state == "failed" then
            AM.StopSlot(n, "could not join channel '" .. tostring(spec.name) .. "'", true)
        else
            if st.warned ~= why then
                AM.Print(AM.Tag(n) .. "Not sending: " .. tostring(why) .. ".")
                st.warned = why
            end
            Trace("waiting:", n, why)
            ScheduleNext(n)
        end
        return
    end
    st.warned = nil

    local idx = PickNextIndex(n, count)
    local text = AM.Expand(s.messages[idx])
    if text == "" then
        st.index = st.index + 1
        ScheduleNext(n)
        return
    end

    if not WantTranslate(spec, n) then
        Deliver(n, text, spec, st.gen)
        return
    end

    TranslateAndDeliver(n, text, spec, st.gen, false)
end

local btnTickAcc = 0

function AM.OnUpdate(elapsed)
    if not AM.running then return end
    local now = GetTime()
    for n = 1, MAX_SLOTS do
        local st = AM.state[n]
        if st.running then
            if st.waiting then
                if now > st.waitDeadline then
                    -- WoWTranslate never answered: send the original and ignore a late answer.
                    st.gen = st.gen + 1
                    st.waiting = false
                    AM.trFailUntil = now + TRANSLATE_RETRY
                    AM.Print(AM.Tag(n) .. "Translation timed out; sending the original text.")
                    local s = AM.Slot(n)
                    local spec = AM.ParseChannel(s.channel)
                    local text = AM.Expand(s.messages[st.index] or "")
                    if spec and text ~= "" then Deliver(n, text, spec, st.gen) else ScheduleNext(n) end
                end
            elseif now >= st.nextTick then
                AM.Step(n)
            end
        end
    end
    btnTickAcc = btnTickAcc + (elapsed or 0)
    if btnTickAcc >= 1 then
        btnTickAcc = 0
        if AM.RefreshButton then AM.RefreshButton() end
    end
end

-- ---------------------------------------------------------------------------
-- start / stop
-- ---------------------------------------------------------------------------
local frame = CreateFrame("Frame", "AutoMessageFrame")
frame:Hide()

local function SyncRunning()
    AM.running = false
    for n = 1, MAX_SLOTS do
        if AM.state[n].running then AM.running = true end
    end
    if AM.running then
        btnTickAcc = 0
        frame:Show()
    else
        frame:Hide()
    end
end

function AM.StartSlot(n)
    n = n or AM.current
    local s, st = AM.Slot(n), AM.state[n]
    if table.getn(s.messages) == 0 then
        AM.Print(AM.Tag(n) .. "Set a message first: /automsg <text>")
        return false
    end
    if not AM.ParseChannel(s.channel) then
        AM.Print(AM.Tag(n) .. "Set a valid channel first: /autochan <say|yell|guild|party|raid|bg|w|1-10|name>")
        return false
    end
    st.running = true
    st.gen = st.gen + 1
    st.waiting = false
    st.hold = nil
    st.sent = 0
    st.index = 1
    st.lastIdx = 0
    st.warned = nil
    st.join = nil
    st.paused = nil
    st.nextTick = GetTime()
    SyncRunning()
    Trace("start", n)
    AM.Print(AM.Tag(n) .. "Started: every " .. s.interval .. "s to " .. s.channel .. ".")
    if AM.RefreshUI then AM.RefreshUI() end
    return true
end

-- Starts every enabled slot. Returns true when at least one started.
function AM.Start()
    local enabled, started = 0, 0
    for n = 1, MAX_SLOTS do
        if AM.Slot(n).enabled then
            enabled = enabled + 1
            if AM.StartSlot(n) then started = started + 1 end
        end
    end
    if enabled == 0 then
        AM.Print("No slot is enabled. Enable one with /autoslot <n> on.")
    end
    return started > 0
end

function AM.StopSlot(n, reason, notify)
    n = n or AM.current
    local st = AM.state[n]
    local was = st.running
    st.running = false
    st.gen = st.gen + 1
    st.waiting = false
    st.hold = nil
    st.join = nil
    st.paused = nil
    SyncRunning()
    Trace("stop", n, reason)
    if was then
        AM.Print(AM.Tag(n) .. "Stopped" .. (reason and (": " .. reason) or ".") .. (reason and "." or ""))
        if notify and AM.Compat then AM.Compat.FlashTaskbar() end
    end
    if AM.RefreshUI then AM.RefreshUI() end
end

function AM.Stop(reason)
    for n = 1, MAX_SLOTS do
        if AM.state[n].running then AM.StopSlot(n, reason) end
    end
    SyncRunning()
    if AM.RefreshUI then AM.RefreshUI() end
end

function AM.Toggle()
    if AM.running then AM.Stop() else AM.Start() end
end

function AM.ToggleSlot(n)
    n = n or AM.current
    if AM.state[n].running then
        AM.StopSlot(n)
    else
        AM.Slot(n).enabled = true
        AM.StartSlot(n)
    end
end

function AM.StatusLine(n)
    n = n or AM.current
    local s, st = AM.Slot(n), AM.state[n]
    local k = 0
    local function add(v) k = k + 1; statusParts[k] = v end
    if st.running then
        add(st.paused and ("PAUSED (" .. st.paused .. ")") or "RUNNING")
    else
        add(s.enabled and "stopped" or "disabled")
    end
    local chDisp = (s.channel == AM.CN_WORLD) and "CN World" or tostring(s.channel)
    add("channel " .. chDisp)
    add("every " .. s.interval .. "s")
    add(table.getn(s.messages) .. " msg" .. (s.random and " (rnd)" or ""))
    if s.translate then
        add(AM.HasWoWTranslate() and "translate ON" or "translate ON (missing)")
    else
        add("translate off")
    end
    if st.running then
        add("sent " .. st.sent .. ((s.limit or 0) > 0 and ("/" .. s.limit) or ""))
        if not st.waiting and not st.paused then
            local left = st.nextTick - GetTime()
            if left > 0 and left < FAR then add("next " .. math.floor(left) .. "s") end
        end
    end
    for i = k + 1, table.getn(statusParts) do statusParts[i] = nil end
    table.setn(statusParts, k)
    return table.concat(statusParts, " | ")
end

-- ---------------------------------------------------------------------------
-- events
-- ---------------------------------------------------------------------------
local AFK_CLEAR_STR = CLEARED_AFK or "You are no longer AFK."
local AFK_SET_STR = MARKED_AFK or "You are now AFK"

frame:RegisterEvent("VARIABLES_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_SYSTEM")
frame:SetScript("OnEvent", function()
    if event == "VARIABLES_LOADED" then
        AM.Init()
        if AM.Compat then AM.Compat.Detect() end
        if AM.InitUI then AM.InitUI() end
        AM.Print("v" .. AM.VERSION .. " loaded. /autohelp for commands.")
    elseif event == "PLAYER_LOGIN" then
        if AM.Compat then AM.Compat.Detect() end
    elseif event == "CHAT_MSG_SYSTEM" and arg1 then
        if arg1 == AFK_CLEAR_STR then
            AM.isAFK = false
        elseif string.find(arg1, AFK_SET_STR, 1, true) then
            AM.isAFK = true
        end
    end
end)
frame:SetScript("OnUpdate", function()
    AM.OnUpdate(arg1)
end)
