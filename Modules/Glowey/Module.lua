local ADDON, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local D = ns.GloweyData
local S = ns.GloweySync

-- The module's life: the events that change who Glowey scores for (level, spec,
-- talents, addon load), the retries while Forever Leveling BiS has no character
-- record yet, and the one printed line when either addon is missing.
local Q = {}
ns.Glowey = Q

local EVENTS = {
    "PLAYER_LOGIN",
    "PLAYER_ENTERING_WORLD",
    "PLAYER_LEVEL_UP",
    "PLAYER_TALENT_UPDATE",
    "CHARACTER_POINTS_CHANGED",
    "ACTIVE_TALENT_GROUP_CHANGED",
    "TRAIT_CONFIG_UPDATED",
    "TRAIT_CONFIG_LIST_UPDATED",
    "SPELLS_CHANGED",
    "ADDON_LOADED",
}

-- After login, at seconds: FLB only has the character's record after
-- PLAYER_LOGIN, and the first call runs after that dispatch.
local RETRY_AFTER = { 0, 1, 3, 8, 20 }
-- A restore waits for Glowey's saved variables to be there too.
local RESTORE_AFTER = { 1, 5 }
-- The level-up write lands before Glowey reads the character, but Forever
-- Leveling BiS rebuilds its own cached character (weapon setup, hit caps) on the
-- same event, in its handler or ours: ask again a moment later, at that level.
local LEVEL_FOLLOW_UP = { 0.5, 2 }

local db = nil
local eventFrame = nil
local flbListening = false
local printedMissing = false
local flbPending = false
local gloweyWatching = false
local gloweyPending = false

local function after(delay, fn)
    local timer = _G.C_Timer
    if type(timer) == "table" and type(timer.After) == "function" then
        timer.After(delay, fn)
    end
end

local function hasRecords()
    return db ~= nil and type(db.gloweySaved) == "table" and next(db.gloweySaved) ~= nil
end

-- Forever Leveling BiS's own "the answers may have changed" listener, once a
-- session; its absence only means level and spec events drive us.
local function listenFLB()
    if flbListening then
        return
    end
    local api = D.FLB()
    local listen = api and api.OnChanged or nil
    if type(listen) ~= "function" then
        return
    end
    flbListening = true
    pcall(listen, function()
        Q.FLBChanged()
    end)
end

-- Glowey's own "the answers may have changed" listener. Its options page writes
-- past its caches, so a Spec picker or Stat Weights change has to reach us here:
-- without it the page scores with what it had until the next level-up.
local function watchGlowey()
    if gloweyWatching then
        return
    end
    local api = D.Glowey()
    local watch = api and api.Watch or nil
    if type(watch) ~= "function" then
        return
    end
    gloweyWatching = true
    pcall(watch, function()
        Q.GloweyChanged()
    end)
end

local function scheduleRetries()
    for _, delay in ipairs(RETRY_AFTER) do
        after(delay, function()
            listenFLB()
            watchGlowey()
            if Q.active and db and db.on == true then
                Q.Apply()
            end
        end)
    end
end

local function scheduleRestore()
    for _, delay in ipairs(RESTORE_AFTER) do
        after(delay, function()
            if Q.active and db and db.on ~= true and hasRecords() then
                S.Restore(db)
            end
        end)
    end
end

function Q.Enable(mod)
    db = type(mod) == "table" and mod.db or nil
    Q.active = true
    if not db then
        return
    end
    if not eventFrame then
        eventFrame = CreateFrame("Frame")
        eventFrame:SetScript("OnEvent", function(_, event, arg)
            Q.Event(event, arg)
        end)
        for _, event in ipairs(EVENTS) do
            -- (An event this client does not have is skipped, never an error.)
            pcall(eventFrame.RegisterEvent, eventFrame, event)
        end
    end
    listenFLB()
    watchGlowey()
    Q.Apply(nil, true)
    if db.on == true then
        scheduleRetries()
    elseif hasRecords() then
        scheduleRestore()
    end
end

function Q.Event(event, arg1)
    if not Q.active then
        return
    end
    if event == "ADDON_LOADED" then
        if arg1 ~= "ForeverLevelingBiS" and arg1 ~= "GloweyGear" then
            return
        end
        listenFLB()
        Q.Apply(nil, true)
        return
    end
    if not db then
        return
    end
    if db.on == true then
        -- (Synchronously: the write has to land before Glowey's own ReadWho timer.)
        local atLevel = event == "PLAYER_LEVEL_UP" and tonumber(arg1) or nil
        Q.Apply(atLevel)
        if atLevel then
            for _, delay in ipairs(LEVEL_FOLLOW_UP) do
                after(delay, function()
                    if Q.active and db and db.on == true then
                        -- (No level: two dings can land inside this window, and the
                        -- later pass must write the level the player is on, not this
                        -- event's.)
                        Q.Apply()
                    end
                end)
            end
        end
    elseif hasRecords() then
        S.Restore(db)
    end
end

function Q.SettingChanged(path)
    Q.Apply(nil, path == "on")
    if db and db.on == true then
        scheduleRetries()
    elseif hasRecords() then
        scheduleRestore()
    end
end

-- Forever Leveling BiS answers may have changed: coalesce a burst into one write.
function Q.FLBChanged()
    if flbPending or not Q.active or not db or db.on ~= true then
        return
    end
    flbPending = true
    after(0.2, function()
        flbPending = false
        Q.Apply()
    end)
end

-- Glowey's answers may have changed (spec picker, weights, gear): one write.
-- Our own nudge fires this too; the next pass finds nothing to write and stops.
function Q.GloweyChanged()
    if gloweyPending or not Q.active or not db or db.on ~= true then
        return
    end
    gloweyPending = true
    after(0.2, function()
        gloweyPending = false
        Q.Apply()
    end)
end

function Q.Apply(level, force)
    if not Q.active or not db then
        return false
    end
    if db.on ~= true then
        return S.Restore(db)
    end
    if not D.Available() then
        if not printedMissing then
            printedMissing = true
            ns.Print(
                "Gear Weights: Forever Leveling BiS and Glowey's Gear are both needed. "
                    .. "The weights stay off until both load."
            )
        end
        return false
    end
    if not D.Ready() then
        return false
    end
    return S.Apply(db, level, force)
end

-- Tests only: DaylightUI keeps a registered module and has no OnDisable.
function Q.Stop()
    Q.active = false
    if eventFrame then
        for _, event in ipairs(EVENTS) do
            pcall(eventFrame.UnregisterEvent, eventFrame, event)
        end
    end
end

ns.GloweyOptions = {
    pages = {
        {
            id = "main",
            label = "Gear Weights",
            desc = "Fill Glowey's Custom weights with the numbers Forever Leveling BiS is set to. "
                .. "Off until you turn it on.",
            groups = {
                {
                    label = "Weights",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Use Forever Leveling BiS weights",
                            desc = "Off by default. Writes only Glowey's Custom table: the spec and weights Forever "
                                .. "Leveling BiS uses at your level. Needs both addons. Follows level-ups, spec "
                                .. "changes and weight changes.",
                            search = "gear weights stat weights glowey forever leveling bis custom spec",
                            disabled = function()
                                return not D.Available()
                            end,
                        },
                        {
                            type = "text",
                            label = function()
                                if S.Choice() == "CUSTOM" then
                                    return "You are on Custom now: every item scores with the numbers Forever "
                                        .. "Leveling BiS is set to."
                                end
                                return "Glowey is not on Custom. Pick Custom in Plugins, Glowey's Gear, Gear "
                                    .. "Advice to score with these numbers. Auto and the named specs keep "
                                    .. "Glowey's own weights; this module leaves them alone."
                            end,
                        },
                        {
                            type = "button",
                            label = "Resync now",
                            func = function()
                                Q.Apply(nil, true)
                            end,
                            disabled = function(get)
                                return not get("on") or not D.Available()
                            end,
                        },
                    },
                },
                {
                    label = "What each Spec picker choice gives you",
                    items = {
                        {
                            type = "text",
                            label = "Auto: Glowey's own numbers for the spec your talents say you are. This "
                                .. "module leaves them alone.",
                        },
                        {
                            type = "text",
                            label = "A named spec: Glowey's own numbers for that spec. This module leaves them "
                                .. "alone; pick one to plan an off spec.",
                        },
                        {
                            type = "text",
                            label = "Leveling: Glowey's own profile for a character with no talent points. This "
                                .. "module leaves it alone.",
                        },
                        {
                            type = "text",
                            label = "Custom: the one table this module writes. It holds Forever Leveling BiS's "
                                .. "weights for the spec Forever Leveling BiS is set to, at your level, with Based "
                                .. "On None.",
                        },
                        {
                            type = "text",
                            label = "Forever Leveling BiS's own spec setting only decides what Custom holds. The "
                                .. "other choices never change.",
                        },
                    },
                },
                {
                    label = "While this is on",
                    items = {
                        {
                            type = "text",
                            label = "In Custom, a stat Forever Leveling BiS does not weight scores 0, even a "
                                .. "number you set yourself.",
                        },
                        {
                            type = "text",
                            label = "Your Custom table from before is kept and comes back when you switch this "
                                .. "off. Auto, the named specs and Leveling are never written.",
                        },
                        {
                            type = "text",
                            label = "An edit to Custom on Glowey's Stat Weights page is overwritten at the next "
                                .. "resync. Resync now applies ours straight away.",
                        },
                        {
                            type = "text",
                            label = "If Glowey's page cannot refresh in place, one chat line asks for /reload. "
                                .. "The weights are saved either way.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_WEIGHTS, {
    plugin = ADDON,
    label = "Gear Weights",
    pageOrder = 400,
    defaults = { on = false, gloweySaved = {}, gloweyWrote = {} },
    options = ns.GloweyOptions,
    OnEnable = function(mod)
        Q.Enable(mod)
    end,
    OnSettingChanged = function(_, path)
        Q.SettingChanged(path)
    end,
})
