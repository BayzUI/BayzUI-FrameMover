local _, ns = ...
local ipairs, pcall, rawget, tonumber, tostring, type =
    ipairs, pcall, rawget, tonumber, tostring, type
local format, max = string.format, math.max

local SettingsDialog = ns.SettingsDialog or {}
ns.SettingsDialog = SettingsDialog

local ICON_PATH = "Interface\\AddOns\\BayzUI-FrameMover\\Media\\Icon"

local STYLE = {
    bgMain  = { 0.071, 0.094, 0.122, 0.96 },
    bgSub   = { 0.114, 0.157, 0.192, 0.92 },
    border  = { 0.204, 0.298, 0.357, 1.00 },
    accent  = { 0.478, 0.635, 0.969, 1.00 },
    text    = { 0.929, 0.957, 0.969, 1.00 },
    textSub = { 0.655, 0.725, 0.773, 1.00 },
}

local FLAT_BACKDROP = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    edgeSize = 1,
    insets = { left = 0, right = 0, top = 0, bottom = 0 },
}

function SettingsDialog.assignSolidColor(tex, r, g, b, a)
    if not tex then return end
    if tex.SetColorTexture then
        tex:SetColorTexture(r, g, b, a or 1)
    elseif tex.SetTexture then
        tex:SetTexture(r, g, b, a or 1)
    end
end

function SettingsDialog.commitFlatBackdrop(frame, bg, border)
    if not frame or not frame.SetBackdrop then return end
    frame:SetBackdrop(FLAT_BACKDROP)
    local b = bg or STYLE.bgMain
    local e = border or STYLE.border
    frame:SetBackdropColor(b[1], b[2], b[3], b[4] or 1)
    frame:SetBackdropBorderColor(e[1], e[2], e[3], e[4] or 1)
end

local toastFrame

function ns:ShowScaleToast(frameName, scalePct)
    if not toastFrame then
        toastFrame = CreateFrame("Frame", "BayzUIFrameMoverToast", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        toastFrame:SetSize(250, 32)
        toastFrame:SetPoint("TOP", UIParent, "TOP", 0, -140)
        toastFrame:SetFrameStrata("TOOLTIP")
        SettingsDialog.commitFlatBackdrop(toastFrame, STYLE.bgMain, STYLE.accent)

        local statusBar = toastFrame:CreateTexture(nil, "ARTWORK")
        statusBar:SetHeight(2)
        statusBar:SetPoint("BOTTOMLEFT", toastFrame, "BOTTOMLEFT", 1, 1)
        statusBar:SetPoint("BOTTOMRIGHT", toastFrame, "BOTTOMRIGHT", -1, 1)
        SettingsDialog.assignSolidColor(statusBar, unpack(STYLE.accent))

        local displayText = toastFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        displayText:SetPoint("CENTER", 0, 1)
        displayText:SetTextColor(unpack(STYLE.text))
        toastFrame.txt = displayText

        toastFrame:SetScript("OnUpdate", function(self, elapsed)
            self.timer = (self.timer or 0) - elapsed
            if self.timer <= 0 then
                self:Hide()
            elseif self.timer < 0.35 then
                self:SetAlpha(self.timer / 0.35)
            else
                self:SetAlpha(1)
            end
            self:EnableMouse(self.timer > 0.1)
        end)
    end

    toastFrame.txt:SetText(format(self:L("TOAST_SCALE"), tostring(frameName), scalePct or 100))
    local boxWidth = (toastFrame.txt:GetStringWidth() or 180) + 36
    if boxWidth < 200 then boxWidth = 200 end
    toastFrame:SetWidth(boxWidth)
    toastFrame.timer = 1.35
    toastFrame:SetAlpha(1)
    toastFrame:Show()
end

local hoverTooltip

function ns:HideHoverTooltip()
    if hoverTooltip and hoverTooltip:IsShown() then
        hoverTooltip:Hide()
    end
end

function ns:UpdateHoverTooltip()
    local savedDB = self:InitializeDatabase()
    if savedDB.showTooltip == false then
        self:HideHoverTooltip()
        return
    end

    local targetFrame = self.GetHoveredMovableFrame and self:GetHoveredMovableFrame()
    if not targetFrame then
        self:HideHoverTooltip()
        return
    end

    local fdVal = self.FrameData[targetFrame]
    local rootFrame = self:GetRootFrame(targetFrame) or targetFrame
    local scalePct = (self.GetFrameScalePct and self:GetFrameScalePct(rootFrame)) or 100

    local lineList = {}
    if savedDB.enableMove ~= false then
        if savedDB.requireCtrl then
            lineList[#lineList + 1] = "• " .. self:L("TT_CTRL_DRAG_MOVE")
        else
            lineList[#lineList + 1] = "• " .. self:L("TT_DRAG_MOVE")
        end
        if fdVal and fdVal.Detachable and not (fdVal.storage and fdVal.storage.detached) then
            lineList[#lineList + 1] = "• " .. self:L("TT_ALT_DETACH")
        end
    end
    if savedDB.enableScale ~= false then
        local isCallOk, wheelLine = pcall(format, self:L("TT_WHEEL_SCALE"), scalePct)
        lineList[#lineList + 1] = "• " .. ((isCallOk and wheelLine) or self:L("TT_WHEEL_SCALE"))
    end
    if savedDB.quickReset ~= false then
        lineList[#lineList + 1] = "• " .. self:L("TT_SHIFT_RCLICK")
        lineList[#lineList + 1] = "• " .. self:L("TT_CTRL_RCLICK")
        lineList[#lineList + 1] = "• " .. self:L("TT_FULL_RESET")
    end

    if #lineList == 0 then
        self:HideHoverTooltip()
        return
    end

    if not hoverTooltip then
        hoverTooltip = CreateFrame("Frame", "BayzUIFrameMoverHoverTooltip", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        hoverTooltip:SetFrameStrata("TOOLTIP")
        hoverTooltip:SetFrameLevel(120)
        hoverTooltip:EnableMouse(false)
        SettingsDialog.commitFlatBackdrop(hoverTooltip, STYLE.bgMain, STYLE.border)

        local accentTop = hoverTooltip:CreateTexture(nil, "OVERLAY")
        accentTop:SetHeight(2)
        accentTop:SetPoint("TOPLEFT", hoverTooltip, "TOPLEFT", 1, -1)
        accentTop:SetPoint("TOPRIGHT", hoverTooltip, "TOPRIGHT", -1, -1)
        SettingsDialog.assignSolidColor(accentTop, unpack(STYLE.accent))

        local titleStr = hoverTooltip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        titleStr:SetPoint("TOPLEFT", hoverTooltip, "TOPLEFT", 10, -9)
        titleStr:SetJustifyH("LEFT")
        titleStr:SetTextColor(unpack(STYLE.accent))
        hoverTooltip.title = titleStr

        local scaleTxt = hoverTooltip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        scaleTxt:SetPoint("TOPRIGHT", hoverTooltip, "TOPRIGHT", -10, -9)
        scaleTxt:SetJustifyH("RIGHT")
        scaleTxt:SetTextColor(unpack(STYLE.text))
        hoverTooltip.scaleTxt = scaleTxt

        local sep = hoverTooltip:CreateTexture(nil, "ARTWORK")
        sep:SetHeight(1)
        sep:SetPoint("TOPLEFT", hoverTooltip, "TOPLEFT", 8, -26)
        sep:SetPoint("TOPRIGHT", hoverTooltip, "TOPRIGHT", -8, -26)
        SettingsDialog.assignSolidColor(sep, STYLE.border[1], STYLE.border[2], STYLE.border[3], 0.8)

        local body = hoverTooltip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        body:SetPoint("TOPLEFT", hoverTooltip, "TOPLEFT", 10, -32)
        body:SetJustifyH("LEFT")
        body:SetJustifyV("TOP")
        body:SetSpacing(3)
        body:SetTextColor(unpack(STYLE.textSub))
        hoverTooltip.body = body
    end

    local addonTitle = self:L("ADDON_TITLE") or "BayzUI - Frame Mover"
    local bodyStr = table.concat(lineList, "\n")
    if hoverTooltip.lastFrameName ~= addonTitle or hoverTooltip.lastScalePct ~= scalePct or hoverTooltip.lastBodyStr ~= bodyStr then
        hoverTooltip.lastFrameName = addonTitle
        hoverTooltip.lastScalePct = scalePct
        hoverTooltip.lastBodyStr = bodyStr

        hoverTooltip.title:SetText(addonTitle)
        hoverTooltip.scaleTxt:SetText(tostring(scalePct) .. "%")
        hoverTooltip.body:SetText(bodyStr)

        local headerW = (hoverTooltip.title:GetStringWidth() or 100) + (hoverTooltip.scaleTxt:GetStringWidth() or 36) + 32
        local bodyW = (hoverTooltip.body:GetStringWidth() or 180) + 22
        local boxWidth = max(210, headerW, bodyW)
        local headerBar = (hoverTooltip.body:GetStringHeight() or (#lineList * 14)) + 42
        hoverTooltip:SetSize(boxWidth, headerBar)
    end

    if type(GetCursorPosition) == "function" then
        local cxVal, cyVal = GetCursorPosition()
        local effScale = (UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
        if effScale <= 0 then effScale = 1 end
        cxVal = cxVal / effScale
        cyVal = cyVal / effScale

        local swVal = (UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 1920
        local shVal = (UIParent and UIParent.GetHeight and UIParent:GetHeight()) or 1080
        local twVal = hoverTooltip:GetWidth() or 220
        local thVal = hoverTooltip:GetHeight() or 110

        local x = cxVal + 18
        local y = cyVal - 18
        if x + twVal > swVal - 8 then x = cxVal - twVal - 14 end
        if y - thVal < 8 then y = cyVal + thVal + 14 end

        hoverTooltip:ClearAllPoints()
        hoverTooltip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
    end

    hoverTooltip:Show()
end

local settingsWin, canvasHandle

local function tr(ko, en)
    local lang = ns:InitializeDatabase().lang or "Auto"
    if lang == "Auto" then
        return (GetLocale and GetLocale() == "koKR") and ko or en
    end
    return (lang == "koKR" or lang == "ko") and ko or en
end

function SettingsDialog.openDonateDialog()
    local lib = rawget(_G, "BayzUISettings")
    if type(lib) == "table" and type(lib.OpenDonate) == "function" then
        lib.OpenDonate({
            url = ns.DONATE_URL,
            icon = ICON_PATH,
            text = tr,
        })
    end
end
ns.ShowDonate = SettingsDialog.openDonateDialog

local function ensureWindow()
    if settingsWin then return settingsWin end
    local lib = rawget(_G, "BayzUISettings")
    if type(lib) ~= "table" or type(lib.New) ~= "function" then return nil end

    local langOptions = function()
        local out = {}
        for i, item in ipairs(ns.SUPPORTED_LANGS or {}) do
            out[i] = { value = item.code, text = item.label }
        end
        return out
    end

    local function questManaged()
        return ns.IsQuestAddonActive and ns.IsQuestAddonActive() and true or false
    end

    local function toggleRow(dbKey, labelKey, defaultOn, after, enabledFn)
        return {
            kind = "toggle",
            key = dbKey,
            text = function() return ns:L(labelKey) end,
            enabled = enabledFn,
            get = function()
                local db = ns:InitializeDatabase()
                if db[dbKey] == nil then return defaultOn and true or false end
                return db[dbKey] and true or false
            end,
            set = function(on)
                local db = ns:InitializeDatabase()
                db[dbKey] = on and true or false
                if after then after(db[dbKey], db) end
            end,
        }
    end

    settingsWin = lib.New({
        name = "BayzUIFrameMoverSettings",
        title = function() return ns:L("ADDON_TITLE") end,
        subtitle = function() return ns:L("ADDON_SUBTITLE") end,
        icon = ICON_PATH,
        accent = STYLE.accent,
        text = tr,
        place = function() return ns:InitializeDatabase().settingsPoint end,
        onMove = function(p, rp, x, y)
            ns:InitializeDatabase().settingsPoint = { p, rp, x, y }
        end,
        tabs = {
            {
                key = "general",
                text = function() return ns:L("SECTION_GENERAL") end,
                sections = {
                    {
                        column = 1,
                        text = function() return ns:L("SECTION_GENERAL") end,
                        rows = {
                            { kind = "choice", key = "lang", list = true,
                                text = function() return ns:L("OPT_LANGUAGE") end,
                                options = langOptions,
                                get = function() return ns:InitializeDatabase().lang or "Auto" end,
                                set = function(code)
                                    ns:InitializeDatabase().lang = code
                                    ns:RefreshSettingsUI()
                                end },
                            toggleRow("enableMove", "OPT_ENABLE_MOVE", true),
                            toggleRow("savePositions", "OPT_SAVE_POS", true),
                            toggleRow("requireCtrl", "OPT_REQUIRE_CTRL", false),
                            toggleRow("enableScale", "OPT_ENABLE_SCALE", true),
                            toggleRow("clampToScreen", "OPT_CLAMP_SCREEN", true, function()
                                ns:UpdateAllClampStates()
                                if ns.UpdateQuestTracker then ns:UpdateQuestTracker() end
                            end),
                            toggleRow("quickReset", "OPT_QUICK_RESET", true),
                            toggleRow("showTooltip", "OPT_SHOW_TOOLTIP", true, function(on)
                                if not on then ns:HideHoverTooltip() end
                            end),
                        },
                    },
                    {
                        column = 2,
                        text = function() return ns:L("SECTION_STATUS") .. " · " .. ns:L("SECTION_CONTROLS") end,
                        rows = {
                            { kind = "note", key = "statusText", lines = 1, text = function()
                                local hookedCount, posCount, scaleCount = ns:ComputeManagedFrameStatistics()
                                return format(ns:L("STATUS_FORMAT"), hookedCount, posCount, scaleCount)
                            end },
                            { kind = "note", key = "guideText", lines = 2, text = function()
                                return ns:L("GUIDE_TEXT")
                            end },
                            { kind = "action", key = "rescan", text = function() return ns:L("BTN_RESCAN") end,
                                run = function() ns:RescanFramesWithFeedback() end },
                            { kind = "action", key = "resetOpen", text = function() return ns:L("BTN_RESET_OPEN") end,
                                run = function() ns:ResetOpenFrames() end },
                            { kind = "action", key = "resetScale", text = function() return ns:L("BTN_RESET_SCALE") end,
                                run = function() ns:ResetAllScales() end },
                            { kind = "action", key = "resetPos", tone = "steel",
                                text = function() return ns:L("BTN_RESET_POS") end,
                                run = function(w)
                                    ns:InitializeDatabase().settingsPoint = nil
                                    ns:ResetAllPositions()
                                    if w then w:ResetPlace() end
                                end },
                            { kind = "action", key = "resetDefaults", tone = "red",
                                text = function() return ns:L("BTN_RESET_DEFAULTS") end,
                                run = function() ns:ResetToDefaults() end },
                            { kind = "donate", key = "donate", run = function() SettingsDialog.openDonateDialog() end },
                        },
                    },
                },
            },
            {
                key = "quest",
                text = { "퀘스트 보조", "Quest Helpers" },
                sections = {
                    {
                        column = 1,
                        text = function()
                            local base = ns:L("SECTION_TRACKER")
                            return questManaged() and (base .. " (" .. ns:L("QUEST_MANAGED") .. ")") or base
                        end,
                        rows = {
                            toggleRow("enableTracker", "OPT_ENABLE_TRACKER", true, function()
                                if ns.UpdateQuestTracker then ns:UpdateQuestTracker() end
                            end, function() return not questManaged() end),
                            toggleRow("hideDefaultTracker", "OPT_HIDE_DEFAULT_TRACKER", true, function()
                                if ns.ApplyDefaultTrackerVisibility then ns:ApplyDefaultTrackerVisibility() end
                            end, function() return not questManaged() and ns:InitializeDatabase().enableTracker ~= false end),
                            toggleRow("trackerTrackAll", "OPT_TRACKER_ALL_QUESTS", true, function(on, db)
                                if on then db.trackerHiddenQuests = {} end
                                if ns.UpdateQuestTracker then ns:UpdateQuestTracker() end
                            end, function() return not questManaged() and ns:InitializeDatabase().enableTracker ~= false end),
                            toggleRow("trackerShowZone", "OPT_TRACKER_SHOW_ZONE", true, function()
                                if ns.UpdateQuestTracker then ns:UpdateQuestTracker() end
                            end, function() return not questManaged() and ns:InitializeDatabase().enableTracker ~= false end),
                            toggleRow("trackerShowBg", "OPT_TRACKER_SHOW_BG", true, function()
                                if ns.UpdateQuestTracker then ns:UpdateQuestTracker() end
                            end, function() return not questManaged() and ns:InitializeDatabase().enableTracker ~= false end),
                        },
                    },
                    {
                        column = 2,
                        text = function()
                            local base = ns:L("SECTION_QUEST_AUTO")
                            return questManaged() and (base .. " (" .. ns:L("QUEST_MANAGED") .. ")") or base
                        end,
                        rows = {
                            toggleRow("questAutoAccept", "OPT_QUEST_ACCEPT", false, nil, function() return not questManaged() end),
                            toggleRow("questAutoComplete", "OPT_QUEST_COMPLETE", false, nil, function() return not questManaged() end),
                            toggleRow("questSkipRisky", "OPT_QUEST_SKIP", true, nil, function() return not questManaged() end),
                            toggleRow("questMarkBest", "OPT_QUEST_BEST", true, nil, function() return not questManaged() end),
                            toggleRow("questSkipItems", "OPT_QUEST_SKIP_ITEMS", false, nil, function() return not questManaged() end),
                            toggleRow("questPartyAnnounce", "OPT_QUEST_ANNOUNCE", false, nil, function() return not questManaged() end),
                        },
                    },
                },
            },
        },
    })
    return settingsWin
end

function ns:CreateSettingsWindow()
    local w = ensureWindow()
    return w and (w:Frame() or w:Open()) or nil
end

function ns:RefreshSettingsUI()
    if hoverTooltip then hoverTooltip.lastBodyStr = nil end
    if settingsWin then settingsWin:Refresh() end
    if self.ScheduleTrackerUpdate then
        self:ScheduleTrackerUpdate()
    elseif self.UpdateQuestTracker then
        self:UpdateQuestTracker()
    end
    if canvasHandle and canvasHandle.Refresh then
        canvasHandle.Refresh()
    end
end

function ns:RefreshSettingsStatus()
    if settingsWin and settingsWin:IsOpen() then
        settingsWin:Refresh()
    end
end

function ns:RescanFramesWithFeedback()
    self:ScanAllFrames()
    local hookedCount = self:ComputeManagedFrameStatistics()
    self:PrintMsg(format(self:L("MSG_RESCAN_DONE"), tonumber(hookedCount) or 0))
    if settingsWin and settingsWin:IsOpen() then
        settingsWin:Refresh()
    end
end

function ns:ToggleSettings()
    local w = ensureWindow()
    if w then w:Toggle() end
end

function ns:RegisterBlizzardCanvas()
    if canvasHandle then return end
    local lib = rawget(_G, "BayzUISettings")
    if type(lib) == "table" and type(lib.RegisterCanvas) == "function" then
        canvasHandle = lib.RegisterCanvas({
            name = "BayzUI - Frame Mover",
            frameName = "BayzUIFrameMoverCanvasPanel",
            icon = ICON_PATH,
            accent = STYLE.accent,
            command = "/bzmv",
            text = tr,
            desc = function() return ns:L("CANVAS_DESC") end,
            openText = function() return ns:L("CANVAS_OPEN_BTN") end,
            onOpen = function() ns:ToggleSettings() end,
            hint = function() return ns:L("CANVAS_SLASH_INFO") end,
        })
        if canvasHandle and canvasHandle.Frame then
            local frame = canvasHandle.Frame()
            if frame then
                frame.RefreshTexts = function() canvasHandle.Refresh() end
                self.canvasPanel = frame
            end
        end
    end
end

function ns:InitUI()
    self:RegisterBlizzardCanvas()
end

SLASH_BAYZUIFRAMEMOVER1 = "/bzmv"
SLASH_BAYZUIFRAMEMOVER2 = "/framemover"
SLASH_BAYZUIFRAMEMOVER3 = "/창이동"

SlashCmdList["BAYZUIFRAMEMOVER"] = function(msg)
    local cmd = string.lower(string.gsub(msg or "", "^%s*(.-)%s*$", "%1"))
    if cmd == "reset" or cmd == "초기화" then
        ns:ResetAllPositions()
        ns:ResetAllScales()
    elseif cmd == "scan" or cmd == "스캔" then
        ns:RescanFramesWithFeedback()
    elseif cmd == "donate" or cmd == "후원" then
        SettingsDialog.openDonateDialog()
    elseif cmd == "help" or cmd == "?" or cmd == "도움말" then
        ns:PrintMsg(ns:L("MSG_HELP"))
    else
        ns:ToggleSettings()
    end
end
