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
        toastFrame:SetClampedToScreen(true)
        toastFrame:EnableMouse(false)
        local look = rawget(_G, "BayzUILook")
        if type(look) == "table" and type(look.Panel) == "function" then
            toastFrame.panel = look.Panel(toastFrame, "window")
        else
            SettingsDialog.commitFlatBackdrop(toastFrame, STYLE.bgMain, STYLE.accent)
        end
        if type(look) == "table" and type(look.WindowRim) == "function" then
            toastFrame.rim = look.WindowRim(toastFrame, STYLE.accent)
        end

        local accentTop = toastFrame:CreateTexture(nil, "ARTWORK")
        accentTop:SetHeight(2)
        accentTop:SetPoint("TOPLEFT", toastFrame, "TOPLEFT", 1, -1)
        accentTop:SetPoint("TOPRIGHT", toastFrame, "TOPRIGHT", -1, -1)
        SettingsDialog.assignSolidColor(accentTop, unpack(STYLE.accent))
        toastFrame.accentTop = accentTop

        local displayText = toastFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        displayText:SetPoint("CENTER", 0, -1)
        displayText:SetTextColor(unpack(STYLE.text))
        if type(look) == "table" and type(look.Text) == "function" then
            pcall(look.Text, displayText, "outline")
        end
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
local gameTooltipHooked = false

local function positionHoverTooltip(tip)
    if not tip or type(GetCursorPosition) ~= "function" then return end
    local cxVal, cyVal = GetCursorPosition()
    if not cxVal or not cyVal then return end
    if tip._lastCX and tip._lastCY and math.abs(cxVal - tip._lastCX) < 1 and math.abs(cyVal - tip._lastCY) < 1 then
        return
    end
    tip._lastCX, tip._lastCY = cxVal, cyVal

    local effScale = (UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
    if effScale <= 0 then effScale = 1 end
    cxVal = cxVal / effScale
    cyVal = cyVal / effScale

    local swVal = (UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 1920
    local shVal = (UIParent and UIParent.GetHeight and UIParent:GetHeight()) or 1080
    local twVal = tip:GetWidth() or 220
    local thVal = tip:GetHeight() or 110

    local x = cxVal + 18
    local y = cyVal - 18
    if x + twVal > swVal - 8 then x = cxVal - twVal - 14 end
    if y - thVal < 8 then y = cyVal + thVal + 14 end

    tip:ClearAllPoints()
    tip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
end

function ns:HideHoverTooltip(onlyFrame)
    if not hoverTooltip then return end
    if onlyFrame and hoverTooltip.targetFrame and hoverTooltip.targetFrame ~= onlyFrame then
        local tf = hoverTooltip.targetFrame
        if (not tf.IsShown or tf:IsShown()) and (not tf.IsVisible or tf:IsVisible()) then
            return
        end
    end
    hoverTooltip.targetFrame = nil
    hoverTooltip._poll = 0
    hoverTooltip._lastCX = nil
    hoverTooltip._lastCY = nil
    if hoverTooltip:IsShown() then
        hoverTooltip:Hide()
    end
end

function ns:UpdateHoverTooltip()
    local savedDB = self:InitializeDatabase()
    if savedDB.showTooltip == false then
        self:HideHoverTooltip()
        return
    end
    if (InCombatLockdown and InCombatLockdown())
        or (IsMouseButtonDown and (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton"))) then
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
        if savedDB.snapToCenter ~= false or savedDB.snapToGrid == true then
            lineList[#lineList + 1] = "• " .. self:L("TT_SHIFT_SNAP")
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
        hoverTooltip:SetClampedToScreen(true)
        hoverTooltip:EnableMouse(false)
        local look = rawget(_G, "BayzUILook")
        if type(look) == "table" and type(look.Panel) == "function" then
            hoverTooltip.panel = look.Panel(hoverTooltip, "window")
        else
            SettingsDialog.commitFlatBackdrop(hoverTooltip, STYLE.bgMain, STYLE.border)
        end
        if type(look) == "table" and type(look.WindowRim) == "function" then
            hoverTooltip.rim = look.WindowRim(hoverTooltip, STYLE.accent)
        end

        local accentTop = hoverTooltip:CreateTexture(nil, "ARTWORK")
        accentTop:SetHeight(2)
        accentTop:SetPoint("TOPLEFT", hoverTooltip, "TOPLEFT", 1, -1)
        accentTop:SetPoint("TOPRIGHT", hoverTooltip, "TOPRIGHT", -1, -1)
        SettingsDialog.assignSolidColor(accentTop, unpack(STYLE.accent))

        local titleStr = hoverTooltip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        titleStr:SetPoint("TOPLEFT", hoverTooltip, "TOPLEFT", 10, -9)
        titleStr:SetJustifyH("LEFT")
        titleStr:SetTextColor(unpack(STYLE.accent))
        if type(look) == "table" and type(look.Text) == "function" then
            pcall(look.Text, titleStr, "outline")
        end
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

        hoverTooltip:SetScript("OnHide", function(self)
            self.targetFrame = nil
            self._poll = 0
            self._lastCX = nil
            self._lastCY = nil
        end)

        hoverTooltip:SetScript("OnUpdate", function(self, elapsed)
            local db = ns:InitializeDatabase()
            if db.showTooltip == false
                or (InCombatLockdown and InCombatLockdown())
                or (GameTooltip and GameTooltip.IsShown and GameTooltip:IsShown())
                or (IsMouseButtonDown and (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton"))) then
                ns:HideHoverTooltip()
                return
            end
            local tf = self.targetFrame
            if not tf
                or (tf.IsShown and not tf:IsShown())
                or (tf.IsVisible and not tf:IsVisible())
                or (tf.IsMouseOver and not tf:IsMouseOver()) then
                ns:HideHoverTooltip()
                return
            end
            self._poll = (self._poll or 0) + (elapsed or 0)
            if self._poll < 0.05 then return end
            self._poll = 0
            local hovered = ns.GetHoveredMovableFrame and ns:GetHoveredMovableFrame()
            if not hovered then
                ns:HideHoverTooltip()
                return
            end
            if hovered ~= tf then
                ns:UpdateHoverTooltip()
                return
            end
            positionHoverTooltip(self)
        end)

        if type(look) == "table" and type(look.OnRefont) == "function" then
            look.OnRefont("BayzUIFrameMoverHoverTooltip", function()
                if hoverTooltip then hoverTooltip.lastBodyStr = nil end
            end)
        end
    end

    if not gameTooltipHooked and GameTooltip and GameTooltip.HookScript then
        gameTooltipHooked = true
        pcall(GameTooltip.HookScript, GameTooltip, "OnShow", function()
            ns:HideHoverTooltip()
        end)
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

    hoverTooltip.targetFrame = targetFrame
    hoverTooltip._poll = 0
    hoverTooltip._lastCX = nil
    hoverTooltip._lastCY = nil
    positionHoverTooltip(hoverTooltip)
    hoverTooltip:Show()
end

local settingsWin, canvasHandle

local function tr(ko, en)
    local lang = ns:InitializeDatabase().lang or "Auto"
    if lang == "" or lang == "Auto" or lang == "auto" then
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

    local minGrid = ns.MIN_GRID_SIZE or 8
    local maxGrid = ns.MAX_GRID_SIZE or 64
    local defGrid = ns.DEFAULT_GRID_SIZE or 16

    local function guidesStateLabel()
        local on = ns:InitializeDatabase().showSnapGuides == true
        return ns:L(on and "STATE_ON" or "STATE_OFF")
    end

    settingsWin = lib.New({
        name = "BayzUIFrameMoverSettings",
        title = function() return ns:L("ADDON_TITLE") end,
        subtitle = function()
            local hookedCount, posCount, scaleCount, openCount = ns:ComputeManagedFrameStatistics()
            local grid = math.max(minGrid, math.min(maxGrid, math.floor(tonumber(ns:InitializeDatabase().gridSize) or defGrid)))
            return format(ns:L("KPI_SUBTITLE"), hookedCount, openCount, posCount, scaleCount, guidesStateLabel(), grid)
        end,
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
                                get = function()
                                    local lang = ns:InitializeDatabase().lang
                                    if not lang or lang == "" or lang == "auto" then return "Auto" end
                                    return lang
                                end,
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
                            end),
                            toggleRow("snapToCenter", "OPT_SNAP_CENTER", true),
                            toggleRow("showSnapGuides", "OPT_SHOW_SNAP_GUIDES", false, function(on)
                                if not on and ns.HideSnapGuides then ns.HideSnapGuides() end
                            end),
                            toggleRow("snapToGrid", "OPT_SNAP_GRID", false),
                            { kind = "number", key = "gridSize",
                                text = function() return ns:L("OPT_GRID_SIZE") end,
                                min = minGrid, max = maxGrid, step = 4, bigStep = 8,
                                enabled = function() return ns:InitializeDatabase().snapToGrid == true end,
                                get = function() return tonumber(ns:InitializeDatabase().gridSize) or defGrid end,
                                format = function(v) return tostring(v) .. "px" end,
                                set = function(v)
                                    ns:InitializeDatabase().gridSize = math.max(minGrid, math.min(maxGrid, math.floor(tonumber(v) or defGrid)))
                                end },
                            toggleRow("quickReset", "OPT_QUICK_RESET", true),
                            toggleRow("showTooltip", "OPT_SHOW_TOOLTIP", true, function(on)
                                if not on then ns:HideHoverTooltip() end
                            end),
                            toggleRow("autoFadeFrames", "OPT_AUTO_FADE", false, function(on)
                                if on and ns.UpdateAutoFade then ns.UpdateAutoFade(false)
                                elseif not on and ns.RestoreAutoFade then ns.RestoreAutoFade() end
                            end),
                            { kind = "number", key = "autoFadeAlpha",
                                text = function() return ns:L("OPT_AUTO_FADE_ALPHA") end,
                                tip = function() return ns:L("TIP_AUTO_FADE_ALPHA") end,
                                min = 0, max = 90, step = 5, bigStep = 15,
                                enabled = function() return ns:InitializeDatabase().autoFadeFrames == true end,
                                get = function() return tonumber(ns:InitializeDatabase().autoFadeAlpha) or 35 end,
                                format = function(v) return tostring(v) .. "%" end,
                                set = function(v)
                                    ns:InitializeDatabase().autoFadeAlpha = math.max(0, math.min(90, math.floor(tonumber(v) or 35)))
                                    if ns.UpdateAutoFade then ns.UpdateAutoFade(false) end
                                end },
                            toggleRow("autoFadeKeepTarget", "OPT_AUTO_FADE_TARGET", true, function()
                                if ns.UpdateAutoFade then ns.UpdateAutoFade(false) end
                            end),
                        },
                    },
                    {
                        column = 1,
                        text = function() return ns:L("SECTION_KEYS") end,
                        rows = {
                            { kind = "note", key = "keybind1", lines = 1, text = function() return ns:L("KEYBIND_LINE_1") end },
                            { kind = "note", key = "keybind2", lines = 1, text = function() return ns:L("KEYBIND_LINE_2") end },
                        },
                    },
                    {
                        column = 2,
                        text = function() return ns:L("SECTION_STATUS") end,
                        rows = {
                            { kind = "note", key = "kpiFrames", lines = 1, text = function()
                                local hookedCount, _, _, openCount = ns:ComputeManagedFrameStatistics()
                                return format(ns:L("KPI_FRAMES"), hookedCount, openCount)
                            end },
                            { kind = "note", key = "kpiSaved", lines = 1, text = function()
                                local _, posCount, scaleCount = ns:ComputeManagedFrameStatistics()
                                return format(ns:L("KPI_SAVED"), posCount, scaleCount)
                            end },
                            { kind = "note", key = "kpiSnap", lines = 1, text = function()
                                local grid = math.max(minGrid, math.min(maxGrid, math.floor(tonumber(ns:InitializeDatabase().gridSize) or defGrid)))
                                return format(ns:L("KPI_SNAP"), guidesStateLabel(), grid)
                            end },
                            { kind = "choice", key = "modifiedList", list = true,
                                text = function()
                                    local items = ns:GetModifiedFramesList()
                                    return format(ns:L("OPT_MODIFIED_LIST"), #items)
                                end,
                                tip = function() return ns:L("TIP_MODIFIED_LIST") end,
                                enabled = function() return #ns:GetModifiedFramesList() > 0 end,
                                options = function()
                                    local items = ns:GetModifiedFramesList()
                                    if #items == 0 then
                                        return { { value = "", text = ns:L("MODIFIED_NONE") } }
                                    end
                                    local out = { { value = "", text = ns:L("MODIFIED_SELECT") } }
                                    for _, rec in ipairs(items) do
                                        local tags = {}
                                        if rec.moved then tags[#tags + 1] = ns:L("MODIFIED_TAG_POS") end
                                        if rec.scale then tags[#tags + 1] = tostring(rec.scale) .. "%" end
                                        out[#out + 1] = {
                                            value = rec.name,
                                            text = rec.name .. " (" .. table.concat(tags, ", ") .. ")",
                                        }
                                    end
                                    return out
                                end,
                                get = function() return "" end,
                                set = function(name)
                                    if type(name) == "string" and name ~= "" then
                                        local deferred = ns:ResetFrame(name)
                                        if settingsWin then
                                            local key = deferred and "MSG_SINGLE_RESET_DEFERRED" or "MSG_SINGLE_RESET"
                                            settingsWin:Notice(format(ns:L(key), name))
                                        end
                                    end
                                end },
                        },
                    },
                    {
                        column = 2,
                        text = function() return ns:L("SECTION_CONTROLS") end,
                        rows = {
                            { kind = "action", key = "centerOpen", tone = "green",
                                text = function() return ns:L("BTN_CENTER_OPEN") end,
                                tip = function() return ns:L("TIP_CENTER_OPEN") end,
                                run = function(w)
                                    local moved, skipped = ns:CenterOpenFrames()
                                    if w then
                                        if moved > 0 and skipped > 0 then
                                            w:Notice(format(ns:L("MSG_CENTER_OPEN_SKIPPED"), moved, skipped))
                                        elseif moved > 0 then
                                            w:Notice(format(ns:L("MSG_CENTER_OPEN"), moved))
                                        elseif skipped > 0 then
                                            w:Notice(format(ns:L("MSG_CENTER_SKIPPED_ONLY"), skipped))
                                        else
                                            w:Notice(ns:L("MSG_CENTER_NONE"))
                                        end
                                    end
                                end },
                            { kind = "action", key = "toggleGuides",
                                text = function() return format(ns:L("BTN_TOGGLE_GUIDES"), guidesStateLabel()) end,
                                tip = function() return ns:L("TIP_TOGGLE_GUIDES") end,
                                run = function(w)
                                    local db = ns:InitializeDatabase()
                                    local nextOn = not (db.showSnapGuides == true)
                                    db.showSnapGuides = nextOn
                                    if not nextOn and ns.HideSnapGuides then ns.HideSnapGuides() end
                                    if w then w:Notice(ns:L(nextOn and "MSG_GUIDES_ON" or "MSG_GUIDES_OFF")) end
                                end },
                            { kind = "action", key = "rescan",
                                text = function() return ns:L("BTN_RESCAN") end,
                                tip = function() return ns:L("TIP_RESCAN") end,
                                run = function(w)
                                    ns:RescanFramesWithFeedback()
                                    if w then
                                        local hookedCount = ns:ComputeManagedFrameStatistics()
                                        w:Notice(format(ns:L("MSG_RESCAN_DONE"), tonumber(hookedCount) or 0))
                                    end
                                end },
                            { kind = "action", key = "resetOpen",
                                text = function() return ns:L("BTN_RESET_OPEN") end,
                                tip = function() return ns:L("TIP_RESET_OPEN") end,
                                run = function(w)
                                    local _, deferred = ns:ResetOpenFrames()
                                    if w then
                                        w:Notice(deferred > 0 and format(ns:L("MSG_OPEN_RESET_DEFERRED"), deferred) or ns:L("MSG_OPEN_RESET"))
                                    end
                                end },
                            { kind = "action", key = "resetScale",
                                text = function() return ns:L("BTN_RESET_SCALE") end,
                                tip = function() return ns:L("TIP_RESET_SCALE") end,
                                run = function(w)
                                    local deferred = ns:ResetAllScales()
                                    if w then
                                        w:Notice(deferred > 0 and format(ns:L("MSG_SCALE_RESET_DEFERRED"), deferred) or ns:L("MSG_SCALE_RESET"))
                                    end
                                end },
                            { kind = "action", key = "resetPos", tone = "steel",
                                text = function() return ns:L("BTN_RESET_POS") end,
                                tip = function() return ns:L("TIP_RESET_POS") end,
                                run = function(w)
                                    ns:InitializeDatabase().settingsPoint = nil
                                    local deferred = ns:ResetAllPositions()
                                    if w then
                                        w:ResetPlace()
                                        w:Notice(deferred > 0 and format(ns:L("MSG_POS_RESET_DEFERRED"), deferred) or ns:L("MSG_POS_RESET"))
                                    end
                                end },
                            { kind = "action", key = "resetDefaults", tone = "red",
                                text = function() return ns:L("BTN_RESET_DEFAULTS") end,
                                tip = function() return ns:L("TIP_RESET_DEFAULTS") end,
                                run = function(w)
                                    ns:ResetToDefaults()
                                    if ns.RestoreAutoFade then ns.RestoreAutoFade() end
                                    if w then w:Notice(ns:L("MSG_DEFAULTS_RESET")) end
                                end },
                            { kind = "donate", key = "donate", run = function() SettingsDialog.openDonateDialog() end },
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
    elseif cmd == "center" or cmd == "중앙" then
        ns:CenterOpenFrames()
    elseif cmd == "donate" or cmd == "후원" then
        SettingsDialog.openDonateDialog()
    elseif cmd == "help" or cmd == "?" or cmd == "도움말" then
        ns:PrintMsg(ns:L("MSG_HELP"))
    else
        ns:ToggleSettings()
    end
end
