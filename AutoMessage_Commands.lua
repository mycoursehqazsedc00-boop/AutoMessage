-- AutoMessage slash commands. The 1.0 commands keep working; the rest are newer.
--
-- Slots: AutoMessage has several independent slots, each with its own message(s), channel,
-- interval, whisper target, translation switch, random rotation and limit. The settings
-- commands edit the CURRENT slot (/autoslot <n> selects it) or the slot given in front
-- of the arguments: @2

local AM = AutoMessage

local function Register(id, commands, desc, func)
    if Satellite and Satellite.registerSlashCommand then
        Satellite.registerSlashCommand({ id = id, commands = commands, onExecute = func, helpText = desc })
    else
        SlashCmdList[id] = func
        for i = 1, table.getn(commands) do
            setglobal("SLASH_" .. id .. i, commands[i])
        end
    end
end

-- "@2 rest" -> 2, "rest";  "rest" -> current slot, "rest";  bad slot -> nil
local function SlotArg(msg)
    local text = AM.Trim(msg or "")
    local s, e, num = string.find(text, "^@(%d+)%s*")
    if s then
        local n = tonumber(num)
        if n < 1 or n > AM.MAX_SLOTS then
            AM.Print("The slot must be a number from 1 to " .. AM.MAX_SLOTS .. ".")
            return nil
        end
        return n, string.sub(text, e + 1)
    end
    return AM.current, text
end

local function SyncUIIfCurrent(n)
    if AM.RefreshUI and n == AM.current then AM.RefreshUI(true) end
end

local function Help()
    AM.Print("v" .. AM.VERSION .. " - please don't spam!")
    AM.Print("/auto - open the configuration window")
    AM.Print("/autostart, /autostop, /autotoggle - start or stop sending (/autostart @2 starts slot 2)")
    AM.Print("/autosend [@slot] - send one message immediately (test/manual)")
    AM.Print("/automsg <text> - set the message; separate several with ;;   (/automsg list, /automsg clear)")
    AM.Print("/autochan <channel> - say, yell, guild, officer, party, raid, rw, bg, emote, w, de, rs, 1-10, cnworld, or a channel NAME")
    AM.Print("/autotick <seconds> - time between messages (minimum 5)")
    AM.Print("/autochar <name> - whisper target for channel w")
    AM.Print("/autotranslate [on|off] - translate messages with WoWTranslate")
    AM.Print("/autorandom [@slot] [on|off] - random message rotation")
    AM.Print("/autolimit <n> - stop after n messages (0 = no limit)")
    AM.Print("/autopause [combat|instance|afk] [on|off] - auto-pause options")
    AM.Print("/autocache [status|clear] - view or clear persistent translation cache")
    AM.Print("/autoslot [n [on|off]] - list, select, enable or disable slots")
    AM.Print("/autobutton [show|hide|reset] - the on/off button")
    AM.Print("/autoskin [on|off] - toggle optional pfUI skin (reload to apply)")
    AM.Print("/autostatus - show settings, pause rules and cache stats")
    AM.Print("/autodebug, /autolog [n|copy|export] - trace, copy to clipboard, or export log")
    AM.Print("Variables in messages: {zone} {subzone} {instance} {name} {level} {class}")
end

Register("AUTOMESSAGEHELP", { "/autohelp" }, "AutoMessage commands", function(msg) Help() end)

Register("AUTOMESSAGESTART", { "/autostart" }, "Start AutoMessage", function(msg)
    local n, rest = SlotArg(msg)
    if not n then return end
    if string.find(AM.Trim(msg or ""), "^@") then
        AM.Slot(n).enabled = true
        if not AM.state[n].running then
            AM.StartSlot(n)
        elseif AM.RefreshUI then
            AM.RefreshUI()
        end
    else
        AM.Start()
    end
end)

Register("AUTOMESSAGESTOP", { "/autostop" }, "Stop AutoMessage", function(msg)
    local n, rest = SlotArg(msg)
    if not n then return end
    if string.find(AM.Trim(msg or ""), "^@") then
        AM.StopSlot(n)
    else
        AM.Stop()
    end
end)

Register("AUTOMESSAGETOGGLE", { "/autotoggle" }, "Start or stop AutoMessage", function(msg) AM.Toggle() end)

Register("AUTOMESSAGESEND", { "/autosend" }, "Send one message immediately", function(msg)
    local n = SlotArg(msg)
    if not n then return end
    AM.SendOnce(n)
end)

Register("AUTOMESSAGETICK", { "/autotick" }, "Seconds between messages", function(msg)
    local n, value = SlotArg(msg)
    if not n then return end
    if AM.SetInterval(value, n) then
        SyncUIIfCurrent(n)
        AM.Print(AM.Tag(n) .. "Interval: " .. AM.Slot(n).interval .. " seconds.")
    end
end)

Register("AUTOMESSAGECHAN", { "/autochan" }, "Channel to send to", function(msg)
    local n, value = SlotArg(msg)
    if not n then return end
    if AM.SetChannel(value, n) then
        SyncUIIfCurrent(n)
        local channel = AM.Slot(n).channel
        local spec = AM.ParseChannel(channel)
        if not spec then
            AM.Print(AM.Tag(n) .. "'" .. channel .. "' is not a valid channel number (1-10).")
        elseif spec.name then
            local disp = (spec.name == AM.CN_WORLD) and "CN World" or spec.name
            AM.Print(AM.Tag(n) .. "Channel: '" .. disp .. "' (joined automatically if needed).")
        else
            AM.Print(AM.Tag(n) .. "Channel: " .. channel .. ".")
        end
    else
        AM.Print("Usage: /autochan [@slot] <say|yell|guild|party|raid|bg|w|1-10|cnworld|channel name>")
    end
end)

Register("AUTOMESSAGEMSG", { "/automsg" }, "Message to send", function(msg)
    local n, text = SlotArg(msg)
    if not n then return end
    local lower = string.lower(text)
    if lower == "list" then
        local list = AM.Slot(n).messages
        if table.getn(list) == 0 then
            AM.Print(AM.Tag(n) .. "No message set.")
        else
            for i = 1, table.getn(list) do AM.Print(AM.Tag(n) .. i .. ". " .. list[i]) end
        end
    elseif lower == "clear" then
        AM.SetMessages("", n)
        SyncUIIfCurrent(n)
        AM.Print(AM.Tag(n) .. "Messages cleared.")
    elseif text == "" then
        AM.Print("Usage: /automsg [@slot] <text>  (separate several messages with ;;)")
    else
        local count = AM.SetMessages(text, n)
        SyncUIIfCurrent(n)
        AM.Print(AM.Tag(n) .. count .. " message(s) saved.")
    end
end)

Register("AUTOMESSAGECHAR", { "/autochar" }, "Whisper target", function(msg)
    local n, value = SlotArg(msg)
    if not n then return end
    AM.SetWhisperTarget(value, n)
    SyncUIIfCurrent(n)
    AM.Print(AM.Tag(n) .. "Whisper target: " .. AM.Slot(n).whisperTarget)
end)

Register("AUTOMESSAGETRANSLATE", { "/autotranslate" }, "Translate with WoWTranslate", function(msg)
    local n, value = SlotArg(msg)
    if not n then return end
    local a = string.lower(value)
    local want
    if a == "on" or a == "1" then want = true
    elseif a == "off" or a == "0" then want = false
    else want = not AM.Slot(n).translate end
    local result = AM.SetTranslate(want, n)
    if not (want and not AM.HasWoWTranslate()) then
        AM.Print(AM.Tag(n) .. "Translation with WoWTranslate: " .. (result and "ON" or "OFF") .. ".")
    end
end)

Register("AUTOMESSAGERANDOM", { "/autorandom" }, "Random message rotation", function(msg)
    local n, value = SlotArg(msg)
    if not n then return end
    local a = string.lower(value)
    local want
    if a == "on" or a == "1" then want = true
    elseif a == "off" or a == "0" then want = false
    else want = not AM.Slot(n).random end
    local result = AM.SetRandom(want, n)
    AM.Print(AM.Tag(n) .. "Random rotation: " .. (result and "ON" or "OFF") .. ".")
end)

Register("AUTOMESSAGELIMIT", { "/autolimit" }, "Stop after n messages", function(msg)
    local n, value = SlotArg(msg)
    if not n then return end
    if AM.SetLimit(value, n) then
        SyncUIIfCurrent(n)
        local limit = AM.Slot(n).limit
        AM.Print(AM.Tag(n) .. (limit == 0 and "No limit." or ("Stops after " .. limit .. " messages.")))
    end
end)

Register("AUTOMESSAGEPAUSE", { "/autopause" }, "Auto-pause options", function(msg)
    local db = AutoMessageDB
    local text = string.lower(AM.Trim(msg or ""))
    local _, _, kind, val = string.find(text, "^(%a+)%s*(.*)$")
    local map = { combat = "pauseCombat", instance = "pauseInstance", afk = "pauseAFK" }
    local field = kind and map[kind]
    if not field then
        AM.Print("Auto-pause: combat=" .. (db.pauseCombat and "ON" or "OFF") ..
                 " | instance=" .. (db.pauseInstance and "ON" or "OFF") ..
                 " | afk=" .. (db.pauseAFK and "ON" or "OFF"))
        AM.Print("Usage: /autopause <combat|instance|afk> [on|off]")
        return
    end
    if val == "on" or val == "1" then db[field] = true
    elseif val == "off" or val == "0" then db[field] = false
    else db[field] = not db[field] end
    if AM.RefreshUI then AM.RefreshUI() end
    AM.Print("Auto-pause (" .. kind .. "): " .. (db[field] and "ON" or "OFF") .. ".")
end)

Register("AUTOMESSAGECACHE", { "/autocache" }, "Translation cache stats or clear", function(msg)
    local a = string.lower(AM.Trim(msg or ""))
    if a == "clear" then
        local removed = AM.ClearTranslationCache()
        AM.Print("Cleared " .. removed .. " cached translation(s).")
    else
        local stored = table.getn(AM.trOrder)
        AM.Print("Translation cache: " .. stored .. "/" .. AM.CACHE_MAX ..
                 " stored | session hits: " .. AM.trHits ..
                 " | API calls: " .. AM.trMisses ..
                 " | skipped (no words): " .. AM.trSkipped)
    end
end)

Register("AUTOMESSAGESKIN", { "/autoskin" }, "Toggle pfUI skin", function(msg)
    local db = AutoMessageDB
    local a = string.lower(AM.Trim(msg or ""))
    if a == "on" or a == "1" then db.pfuiSkin = true
    elseif a == "off" or a == "0" then db.pfuiSkin = false
    else db.pfuiSkin = not db.pfuiSkin end
    AM.Print("pfUI skin: " .. (db.pfuiSkin and "ON" or "OFF") .. " (reload UI to apply).")
end)

Register("AUTOMESSAGESLOT", { "/autoslot" }, "Select, enable or disable a slot", function(msg)
    local text = AM.Trim(msg or "")
    local s, e, num, rest = string.find(text, "^@?(%d+)%s*(.*)$")
    if not s then
        for n = 1, AM.MAX_SLOTS do
            AM.Print((n == AM.current and "> " or "  ") .. "Slot " .. n .. ": " .. AM.StatusLine(n))
        end
        return
    end
    local n = tonumber(num)
    if n < 1 or n > AM.MAX_SLOTS then
        AM.Print("The slot must be a number from 1 to " .. AM.MAX_SLOTS .. ".")
        return
    end
    rest = string.lower(rest or "")
    if rest == "on" then
        AM.SetEnabled(true, n)
        AM.Print("Slot " .. n .. " enabled.")
    elseif rest == "off" then
        AM.SetEnabled(false, n)
        AM.Print("Slot " .. n .. " disabled.")
    end
    AM.SelectSlot(n)
    AM.Print("Editing slot " .. n .. ": " .. AM.StatusLine(n))
end)

Register("AUTOMESSAGEBUTTON", { "/autobutton" }, "On/off button", function(msg)
    local a = string.lower(AM.Trim(msg or ""))
    if a == "hide" then
        AM.ShowButton(false)
    elseif a == "reset" then
        AM.ResetButton()
        AM.Print("Button moved back to the default position.")
    else
        AM.ShowButton(true)
    end
end)

Register("AUTOMESSAGESTATUS", { "/autostatus" }, "Show settings", function(msg)
    local db = AutoMessageDB
    for n = 1, AM.MAX_SLOTS do
        local s = AM.Slot(n)
        if s.enabled or AM.state[n].running or n == 1 then
            AM.Print("Slot " .. n .. ": " .. AM.StatusLine(n))
            if s.whisperTarget ~= "" then AM.Print("  whisper target: " .. s.whisperTarget) end
        end
    end
    AM.Print("Auto-pause: combat=" .. (db.pauseCombat and "ON" or "OFF") ..
             " | instance=" .. (db.pauseInstance and "ON" or "OFF") ..
             " | afk=" .. (db.pauseAFK and "ON" or "OFF"))
    local _, wtDetail = AM.GetWoWTranslateStatus()
    AM.Print("WoWTranslate: " .. wtDetail ..
             " | Cache: " .. table.getn(AM.trOrder) .. "/" .. AM.CACHE_MAX ..
             " (hits " .. AM.trHits .. ", calls " .. AM.trMisses .. ")")
    if AM.Compat then
        local mem = AM.Compat.GetMemoryKB()
        local memStr = mem and string.format(" | Memory: %.1f KB", mem) or ""
        AM.Print("Client mods: " .. AM.Compat.Summary() .. memStr)
    end
end)

Register("AUTOMESSAGEDEBUG", { "/autodebug" }, "Toggle tracing", function(msg)
    AutoMessageDB.debug = not AutoMessageDB.debug
    AM.Print("Tracing " .. (AutoMessageDB.debug and "ON (see /autolog)." or "OFF."))
end)

Register("AUTOMESSAGELOG", { "/autolog" }, "Show, copy or export the trace", function(msg)
    local total = table.getn(AM.log)
    if total == 0 then
        AM.Print("The trace is empty. Turn it on with /autodebug.")
        return
    end
    local arg = string.lower(AM.Trim(msg or ""))
    if arg == "copy" then
        local text = table.concat(AM.log, "\n")
        local ok, info = AM.Compat and AM.Compat.CopyToClipboard(text, true)
        if ok then
            AM.Print("Copied " .. total .. " trace line(s) to clipboard (" .. tostring(info) .. ").")
        else
            AM.Print("Copy failed: " .. tostring(info))
        end
        return
    elseif arg == "export" then
        local text = table.concat(AM.log, "\n")
        local ok, info = AM.Compat and AM.Compat.ExportCustomFile("AutoMessage_log.txt", text)
        if ok then
            AM.Print("Exported " .. total .. " trace line(s) to " .. tostring(info) .. ".")
        else
            AM.Print("Export failed: " .. tostring(info))
        end
        return
    end
    local n = math.floor(tonumber(msg) or 20)
    if n < 1 then n = 20 end
    local from = total - n + 1
    if from < 1 then from = 1 end
    for i = from, total do DEFAULT_CHAT_FRAME:AddMessage("  " .. AM.log[i]) end
end)

Register("AUTOMESSAGECONFIG", { "/auto" }, "Open the configuration window", function(msg)
    if AM.ShowConfig then AM.ShowConfig() end
end)
