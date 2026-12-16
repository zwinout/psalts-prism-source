local _, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local API = ns.API
local D = ns.TooltipsData

-- The module's life: one handler handed to DaylightUI, and the print-once line
-- if DaylightUI will not take it.
local T = {}
ns.Tooltips = T

local db = nil
local handle = nil
local printed = false

local function refuse()
    if printed then
        return
    end
    printed = true
    ns.Print("DaylightUI would not take the spell tooltip lines; spell efficiency stays off.")
end

-- DaylightUI calls this for each spell tooltip it draws, after its own lines.
-- Everything here is read on every call, so the sub-toggles need no
-- re-registration.
local function handler(lines, data)
    if not db or db.on ~= true then
        return
    end
    if type(lines) ~= "table" or type(lines.Tiles) ~= "function" then
        return
    end
    local id = type(data) == "table" and data.spellID or nil
    local stats = D.Stats(id)
    if not stats then
        return
    end
    local colors = {}
    local ok, palette = pcall(API.Colors)
    if ok and type(palette) == "table" then
        colors = palette
    end
    local tiles = {}
    local function push(text, label, color)
        if text == nil then
            return
        end
        tiles[#tiles + 1] = { text, label, color }
    end
    if db.damage ~= false then
        push(D.PerSecond(stats.dps), "DPS", colors.DAMAGE)
        push(D.PerMana(stats.dpm), "DPM", colors.DAMAGE)
    end
    if db.healing ~= false then
        push(D.PerSecond(stats.hps), "HPS", colors.GOOD)
        push(D.PerMana(stats.hpm), "HPM", colors.GOOD)
    end
    if #tiles == 0 then
        return
    end
    lines.Tiles(tiles)
end

local function apply()
    local want = db ~= nil and db.on == true
    if want then
        if handle ~= nil then
            return
        end
        local me = ns.me
        local add = type(me) == "table" and me.AddTooltipLines or nil
        if type(add) ~= "function" then
            refuse()
            return
        end
        local ok, taken = pcall(add, "spell", handler)
        if not ok or taken == nil then
            refuse()
            return
        end
        handle = taken
        return
    end
    if handle ~= nil then
        pcall(API.Off, handle)
        handle = nil
    end
end

function T.Enable(mod)
    db = mod.db
    apply()
end

function T.SettingChanged()
    apply()
end

ns.TooltipsOptions = {
    pages = {
        {
            id = "main",
            label = "Spell tooltips",
            desc = "DPS, HPS, damage per mana and healing per mana on spell tooltips, in DaylightUI's look. "
                .. "Off until you turn it on.",
            groups = {
                {
                    label = "Spell efficiency",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Enable spell efficiency",
                            desc = "Off by default. Adds DPS, HPS, DPM and HPM under a spell's description.",
                            search = "spell tooltips tooltip efficiency dps dpm hps hpm damage healing",
                        },
                        {
                            type = "toggle",
                            key = "damage",
                            label = "Damage spells",
                            desc = "DPS and damage per mana.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "healing",
                            label = "Healing spells",
                            desc = "HPS and healing per mana.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "text",
                            label = "The numbers come from the spell's own description: its cast time, its "
                                .. "effect's duration, or, for an instant, the hasted global cooldown (1.5 sec, never "
                                .. "under 0.75), and the mana cost the tooltip shows. Cooldowns are not counted.",
                        },
                        {
                            type = "text",
                            label = "Shows in DaylightUI's rich and simple spell tooltips. A spell whose "
                                .. "description has no usable numbers shows no tiles.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_TOOLTIPS, {
    plugin = ns.ADDON,
    label = "Tooltips",
    pageOrder = 800,
    defaults = { on = false, damage = true, healing = true },
    options = ns.TooltipsOptions,
    OnEnable = function(mod)
        T.Enable(mod)
    end,
    OnSettingChanged = function()
        T.SettingChanged()
    end,
})
