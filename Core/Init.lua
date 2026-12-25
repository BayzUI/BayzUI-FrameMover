local ADDON_NAME, ns = ...
local type, pairs, ipairs, tonumber, tostring, select, pcall = type, pairs, ipairs, tonumber, tostring, select, pcall

local CoreBootstrap = ns.CoreBootstrap or {}
ns.CoreBootstrap = CoreBootstrap
function CoreBootstrap.hasInCombat()
    return InCombatLockdown and InCombatLockdown()
end

function CoreBootstrap.hasFrameObject(val)
    return type(val) == "table" and type(val.IsObjectType) == "function" and val:IsObjectType("Frame")
end

function CoreBootstrap.runNext(fn)
    if type(RunNextFrame) == "function" then
        RunNextFrame(fn)
    elseif C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0, fn)
    else
        fn()
    end
end

local function isUsableFrame(frame)
    if type(frame) ~= "table" then return false end
    if frame.IsForbidden then
        local ok, forbidden = pcall(frame.IsForbidden, frame)
        if not ok or forbidden then return false end
    end
    return true
end

function CoreBootstrap.resolveMouseFocusList()
    local foci
    if type(GetMouseFoci) == "function" then
        foci = GetMouseFoci()
    elseif type(GetMouseFocus) == "function" then
        local windowFrame = GetMouseFocus()
        foci = windowFrame and { windowFrame } or {}
    end
    local out = {}
    for index, frame in ipairs(foci or {}) do
        if isUsableFrame(frame) then
            out[#out + 1] = frame
        elseif index == 1 then

            return out
        end
    end
    return out
end

function CoreBootstrap.untaintedSetNil(tbl, key)
    if TextureLoadingGroupMixin and TextureLoadingGroupMixin.RemoveTexture then
        TextureLoadingGroupMixin.RemoveTexture({ textures = tbl }, key)
    else
        tbl[key] = nil
    end
end

function CoreBootstrap.returnFalse()
    return false
end

-- First install only: accounts that already have saved settings keep theirs (db.firstLayout marks the new ones).
local FIRST_PLACES = {
    QuestFrame = { "TOPLEFT", 532, -94 },
    TradeFrame = { "CENTER", -373, 139.5 },
    ProfessionsFrame = { "CENTER", 0, 96.5 },
    LegacySystemFrame = { "LEFT", 60, 100 },
    SettingsPanel = { "CENTER", -339.5, 66 },
    WorldMapFrame = { "TOP", -339.5, -75 },
    PlayerSpellsFrame = { "CENTER", -199.5, 0 },
    MerchantFrame = { "TOP", -223, -141 },
    LootFrame = { "CENTER", 97, -40.5 },
    LFGParentFrame = { "CENTER", -512, 62 },
    MacroFrame = { "TOP", 180, -134 },
    ChatConfigFrame = { "CENTER", -70, 97 },
    AuctionHouseFrame = { "TOPLEFT", 307, -105 },
    GossipFrame = { "TOP", -294, -75 },
    BankFrame = { "TOP", 0, -34 },
    CharacterFrame = { "CENTER", -197.5, 63.5 },
    ChannelFrame = { "TOPLEFT", 129, -108 },
    CommunitiesFrame = { "TOPLEFT", 418, -121 },
    MailFrame = { "CENTER", -143, 123.5 },
    CollectionsJournal = { "LEFT", 16, 85.5 },
    GameMenuFrame = { "RIGHT", -492, 0 },
    SocialUIFrame = { "CENTER", -418, 26 },
}

local function firstPositions()
    local out = {}
    local w = UIParent and tonumber(UIParent:GetWidth()) or 0
    local h = UIParent and tonumber(UIParent:GetHeight()) or 0
    if (w > 0 and w < 1600) or (h > 0 and h < 860) then return out end  -- small screens: the game's own places stay
    for name, place in pairs(FIRST_PLACES) do
        out[name] = {
            dragged = true,
            dragPoints = { {
                anchorPoint = place[1], relativePoint = place[1],
                relativeFrame = "BayzUI_FrameMover_FakeUIParent", offX = place[2], offY = place[3],
            } },
        }
    end
    return out
end

function ns:InitializeDatabase()
    if self.db and self.db == _G.BayzUI_FrameMoverDB and type(self.db.positions) == "table" and type(self.db.scales) == "table" then
        return self.db
    end
    if type(_G.BayzUI_FrameMoverDB) ~= "table" then
        _G.BayzUI_FrameMoverDB = { firstLayout = 1, positions = firstPositions() }
    end
    local savedDB = _G.BayzUI_FrameMoverDB
    for entryKey, entryValue in pairs(self.DEFAULTS) do
        if savedDB[entryKey] == nil then
            if type(entryValue) == "table" then
                savedDB[entryKey] = {}
            else
                savedDB[entryKey] = entryValue
            end
        end
    end
    if type(savedDB.positions) ~= "table" then savedDB.positions = {} end
    if type(savedDB.scales) ~= "table" then savedDB.scales = {} end
    if savedDB.lang == "auto" or savedDB.lang == "" then savedDB.lang = "Auto" end

    for entryKey, entryValue in pairs(savedDB.positions) do
        if type(entryValue) ~= "table" then
            savedDB.positions[entryKey] = nil
        elseif type(entryValue[1]) == "table" and not entryValue.dragPoints then
            savedDB.positions[entryKey] = { dragPoints = entryValue, dragged = true }
        end

        if type(entryValue) == "table" and type(entryValue.detachPoints) == "table" then
            for _, pt in ipairs(entryValue.detachPoints) do
                if type(pt) == "table" and pt.relativeFrame ~= nil and type(pt.relativeFrame) ~= "string" then
                    pt.relativeFrame = (type(pt.relativeFrameName) == "string") and pt.relativeFrameName or nil
                    pt.hasRelative = true
                end
            end
        end
    end

    self.db = savedDB
    return savedDB
end

function ns:PrintMsg(msg)
    if not msg or msg == "" then return end
    local prefix = "|cff7aa2f7[BayzUI-FrameMover]|r "
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(prefix .. tostring(msg))
    else
        print(prefix .. tostring(msg))
    end
end

function ns:GetFrameFromName(frameName)
    if not frameName or frameName == "" then return nil end
    if self.FrameRegistry[frameName] then
        return self.FrameRegistry[frameName]
    end
    local currentState = _G
    for part in string.gmatch(frameName, "([^.]+)") do
        if type(currentState) ~= "table" or not currentState[part] then
            return nil
        end
        currentState = currentState[part]
    end
    if CoreBootstrap.hasFrameObject(currentState) then
        return currentState
    end
    return nil
end

function ns:GetFrameName(frame)
    local fdVal = frame and self.FrameData[frame]
    return fdVal and fdVal.storage and fdVal.storage.frameName
end

function ns:GetRootFrame(frame)
    local currentState = frame
    while currentState and self.FrameData[currentState] and self.FrameData[currentState].storage do
        local stateEntry = self.FrameData[currentState].storage
        if stateEntry.detached or not stateEntry.frameParent then
            return currentState
        end
        currentState = stateEntry.frameParent
    end
    return currentState or frame
end

function ns:SetupPointStorage(frame)
    local frameName = self:GetFrameName(frame)
    if not frameName then return false end
    local fdVal = self.FrameData[frame]
    if not fdVal or not fdVal.storage then return false end

    local savedDB = self:InitializeDatabase()
    if savedDB.savePositions == false then
        local points = fdVal.storage.points
        if not points then
            fdVal.storage.points = {}
        elseif savedDB.positions and points == savedDB.positions[frameName] then

            fdVal.storage.points = CopyTable and CopyTable(points) or points
        end
        return true
    end

    if fdVal.storage.points and fdVal.storage.points == savedDB.positions[frameName] then
        return true
    end
    if type(fdVal.storage.points) == "table" and (fdVal.storage.points.dragged or fdVal.storage.points.startPoints or fdVal.storage.points.detachPoints) then
        savedDB.positions[frameName] = fdVal.storage.points
    else
        if type(savedDB.positions[frameName]) ~= "table" then
            savedDB.positions[frameName] = {}
        end
        fdVal.storage.points = savedDB.positions[frameName]
    end

    if fdVal.storage.points.detachPoints then
        local relName = fdVal.storage.points.detachPoints[1] and fdVal.storage.points.detachPoints[1].relativeFrameName
        local relFrame = relName and self:GetFrameFromName(relName)
        if relFrame then
            fdVal.storage.detached = true
        else
            wipe(fdVal.storage.points)
        end
    end
    return true
end

ns.IsInCombatLockdownState = CoreBootstrap.hasInCombat
ns.IsValidUIFrameObject = CoreBootstrap.hasFrameObject
ns.RunOnNextFrameTick = CoreBootstrap.runNext
ns.CollectHoveredFrameStack = CoreBootstrap.resolveMouseFocusList
ns.ClearTableKeyUntainted = CoreBootstrap.untaintedSetNil
ns.AlwaysReturnFalse = CoreBootstrap.returnFalse

CoreBootstrap.InitializeDatabase = ns.InitializeDatabase
CoreBootstrap.CollectHoveredFrameStack = ns.CollectHoveredFrameStack
CoreBootstrap.IsValidUIFrameObject = ns.IsValidUIFrameObject
CoreBootstrap.IsInCombatLockdownState = ns.IsInCombatLockdownState
CoreBootstrap.AlwaysReturnFalse = ns.AlwaysReturnFalse
CoreBootstrap.RunOnNextFrameTick = ns.RunOnNextFrameTick
CoreBootstrap.ClearTableKeyUntainted = ns.ClearTableKeyUntainted
