--[[
AutoMessage_Compat.lua

Optional client DLL mod integrations for AutoMessage (strict Lua 5.0).
Every client-mod call is feature-detected at PLAYER_LOGIN with safe Vanilla 1.12 fallbacks.

Supported optional client mods:
 - ClassicAPI (v1.25.2): IsChatAFK, IsChatDND, IsLoggingOut, IsPlayerInWorld,
   GetInstanceInfo, C_AutoComplete, CopyToClipboard, FlashClientIcon,
   C_StringUtil.StripHyperlinks, UpdateAddOnMemoryUsage / GetAddOnMemoryUsage
 - Nampower (v5.0.2): WriteCustomFile (raw UTF-8 debug log export)
 - UnitXP SP3 (v94): UnitXP("notify", "taskbarIcon") fallback
 - CNLocale: UnitXP("CNLocale", "copy", text) clipboard fallback
]]

AutoMessage = AutoMessage or {}
local AM = AutoMessage
AM.Compat = AM.Compat or {}
local C = AM.Compat

C.hasClassicAPI = false
C.classicAPIVersion = nil
C.hasNampower = false
C.nampowerVersion = nil
C.hasUnitXP = false
C.unitXPVersion = nil

function C.Detect()
    C.hasClassicAPI = (CLASSIC_API_VERSION ~= nil)
    C.classicAPIVersion = CLASSIC_API_VERSION

    C.hasNampower = (type(GetNampowerVersion) == "function")
    if C.hasNampower then
        local ok, maj, min, pat = pcall(GetNampowerVersion)
        if ok and maj then
            C.nampowerVersion = tostring(maj) .. "." .. tostring(min or 0) .. "." .. tostring(pat or 0)
        end
    end

    if type(UnitXP) == "function" then
        local ok = pcall(UnitXP, "nop", "nop")
        C.hasUnitXP = ok and true or false
        if C.hasUnitXP then
            local okv, tag = pcall(UnitXP, "version", "tag")
            if okv and tag then C.unitXPVersion = tostring(tag) end
        end
    else
        C.hasUnitXP = false
    end
end

-- Accurate AFK / DND detection (ClassicAPI server-synced -> UnitIsAFK/DND -> fallback)
function C.IsAFK()
    if type(IsChatAFK) == "function" then
        return IsChatAFK() and true or false
    end
    if type(UnitIsAFK) == "function" then
        return UnitIsAFK("player") and true or false
    end
    return AM.isAFK and true or false
end

function C.IsDND()
    if type(IsChatDND) == "function" then
        return IsChatDND() and true or false
    end
    if type(UnitIsDND) == "function" then
        return UnitIsDND("player") and true or false
    end
    return false
end

-- Prevent sending while logout countdown is active or during loading screens
function C.IsBusyTransition()
    if type(IsLoggingOut) == "function" and IsLoggingOut() then
        return "logging out"
    end
    if type(IsPlayerInWorld) == "function" and not IsPlayerInWorld() then
        return "loading"
    end
    return nil
end

-- Battleground check via ClassicAPI GetInstanceInfo() or stock GetBattlefieldStatus
function C.IsInBattleground()
    if type(GetInstanceInfo) == "function" then
        local _, instanceType = GetInstanceInfo()
        return instanceType == "pvp"
    end
    if type(GetBattlefieldStatus) == "function" then
        local maxQ = MAX_BATTLEFIELD_QUEUES or 3
        for i = 1, maxQ do
            if GetBattlefieldStatus(i) == "active" then return true end
        end
    end
    return false
end

-- Instance name from Map.dbc (ClassicAPI GetInstanceInfo) with zone fallback
function C.GetInstanceName()
    if type(GetInstanceInfo) == "function" then
        local name, instanceType = GetInstanceInfo()
        if instanceType and instanceType ~= "none" and name and name ~= "" then
            return name
        end
    end
    return (GetZoneText and GetZoneText()) or ""
end

-- Fast C++ hyperlink stripping (ClassicAPI C_StringUtil.StripHyperlinks) with Lua fallback
function C.StripHyperlinks(text)
    if C_StringUtil and type(C_StringUtil.StripHyperlinks) == "function" then
        local ok, stripped = pcall(C_StringUtil.StripHyperlinks, text, false, false, true, false, false)
        if ok and type(stripped) == "string" then
            return stripped
        end
    end
    local stripped = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
    stripped = string.gsub(stripped, "|r", "")
    stripped = string.gsub(stripped, "|H.-|h.-|h", " ")
    return stripped
end

-- Auto-complete player name for Whisper box (ClassicAPI C_AutoComplete)
function C.AutoCompleteName(prefix)
    if not prefix or prefix == "" then return nil end
    if not (C_AutoComplete and type(C_AutoComplete.GetAutoCompleteResults) == "function") then
        return nil
    end
    -- Flags: InGroup(1)+InGuild(2)+Friend(4)+InteractedWith(16)+Online(32)+InAOI(64)+AccountCharacter(128) = 247
    local ok, results = pcall(C_AutoComplete.GetAutoCompleteResults, prefix, 1, -1, false, 247, 0)
    if ok and type(results) == "table" and results[1] and results[1].name then
        return results[1].name
    end
    return nil
end

-- Copy text to Windows clipboard (ClassicAPI CopyToClipboard -> CNLocale fallback)
function C.CopyToClipboard(text, removeMarkup)
    if not text or text == "" then return false, "nothing to copy" end
    if type(CopyToClipboard) == "function" then
        local ok, bytes = pcall(CopyToClipboard, text, removeMarkup and true or false)
        if ok and bytes and bytes > 0 then return true, "ClassicAPI" end
    end
    if type(UnitXP) == "function" then
        local ok, res = pcall(UnitXP, "CNLocale", "copy", text)
        if ok and res == "ok" then return true, "CNLocale" end
    end
    return false, "no clipboard API available (needs ClassicAPI or CNLocale)"
end

-- Flash taskbar icon when a slot stops due to limit or channel join failure
function C.FlashTaskbar()
    if type(FlashClientIcon) == "function" then
        pcall(FlashClientIcon, true)
        return true
    end
    if C.hasUnitXP and type(UnitXP) == "function" then
        pcall(UnitXP, "notify", "taskbarIcon")
        return true
    end
    return false
end

-- Export text to CustomData/ via Nampower v5.0+ WriteCustomFile (raw UTF-8)
function C.ExportCustomFile(filename, content)
    if type(WriteCustomFile) == "function" then
        local ok = pcall(WriteCustomFile, filename, content, "w")
        if ok then return true, "CustomData/" .. filename end
    end
    return false, "Nampower WriteCustomFile not available"
end

-- Real addon memory usage in KB (ClassicAPI GetAddOnMemoryUsage)
function C.GetMemoryKB()
    if type(UpdateAddOnMemoryUsage) == "function" and type(GetAddOnMemoryUsage) == "function" then
        pcall(UpdateAddOnMemoryUsage)
        local ok, kb = pcall(GetAddOnMemoryUsage, "AutoMessage")
        if ok and type(kb) == "number" then return kb end
    end
    return nil
end

function C.Summary()
    local parts = {}
    if C.hasClassicAPI then
        table.insert(parts, "ClassicAPI (" .. tostring(C.classicAPIVersion) .. ")")
    end
    if C.hasNampower then
        table.insert(parts, "Nampower (" .. tostring(C.nampowerVersion or "yes") .. ")")
    end
    if C.hasUnitXP then
        table.insert(parts, "UnitXP (" .. tostring(C.unitXPVersion or "yes") .. ")")
    end
    if table.getn(parts) == 0 then return "none (Vanilla fallback)" end
    return table.concat(parts, ", ")
end
