local ADDON_NAME, ns = ...

local FrameDragController = ns.FrameDragController or {}
ns.FrameDragController = FrameDragController
local hasInCombat = ns.IsInCombatLockdownState
local hasFrameObject = ns.IsValidUIFrameObject
local runNext = ns.RunOnNextFrameTick
local resolveMouseFocusList = ns.CollectHoveredFrameStack
local untaintedSetNil = ns.ClearTableKeyUntainted
local returnFalse = ns.AlwaysReturnFalse

ns.VERSION = "2.0.1"
ns.DONATE_URL = "https://buymeacoffee.com/qqhrqqhr2"

ns.DEFAULTS = {
    lang = "Auto",
    enableMove = true,
    savePositions = true,
    requireCtrl = false,
    enableScale = true,
    clampToScreen = true,
    quickReset = true,
    showTooltip = true,
    snapToCenter = true,
    snapToGrid = false,
    showSnapGuides = false,
    gridSize = 16,
    autoFadeFrames = false,
    autoFadeAlpha = 35,
    autoFadeKeepTarget = true,
    positions = {},
    scales = {},
}

ns.FrameData = {}
ns.FrameRegistry = {}
ns.MoveHandles = {}
ns.CurrentMouseoverFrames = {}
ns.CombatQueue = {}
ns.SetPointsQueue = {}
ns.SessionScales = {}
ns.hookedFrames = {}

local MIN_SCALE = 0.50
local MAX_SCALE = 1.60
local SCALE_STEP = 0.05
local CENTER_SNAP_THRESHOLD = 12
local DEFAULT_GRID_SIZE = 16
local MIN_GRID_SIZE = 8
local MAX_GRID_SIZE = 64
local DOUBLE_CLICK_SEC = 0.35
local DOUBLE_CLICK_PX2 = 16

ns.DEFAULT_GRID_SIZE = DEFAULT_GRID_SIZE
ns.MIN_GRID_SIZE = MIN_GRID_SIZE
ns.MAX_GRID_SIZE = MAX_GRID_SIZE

local lastCtrlClickFrame = nil
local lastCtrlClickTime = 0
local dragStartCursorX, dragStartCursorY = nil, nil

local ignoreSetPointHook = false

local okFake, secureRootParent = pcall(CreateFrame, "Frame", "BayzUI_FrameMover_FakeUIParent", nil, "SecureFrameTemplate")
if not okFake or not secureRootParent then
    secureRootParent = CreateFrame("Frame", "BayzUI_FrameMover_FakeUIParent", UIParent)
end
secureRootParent:SetAllPoints(UIParent)
ns.FakeUIParent = secureRootParent

local okSec, secureFrame = pcall(CreateFrame, "Frame", nil, nil, "SecureHandlerBaseTemplate")
if not okSec then
    secureFrame = nil
end

function FrameDragController.readCurrentFrameAnchors(frame)
    if not frame or not frame.GetNumPoints then return nil end
    local numPoints = frame:GetNumPoints()
    if not numPoints or numPoints == 0 then return nil end

    local pts, live = {}, {}
    for index = 1, numPoints do
        local anchorPoint, relativeFrame, relativePoint, offX, offY = frame:GetPoint(index)
        if anchorPoint then
            local relName = ns:GetFrameName(relativeFrame)
            if not relName and type(relativeFrame) == "table" and relativeFrame.GetName then
                local okName, nameVal = pcall(relativeFrame.GetName, relativeFrame)
                if okName and type(nameVal) == "string" and nameVal ~= "" then relName = nameVal end
            end
            pts[#pts + 1] = {
                anchorPoint = anchorPoint,
                relativeFrame = relName,
                relativeFrameName = relName,
                hasRelative = (relativeFrame ~= nil) or nil,
                relativePoint = relativePoint or anchorPoint,
                offX = offX or 0,
                offY = offY or 0,
            }
            live[#pts] = relativeFrame
        end
    end
    return pts, live
end

local function safePlainCoord(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end

function FrameDragController.resolveFrameToUIRatio(frame)
    if not frame then return nil end
    local frameEff = frame.GetEffectiveScale and safePlainCoord(frame:GetEffectiveScale())
    local uiEff = UIParent and UIParent.GetEffectiveScale and safePlainCoord(UIParent:GetEffectiveScale())
    if frameEff and uiEff and frameEff > 0 and uiEff > 0 then
        return frameEff / uiEff
    end
    local ownScale = frame.GetScale and safePlainCoord(frame:GetScale())
    if ownScale and ownScale > 0 then
        return ownScale
    end
    return nil
end

function FrameDragController.computeAbsoluteScreenAnchor(frame)
    if not frame then return nil end
    local calculateCanvasScale = FrameDragController.resolveFrameToUIRatio(frame)
    if not calculateCanvasScale or calculateCanvasScale <= 0 then return nil end
    local rawLeft = frame.GetLeft and safePlainCoord(frame:GetLeft())
    local rawTop = frame.GetTop and safePlainCoord(frame:GetTop())
    local rawRight = frame.GetRight and safePlainCoord(frame:GetRight())
    local rawBottom = frame.GetBottom and safePlainCoord(frame:GetBottom())
    if not (rawLeft and rawTop and rawRight and rawBottom) then
        return nil
    end

    local left, top = rawLeft * calculateCanvasScale, rawTop * calculateCanvasScale
    local right, bottom = rawRight * calculateCanvasScale, rawBottom * calculateCanvasScale
    local parentWidth = safePlainCoord((GetScreenWidth and GetScreenWidth()) or (UIParent and UIParent.GetWidth and UIParent:GetWidth()))
    local parentHeight = safePlainCoord((GetScreenHeight and GetScreenHeight()) or (UIParent and UIParent.GetHeight and UIParent:GetHeight()))
    if not (parentWidth and parentHeight and parentWidth > 0 and parentHeight > 0) then
        return nil
    end

    local hOffsetCenter = (left + right) / 2 - parentWidth / 2
    local vOffsetCenter = (top + bottom) / 2 - parentHeight / 2

    local coordX, coordY, point = 0, 0, ""
    if left < (parentWidth - right) and left < math.abs(hOffsetCenter) then
        coordX = left
        point = "LEFT"
    elseif (parentWidth - right) < math.abs(hOffsetCenter) then
        coordX = right - parentWidth
        point = "RIGHT"
    else
        coordX = hOffsetCenter
    end

    if bottom < (parentHeight - top) and bottom < math.abs(vOffsetCenter) then
        coordY = bottom
        point = "BOTTOM" .. point
    elseif (parentHeight - top) < math.abs(vOffsetCenter) then
        coordY = top - parentHeight
        point = "TOP" .. point
    else
        coordY = vOffsetCenter
    end

    if point == "" then
        point = "CENTER"
    end

    return {
        {
            anchorPoint = point,
            relativeFrame = "BayzUI_FrameMover_FakeUIParent",
            relativePoint = point,
            offX = coordX,
            offY = coordY,
        },
    }
end

function FrameDragController.snapScreenAnchor(frame, anchorList, opts)
    if type(anchorList) ~= "table" or type(anchorList[1]) ~= "table" then return anchorList end
    local savedDB = ns:InitializeDatabase()
    local centerOn = (type(opts) == "table" and opts.snapToCenter ~= nil) and opts.snapToCenter or (savedDB.snapToCenter ~= false)
    local shiftHeld = type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and true or false
    local gridOn = (type(opts) == "table" and opts.snapToGrid ~= nil) and opts.snapToGrid or (savedDB.snapToGrid == true or shiftHeld)
    local step = math.max(MIN_GRID_SIZE, math.min(MAX_GRID_SIZE, math.floor(tonumber((type(opts) == "table" and opts.gridSize) or savedDB.gridSize) or DEFAULT_GRID_SIZE)))
    if not centerOn and not gridOn then return anchorList end

    local pt = anchorList[1]
    local scale = frame and FrameDragController.resolveFrameToUIRatio(frame) or 1
    if not scale or scale <= 0 then scale = 1 end
    local left = frame and frame.GetLeft and safePlainCoord(frame:GetLeft())
    local right = frame and frame.GetRight and safePlainCoord(frame:GetRight())
    local top = frame and frame.GetTop and safePlainCoord(frame:GetTop())
    local bottom = frame and frame.GetBottom and safePlainCoord(frame:GetBottom())
    local parentWidth = safePlainCoord((GetScreenWidth and GetScreenWidth()) or (UIParent and UIParent.GetWidth and UIParent:GetWidth())) or 1920
    local parentHeight = safePlainCoord((GetScreenHeight and GetScreenHeight()) or (UIParent and UIParent.GetHeight and UIParent:GetHeight())) or 1080

    local hSnapped, vSnapped = false, false
    local outPoint = pt.anchorPoint or "CENTER"
    local outX = safePlainCoord(pt.offX) or (type(pt.offX) == "string" and not (type(issecretvalue) == "function" and issecretvalue(pt.offX)) and safePlainCoord(tonumber(pt.offX))) or 0
    local outY = safePlainCoord(pt.offY) or (type(pt.offY) == "string" and not (type(issecretvalue) == "function" and issecretvalue(pt.offY)) and safePlainCoord(tonumber(pt.offY))) or 0

    if centerOn and left and right and top and bottom then
        local hCenter = ((left + right) * scale) / 2 - parentWidth / 2
        local vCenter = ((top + bottom) * scale) / 2 - parentHeight / 2
        if math.abs(hCenter) <= CENTER_SNAP_THRESHOLD then
            hSnapped = true
            outX = 0
            outPoint = outPoint:gsub("LEFT", ""):gsub("RIGHT", "")
        end
        if math.abs(vCenter) <= CENTER_SNAP_THRESHOLD then
            vSnapped = true
            outY = 0
            outPoint = outPoint:gsub("TOP", ""):gsub("BOTTOM", "")
        end
        if outPoint == "" then outPoint = "CENTER" end
    end

    if gridOn then
        if not hSnapped then
            outX = math.floor(outX / step + 0.5) * step
        end
        if not vSnapped then
            outY = math.floor(outY / step + 0.5) * step
        end
    end

    return {
        {
            anchorPoint = outPoint,
            relativeFrame = pt.relativeFrame or "BayzUI_FrameMover_FakeUIParent",
            relativePoint = outPoint,
            offX = outX,
            offY = outY,
        },
    }
end
ns.SnapScreenAnchor = FrameDragController.snapScreenAnchor

function FrameDragController.applySavedFrameAnchors(frame, framePoints, raw, skipUI, liveFrames)
    if not frame then return false end
    if hasInCombat() and frame:IsProtected() then return false end

    if framePoints and framePoints[1] then

        local resolved, anyOk = {}, false
        for i, entry in ipairs(framePoints) do
            local rel = (liveFrames and liveFrames[i]) or entry.relativeFrame
            local wanted = entry.hasRelative or type(rel) == "string"
            if type(rel) == "string" then
                if rel == "BayzUI_FrameMover_FakeUIParent" then
                    rel = secureRootParent
                else
                    rel = _G[rel] or ns:GetFrameFromName(rel)
                end
            end
            if rel == UIParent then
                rel = secureRootParent
            end
            local isOk = (rel == nil and not wanted) or (type(rel) == "table" and type(rel.GetObjectType) == "function")
            if isOk then
                resolved[i] = rel or false
                anyOk = true
            end
        end
        if not anyOk then return false end

        local fdVal = ns.FrameData[frame]
        local useSecure = secureFrame and secureFrame.Execute and not hasInCombat() and (fdVal and fdVal.UseSecureCursorDrag)
        local assignPoint = frame.SetPointBase or frame.SetPoint
        local calculateCanvasScale = (raw and 1) or FrameDragController.resolveFrameToUIRatio(frame) or 1
        if calculateCanvasScale <= 0 then calculateCanvasScale = 1 end

        ignoreSetPointHook = true
        if useSecure then
            local clearedOk = pcall(function()
                secureFrame:SetFrameRef("frame", frame)
                secureFrame:Execute([[ self:GetFrameRef('frame'):ClearAllPoints(); ]])
            end)
            if not clearedOk then
                pcall(frame.ClearAllPoints, frame)
            end
        else
            pcall(frame.ClearAllPoints, frame)
        end
        ignoreSetPointHook = false

        for i, anchorPointEntry in ipairs(framePoints) do
            if resolved[i] ~= nil then
                ignoreSetPointHook = true
                local relativeFrame = resolved[i] or nil

                local hasRelExplicitProtected = false
                if relativeFrame and relativeFrame.IsProtected then
                    local isCallOk, _, explicit = pcall(relativeFrame.IsProtected, relativeFrame)
                    hasRelExplicitProtected = isCallOk and explicit or false
                end

                local executedSecure = false
                if secureFrame and secureFrame.Execute and not hasInCombat() and (useSecure or not relativeFrame or hasRelExplicitProtected) then
                    executedSecure = pcall(function()
                        secureFrame:SetFrameRef("frame", frame)
                        if relativeFrame then
                            secureFrame:SetFrameRef("relativeFrame", relativeFrame)
                        end
                        secureFrame:SetAttribute("hasRelativeFrame", relativeFrame and true or false)
                        secureFrame:SetAttribute("anchorPoint", anchorPointEntry.anchorPoint)
                        secureFrame:SetAttribute("relativePoint", anchorPointEntry.relativePoint or anchorPointEntry.anchorPoint)
                        secureFrame:SetAttribute("offX", (anchorPointEntry.offX or 0) / calculateCanvasScale)
                        secureFrame:SetAttribute("offY", (anchorPointEntry.offY or 0) / calculateCanvasScale)
                        secureFrame:Execute([[
                            local frame = self:GetFrameRef('frame');
                            local relativeFrame;
                            if self:GetAttribute('hasRelativeFrame') then
                                relativeFrame = self:GetFrameRef('relativeFrame');
                            end
                            local anchorPoint = self:GetAttribute('anchorPoint');
                            local relativePoint = self:GetAttribute('relativePoint');
                            local offX = self:GetAttribute('offX');
                            local offY = self:GetAttribute('offY');
                            frame:SetPoint(anchorPoint, relativeFrame, relativePoint, offX, offY);
                        ]])
                    end)
                end
                if not executedSecure then
                    pcall(assignPoint, frame, anchorPointEntry.anchorPoint, relativeFrame, anchorPointEntry.relativePoint or anchorPointEntry.anchorPoint, (anchorPointEntry.offX or 0) / calculateCanvasScale, (anchorPointEntry.offY or 0) / calculateCanvasScale)
                end
                ignoreSetPointHook = false
            end
        end
    end

    if not skipUI and ns.RefreshSettingsStatus then
        ns:RefreshSettingsStatus()
    end
    return true
end

function FrameDragController.resolveFrameScale(frame)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage then return (frame and frame:GetScale()) or 1 end
    local parentScale = (fdVal.storage.frameParent and not fdVal.ManuallyScaleWithParent and FrameDragController.resolveFrameScale(fdVal.storage.frameParent)) or 1
    return (frame:GetScale() or 1) * parentScale
end

function ns:GetFrameScalePct(frame)
    return math.floor((FrameDragController.resolveFrameScale(frame) or 1) * 100 + 0.5)
end

function FrameDragController.assignFrameScaleSubs(frame, oldScale, newScale, savedRatio)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.SubFrames then return end
    for _, subData in pairs(fdVal.SubFrames) do
        if subData.storage then
            local subFrame = subData.storage.frame
            if subFrame then
                if subData.ManuallyScaleWithParent and not subData.storage.detached then
                    pcall(subFrame.SetScale, subFrame, (subFrame:GetScale() / oldScale) * newScale)
                elseif not subData.ManuallyScaleWithParent and subData.storage.detached then
                    pcall(subFrame.SetScale, subFrame, (oldScale * subFrame:GetScale()) / newScale)

                    local subName = subData.storage.frameName
                    if savedRatio and subName then
                        local savedDB = ns:InitializeDatabase()
                        local value = (savedDB.scales[subName] or ns.SessionScales[subName] or 1.0) * savedRatio
                        if math.abs(value - 1.0) < 0.005 then value = nil end
                        savedDB.scales[subName] = value
                        ns.SessionScales[subName] = value
                    end
                else
                    FrameDragController.assignFrameScaleSubs(subFrame, oldScale, newScale, savedRatio)
                end
            end
        end
    end
end

function FrameDragController.applyClampedFrameScale(frame, frameScale, showToast, isOwnScale)
    if not frame then return false end
    if hasInCombat() and frame:IsProtected() then return true end
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage then return false end

    local oldScale = FrameDragController.resolveFrameScale(frame)
    local newScale
    if isOwnScale then

        newScale = tonumber(frameScale) or 1
        if newScale < MIN_SCALE / MAX_SCALE then newScale = MIN_SCALE / MAX_SCALE end
        if newScale > MAX_SCALE / MIN_SCALE then newScale = MAX_SCALE / MIN_SCALE end
        if fdVal.ManuallyScaleWithParent and fdVal.storage.frameParent and not fdVal.storage.detached then
            newScale = FrameDragController.resolveFrameScale(fdVal.storage.frameParent)
        end
    else
        newScale = math.floor(frameScale * 100 + 0.5) / 100
        if newScale < MIN_SCALE then newScale = MIN_SCALE end
        if newScale > MAX_SCALE then newScale = MAX_SCALE end

        if fdVal.storage.detached and fdVal.storage.frameParent then
            local parentScale = FrameDragController.resolveFrameScale(fdVal.storage.frameParent)
            newScale = fdVal.ManuallyScaleWithParent and newScale or (newScale / parentScale)
        elseif fdVal.ManuallyScaleWithParent and fdVal.storage.frameParent then
            newScale = FrameDragController.resolveFrameScale(fdVal.storage.frameParent)
        end
    end

    local savedDB = ns:InitializeDatabase()
    local frameName = fdVal.storage.frameName
    if math.abs(newScale - 1.0) < 0.005 then
        savedDB.scales[frameName] = nil
        ns.SessionScales[frameName] = nil
    else
        savedDB.scales[frameName] = newScale
        ns.SessionScales[frameName] = newScale
    end

    local scaledSecure = false
    if secureFrame and secureFrame.Execute and not hasInCombat() and (fdVal.UseSecureCursorDrag or frame:IsProtected()) then
        scaledSecure = pcall(function()
            secureFrame:SetFrameRef("frame", frame)
            secureFrame:SetAttribute("newScale", newScale)
            secureFrame:Execute([[
                local frame = self:GetFrameRef('frame');
                if frame and frame.SetScale then
                    frame:SetScale(self:GetAttribute('newScale'));
                end
            ]])
        end)
    end
    if not scaledSecure or math.abs((frame:GetScale() or 1) - newScale) > 0.01 then
        pcall(frame.SetScale, frame, newScale)
    end

    local newEffective = FrameDragController.resolveFrameScale(frame) or newScale
    if not newEffective or newEffective <= 0 then newEffective = newScale end

    local savedRatio = (not isOwnScale and oldScale and oldScale > 0) and (oldScale / newEffective) or nil
    FrameDragController.assignFrameScaleSubs(frame, oldScale, newEffective, savedRatio)

    if showToast and ns.ShowScaleToast then
        ns:ShowScaleToast(frameName, math.floor((FrameDragController.resolveFrameScale(frame) or newScale) * 100 + 0.5))
    end
    if ns.RefreshSettingsStatus then
        ns:RefreshSettingsStatus()
    end
    return true
end

function FrameDragController.assignFrameParentSubs(frame)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.SubFrames then return true end
    local returnValue = true
    for subName, subData in pairs(fdVal.SubFrames) do
        local subFrame = ns:GetFrameFromName(subName)
        if subFrame then
            if subData.ForceParentage and subFrame.GetParent and subFrame.SetParent and subFrame:GetParent() ~= frame then
                pcall(subFrame.SetParent, subFrame, frame)
            elseif subData.ForceParentage then
                returnValue = false
            end
            returnValue = FrameDragController.assignFrameParentSubs(subFrame) and returnValue
        end
    end
    return returnValue
end

function FrameDragController.assignFrameParent(frame)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage then return true end
    return (fdVal.storage.frameParent and FrameDragController.assignFrameParent(fdVal.storage.frameParent)) or FrameDragController.assignFrameParentSubs(frame)
end

local snapGuideFrame
local snapGuideTarget = nil

local function ensureSnapGuides()
    if snapGuideFrame then return snapGuideFrame end
    local g = CreateFrame("Frame", "BayzUIFrameMoverSnapGuides", UIParent)
    g:SetAllPoints(UIParent)
    g:SetFrameStrata("BACKGROUND")
    g:SetFrameLevel(1)
    g:EnableMouse(false)

    local vc = g:CreateTexture(nil, "OVERLAY")
    vc:SetPoint("TOP", g, "TOP", 0, 0)
    vc:SetPoint("BOTTOM", g, "BOTTOM", 0, 0)
    vc:SetWidth(1)
    vc:SetColorTexture(0.478, 0.635, 0.969, 0.28)
    g.vCenter = vc

    local hc = g:CreateTexture(nil, "OVERLAY")
    hc:SetPoint("LEFT", g, "LEFT", 0, 0)
    hc:SetPoint("RIGHT", g, "RIGHT", 0, 0)
    hc:SetHeight(1)
    hc:SetColorTexture(0.478, 0.635, 0.969, 0.28)
    g.hCenter = hc

    local vg = g:CreateTexture(nil, "ARTWORK")
    vg:SetPoint("TOP", g, "TOP", 0, 0)
    vg:SetPoint("BOTTOM", g, "BOTTOM", 0, 0)
    vg:SetWidth(1)
    vg:SetColorTexture(0.478, 0.780, 0.969, 0.36)
    vg:Hide()
    g.vGrid = vg

    local hg = g:CreateTexture(nil, "ARTWORK")
    hg:SetPoint("LEFT", g, "LEFT", 0, 0)
    hg:SetPoint("RIGHT", g, "RIGHT", 0, 0)
    hg:SetHeight(1)
    hg:SetColorTexture(0.478, 0.780, 0.969, 0.36)
    hg:Hide()
    g.hGrid = hg

    g:Hide()
    snapGuideFrame = g
    return g
end

function FrameDragController.stopSnapGuides()
    snapGuideTarget = nil
    if snapGuideFrame then
        snapGuideFrame:SetScript("OnUpdate", nil)
        snapGuideFrame:Hide()
    end
end
ns.HideSnapGuides = FrameDragController.stopSnapGuides

local function updateSnapGuidesOnUpdate(self)
    local target = snapGuideTarget
    if not target or hasInCombat() then
        FrameDragController.stopSnapGuides()
        return
    end
    if target.IsShown and not target:IsShown() then
        FrameDragController.stopSnapGuides()
        return
    end
    if type(IsMouseButtonDown) == "function" and not IsMouseButtonDown("LeftButton") then
        FrameDragController.stopSnapGuides()
        return
    end

    local savedDB = ns:InitializeDatabase()
    local shiftHeld = type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and true or false
    local guidesEnabled = savedDB.showSnapGuides == true or shiftHeld
    if not guidesEnabled then
        self.vCenter:Hide()
        self.hCenter:Hide()
        self.vGrid:Hide()
        self.hGrid:Hide()
        return
    end
    local centerOn = savedDB.snapToCenter ~= false
    local gridOn = savedDB.snapToGrid == true or shiftHeld
    if not centerOn and not gridOn then
        self.vCenter:Hide()
        self.hCenter:Hide()
        self.vGrid:Hide()
        self.hGrid:Hide()
        return
    end

    local scale = FrameDragController.resolveFrameToUIRatio(target)
    local left = target.GetLeft and safePlainCoord(target:GetLeft())
    local right = target.GetRight and safePlainCoord(target:GetRight())
    local top = target.GetTop and safePlainCoord(target:GetTop())
    local bottom = target.GetBottom and safePlainCoord(target:GetBottom())
    local parentWidth = safePlainCoord((GetScreenWidth and GetScreenWidth()) or (UIParent and UIParent.GetWidth and UIParent:GetWidth()))
    local parentHeight = safePlainCoord((GetScreenHeight and GetScreenHeight()) or (UIParent and UIParent.GetHeight and UIParent:GetHeight()))
    if not (scale and scale > 0 and left and right and top and bottom and parentWidth and parentHeight) then
        return
    end

    local cx = ((left + right) * scale) / 2
    local cy = ((top + bottom) * scale) / 2
    local hOffset = cx - parentWidth / 2
    local vOffset = cy - parentHeight / 2
    local hSnapped = centerOn and math.abs(hOffset) <= CENTER_SNAP_THRESHOLD
    local vSnapped = centerOn and math.abs(vOffset) <= CENTER_SNAP_THRESHOLD

    if centerOn then
        if hSnapped then
            self.vCenter:SetWidth(1)
            self.vCenter:SetColorTexture(0.478, 0.880, 1.000, 0.55)
            self.vCenter:Show()
        else
            self.vCenter:Hide()
        end

        if vSnapped then
            self.hCenter:SetHeight(1)
            self.hCenter:SetColorTexture(0.478, 0.880, 1.000, 0.55)
            self.hCenter:Show()
        else
            self.hCenter:Hide()
        end
    else
        self.vCenter:Hide()
        self.hCenter:Hide()
    end

    if gridOn then
        local step = math.max(MIN_GRID_SIZE, math.min(MAX_GRID_SIZE, math.floor(tonumber(savedDB.gridSize) or DEFAULT_GRID_SIZE)))
        local snapX = math.floor(hOffset / step + 0.5) * step
        local snapY = math.floor(vOffset / step + 0.5) * step
        if not hSnapped then
            self.vGrid:ClearAllPoints()
            self.vGrid:SetPoint("TOP", self, "TOP", snapX, 0)
            self.vGrid:SetPoint("BOTTOM", self, "BOTTOM", snapX, 0)
            self.vGrid:Show()
        else
            self.vGrid:Hide()
        end
        if not vSnapped then
            self.hGrid:ClearAllPoints()
            self.hGrid:SetPoint("LEFT", self, "LEFT", 0, snapY)
            self.hGrid:SetPoint("RIGHT", self, "RIGHT", 0, snapY)
            self.hGrid:Show()
        else
            self.hGrid:Hide()
        end
    else
        self.vGrid:Hide()
        self.hGrid:Hide()
    end
end

function FrameDragController.startSnapGuides(frame)
    if not frame or hasInCombat() then
        FrameDragController.stopSnapGuides()
        return
    end
    local savedDB = ns:InitializeDatabase()
    local shiftHeld = type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and true or false
    if savedDB.showSnapGuides ~= true and not shiftHeld then
        FrameDragController.stopSnapGuides()
        return
    end
    local g = ensureSnapGuides()
    snapGuideTarget = frame
    g:Show()
    updateSnapGuidesOnUpdate(g)
    g:SetScript("OnUpdate", updateSnapGuidesOnUpdate)
end
ns.UpdateSnapGuides = FrameDragController.startSnapGuides

local secureDragUpdater = CreateFrame("Frame")
local secureDragState = nil

function FrameDragController.stopSecureDrag()
    local activeState = secureDragState
    secureDragUpdater:SetScript("OnUpdate", nil)
    secureDragState = nil
    if activeState then
        local windowFrame = activeState.frame
        local fdVal = windowFrame and ns.FrameData[windowFrame]
        if fdVal and fdVal.storage then
            fdVal.storage.isMoving = false
        end
        if activeState.moveHandle and ns.MoveHandles[activeState.moveHandle] then
            activeState.moveHandle.onDragStartCallback = returnFalse
        end
    end
    FrameDragController.stopSnapGuides()
end

function FrameDragController.startSecureDrag(frame, moveHandle)
    if not frame or type(GetCursorPosition) ~= "function" then return false end
    if hasInCombat() and frame:IsProtected() then return false end
    if secureDragState ~= nil then
        FrameDragController.stopSecureDrag()
    end
    local startPos = FrameDragController.computeAbsoluteScreenAnchor(frame)
    if not startPos or not startPos[1] then return false end
    local startX, startY = GetCursorPosition()
    startX, startY = safePlainCoord(startX), safePlainCoord(startY)
    if not startX or not startY then return false end

    secureDragState = {
        frame = frame,
        moveHandle = moveHandle,
        startPt = startPos[1],
        startX = startX,
        startY = startY,
    }

    secureDragUpdater:SetScript("OnUpdate", function()
        if not secureDragState or not secureDragState.frame then
            FrameDragController.stopSecureDrag()
            return
        end
        local windowFrame = secureDragState.frame
        if (hasInCombat() and windowFrame:IsProtected()) or (windowFrame.IsShown and not windowFrame:IsShown()) then
            FrameDragController.stopSecureDrag()
            return
        end
        local posX, posY = GetCursorPosition()
        posX, posY = safePlainCoord(posX), safePlainCoord(posY)
        if not posX or not posY then return end
        local uiEffScale = (UIParent and UIParent.GetEffectiveScale and safePlainCoord(UIParent:GetEffectiveScale())) or 1
        if uiEffScale <= 0 then uiEffScale = 1 end
        local dxVal = (posX - secureDragState.startX) / uiEffScale
        local dyVal = (posY - secureDragState.startY) / uiEffScale
        local spawnCoord = secureDragState.startPt
        FrameDragController.applySavedFrameAnchors(windowFrame, {
            {
                anchorPoint = spawnCoord.anchorPoint,
                relativeFrame = spawnCoord.relativeFrame,
                relativePoint = spawnCoord.relativePoint,
                offX = (spawnCoord.offX or 0) + dxVal,
                offY = (spawnCoord.offY or 0) + dyVal,
            },
        }, false, true)
    end)
    return true
end

function FrameDragController.startMoving(frameOrHandle)
    if ns.MoveHandles[frameOrHandle] then
        untaintedSetNil(frameOrHandle, "onDragStartCallback")
        return
    end
    local fdVal = ns.FrameData[frameOrHandle]
    if fdVal and fdVal.UseSecureCursorDrag then
        FrameDragController.startSecureDrag(frameOrHandle)
        return
    end
    pcall(frameOrHandle.StartMoving, frameOrHandle)
end

function FrameDragController.stopMoving(frameOrHandle)
    if ns.MoveHandles[frameOrHandle] then
        frameOrHandle.onDragStartCallback = returnFalse
        return
    end
    local fdVal = ns.FrameData[frameOrHandle]
    if fdVal and fdVal.UseSecureCursorDrag then
        FrameDragController.stopSecureDrag()
        return
    end
    pcall(frameOrHandle.StopMovingOrSizing, frameOrHandle)
end

function FrameDragController.restoreUserPlacedFlag(frame)
    local fdVal = frame and ns.FrameData[frame]
    local wasUserPlaced = fdVal and fdVal.storage and fdVal.storage.wasUserPlaced
    if wasUserPlaced == nil then return end
    if not (frame.SetUserPlaced and frame.IsUserPlaced) then return end
    if hasInCombat() and frame:IsProtected() then return end
    fdVal.storage.wasUserPlaced = nil
    local isOk, nowUserPlaced = pcall(frame.IsUserPlaced, frame)
    if isOk and (nowUserPlaced and true or false) ~= wasUserPlaced then
        pcall(frame.SetUserPlaced, frame, wasUserPlaced)
    end
end

function ns:EnqueuePostCombatCallback(func, ...)
    self.CombatQueue[#self.CombatQueue + 1] = { func = func, args = { ... } }
end

function ns:FlushPostCombatCallbackQueue()
    if hasInCombat() or #self.CombatQueue == 0 then return end

    local pending = self.CombatQueue
    self.CombatQueue = {}
    for index = 1, #pending do
        local item = pending[index]
        if item and item.func then
            local isCallOk, errMsg = pcall(item.func, unpack(item.args))
            if not isCallOk and type(geterrorhandler) == "function" then
                geterrorhandler()(errMsg)
            end
        end
    end
end

function ns:EnqueueDeferredAnchorRestore(frame, framePoints)
    if self.SetPointsQueue[frame] then return end
    self.SetPointsQueue[frame] = framePoints
    runNext(function()
        self:FlushDeferredAnchorRestoreQueue()
    end)
end

function ns:FlushDeferredAnchorRestoreQueue()
    for frame, framePoints in pairs(self.SetPointsQueue) do
        if hasInCombat() and frame:IsProtected() then
            self:EnqueuePostCombatCallback(FrameDragController.applySavedFrameAnchors, frame, framePoints)
        else
            FrameDragController.applySavedFrameAnchors(frame, framePoints)
        end
    end
    wipe(self.SetPointsQueue)
end

local doOnMouseDown, doOnMouseUp, onMouseDown, onMouseUp, onMouseWheel, handleFrameShowEvent, onSubFrameHide, handleFrameMouseEnter, handleFrameMouseLeave, onSetPoint, onSizeUpdate

function onMouseDown(frame, button)
    local moveHandle = ns.MoveHandles[frame] and frame or nil
    if moveHandle then
        frame = moveHandle:GetParent()
    end
    return doOnMouseDown(frame, button, moveHandle)
end

function doOnMouseDown(frame, button, moveHandle)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled then return false end

    local savedDB = ns:InitializeDatabase()
    if not savedDB.enableMove then return false end

    local returnValue = false
    local parentReturnValue = false
    ns:SetupPointStorage(frame)

    if button == "LeftButton" then
        if not moveHandle and IsAltKeyDown and IsAltKeyDown() and fdVal.Detachable and not fdVal.storage.detached then
            local detachPts, detachLive = FrameDragController.readCurrentFrameAnchors(frame)
            fdVal.storage.points.detachPoints = detachPts
            fdVal.storage.detachLive = detachLive
            fdVal.storage.detached = true
            returnValue = true
            if PlaySound then
                pcall(PlaySound, (SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_OPEN) or 839)
            end
        end

        if not fdVal.storage.detached then
            parentReturnValue = (fdVal.storage.frameParent and doOnMouseDown(fdVal.storage.frameParent, button, moveHandle)) or false
        end

        if (fdVal.storage.detached or not parentReturnValue) and (not savedDB.requireCtrl or (IsControlKeyDown and IsControlKeyDown())) then
            if type(GetCursorPosition) == "function" then
                dragStartCursorX, dragStartCursorY = GetCursorPosition()
            else
                dragStartCursorX, dragStartCursorY = nil, nil
            end
            if fdVal.UseSecureCursorDrag then
                if hasInCombat() and frame:IsProtected() then return false end
                fdVal.storage.points.startPoints = fdVal.storage.points.startPoints or FrameDragController.computeAbsoluteScreenAnchor(frame)
                if FrameDragController.startSecureDrag(frame, moveHandle) then
                    fdVal.storage.isMoving = true
                    FrameDragController.startSnapGuides(frame)
                    returnValue = true
                end
            else
                local userPlaced = frame.IsUserPlaced and frame:IsUserPlaced()
                pcall(frame.SetMovable, frame, true)
                FrameDragController.startMoving(moveHandle or frame)
                if frame.SetUserPlaced then
                    pcall(frame.SetUserPlaced, frame, userPlaced)
                end

                fdVal.storage.wasUserPlaced = userPlaced and true or false
                fdVal.storage.points.startPoints = fdVal.storage.points.startPoints or FrameDragController.computeAbsoluteScreenAnchor(frame)
                fdVal.storage.isMoving = true
                FrameDragController.startSnapGuides(frame)
                returnValue = true
            end
        end
    end

    if (returnValue or parentReturnValue) and ns.HideHoverTooltip then
        ns:HideHoverTooltip()
    end

    return returnValue or parentReturnValue
end

function onMouseUp(frame, button)
    local moveHandle = ns.MoveHandles[frame] and frame or nil
    if moveHandle then
        frame = moveHandle:GetParent()
    end
    return doOnMouseUp(frame, button, moveHandle)
end

function doOnMouseUp(frame, button, moveHandle)
    if moveHandle then FrameDragController.stopMoving(moveHandle) end
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled then return false end

    local returnValue = false
    local parentReturnValue = false

    if not fdVal.storage.detached then
        parentReturnValue = (fdVal.storage.frameParent and doOnMouseUp(fdVal.storage.frameParent, button, moveHandle)) or false
    end

    if fdVal.storage.detached or not parentReturnValue then
        if button == "LeftButton" and fdVal.storage.isMoving then
            if fdVal.UseSecureCursorDrag then
                FrameDragController.stopSecureDrag()
            else
                FrameDragController.stopMoving(moveHandle or frame)
            end
            FrameDragController.stopSnapGuides()
            FrameDragController.restoreUserPlacedFlag(frame)

            local savedDB = ns:InitializeDatabase()
            local movedDist2 = 999999
            if dragStartCursorX and dragStartCursorY and type(GetCursorPosition) == "function" then
                local endX, endY = GetCursorPosition()
                if endX and endY then
                    local dx, dy = endX - dragStartCursorX, endY - dragStartCursorY
                    movedDist2 = dx * dx + dy * dy
                end
            end
            dragStartCursorX, dragStartCursorY = nil, nil

            if not hasInCombat() and savedDB.enableScale ~= false and savedDB.quickReset ~= false
                and IsControlKeyDown and IsControlKeyDown() and movedDist2 <= DOUBLE_CLICK_PX2 then
                local now = (type(GetTime) == "function" and GetTime()) or 0
                if lastCtrlClickFrame == frame and (now - lastCtrlClickTime) <= DOUBLE_CLICK_SEC then
                    lastCtrlClickFrame, lastCtrlClickTime = nil, 0
                    fdVal.storage.isMoving = nil
                    FrameDragController.applyClampedFrameScale(frame, 1.0, true)
                    return true
                else
                    lastCtrlClickFrame, lastCtrlClickTime = frame, now
                end
            else
                lastCtrlClickFrame, lastCtrlClickTime = nil, 0
            end

            ns:SetupPointStorage(frame)
            local computed = FrameDragController.computeAbsoluteScreenAnchor(frame)
            fdVal.storage.points.dragPoints = FrameDragController.snapScreenAnchor(frame, computed)
            fdVal.storage.points.dragged = true
            fdVal.storage.isMoving = nil
            if savedDB.savePositions ~= false and fdVal.storage.frameName then
                savedDB.positions[fdVal.storage.frameName] = fdVal.storage.points
            end
            returnValue = true

            if fdVal.storage.points.dragPoints then
                FrameDragController.applySavedFrameAnchors(frame, fdVal.storage.points.dragPoints)
            end
        elseif button == "RightButton" then
            local savedDB = ns:InitializeDatabase()
            if savedDB.quickReset ~= false then
                local hasCtrl = IsControlKeyDown and IsControlKeyDown()
                local hasAlt = IsAltKeyDown and IsAltKeyDown()
                local hasShift = IsShiftKeyDown and IsShiftKeyDown()

                if hasCtrl and hasAlt then
                    if not hasInCombat() then
                        ns:ResetFrame(fdVal.storage.frameName)
                    end
                    return true
                end

                local fullReset = false
                if hasAlt and fdVal.storage.detached then
                    if FrameDragController.applySavedFrameAnchors(frame, fdVal.storage.points.detachPoints, true, nil, fdVal.storage.detachLive) then
                        fdVal.storage.points.detachPoints = nil
                        fdVal.storage.detachLive = nil
                        fdVal.storage.detached = nil
                        returnValue = true
                        fullReset = true
                        if PlaySound then
                            pcall(PlaySound, (SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_CLOSE) or 840)
                        end
                    end
                end

                if (hasCtrl or fullReset) and not hasInCombat() then
                    returnValue = FrameDragController.applyClampedFrameScale(frame, 1.0, true) or returnValue
                end

                if hasShift or fullReset then
                    if fdVal.storage.points then
                        if not fullReset and fdVal.storage.points.startPoints then
                            FrameDragController.applySavedFrameAnchors(frame, fdVal.storage.points.startPoints)
                            fdVal.storage.points.startPoints = nil
                        end
                        fdVal.storage.points.dragPoints = nil
                        fdVal.storage.points.dragged = nil
                    end
                    returnValue = true
                    if type(UpdateUIPanelPositions) == "function" then
                        pcall(UpdateUIPanelPositions, frame)
                    end
                end
            end
            returnValue = true
        end
    end

    return returnValue or parentReturnValue
end

function onMouseWheel(frame, delta, ...)
    if hasInCombat() then return false end
    local savedDB = ns:InitializeDatabase()
    if savedDB.enableScale == false or not (IsControlKeyDown and IsControlKeyDown()) then return false end
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled then return false end

    local returnValue = false
    local parentReturnValue = false

    if not fdVal.storage.detached then
        parentReturnValue = (fdVal.storage.frameParent and onMouseWheel(fdVal.storage.frameParent, delta, ...)) or false
    end

    if fdVal.storage.detached or not parentReturnValue then
        local oldScale = FrameDragController.resolveFrameScale(frame) or 1.0
        local newScale = oldScale + SCALE_STEP * (delta > 0 and 1 or -1)
        returnValue = FrameDragController.applyClampedFrameScale(frame, newScale, true) or returnValue
    end

    return returnValue or parentReturnValue
end

function handleFrameShowEvent(frame, skipNextFrame)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled then return end

    if hasInCombat() and frame:IsProtected() then
        ns:EnqueuePostCombatCallback(handleFrameShowEvent, frame)
        return
    end

    FrameDragController.assignFrameParent(frame)

    if type(fdVal.SubFrames) == "table" then
        for subFrameName, subFrameData in pairs(fdVal.SubFrames) do
            if type(subFrameData) == "table" and not (subFrameData.storage and subFrameData.storage.hooked) then
                if ns:GetFrameFromName(subFrameName) then
                    ns:ProcessFrameTree(subFrameName, subFrameData, frame, true)
                end
            end
        end
    end

    local savedDB = ns:InitializeDatabase()
    local frameName = ns:GetFrameName(frame)
    ns:SetupPointStorage(frame)
    if frameName and savedDB.scales[frameName] then
        FrameDragController.applyClampedFrameScale(frame, savedDB.scales[frameName], false, true)
    elseif frameName and ns.SessionScales[frameName] then
        FrameDragController.applyClampedFrameScale(frame, ns.SessionScales[frameName], false, true)
    end

    onSetPoint(frame)

    if not skipNextFrame then
        runNext(function() handleFrameShowEvent(frame, true) end)
    end
end

function onSubFrameHide(frame)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled then return end
    local parentFrame = fdVal.storage.frameParent
    if parentFrame then return onSubFrameHide(parentFrame) end
    if fdVal.storage.isMoving then
        FrameDragController.stopSnapGuides()
        if fdVal.UseSecureCursorDrag then
            doOnMouseUp(frame, "LeftButton")
        else
            ns:WaitForGlobalMouseUp(frame)
        end
    end
end

local function handleFrameHide(frame)
    if frame then
        ns.CurrentMouseoverFrames[frame] = nil
    end
    if ns.HideHoverTooltip then
        ns:HideHoverTooltip(frame)
    end
    onSubFrameHide(frame)
    if ns.CheckMouseWheelCapture then
        ns:CheckMouseWheelCapture()
    end
end

function handleFrameMouseEnter(frame)
    local moveHandle = ns.MoveHandles[frame] and frame or nil
    if moveHandle then
        frame = moveHandle:GetParent()
    end
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled then return end
    ns.CurrentMouseoverFrames[frame] = true
    ns:CheckMouseWheelCapture()
end

function handleFrameMouseLeave(frame)
    local moveHandle = ns.MoveHandles[frame] and frame or nil
    if moveHandle then
        frame = moveHandle:GetParent()
    end
    if not ns.CurrentMouseoverFrames[frame] then return end
    if frame and frame.IsMouseOver and frame:IsMouseOver() then
        ns:CheckMouseWheelCapture()
        return
    end
    ns.CurrentMouseoverFrames[frame] = nil
    ns:CheckMouseWheelCapture()
end

function onSetPoint(frame)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled or ignoreSetPointHook then return end
    local savedDB = ns:InitializeDatabase()
    if not savedDB.enableMove then return end

    if fdVal.IgnoreSavedPositionWhenMaximized and frame.IsMaximized and frame:IsMaximized() then
        return
    end

    ns:SetupPointStorage(frame)

    if fdVal.storage.points and fdVal.storage.points.dragged and fdVal.storage.points.dragPoints and (not fdVal.storage.frameParent or fdVal.storage.detached) then
        if hasInCombat() and frame:IsProtected() then
            ns:EnqueuePostCombatCallback(FrameDragController.applySavedFrameAnchors, frame, fdVal.storage.points.dragPoints)
        else
            local db = _G.BayzUI_FrameMoverDB
            if type(db) == "table" and db.firstLayout and not fdVal.storage.points.startPoints then
                fdVal.storage.points.startPoints = FrameDragController.computeAbsoluteScreenAnchor(frame)
            end
            FrameDragController.applySavedFrameAnchors(frame, fdVal.storage.points.dragPoints)
        end
    end
end

function onSizeUpdate(frame)
    local fdVal = ns.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled or fdVal.UseSecureCursorDrag then return end
    if frame:IsProtected() and hasInCombat() then
        ns:EnqueuePostCombatCallback(onSizeUpdate, frame)
        return
    end
    local clampDistance = 40
    local clampWidth = (frame:GetWidth() - clampDistance) or 0
    local clampHeight = (frame:GetHeight() - clampDistance) or 0
    if frame.SetClampRectInsets then
        pcall(frame.SetClampRectInsets, frame, clampWidth, -clampWidth, -clampHeight, clampHeight)
    end
end

local wheelCaptureFrame
local wheelPollActive = false
local wheelPollElapsed = 0
local mouseUpListenerFrame

local function wheelPollOnUpdate(_, elapsed)
    wheelPollElapsed = wheelPollElapsed + (elapsed or 0)
    if wheelPollElapsed < 0.05 then return end
    wheelPollElapsed = 0
    ns:CheckMouseWheelCapture()
end

local function setWheelPollActive(active)
    if not wheelCaptureFrame then return end
    active = active and true or false
    if active == wheelPollActive then return end
    wheelPollActive = active
    wheelPollElapsed = 0
    wheelCaptureFrame:SetScript("OnUpdate", active and wheelPollOnUpdate or nil)
end

function ns:GetHoveredMovableFrame()
    if hasInCombat() or secureDragState ~= nil then return nil end
    if type(IsMouseButtonDown) == "function" and (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) then
        return nil
    end
    if GameTooltip and GameTooltip.IsShown and GameTooltip:IsShown() then
        return nil
    end

    local foci = resolveMouseFocusList()
    local top = foci[1]
    if not top or top == _G.WorldFrame or top == UIParent then
        return nil
    end

    if not self.MoveHandles[top] and not self.FrameData[top] then
        if top.IsObjectType and (top:IsObjectType("Button") or top:IsObjectType("EditBox") or top:IsObjectType("Slider") or top:IsObjectType("ScrollFrame")) then
            return nil
        end
    end

    local function isFrameVisible(f)
        if not f then return false end
        if f.IsShown and not f:IsShown() then return false end
        if f.IsVisible and not f:IsVisible() then return false end
        return true
    end

    for _, windowFrame in ipairs(foci) do
        if self.MoveHandles[windowFrame] then
            windowFrame = windowFrame:GetParent()
        end
        local fdVal = windowFrame and self.FrameData[windowFrame]
        if fdVal and not fdVal.IgnoreMouse and not fdVal.NonDraggable and fdVal.storage and not fdVal.storage.disabled and isFrameVisible(windowFrame) then
            local root = self:GetRootFrame(windowFrame)
            local rootFd = root and self.FrameData[root]
            if fdVal.storage.isMoving or (rootFd and rootFd.storage and rootFd.storage.isMoving) then
                return nil
            end
            return windowFrame
        end
    end

    local currentState = top.GetParent and top:GetParent() or nil
    while currentState and currentState ~= UIParent do
        local fdVal = self.FrameData[currentState]
        if fdVal and not fdVal.IgnoreMouse and not fdVal.NonDraggable and fdVal.storage and not fdVal.storage.disabled and isFrameVisible(currentState) then
            local root = self:GetRootFrame(currentState)
            local rootFd = root and self.FrameData[root]
            if fdVal.storage.isMoving or (rootFd and rootFd.storage and rootFd.storage.isMoving) then
                return nil
            end
            return currentState
        end
        currentState = currentState.GetParent and currentState:GetParent() or nil
    end

    return nil
end

function ns:InitMouseWheelCaptureFrame()
    if wheelCaptureFrame then return end
    wheelCaptureFrame = CreateFrame("Frame")
    wheelCaptureFrame:SetPoint("TOPLEFT", nil)
    wheelCaptureFrame:SetPoint("BOTTOMRIGHT", nil)
    wheelPollActive = false
    wheelPollElapsed = 0
    wheelCaptureFrame:SetScript("OnEvent", function() ns:CheckMouseWheelCapture() end)
    pcall(wheelCaptureFrame.RegisterEvent, wheelCaptureFrame, "MODIFIER_STATE_CHANGED")
    wheelCaptureFrame:SetScript("OnMouseWheel", function(_, delta)
        for _, windowFrame in ipairs(resolveMouseFocusList()) do
            if self.MoveHandles[windowFrame] then
                windowFrame = windowFrame:GetParent()
            end
            local fdVal = windowFrame and self.FrameData[windowFrame]
            if fdVal and not (fdVal.IgnoreMouse or fdVal.IgnoreMouseWheel) and fdVal.storage and not fdVal.storage.disabled then
                onMouseWheel(windowFrame, delta)
                break
            end
        end
    end)
    wheelCaptureFrame:EnableMouse(false)
    wheelCaptureFrame:EnableMouseWheel(false)
end

function ns:CheckMouseWheelCapture()
    if not wheelCaptureFrame then return end
    for windowFrame in pairs(self.CurrentMouseoverFrames) do
        if not (windowFrame and windowFrame.IsShown and windowFrame:IsShown() and windowFrame.IsMouseOver and windowFrame:IsMouseOver()) then
            self.CurrentMouseoverFrames[windowFrame] = nil
        end
    end
    local savedDB = self:InitializeDatabase()
    local hasMouseover = next(self.CurrentMouseoverFrames) ~= nil
    local ctrlDown = (IsControlKeyDown and IsControlKeyDown()) and true or false
    local shouldCapture = false
    if savedDB.enableScale ~= false and ctrlDown and hasMouseover and not hasInCombat() then
        for _, windowFrame in ipairs(resolveMouseFocusList()) do
            if self.MoveHandles[windowFrame] then
                windowFrame = windowFrame:GetParent()
            end
            local fdVal = windowFrame and self.FrameData[windowFrame]
            if fdVal and not (fdVal.IgnoreMouse or fdVal.IgnoreMouseWheel) and fdVal.storage and not fdVal.storage.disabled then
                shouldCapture = true
                break
            elseif windowFrame and windowFrame.IsMouseWheelEnabled and windowFrame:IsMouseWheelEnabled() then
                shouldCapture = false
                break
            end
        end
    end
    if shouldCapture and not wheelCaptureFrame:IsMouseWheelEnabled() then
        wheelCaptureFrame:EnableMouseWheel(true)
    elseif not shouldCapture and wheelCaptureFrame:IsMouseWheelEnabled() then
        wheelCaptureFrame:EnableMouseWheel(false)
    end
    local wheelEnabled = wheelCaptureFrame:IsMouseWheelEnabled() and true or false
    local needPoll = shouldCapture or (savedDB.enableScale ~= false and hasMouseover and ctrlDown) or wheelEnabled
    setWheelPollActive(needPoll)
    if self.UpdateHoverTooltip then
        self:UpdateHoverTooltip()
    end
end

function ns:WaitForGlobalMouseUp(frame)
    if not mouseUpListenerFrame then
        mouseUpListenerFrame = CreateFrame("Frame")
        mouseUpListenerFrame:SetScript("OnEvent", function(_, _, button)
            if button ~= "LeftButton" then return end
            mouseUpListenerFrame:UnregisterEvent("GLOBAL_MOUSE_UP")
            if not mouseUpListenerFrame.targetFrame then return end
            local tfVal = mouseUpListenerFrame.targetFrame
            mouseUpListenerFrame.targetFrame = nil
            local fdVal = self.FrameData[tfVal]
            local handle = fdVal and fdVal.moveHandles and fdVal.moveHandles[1]
            doOnMouseUp(tfVal, button, handle)
        end)
    end
    mouseUpListenerFrame.targetFrame = frame
    pcall(mouseUpListenerFrame.RegisterEvent, mouseUpListenerFrame, "GLOBAL_MOUSE_UP")
end

local hookedScripts = setmetatable({}, { __mode = "k" })

function FrameDragController.bindFrameScript(frame, scriptName, handler)
    if not frame or not scriptName or type(handler) ~= "function" then return end
    if frame.HasScript and not frame:HasScript(scriptName) then return end
    hookedScripts[frame] = hookedScripts[frame] or {}
    if hookedScripts[frame][scriptName] then return end
    hookedScripts[frame][scriptName] = true

    if frame.HookScript then
        local hOk = pcall(frame.HookScript, frame, scriptName, handler)
        if hOk then
            if type(hooksecurefunc) == "function" then
                pcall(hooksecurefunc, frame, "SetScript", function(self, name)
                    if name == scriptName and self == frame then
                        pcall(frame.HookScript, frame, scriptName, handler)
                    end
                end)
            end
            return
        end
    end

    local isCallOk, existing = pcall(frame.GetScript, frame, scriptName)
    if isCallOk and type(existing) == "function" then
        if frame.SetScript then
            pcall(frame.SetScript, frame, scriptName, function(...)
                existing(...)
                handler(...)
            end)
        end
    elseif frame.SetScript then
        pcall(frame.SetScript, frame, scriptName, handler)
    end
end

function FrameDragController.constructMoveHandle(frame, parentFrame)
    local isCallOk, handle = pcall(CreateFrame, "Frame", nil, parentFrame, "PanelDragBarTemplate")
    if not isCallOk or not handle then return nil end
    handle:SetParent(frame)
    handle:SetAllPoints(frame)
    handle:SetFrameLevel((frame:GetFrameLevel() or 1) + 1)
    if handle.SetPropagateMouseMotion then
        pcall(handle.SetPropagateMouseMotion, handle, true)
    end
    if handle.SetPropagateMouseClicks then
        pcall(handle.SetPropagateMouseClicks, handle, true)
    end
    handle.onDragStartCallback = returnFalse
    FrameDragController.bindFrameScript(handle, "OnMouseDown", onMouseDown)
    FrameDragController.bindFrameScript(handle, "OnMouseUp", onMouseUp)
    FrameDragController.bindFrameScript(handle, "OnEnter", handleFrameMouseEnter)
    FrameDragController.bindFrameScript(handle, "OnLeave", handleFrameMouseLeave)
    FrameDragController.bindFrameScript(handle, "OnDragStop", function(self)
        local anchorTarget = self:GetParent()
        local root = anchorTarget and ns:GetRootFrame(anchorTarget)
        local fdVal = root and ns.FrameData[root]
        if fdVal and fdVal.storage and fdVal.storage.points and fdVal.storage.points.dragged then
            fdVal.storage.isMoving = true
        end
        onMouseUp(self, "LeftButton")
    end)
    return handle
end

function FrameDragController.constructMoveHandles(frame, frameData)
    if frameData.moveHandles then
        for _, handle in pairs(frameData.moveHandles) do
            handle:SetScript("OnEvent", nil)
            handle:SetScript("OnUpdate", nil)
            handle:Hide()
            ns.MoveHandles[handle] = nil
        end
    end
    frameData.moveHandles = {}
    local parentData = frameData
    while parentData.parentData do
        parentData = parentData.parentData
    end
    local rootParent = (parentData and parentData.storage and parentData.storage.frame) or frame
    local moveHandle = FrameDragController.constructMoveHandle(frame, rootParent)
    if moveHandle then
        table.insert(frameData.moveHandles, moveHandle)
        ns.MoveHandles[moveHandle] = true
    end
end

-- A part of a protected window also gets a drag handle, and the client refuses the handle's mouse settings in combat.
function FrameDragController.mustWaitForCombatEnd(frame, frameData, frameParent)
    if not hasInCombat() then return false end
    if frameData.ForceUseSecureMoveHandle or frame:IsProtected() then return true end
    if frameData.IgnoreMouse or frameData.NonDraggable or frameData.UseSecureCursorDrag then return false end
    if frameData.storage and frameData.storage.hooked and not frameData.storage.disabled then return false end
    local rootData = frameParent and ns.FrameData[frameParent]
    while rootData and rootData.parentData do rootData = rootData.parentData end
    local root = rootData and rootData.storage and rootData.storage.frame
    return root ~= nil and root:IsProtected() == true
end

function FrameDragController.installDraggableFrameHooks(frame, frameName, frameData, frameParent)
    if not frame then return false end
    if ns.BLACKLIST_FRAMES and ns.BLACKLIST_FRAMES[frameName] then return false end

    if FrameDragController.mustWaitForCombatEnd(frame, frameData, frameParent) then
        return false
    end

    local savedDB = ns:InitializeDatabase()
    local clampFrame = false
    if (not frameParent or frameData.Detachable) and savedDB.clampToScreen ~= false then
        clampFrame = true
    end

    if ns.FrameData[frame] and ns.FrameData[frame].storage and not frameData.storage then
        frameData.storage = ns.FrameData[frame].storage
        frameData.parentData = frameParent and ns.FrameData[frameParent] or nil
        frameData.storage.frameName = frameName
        frameData.storage.frameParent = frameParent
        ns.FrameData[frame] = frameData
    end

    if frameData.storage and frameData.storage.hooked then
        if not frameData.storage.disabled then
            return true
        end
        frameData.storage.disabled = false
        if not frameData.UseSecureCursorDrag then
            pcall(frame.SetMovable, frame, true)
            if not frameData.IgnoreClamping then
                pcall(frame.SetClampedToScreen, frame, clampFrame)
            end
        end
        if not frameData.IgnoreMouse then
            if not frameData.NonDraggable then
                local rootFrameData = frameData
                while rootFrameData.parentData do
                    rootFrameData = rootFrameData.parentData
                end
                if not frameData.UseSecureCursorDrag then
                    if frameData.ForceUseSecureMoveHandle or frame:IsProtected() or (rootFrameData.storage and rootFrameData.storage.frame:IsProtected()) then
                        FrameDragController.constructMoveHandles(frame, frameData)
                    else
                        pcall(frame.EnableMouse, frame, true)
                    end
                end
            end
            if not frameData.IgnoreMouseWheel then
                pcall(frame.EnableMouseWheel, frame, true)
            end
        end
        return true
    end

    frameData.parentData = frameParent and ns.FrameData[frameParent] or nil
    frameData.storage = {
        hooked = true,
        frame = frame,
        frameName = frameName,
        frameParent = frameParent,
    }
    ns.FrameData[frame] = frameData
    if not frameParent then
        ns.hookedFrames[frameName] = frame
    end

    if not frameData.UseSecureCursorDrag then
        pcall(frame.SetMovable, frame, true)
        if not frameData.IgnoreClamping then
            pcall(frame.SetClampedToScreen, frame, clampFrame)
        end
    end

    if not frameData.IgnoreMouse then
        if not frameData.NonDraggable then
            local rootFrameData = frameData
            while rootFrameData.parentData do
                rootFrameData = rootFrameData.parentData
            end
            if frameData.UseSecureCursorDrag then
                FrameDragController.bindFrameScript(frame, "OnMouseDown", onMouseDown)
                FrameDragController.bindFrameScript(frame, "OnMouseUp", onMouseUp)
                FrameDragController.bindFrameScript(frame, "OnHide", handleFrameHide)
            elseif frameData.ForceUseSecureMoveHandle or frame:IsProtected() or (rootFrameData.storage and rootFrameData.storage.frame:IsProtected()) then
                FrameDragController.constructMoveHandles(frame, frameData)
            else
                pcall(frame.EnableMouse, frame, true)
                FrameDragController.bindFrameScript(frame, "OnMouseDown", onMouseDown)
                FrameDragController.bindFrameScript(frame, "OnMouseUp", onMouseUp)
            end
        end

        if not frameData.IgnoreMouseWheel then
            FrameDragController.bindFrameScript(frame, "OnEnter", handleFrameMouseEnter)
            FrameDragController.bindFrameScript(frame, "OnLeave", handleFrameMouseLeave)
            if frame.IsMouseOver and frame:IsMouseOver() then
                runNext(function()
                    if frame:IsMouseOver() then handleFrameMouseEnter(frame) end
                end)
            end
        end
    end

    FrameDragController.bindFrameScript(frame, "OnShow", handleFrameShowEvent)
    FrameDragController.bindFrameScript(frame, "OnHide", handleFrameHide)

    if type(hooksecurefunc) == "function" then
        if frameData.ForcePosition or (not frameData.IgnoreMouse and not frameData.NonDraggable) then
            pcall(hooksecurefunc, frame, "SetPoint", onSetPoint)
        end
        if not frameData.UseSecureCursorDrag then
            pcall(hooksecurefunc, frame, "SetWidth", onSizeUpdate)
            pcall(hooksecurefunc, frame, "SetHeight", onSizeUpdate)
        end
    end

    handleFrameShowEvent(frame)
    onSizeUpdate(frame)
    onSetPoint(frame)

    return true
end

function ns:ProcessFrameTree(frameName, frameData, frameParent, retried)
    if not frameName or (self.BLACKLIST_FRAMES and self.BLACKLIST_FRAMES[frameName]) then
        return
    end
    local frame = self:GetFrameFromName(frameName)
    if not frame then
        if not retried then
            runNext(function()
                self:ProcessFrameTree(frameName, frameData, frameParent, true)
            end)
        end
        return
    end

    local existingStorage = self.FrameData[frame] and self.FrameData[frame].storage
    if existingStorage and existingStorage.hooked and existingStorage.frameParent ~= frameParent then
        local actualParent = frame.GetParent and frame:GetParent()
        local fitsThisEntry
        if frameParent then
            fitsThisEntry = (actualParent == frameParent)
        else
            fitsThisEntry = (actualParent == nil or actualParent == UIParent)
        end
        if not fitsThisEntry then
            if type(frameData.SubFrames) == "table" then
                for subFrameName, subFrameData in pairs(frameData.SubFrames) do
                    if type(subFrameData) == "table" then
                        self:ProcessFrameTree(subFrameName, subFrameData, frame, retried)
                    end
                end
            end
            return
        end
    end

    if FrameDragController.mustWaitForCombatEnd(frame, frameData, frameParent) then

        self.queuedFrameTrees = self.queuedFrameTrees or {}
        if not self.queuedFrameTrees[frameName] then
            self.queuedFrameTrees[frameName] = true
            self:EnqueuePostCombatCallback(function()
                self.queuedFrameTrees[frameName] = nil
                self:ProcessFrameTree(frameName, frameData, frameParent, retried)
            end)
        end
        return
    end

    if not FrameDragController.installDraggableFrameHooks(frame, frameName, frameData, frameParent) then
        return
    end

    if type(frameData.SubFrames) == "table" then
        for subFrameName, subFrameData in pairs(frameData.SubFrames) do
            if type(subFrameData) == "table" then
                self:ProcessFrameTree(subFrameName, subFrameData, frame, retried)
            end
        end
    end
end

function ns:UpdateAllClampStates()
    local savedDB = self:InitializeDatabase()
    local clamp = savedDB.clampToScreen ~= false
    for frame, fdVal in pairs(self.FrameData) do
        if frame and fdVal and fdVal.storage and (not fdVal.storage.frameParent or fdVal.Detachable) and not fdVal.IgnoreClamping and not fdVal.UseSecureCursorDrag then
            if not (hasInCombat() and frame:IsProtected()) then
                pcall(frame.SetClampedToScreen, frame, clamp)
            end
        end
    end
end

function ns:ScanUnhookedStandardFrames()
    if type(self.STANDARD_FRAMES) ~= "table" then return end
    for frameName, frameData in pairs(self.STANDARD_FRAMES) do
        if type(frameData) == "table" and not self.hookedFrames[frameName] and self:GetFrameFromName(frameName) then
            self:ProcessFrameTree(frameName, frameData, nil, true)
        end
    end
end

function ns:HookLazyFrameTriggers()
    if not self._hookedLazyTalentFuncs and type(hooksecurefunc) == "function" then
        self._hookedLazyTalentFuncs = true
        if type(_G.ToggleTalentFrame) == "function" then
            pcall(hooksecurefunc, "ToggleTalentFrame", function()
                ns:ScanUnhookedStandardFrames()
            end)
        end
        if type(_G.ToggleSpellBook) == "function" then
            pcall(hooksecurefunc, "ToggleSpellBook", function()
                ns:ScanUnhookedStandardFrames()
            end)
        end
        if type(_G.ShowUIPanel) == "function" then
            pcall(hooksecurefunc, "ShowUIPanel", function(frame)
                if frame and ns.FrameData[frame] then
                    onSetPoint(frame)
                end
            end)
        end
        if type(_G.UpdateUIPanelPositions) == "function" then
            pcall(hooksecurefunc, "UpdateUIPanelPositions", function(currentFrame)
                if currentFrame and ns.FrameData[currentFrame] then
                    onSetPoint(currentFrame)
                else
                    for _, windowFrame in pairs(ns.hookedFrames) do
                        if windowFrame and windowFrame.IsShown and windowFrame:IsShown() then
                            onSetPoint(windowFrame)
                        end
                    end
                end
            end)
        end
    end
end

function ns:ScanAllFrames()
    if type(self.STANDARD_FRAMES) == "table" then
        for frameName, frameData in pairs(self.STANDARD_FRAMES) do
            if type(frameData) == "table" then
                self:ProcessFrameTree(frameName, frameData, nil)
            end
        end
    end

    if type(self.LOD_ADDON_FRAMES) == "table" then
        for _, framesTable in pairs(self.LOD_ADDON_FRAMES) do
            if type(framesTable) == "table" then
                for frameName, frameData in pairs(framesTable) do
                    if type(frameData) == "table" and self:GetFrameFromName(frameName) then
                        self:ProcessFrameTree(frameName, frameData, nil)
                    end
                end
            end
        end
    end

    if type(_G.UIPanelWindows) == "table" then
        for frameName in pairs(_G.UIPanelWindows) do
            if type(frameName) == "string" and not (self.BLACKLIST_FRAMES and self.BLACKLIST_FRAMES[frameName]) then
                local windowFrame = _G[frameName]
                if hasFrameObject(windowFrame) and not self.FrameData[windowFrame] then
                    self:ProcessFrameTree(frameName, {}, nil)
                end
            end
        end
    end

    self:HookLazyFrameTriggers()

    if self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
end

function ns:ResetFrame(frameName, silent)
    if not frameName then return false end
    local savedDB = self:InitializeDatabase()
    local frame = self.hookedFrames[frameName] or self:GetFrameFromName(frameName)
    local fdVal = frame and self.FrameData[frame]
    local deferred = false

    savedDB.positions[frameName] = nil
    savedDB.scales[frameName] = nil
    self.SessionScales[frameName] = nil

    if frame then
        if hasInCombat() and frame:IsProtected() then
            deferred = true
            local savedStart = fdVal and fdVal.storage and fdVal.storage.points and fdVal.storage.points.startPoints
            if fdVal and fdVal.storage and fdVal.storage.points then
                fdVal.storage.points.startPoints = nil
                fdVal.storage.points.dragPoints = nil
                fdVal.storage.points.dragged = nil
            end
            self:EnqueuePostCombatCallback(function()
                FrameDragController.applyClampedFrameScale(frame, 1.0, false)
                if savedStart then
                    FrameDragController.applySavedFrameAnchors(frame, savedStart)
                end
                if type(UpdateUIPanelPositions) == "function" then
                    pcall(UpdateUIPanelPositions, frame)
                end
                if ns.RefreshSettingsUI then ns:RefreshSettingsUI() end
            end)
        else
            FrameDragController.applyClampedFrameScale(frame, 1.0, false)
            if fdVal and fdVal.storage and fdVal.storage.points then
                if fdVal.storage.points.startPoints then
                    FrameDragController.applySavedFrameAnchors(frame, fdVal.storage.points.startPoints)
                    fdVal.storage.points.startPoints = nil
                end
                fdVal.storage.points.dragPoints = nil
                fdVal.storage.points.dragged = nil
            end
            if type(UpdateUIPanelPositions) == "function" then
                pcall(UpdateUIPanelPositions, frame)
            end
        end
    end

    if not silent then
        if deferred then
            self:PrintMsg(string.format(self:L("MSG_SINGLE_RESET_DEFERRED"), frameName))
        else
            self:PrintMsg(string.format(self:L("MSG_SINGLE_RESET"), frameName))
        end
    end
    if self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
    return deferred
end

function ns:ResetAllPositions()
    local savedDB = self:InitializeDatabase()
    wipe(savedDB.positions)

    local deferred = 0
    for frame, fdVal in pairs(self.FrameData) do
        if frame and fdVal and fdVal.storage and fdVal.storage.points then
            local pts = fdVal.storage.points
            local startPts = pts.startPoints
            if hasInCombat() and frame:IsProtected() then
                if startPts or pts.dragged or pts.dragPoints then
                    deferred = deferred + 1
                    local targetFrame = frame
                    local capturedStart = startPts
                    self:EnqueuePostCombatCallback(function()
                        if capturedStart then
                            FrameDragController.applySavedFrameAnchors(targetFrame, capturedStart, false, true)
                        end
                    end)
                end
            else
                if startPts then
                    FrameDragController.applySavedFrameAnchors(frame, startPts)
                end
            end
            wipe(pts)
        end
    end

    if deferred > 0 then
        self:EnqueuePostCombatCallback(function()
            if type(UpdateUIPanelPositions) == "function" then
                pcall(UpdateUIPanelPositions)
            end
            if ns.RefreshSettingsUI then ns:RefreshSettingsUI() end
        end)
        self:PrintMsg(string.format(self:L("MSG_POS_RESET_DEFERRED"), deferred))
    else
        if type(UpdateUIPanelPositions) == "function" then
            pcall(UpdateUIPanelPositions)
        end
        self:PrintMsg(self:L("MSG_POS_RESET"))
    end

    if self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
    return deferred
end

function ns:ResetAllScales()
    local savedDB = self:InitializeDatabase()
    local hadSaved = {}
    for k, v in pairs(savedDB.scales) do hadSaved[k] = v end
    for k, v in pairs(self.SessionScales) do if hadSaved[k] == nil then hadSaved[k] = v end end

    wipe(savedDB.scales)
    wipe(self.SessionScales)

    local deferred = 0
    for frame, fdVal in pairs(self.FrameData) do
        if frame and fdVal and fdVal.storage and not fdVal.storage.frameParent then
            local frameName = fdVal.storage.frameName
            if hasInCombat() and frame:IsProtected() then
                local curScale = (frame.GetScale and frame:GetScale()) or 1.0
                if (frameName and hadSaved[frameName]) or math.abs(curScale - 1.0) >= 0.005 then
                    deferred = deferred + 1
                    local targetFrame = frame
                    self:EnqueuePostCombatCallback(function()
                        FrameDragController.applyClampedFrameScale(targetFrame, 1.0, false)
                    end)
                end
            else
                FrameDragController.applyClampedFrameScale(frame, 1.0, false)
            end
        end
    end

    wipe(savedDB.scales)
    wipe(self.SessionScales)

    if deferred > 0 then
        self:EnqueuePostCombatCallback(function()
            if ns.RefreshSettingsUI then ns:RefreshSettingsUI() end
        end)
        self:PrintMsg(string.format(self:L("MSG_SCALE_RESET_DEFERRED"), deferred))
    else
        self:PrintMsg(self:L("MSG_SCALE_RESET"))
    end

    if self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
    return deferred
end

function ns:CenterFrame(frame, silent)
    if not frame then return false end
    if hasInCombat() and frame.IsProtected and frame:IsProtected() then return false end
    local fdVal = self.FrameData[frame]
    if not fdVal or not fdVal.storage or fdVal.storage.disabled then return false end
    self:SetupPointStorage(frame)
    fdVal.storage.points.startPoints = fdVal.storage.points.startPoints or FrameDragController.computeAbsoluteScreenAnchor(frame)
    local centered = {
        {
            anchorPoint = "CENTER",
            relativeFrame = "BayzUI_FrameMover_FakeUIParent",
            relativePoint = "CENTER",
            offX = 0,
            offY = 0,
        },
    }
    fdVal.storage.points.dragPoints = centered
    fdVal.storage.points.dragged = true
    local savedDB = self:InitializeDatabase()
    if savedDB.savePositions ~= false and fdVal.storage.frameName then
        savedDB.positions[fdVal.storage.frameName] = fdVal.storage.points
    end
    local ok = FrameDragController.applySavedFrameAnchors(frame, centered, false, silent)
    if not silent and self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
    return ok
end

function ns:CenterOpenFrames()
    local moved, skipped = 0, 0
    for _, frame in pairs(self.hookedFrames) do
        local fdVal = frame and self.FrameData[frame]
        if frame and frame.IsShown and frame:IsShown()
            and fdVal and fdVal.storage and not fdVal.storage.disabled
            and (not fdVal.storage.frameParent or fdVal.storage.detached) then
            if hasInCombat() and frame.IsProtected and frame:IsProtected() then
                skipped = skipped + 1
            elseif self:CenterFrame(frame, true) then
                moved = moved + 1
            end
        end
    end
    if moved > 0 and skipped > 0 then
        self:PrintMsg(string.format(self:L("MSG_CENTER_OPEN_SKIPPED"), moved, skipped))
    elseif moved > 0 then
        self:PrintMsg(string.format(self:L("MSG_CENTER_OPEN"), moved))
    elseif skipped > 0 then
        self:PrintMsg(string.format(self:L("MSG_CENTER_SKIPPED_ONLY"), skipped))
    else
        self:PrintMsg(self:L("MSG_CENTER_NONE"))
    end
    if self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
    return moved, skipped
end

function ns:ResetOpenFrames()
    local count, deferred = 0, 0
    for frameName, frame in pairs(self.hookedFrames) do
        if frame and frame.IsShown and frame:IsShown() then
            count = count + 1
            if self:ResetFrame(frameName, true) then
                deferred = deferred + 1
            end
        end
    end
    if deferred > 0 then
        self:PrintMsg(string.format(self:L("MSG_OPEN_RESET_DEFERRED"), deferred))
    else
        self:PrintMsg(self:L("MSG_OPEN_RESET"))
    end
    if self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
    return count, deferred
end

function ns:ResetToDefaults()
    local savedDB = self:InitializeDatabase()
    self:ResetAllPositions()
    self:ResetAllScales()
    for entryKey, entryValue in pairs(self.DEFAULTS) do
        if type(entryValue) == "table" then
            savedDB[entryKey] = {}
        else
            savedDB[entryKey] = entryValue
        end
    end
    self:UpdateAllClampStates()
    self:PrintMsg(self:L("MSG_DEFAULTS_RESET"))
    if self.RefreshSettingsUI then
        self:RefreshSettingsUI()
    end
end

function ns:ComputeManagedFrameStatistics()
    local hookedCount = 0
    local openCount = 0
    for _, frame in pairs(self.hookedFrames) do
        hookedCount = hookedCount + 1
        local fdVal = frame and self.FrameData[frame]
        if frame and frame.IsShown and frame:IsShown()
            and fdVal and fdVal.storage and not fdVal.storage.disabled then
            openCount = openCount + 1
        end
    end

    local savedDB = self:InitializeDatabase()
    local posCount = 0
    for _, entryValue in pairs(savedDB.positions) do
        if type(entryValue) == "table" and entryValue.dragged and entryValue.dragPoints then
            posCount = posCount + 1
        end
    end

    local scaleCount = 0
    for _ in pairs(savedDB.scales) do
        scaleCount = scaleCount + 1
    end

    return hookedCount, posCount, scaleCount, openCount
end

function ns:GetModifiedFramesList()
    local savedDB = self:InitializeDatabase()
    local byName = {}
    for frameName, entryValue in pairs(savedDB.positions) do
        if type(entryValue) == "table" and entryValue.dragged and entryValue.dragPoints then
            byName[frameName] = { name = frameName, moved = true }
        end
    end
    for frameName, scale in pairs(savedDB.scales) do
        local rec = byName[frameName]
        if not rec then
            rec = { name = frameName, moved = false }
            byName[frameName] = rec
        end
        rec.scale = math.floor((tonumber(scale) or 1) * 100 + 0.5)
    end
    local out = {}
    for _, rec in pairs(byName) do
        out[#out + 1] = rec
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local eventFrame = CreateFrame("Frame")
function FrameDragController.safeRegisterEvent(ev)
    pcall(eventFrame.RegisterEvent, eventFrame, ev)
end

FrameDragController.safeRegisterEvent("ADDON_LOADED")
FrameDragController.safeRegisterEvent("PLAYER_LOGIN")
FrameDragController.safeRegisterEvent("PLAYER_ENTERING_WORLD")
FrameDragController.safeRegisterEvent("PLAYER_REGEN_ENABLED")
FrameDragController.safeRegisterEvent("PLAYER_REGEN_DISABLED")
FrameDragController.safeRegisterEvent("GLOBAL_MOUSE_DOWN")
FrameDragController.safeRegisterEvent("UI_SCALE_CHANGED")
FrameDragController.safeRegisterEvent("DISPLAY_SIZE_CHANGED")

local reapplyQueuedAfterCombat = false
function ns:ReapplySavedPositions()
    local savedDB = self:InitializeDatabase()
    if not savedDB.enableMove then return end
    if secureDragState ~= nil then return end
    local needsAfterCombat = false
    for frame, fdVal in pairs(self.FrameData) do
        local storage = fdVal and fdVal.storage
        local points = storage and storage.points
        if storage and not storage.disabled and not storage.isMoving and points and points.dragged and points.dragPoints
            and (not storage.frameParent or storage.detached)
            and frame.IsShown and frame:IsShown() then
            if hasInCombat() and frame:IsProtected() then
                needsAfterCombat = true
            else
                onSetPoint(frame)
            end
        end
    end
    if needsAfterCombat and not reapplyQueuedAfterCombat then
        reapplyQueuedAfterCombat = true
        self:EnqueuePostCombatCallback(function()
            reapplyQueuedAfterCombat = false
            ns:ReapplySavedPositions()
        end)
    end
end

function ns:QueueReapplySavedPositions()
    if self.reapplyPending then return end
    self.reapplyPending = true

    runNext(function()
        ns.reapplyPending = false
        ns:ReapplySavedPositions()
    end)
end

function FrameDragController.commitSpecificFixes(addOnName)
    if addOnName == "Blizzard_Collections" then
        local checkbox = _G.WardrobeTransmogFrame and _G.WardrobeTransmogFrame.ToggleSecondaryAppearanceCheckbox
        if checkbox and checkbox.Label then
            checkbox.Label:ClearAllPoints()
            checkbox.Label:SetPoint("LEFT", checkbox, "RIGHT", 2, 1)
            checkbox.Label:SetPoint("RIGHT", checkbox, "RIGHT", 160, 1)
        end
    elseif addOnName == "Blizzard_EncounterJournal" and _G.EncounterJournalTooltip then
        FrameDragController.bindFrameScript(_G.EncounterJournalTooltip, "OnHide", function()
            _G.EncounterJournalTooltip:ClearAllPoints()
        end)
    elseif addOnName == "Blizzard_Communities" and _G.CommunitiesFrame and _G.CommunitiesFrame.NotificationSettingsDialog then
        local dialog = _G.CommunitiesFrame.NotificationSettingsDialog
        dialog:ClearAllPoints()
        dialog:SetAllPoints()
    end
end

eventFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            ns:InitializeDatabase()
            ns:InitMouseWheelCaptureFrame()
            ns:ScanAllFrames()
            if ns.InitUI then
                ns:InitUI()
            end
        elseif ns.LOD_ADDON_FRAMES and ns.LOD_ADDON_FRAMES[arg1] then
            for frameName, frameData in pairs(ns.LOD_ADDON_FRAMES[arg1]) do
                if type(frameData) == "table" then
                    ns:ProcessFrameTree(frameName, frameData, nil)
                end
            end
            FrameDragController.commitSpecificFixes(arg1)
            if ns.RefreshSettingsUI then
                ns:RefreshSettingsUI()
            end
        end
    elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        ns:InitializeDatabase()
        ns:InitMouseWheelCaptureFrame()
        ns:ScanAllFrames()
        runNext(function()
            ns:ScanAllFrames()
        end)
        if event == "PLAYER_ENTERING_WORLD" then
            ns:QueueReapplySavedPositions()
        end
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        ns:QueueReapplySavedPositions()
    elseif event == "PLAYER_REGEN_DISABLED" then
        if secureDragState and secureDragState.frame and secureDragState.frame.IsProtected and secureDragState.frame:IsProtected() then
            FrameDragController.stopSecureDrag()
        end
        FrameDragController.stopSnapGuides()
        if ns.HideHoverTooltip then ns:HideHoverTooltip() end
        ns:CheckMouseWheelCapture()
    elseif event == "PLAYER_REGEN_ENABLED" then
        ns:FlushPostCombatCallbackQueue()
        ns:ScanAllFrames()
    elseif event == "GLOBAL_MOUSE_DOWN" then
        if ns.HideHoverTooltip then ns:HideHoverTooltip() end
        if not hasInCombat() then
            local now = GetTime and GetTime() or 0
            if now - (FrameDragController._lastClickScanAt or 0) >= 2.0 then
                FrameDragController._lastClickScanAt = now
                ns:ScanUnhookedStandardFrames()
            end
        end
    end
end)

if type(hooksecurefunc) == "function" and type(_G.UpdateScaleForFit) == "function" then
    hooksecurefunc("UpdateScaleForFit", function(frame)
        local fdVal = ns.FrameData[frame]
        if not fdVal or not fdVal.storage or fdVal.storage.disabled then return end
        if hasInCombat() and frame:IsProtected() then return end
        local savedDB = ns:InitializeDatabase()
        local frameName = ns:GetFrameName(frame)
        ns:SetupPointStorage(frame)
        if frameName and savedDB.scales[frameName] then
            FrameDragController.applyClampedFrameScale(frame, savedDB.scales[frameName], false, true)
        elseif frameName and ns.SessionScales[frameName] then
            FrameDragController.applyClampedFrameScale(frame, ns.SessionScales[frameName], false, true)
        end
    end)
end

FrameDragController.EnqueuePostCombatCallback = ns.EnqueuePostCombatCallback
FrameDragController.EnqueueDeferredAnchorRestore = ns.EnqueueDeferredAnchorRestore
FrameDragController.ComputeManagedFrameStatistics = ns.ComputeManagedFrameStatistics
FrameDragController.FlushPostCombatCallbackQueue = ns.FlushPostCombatCallbackQueue
FrameDragController.FlushDeferredAnchorRestoreQueue = ns.FlushDeferredAnchorRestoreQueue
