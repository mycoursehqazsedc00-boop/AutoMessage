-- AutoMessage user interface: a movable on/off button and a lazy-created configuration window.
-- Built in Lua with stock 1.12 templates and optional pfUI flat skinning.

local AM = AutoMessage

local button, config, ticker
local dragging = false
local lastDrag = 0
local linkHooked = false
local statusLines = {}

local function Colour(r, g, b, text)
    return string.format("|cff%02x%02x%02x%s|r", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), text)
end

local function UsePfUISkin()
    return pfUI and pfUI.api and AutoMessageDB and AutoMessageDB.pfuiSkin
end

local function SkinBackdrop(f)
    if UsePfUISkin() and pfUI.api.CreateBackdrop then
        if pcall(pfUI.api.CreateBackdrop, f, nil, true) then
            f:SetBackdrop(nil)
            return true
        end
    end
    return false
end

local function SkinBtn(b)
    if UsePfUISkin() and pfUI.api.SkinButton then
        pcall(pfUI.api.SkinButton, b)
    end
end

local function SkinCheck(cb)
    if UsePfUISkin() and pfUI.api.SkinCheckbox then
        pcall(pfUI.api.SkinCheckbox, cb, 18)
    end
end

-- ---------------------------------------------------------------------------
-- on/off button
-- ---------------------------------------------------------------------------
local function PlaceButton()
    local pos = AutoMessageDB.button
    button:ClearAllPoints()
    button:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", pos.x, pos.y)
end

local function SaveButtonPosition()
    local x, y = button:GetLeft(), button:GetBottom()
    if x and y then
        AutoMessageDB.button.x = x
        AutoMessageDB.button.y = y
    end
end

function AM.RefreshButton()
    if not button then return end
    if not AM.running then
        button.state:SetText(Colour(1, 0.3, 0.3, "OFF"))
        return
    end
    local pauseWhy = AM.GetPauseReason()
    if pauseWhy then
        button.state:SetText(Colour(1, 0.85, 0.2, "PAUSE"))
        return
    end
    local runningCount = 0
    local minLeft = nil
    local now = GetTime()
    for n = 1, AM.MAX_SLOTS do
        local st = AM.state[n]
        if st.running then
            runningCount = runningCount + 1
            if not st.waiting then
                local left = st.nextTick - now
                if left > 0 and left < 86400 and (not minLeft or left < minLeft) then
                    minLeft = left
                end
            end
        end
    end
    if minLeft and runningCount == 1 then
        button.state:SetText(Colour(0.2, 1, 0.2, math.floor(minLeft) .. "s"))
    elseif runningCount > 1 then
        button.state:SetText(Colour(0.2, 1, 0.2, "ON(" .. runningCount .. ")"))
    else
        button.state:SetText(Colour(0.2, 1, 0.2, "ON"))
    end
end

local function ButtonTooltip()
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText("AutoMessage " .. AM.VERSION)
    local pauseWhy = AM.running and AM.GetPauseReason() or nil
    if pauseWhy then
        GameTooltip:AddLine("Paused (" .. pauseWhy .. ")", 1, 0.85, 0.2)
    else
        GameTooltip:AddLine(AM.running and "Running" or "Stopped", 1, 1, 1)
    end
    for n = 1, AM.MAX_SLOTS do
        if AM.Slot(n).enabled or AM.state[n].running then
            GameTooltip:AddLine("Slot " .. n .. ": " .. AM.StatusLine(n), 0.8, 0.8, 0.8)
        end
    end
    GameTooltip:AddLine("Left-click: start / stop all slots", 0.5, 1, 0.5)
    GameTooltip:AddLine("Right-click: toggle settings", 0.5, 1, 0.5)
    GameTooltip:AddLine("Ctrl-click: toggle translation (current slot)", 0.5, 1, 0.5)
    GameTooltip:AddLine("Drag: move", 0.5, 1, 0.5)
    GameTooltip:Show()
end

local function CreateButton()
    button = CreateFrame("Button", "AutoMessageToggleButton", UIParent)
    button:SetWidth(54)
    button:SetHeight(36)
    button:SetFrameStrata("MEDIUM")
    button:SetMovable(true)
    button:EnableMouse(true)
    button:SetClampedToScreen(true)
    button:RegisterForDrag("LeftButton")
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    if not SkinBackdrop(button) then
        button:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        button:SetBackdropColor(0, 0, 0, 0.8)
    end

    local title = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("TOP", button, "TOP", 0, -5)
    title:SetText("AutoMsg")
    button.title = title

    local state = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    state:SetPoint("BOTTOM", button, "BOTTOM", 0, 5)
    button.state = state

    button:SetScript("OnDragStart", function()
        dragging = true
        this:StartMoving()
    end)
    button:SetScript("OnDragStop", function()
        this:StopMovingOrSizing()
        dragging = false
        lastDrag = GetTime()
        SaveButtonPosition()
    end)
    button:SetScript("OnClick", function()
        -- releasing the mouse after a drag also produces a click; ignore it
        if dragging or (GetTime() - lastDrag) < 0.2 then return end
        if arg1 == "RightButton" then
            if config and config:IsShown() then
                config:Hide()
            else
                AM.ShowConfig()
            end
        elseif IsControlKeyDown and IsControlKeyDown() then
            local s = AM.Slot()
            local result = AM.SetTranslate(not s.translate)
            if AM.HasWoWTranslate() then
                AM.Print(AM.Tag() .. "Translation with WoWTranslate: " .. (result and "ON" or "OFF") .. ".")
            end
        else
            AM.Toggle()
        end
    end)
    button:SetScript("OnEnter", ButtonTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)

    PlaceButton()
    if AutoMessageDB.button.shown then button:Show() else button:Hide() end
end

function AM.ShowButton(show)
    AutoMessageDB.button.shown = show and true or false
    if button then
        if show then button:Show() else button:Hide() end
    end
    AM.Print("Button " .. (show and "shown." or "hidden. Show it again with /autobutton."))
end

function AM.ResetButton()
    AutoMessageDB.button.x = 400
    AutoMessageDB.button.y = 300
    AutoMessageDB.button.shown = true
    if button then PlaceButton(); button:Show() end
end

-- ---------------------------------------------------------------------------
-- configuration window (lazy-created on first /auto)
-- ---------------------------------------------------------------------------
local function Label(parent, text, x, y, small)
    local fs = parent:CreateFontString(nil, "OVERLAY", small and "GameFontNormalSmall" or "GameFontNormal")
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    fs:SetText(text)
    return fs
end

local function UpdateLengthCounter()
    if not config or not config.lenText then return end
    local text = config.msg:GetText() or ""
    local parts = AM.SplitMessages(text)
    local maxLen = 0
    local count = table.getn(parts)
    for i = 1, count do
        local l = string.len(parts[i])
        if l > maxLen then maxLen = l end
    end
    local label = maxLen .. " / " .. AM.MAX_LENGTH .. " bytes"
    if count > 1 then label = count .. " msgs, max " .. label end
    if maxLen > AM.MAX_LENGTH then
        config.lenText:SetText(Colour(1, 0.3, 0.3, label))
    else
        config.lenText:SetText(Colour(0.7, 0.7, 0.7, label))
    end
end

local function UpdatePreview()
    if not config or not config.preview then return end
    local s = AM.Slot()
    if not s.translate then
        config.preview:SetText(Colour(0.55, 0.55, 0.55, "Translation preview: disabled for this slot."))
        return
    end
    local wtState, wtDetail = AM.GetWoWTranslateStatus()
    if wtState == "missing" then
        config.preview:SetText(Colour(1, 0.4, 0.4, "Translation preview: WoWTranslate 2.2+ not found."))
        return
    elseif wtState == "nodll" then
        config.preview:SetText(Colour(1, 0.4, 0.4, "Translation preview: WoWTranslate DLL not available."))
        return
    end
    local raw = s.messages[1]
    if not raw or raw == "" then
        config.preview:SetText(Colour(0.6, 0.6, 0.6, "Translation preview: set a message first."))
        return
    end
    local expanded = AM.Expand(raw)
    local cached = AM.GetCachedTranslation(expanded)
    if cached then
        local shown = cached
        if string.len(shown) > 110 then shown = string.sub(shown, 1, 107) .. "..." end
        config.preview:SetText(Colour(0.4, 1, 0.5, "Cached: ") .. shown)
    elseif wtState == "ratelimited" then
        config.preview:SetText(Colour(1, 0.6, 0.2, "Preview: WoWTranslate " .. wtDetail .. "."))
    else
        config.preview:SetText(Colour(1, 0.85, 0.3, "Preview: not cached yet (click Test or translates on first send)."))
    end
end

local function SetupTabOrder(boxes, whisperBox)
    local total = table.getn(boxes)
    for i = 1, total do
        local idx = i
        local box = boxes[i]
        box:SetScript("OnTabPressed", function()
            if box == whisperBox and AM.Compat and not (IsShiftKeyDown and IsShiftKeyDown()) then
                local cur = AM.Trim(box:GetText() or "")
                local match = AM.Compat.AutoCompleteName(cur)
                if match and string.lower(match) ~= string.lower(cur) then
                    box:SetText(match)
                    return
                end
            end
            local step = (IsShiftKeyDown and IsShiftKeyDown()) and -1 or 1
            local nextIdx = idx + step
            if nextIdx > total then nextIdx = 1 elseif nextIdx < 1 then nextIdx = total end
            boxes[nextIdx]:SetFocus()
        end)
    end
end

local function Edit(name, parent, x, y, width, maxLetters)
    local eb = CreateFrame("EditBox", name, parent, "InputBoxTemplate")
    eb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    eb:SetWidth(width)
    eb:SetHeight(20)
    eb:SetAutoFocus(false)
    eb:SetMaxLetters(maxLetters or 255)
    if ChatFontNormal then eb:SetFontObject(ChatFontNormal) end
    eb:SetScript("OnEscapePressed", function() this:ClearFocus() end)
    eb:SetScript("OnEnterPressed", function() this:ClearFocus(); AM.ApplyFromUI() end)
    eb:SetScript("OnEditFocusGained", function() this.amHasFocus = true end)
    eb:SetScript("OnEditFocusLost", function() this.amHasFocus = false end)
    return eb
end

local function InstallLinkHook()
    if linkHooked then return end
    linkHooked = true
    local origInsertLink = ChatEdit_InsertLink
    function ChatEdit_InsertLink(text)
        if config and config:IsShown() and config.msg and config.msg.amHasFocus and text then
            config.msg:Insert(text)
            UpdateLengthCounter()
            return true
        end
        if origInsertLink then return origInsertLink(text) end
        return false
    end
end

local CHANNEL_PRESETS = {
    { label = "World",    value = "World",     width = 46, tip = "Set channel to World" },
    { label = "CN World", value = AM.CN_WORLD, width = 66, tip = "Set channel to Chinese World chat" },
    { label = "Trade",    value = "Trade",     width = 46, tip = "Set channel to Trade" },
    { label = "Guild",    value = "guild",     width = 44, tip = "Set channel to Guild" },
    { label = "Party",    value = "party",     width = 44, tip = "Set channel to Party" },
    { label = "Raid",     value = "raid",      width = 40, tip = "Set channel to Raid" },
    { label = "Say",      value = "say",       width = 36, tip = "Set channel to Say" },
}

local function CreateConfig()
    if config then return end
    InstallLinkHook()

    config = CreateFrame("Frame", "AutoMessageConfigFrame", UIParent)
    config:SetWidth(420)
    config:SetHeight(476)
    config:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    config:SetFrameStrata("DIALOG")
    config:SetMovable(true)
    config:EnableMouse(true)
    config:SetClampedToScreen(true)
    config:RegisterForDrag("LeftButton")
    config:SetScript("OnDragStart", function() this:StartMoving() end)
    config:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
    if not SkinBackdrop(config) then
        config:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
    end
    config:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, "AutoMessageConfigFrame") end

    local title = config:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", config, "TOP", 0, -14)
    title:SetText("AutoMessage " .. AM.VERSION)

    -- slot tabs
    config.tabs = {}
    for n = 1, AM.MAX_SLOTS do
        local tab = CreateFrame("Button", "AutoMessageSlotTab" .. n, config, "UIPanelButtonTemplate")
        tab:SetWidth(38)
        tab:SetHeight(22)
        tab:SetPoint("TOPLEFT", config, "TOPLEFT", 20 + (n - 1) * 42, -40)
        tab.slot = n
        tab:SetScript("OnClick", function()
            AM.ApplyFromUI()
            AM.SelectSlot(this.slot)
        end)
        SkinBtn(tab)
        config.tabs[n] = tab
    end

    local enabled = CreateFrame("CheckButton", "AutoMessageEnabledCheck", config, "UICheckButtonTemplate")
    enabled:SetPoint("TOPLEFT", config, "TOPLEFT", 196, -37)
    enabled:SetScript("OnClick", function()
        AM.ApplyFromUI()
        AM.SetEnabled(this:GetChecked() and true or false)
    end)
    local enabledText = getglobal("AutoMessageEnabledCheckText")
    if enabledText then enabledText:SetText("Enabled") end
    SkinCheck(enabled)
    config.enabled = enabled

    local rnd = CreateFrame("CheckButton", "AutoMessageRandomCheck", config, "UICheckButtonTemplate")
    rnd:SetPoint("TOPLEFT", config, "TOPLEFT", 296, -37)
    rnd:SetScript("OnClick", function()
        AM.SetRandom(this:GetChecked() and true or false)
    end)
    local rndText = getglobal("AutoMessageRandomCheckText")
    if rndText then rndText:SetText("Random") end
    SkinCheck(rnd)
    config.random = rnd

    -- message
    Label(config, "Message:", 20, -72)
    local lenText = config:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lenText:SetPoint("TOPRIGHT", config, "TOPRIGHT", -22, -74)
    config.lenText = lenText

    config.msg = Edit("AutoMessageMsgBox", config, 24, -90, 372, 1000)
    config.msg:SetScript("OnTextChanged", UpdateLengthCounter)
    Label(config, "Shift-click items to insert links. Separate multiple messages with ;;", 20, -114, true)

    -- channel + interval
    Label(config, "Channel:", 20, -134)
    config.chan = Edit("AutoMessageChanBox", config, 24, -152, 220, 60)

    Label(config, "Interval (s):", 260, -134)
    config.interval = Edit("AutoMessageIntervalBox", config, 264, -152, 64, 8)

    -- quick channel presets (including CN World)
    local px = 20
    for i = 1, table.getn(CHANNEL_PRESETS) do
        local p = CHANNEL_PRESETS[i]
        local pb = CreateFrame("Button", "AutoMessagePresetBtn" .. i, config, "UIPanelButtonTemplate")
        pb:SetWidth(p.width)
        pb:SetHeight(18)
        pb:SetPoint("TOPLEFT", config, "TOPLEFT", px, -178)
        pb:SetText(p.label)
        local pVal, pTip = p.value, p.tip
        pb:SetScript("OnClick", function()
            config.chan:SetText(pVal)
            AM.SetChannel(pVal)
            AM.RefreshUI(true)
        end)
        pb:SetScript("OnEnter", function()
            GameTooltip:SetOwner(this, "ANCHOR_TOP")
            GameTooltip:SetText(pTip)
            GameTooltip:Show()
        end)
        pb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        SkinBtn(pb)
        px = px + p.width + 4
    end

    -- whisper + limit
    Label(config, "Whisper to:", 20, -206)
    config.whisper = Edit("AutoMessageWhisperBox", config, 24, -224, 220, 40)

    Label(config, "Limit (0 = none):", 260, -206)
    config.limit = Edit("AutoMessageLimitBox", config, 264, -224, 64, 8)

    SetupTabOrder({ config.msg, config.chan, config.interval, config.whisper, config.limit }, config.whisper)

    -- translate + copy + clear cache
    local check = CreateFrame("CheckButton", "AutoMessageTranslateCheck", config, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", config, "TOPLEFT", 16, -250)
    check:SetScript("OnClick", function()
        AM.SetTranslate(this:GetChecked() and true or false)
    end)
    local checkText = getglobal("AutoMessageTranslateCheckText")
    if checkText then checkText:SetText("Translate with WoWTranslate") end
    SkinCheck(check)
    config.check = check

    local clearCache = CreateFrame("Button", "AutoMessageClearCacheBtn", config, "UIPanelButtonTemplate")
    clearCache:SetWidth(78); clearCache:SetHeight(20)
    clearCache:SetPoint("TOPRIGHT", config, "TOPRIGHT", -20, -253)
    clearCache:SetText("Cache (0)")
    clearCache:SetScript("OnClick", function()
        local removed = AM.ClearTranslationCache()
        AM.Print("Cleared " .. removed .. " cached translation(s).")
    end)
    SkinBtn(clearCache)
    config.clearCache = clearCache

    local copyBtn = CreateFrame("Button", "AutoMessageCopyBtn", config, "UIPanelButtonTemplate")
    copyBtn:SetWidth(44); copyBtn:SetHeight(20)
    copyBtn:SetPoint("RIGHT", clearCache, "LEFT", -4, 0)
    copyBtn:SetText("Copy")
    copyBtn:SetScript("OnClick", function()
        local s = AM.Slot()
        local raw = s.messages[1] or ""
        local expanded = AM.Expand(raw)
        local toCopy = (s.translate and AM.GetCachedTranslation(expanded)) or expanded
        local ok, info = AM.Compat and AM.Compat.CopyToClipboard(toCopy, true)
        if ok then
            AM.Print("Copied message to clipboard (" .. tostring(info) .. ").")
        else
            AM.Print("Copy failed: " .. tostring(info))
        end
    end)
    copyBtn:SetScript("OnEnter", function()
        GameTooltip:SetOwner(this, "ANCHOR_TOP")
        GameTooltip:SetText("Copy cached translation (or message) to clipboard")
        GameTooltip:Show()
    end)
    copyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    SkinBtn(copyBtn)
    config.copyBtn = copyBtn

    local testTrBtn = CreateFrame("Button", "AutoMessageTestTranslateBtn", config, "UIPanelButtonTemplate")
    testTrBtn:SetWidth(44); testTrBtn:SetHeight(20)
    testTrBtn:SetPoint("RIGHT", copyBtn, "LEFT", -4, 0)
    testTrBtn:SetText("Test")
    testTrBtn:SetScript("OnClick", function()
        AM.ApplyFromUI()
        AM.PreviewTranslate(AM.current)
    end)
    testTrBtn:SetScript("OnEnter", function()
        GameTooltip:SetOwner(this, "ANCHOR_TOP")
        GameTooltip:SetText("Pre-translate into cache without sending to chat")
        GameTooltip:Show()
    end)
    testTrBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    SkinBtn(testTrBtn)
    config.testTrBtn = testTrBtn

    config.preview = config:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    config.preview:SetPoint("TOPLEFT", config, "TOPLEFT", 22, -280)
    config.preview:SetWidth(376)
    config.preview:SetHeight(28)
    config.preview:SetJustifyH("LEFT")
    config.preview:SetJustifyV("TOP")

    -- auto-pause row
    Label(config, "Auto-pause:", 20, -314, true)
    local function PauseCheck(name, label, field, x)
        local cb = CreateFrame("CheckButton", name, config, "UICheckButtonTemplate")
        cb:SetPoint("TOPLEFT", config, "TOPLEFT", x, -308)
        cb:SetScript("OnClick", function()
            AutoMessageDB[field] = this:GetChecked() and true or false
            AM.RefreshUI()
        end)
        local t = getglobal(name .. "Text")
        if t then t:SetText(label) end
        SkinCheck(cb)
        return cb
    end
    config.pauseCombat = PauseCheck("AutoMessagePauseCombatCheck", "Combat", "pauseCombat", 96)
    config.pauseInstance = PauseCheck("AutoMessagePauseInstanceCheck", "Instance", "pauseInstance", 186)
    config.pauseAFK = PauseCheck("AutoMessagePauseAFKCheck", "AFK/DND", "pauseAFK", 282)

    -- status
    config.status = config:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    config.status:SetPoint("TOPLEFT", config, "TOPLEFT", 22, -342)
    config.status:SetWidth(376)
    config.status:SetHeight(82)
    config.status:SetJustifyH("LEFT")
    config.status:SetJustifyV("TOP")

    -- bottom buttons
    local startAll = CreateFrame("Button", "AutoMessageStartButton", config, "UIPanelButtonTemplate")
    startAll:SetWidth(82); startAll:SetHeight(22)
    startAll:SetPoint("BOTTOMLEFT", config, "BOTTOMLEFT", 20, 16)
    startAll:SetScript("OnClick", function() AM.ApplyFromUI(); AM.Toggle() end)
    SkinBtn(startAll)
    config.start = startAll

    local startSlot = CreateFrame("Button", "AutoMessageSlotToggleButton", config, "UIPanelButtonTemplate")
    startSlot:SetWidth(82); startSlot:SetHeight(22)
    startSlot:SetPoint("LEFT", startAll, "RIGHT", 5, 0)
    startSlot:SetScript("OnClick", function() AM.ApplyFromUI(); AM.ToggleSlot(AM.current) end)
    SkinBtn(startSlot)
    config.startSlot = startSlot

    local sendOnce = CreateFrame("Button", "AutoMessageSendOnceButton", config, "UIPanelButtonTemplate")
    sendOnce:SetWidth(76); sendOnce:SetHeight(22)
    sendOnce:SetPoint("LEFT", startSlot, "RIGHT", 5, 0)
    sendOnce:SetText("Send Once")
    sendOnce:SetScript("OnClick", function() AM.ApplyFromUI(); AM.SendOnce(AM.current) end)
    SkinBtn(sendOnce)

    local apply = CreateFrame("Button", "AutoMessageApplyButton", config, "UIPanelButtonTemplate")
    apply:SetWidth(64); apply:SetHeight(22)
    apply:SetPoint("LEFT", sendOnce, "RIGHT", 5, 0)
    apply:SetText("Apply")
    apply:SetScript("OnClick", function() AM.ApplyFromUI() end)
    SkinBtn(apply)

    local close = CreateFrame("Button", "AutoMessageCloseButton", config, "UIPanelButtonTemplate")
    close:SetWidth(56); close:SetHeight(22)
    close:SetPoint("LEFT", apply, "RIGHT", 5, 0)
    close:SetText("Hide")
    close:SetScript("OnClick", function() config:Hide() end)
    SkinBtn(close)

    -- 1s UI ticker, only active while config window is shown
    ticker = CreateFrame("Frame", "AutoMessageTicker")
    ticker:Hide()
    local acc = 0
    ticker:SetScript("OnUpdate", function()
        acc = acc + arg1
        if acc < 1 then return end
        acc = 0
        if config and config:IsShown() then AM.RefreshUI() end
    end)

    config:SetScript("OnShow", function()
        acc = 0
        ticker:Show()
        AM.RefreshUI(true)
    end)
    config:SetScript("OnHide", function()
        ticker:Hide()
    end)
end

-- Copy the edit boxes into the CURRENT slot.
function AM.ApplyFromUI()
    if not config then return end
    AM.SetMessages(config.msg:GetText())
    AM.SetChannel(config.chan:GetText())
    AM.SetInterval(config.interval:GetText())
    AM.SetWhisperTarget(config.whisper:GetText())
    local limit = AM.Trim(config.limit:GetText() or "")
    AM.SetLimit(limit ~= "" and limit or "0")
    AM.RefreshUI(true)
end

-- fill = true: copy the saved values of the current slot into the edit boxes
function AM.RefreshUI(fill)
    AM.RefreshButton()
    if not config then return end
    local db = AutoMessageDB
    local s = AM.Slot()
    if fill then
        config.msg:SetText(AM.GetMessagesText())
        config.chan:SetText(s.channel)
        config.interval:SetText(tostring(s.interval))
        config.whisper:SetText(s.whisperTarget or "")
        config.limit:SetText(tostring(s.limit or 0))
        UpdateLengthCounter()
    end
    for n = 1, AM.MAX_SLOTS do
        local label = tostring(n)
        if AM.state[n].running then label = Colour(0.2, 1, 0.2, label)
        elseif AM.Slot(n).enabled then label = Colour(1, 1, 1, label)
        else label = Colour(0.5, 0.5, 0.5, label) end
        if n == AM.current then label = "[" .. label .. "]" end
        config.tabs[n]:SetText(label)
    end
    config.enabled:SetChecked(s.enabled and 1 or nil)
    config.random:SetChecked(s.random and 1 or nil)
    config.check:SetChecked(s.translate and 1 or nil)
    if AM.HasWoWTranslate() then
        config.check:Enable()
    else
        config.check:Disable()
    end
    config.pauseCombat:SetChecked(db.pauseCombat and 1 or nil)
    config.pauseInstance:SetChecked(db.pauseInstance and 1 or nil)
    config.pauseAFK:SetChecked(db.pauseAFK and 1 or nil)
    config.clearCache:SetText("Cache (" .. table.getn(AM.trOrder) .. ")")
    config.start:SetText(AM.running and "Stop All" or "Start All")
    config.startSlot:SetText(AM.state[AM.current].running and ("Stop #" .. AM.current) or ("Start #" .. AM.current))
    UpdatePreview()

    local k = 0
    for n = 1, AM.MAX_SLOTS do
        if AM.Slot(n).enabled or AM.state[n].running then
            k = k + 1
            statusLines[k] = "Slot " .. n .. ": " .. AM.StatusLine(n)
        end
    end
    if k == 0 then k = 1; statusLines[1] = "No slot is enabled." end
    for i = k + 1, table.getn(statusLines) do statusLines[i] = nil end
    table.setn(statusLines, k)
    config.status:SetText(table.concat(statusLines, "\n"))
end

function AM.ShowConfig()
    CreateConfig()
    config:Show()
end

function AM.InitUI()
    CreateButton()
    AM.RefreshButton()
end
