local ADDON, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local D = ns.ClassCodexData
local S = ns.ClassCodexSidebar
local O = ns.ClassCodexOverlay

-- The module's life: which halves are on, the events that make DaylightUI's
-- windows and ClassCodex appear, and the one printed line when ClassCodex is
-- missing.
local CC = {}
ns.ClassCodex = CC

local EVENTS = { "ADDON_LOADED", "PLAYER_ENTERING_WORLD", "TRAIT_TREE_CHANGED", "PLAYER_REGEN_ENABLED" }

local db = nil
local active = false
local eventFrame = nil
local subscribed = false
local printedMissing = false

local function subscribe()
    if subscribed then
        return
    end
    local me = ns.me
    if type(me) ~= "table" or type(me.On) ~= "function" then
        return
    end
    subscribed = true
    -- DaylightUI's own windows turn on and off after us: apply again when either
    -- of the two we stand on reports a change.
    me.On("SettingChanged", function(scope)
        if scope == "Character" or scope == "Book" then
            CC.Apply()
        end
    end)
    me.On("Login", function()
        CC.Apply()
    end)
end

function CC.Enable(mod)
    db = type(mod) == "table" and mod.db or nil
    active = true
    if not db then
        return
    end
    S.Enable(db)
    O.Enable(db)
    if not eventFrame then
        eventFrame = CreateFrame("Frame")
        eventFrame:SetScript("OnEvent", function(_, event, arg)
            CC.Event(event, arg)
        end)
        for _, event in ipairs(EVENTS) do
            eventFrame:RegisterEvent(event)
        end
    end
    subscribe()
    CC.Apply()
    -- A module enabled before DaylightUI's own Book or Character module finds no
    -- ns yet; one frame later it does.
    local timer = _G.C_Timer
    if type(timer) == "table" and type(timer.After) == "function" then
        timer.After(1, function()
            CC.Apply()
        end)
    end
end

function CC.Event(event, arg)
    if not active then
        return
    end
    if event == "ADDON_LOADED" then
        if arg == "ClassCodex" or arg == "Blizzard_PlayerSpells" then
            CC.Apply()
        end
        return
    end
    if event == "TRAIT_TREE_CHANGED" then
        -- DaylightUI's own events redraw the page, which runs our Fill hook again.
        D.Invalidate()
        return
    end
    CC.Apply()
end

function CC.SettingChanged(path)
    CC.Apply()
end

-- One place that turns each half on or off; every accessor above reads the same
-- settings, so repeat calls are harmless.
function CC.Apply()
    if not (active and db) then
        return
    end
    if not db.on then
        S.Disable()
        O.Disable()
        return
    end
    if type(_G.ClassCodex) ~= "table" then
        S.Disable()
        O.Disable()
        if not printedMissing then
            printedMissing = true
            ns.Print("ClassCodex is not installed; the Class Codex integration stays off.")
        end
        return
    end
    -- Enable is cheap and idempotent: the master switch can go off and on again
    -- without a reload, and the compendium half reads the same db.
    S.Enable(db)
    S.Apply()
    if db.compendium then
        S.HookCompendium()
        S.SkinCompendium()
    end
    -- The overlay reads db.talent on every paint: its hooks stay in as long as
    -- DaylightUI's spellbook owns the window, so the talent page's own chip can
    -- switch the marks on and off without a reload.
    if DUI.bookOwnWindow == true and ns.ModuleNS("Book") then
        O.Enable(db)
    else
        O.Disable()
    end
end

ns.ClassCodexOptions = {
    pages = {
        {
            id = "main",
            label = "Class Codex",
            desc = "ClassCodex's character panel, its talent builds and its compendium in the DaylightUI look. "
                .. "Off until you turn it on.",
            groups = {
                {
                    label = "Class Codex",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Enable Class Codex integration",
                            desc = "Off by default. Turns on the panel sidebar, the talent overlay and the "
                                .. "compendium shell below.",
                            search = "classcodex class codex integration sidebar talent overlay compendium",
                        },
                        {
                            type = "toggle",
                            key = "sidebar",
                            label = "Character panel sidebar",
                            desc = "Docks ClassCodex's panel to DaylightUI's character window and adds a "
                                .. "Class Codex tab to its header. The DaylightUI skin applied to the panel "
                                .. "remains until /reload.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "talent",
                            label = "Talent build overlay",
                            desc = "Green and red borders with the build's counters on DaylightUI's talent page, "
                                .. "plus a build picker.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "compendium",
                            label = "Compendium window shell",
                            desc = "DaylightUI's window shell for ClassCodex's standalone Compendium. It applies "
                                .. "when that window is next opened; turning it off needs a reload.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "text",
                            label = "ClassCodex must be installed. With DaylightUI's character window turned off, "
                                .. "ClassCodex keeps its own behaviour.",
                        },
                        {
                            type = "text",
                            label = "The DaylightUI skin applied to ClassCodex's panel and Compendium remains until "
                                .. "/reload.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_CLASSCODEX, {
    plugin = ADDON,
    label = "Class Codex",
    pageOrder = 200,
    defaults = {
        on = false,
        sidebar = true,
        talent = true,
        compendium = true,
        build = {},
    },
    options = ns.ClassCodexOptions,
    OnEnable = function(mod)
        CC.Enable(mod)
    end,
    OnSettingChanged = function(_, path)
        CC.SettingChanged(path)
    end,
})
