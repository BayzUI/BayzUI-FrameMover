local _, ns = ...

local type, ipairs, pairs, tonumber, pcall = type, ipairs, pairs, tonumber, pcall
local max, min, abs = math.max, math.min, math.abs

local AutoFade = ns.AutoFade or {}
ns.AutoFade = AutoFade

AutoFade.TARGETS = {
    "MainMenuBar",
    "MultiBarBottomLeft",
    "MultiBarBottomRight",
    "MultiBarRight",
    "MultiBarLeft",
    "PlayerFrame",
    "MinimapCluster",
    "BuffFrame",
    "ObjectiveTrackerFrame",
    "QuestWatchFrame",
}

local hookedFrames = setmetatable({}, { __mode = "k" })
local touchedFrames = setmetatable({}, { __mode = "k" })
local fadeTicker = nil

local function isUsableFrame(f)
    if type(f) ~= "table" then return false end
    if type(f.GetAlpha) ~= "function" or type(f.SetAlpha) ~= "function" then return false end
    if type(f.IsForbidden) == "function" then
        local ok, forb = pcall(f.IsForbidden, f)
        if not ok or forb then return false end
    end
    return true
end

local function isMouseOverFrame(f)
    if not isUsableFrame(f) then return false end
    if type(f.IsMouseOver) == "function" then
        local ok, over = pcall(f.IsMouseOver, f)
        if ok and over == true then return true end
    end
    return false
end

local function isCastingPlayer()
    if type(UnitCastingInfo) == "function" then
        local ok, name = pcall(UnitCastingInfo, "player")
        if ok and name ~= nil then return true end
    end
    if type(UnitChannelInfo) == "function" then
        local ok, name = pcall(UnitChannelInfo, "player")
        if ok and name ~= nil then return true end
    end
    return false
end

function AutoFade.GetDimAlpha()
    local db = ns.InitializeDatabase and ns:InitializeDatabase() or ns.db
    local pct = type(db) == "table" and tonumber(db.autoFadeAlpha) or 35
    if not pct or pct ~= pct then pct = 35 end
    pct = max(0, min(90, pct))
    return pct / 100
end

function AutoFade.IsEnabled()
    local db = ns.InitializeDatabase and ns:InitializeDatabase() or ns.db
    return type(db) == "table" and db.autoFadeFrames == true
end

function AutoFade.ShouldShowFull()
    if not AutoFade.IsEnabled() then return true end
    if type(InCombatLockdown) == "function" and InCombatLockdown() then return true end
    if type(UnitAffectingCombat) == "function" then
        local ok, combat = pcall(UnitAffectingCombat, "player")
        if ok and combat == true then return true end
    end
    local db = ns.InitializeDatabase and ns:InitializeDatabase() or ns.db
    if type(db) ~= "table" or db.autoFadeKeepTarget ~= false then
        if type(UnitExists) == "function" then
            local ok, hasTarget = pcall(UnitExists, "target")
            if ok and hasTarget == true then return true end
        end
        if isCastingPlayer() then return true end
    end
    return false
end

local function stopTicker()
    if fadeTicker and fadeTicker.Cancel then pcall(fadeTicker.Cancel, fadeTicker) end
    fadeTicker = nil
end

local function hookHover(f)
    if hookedFrames[f] or type(f.HookScript) ~= "function" then return end
    hookedFrames[f] = true
    pcall(f.HookScript, f, "OnEnter", function() AutoFade.Update(true) end)
    pcall(f.HookScript, f, "OnLeave", function() AutoFade.Update(false) end)
end

function AutoFade.DesiredAlpha(f)
    if AutoFade.ShouldShowFull() or isMouseOverFrame(f) then
        return 1.0
    end
    return AutoFade.GetDimAlpha()
end

function AutoFade.RestoreAll()
    stopTicker()
    for _, name in ipairs(AutoFade.TARGETS) do
        local f = rawget(_G, name)
        if isUsableFrame(f) and touchedFrames[f] then
            pcall(f.SetAlpha, f, 1.0)
            touchedFrames[f] = nil
        end
    end
    for f in pairs(touchedFrames) do
        if isUsableFrame(f) then pcall(f.SetAlpha, f, 1.0) end
        touchedFrames[f] = nil
    end
end

local function stepFrames(immediate)
    if not AutoFade.IsEnabled() then
        AutoFade.RestoreAll()
        return false
    end
    local stillMoving = false
    for _, name in ipairs(AutoFade.TARGETS) do
        local f = rawget(_G, name)
        if isUsableFrame(f) then
            hookHover(f)
            local want = AutoFade.DesiredAlpha(f)
            local okA, cur = pcall(f.GetAlpha, f)
            cur = (okA and type(cur) == "number") and cur or 1.0
            if want < 0.999 then touchedFrames[f] = true end
            if immediate or abs(want - cur) <= 0.04 then
                if abs(want - cur) > 0.001 then
                    pcall(f.SetAlpha, f, want)
                end
            else
                local delta = (want > cur) and 0.18 or -0.09
                local nextA = cur + delta
                if (delta > 0 and nextA > want) or (delta < 0 and nextA < want) then nextA = want end
                pcall(f.SetAlpha, f, nextA)
                stillMoving = true
            end
        end
    end
    return stillMoving
end

function AutoFade.Update(immediate)
    if not AutoFade.IsEnabled() then
        AutoFade.RestoreAll()
        return
    end
    local moving = stepFrames(immediate == true)
    if moving and not fadeTicker and C_Timer and C_Timer.NewTicker then
        fadeTicker = C_Timer.NewTicker(0.05, function()
            if not stepFrames(false) then stopTicker() end
        end)
    elseif not moving then
        stopTicker()
    end
end

local ef = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
if ef then
    for _, ev in ipairs({
        "PLAYER_ENTERING_WORLD",
        "PLAYER_REGEN_DISABLED",
        "PLAYER_REGEN_ENABLED",
        "PLAYER_TARGET_CHANGED",
    }) do
        pcall(ef.RegisterEvent, ef, ev)
    end
    if type(ef.RegisterUnitEvent) == "function" then
        pcall(ef.RegisterUnitEvent, ef, "UNIT_SPELLCAST_START", "player")
        pcall(ef.RegisterUnitEvent, ef, "UNIT_SPELLCAST_STOP", "player")
        pcall(ef.RegisterUnitEvent, ef, "UNIT_SPELLCAST_CHANNEL_START", "player")
        pcall(ef.RegisterUnitEvent, ef, "UNIT_SPELLCAST_CHANNEL_STOP", "player")
    end
    ef:SetScript("OnEvent", function(_, ev)
        if not AutoFade.IsEnabled() then return end
        local snap = (ev == "PLAYER_REGEN_DISABLED" or ev == "PLAYER_TARGET_CHANGED"
            or ev == "UNIT_SPELLCAST_START" or ev == "UNIT_SPELLCAST_CHANNEL_START")
        AutoFade.Update(snap)
    end)
end

ns.UpdateAutoFade = AutoFade.Update
ns.RestoreAutoFade = AutoFade.RestoreAll
