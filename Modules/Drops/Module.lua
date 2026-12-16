local _, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local API = ns.API
local D = ns.DropsData

-- The module's life: one wrap of DaylightUI's rich-card chance lookup, one
-- handler on creature tooltips, an event frame that only forgets the active
-- item list, and the print-once lines when QuestieDB's data or DaylightUI's
-- tooltip lines are not there.
local M = {}
ns.Drops = M

local EVENTS = {
    "QUEST_LOG_UPDATE",
    "QUEST_ACCEPTED",
    "QUEST_REMOVED",
    "QUEST_TURNED_IN",
    "PLAYER_ENTERING_WORLD",
}

local db = nil
local handle = nil
-- DaylightUI's rich card hook on ns.RichForeign.Chance; nil when it could not
-- be installed, which leaves the simple `Quest drops` section as the only path.
local inlineHook = nil
local eventFrame = nil
local printedData = false
local printedHandle = false

local function refuseData()
    if printedData then
        return
    end
    printedData = true
    ns.Print("QuestieDB's drop data is missing or unreadable; drop rates stay off.")
end

local function refuseHandle()
    if printedHandle then
        return
    end
    printedHandle = true
    ns.Print("DaylightUI would not take the creature tooltip lines; drop rates stay off.")
end

-- DaylightUI calls this for each creature tooltip it draws, after its own
-- lines. A quest log change only forgets the item list; the next call rebuilds
-- it, so nothing is read while no tooltip is shown.
local function handler(lines, data)
    if not db or db.on ~= true then
        return
    end
    -- The rich card already carries each objective; the wrap marks those rows.
    local style = type(data) == "table" and data.style or nil
    if inlineHook ~= nil and style == "rich" then
        return
    end
    if type(lines) ~= "table" or type(lines.Row) ~= "function" then
        return
    end
    local unit = type(data) == "table" and data.unit or nil
    local npc = D.Npc(unit)
    if not npc then
        return
    end
    local rows = D.Rows(npc)
    if not rows then
        return
    end
    if type(lines.Section) == "function" then
        lines.Section("Quest drops")
    end
    for _, row in ipairs(rows) do
        lines.Row(row.name, row.text)
    end
end

local function watch(on)
    if on then
        if eventFrame then
            return
        end
        eventFrame = CreateFrame("Frame")
        for _, event in ipairs(EVENTS) do
            -- (An event this client does not have is skipped, never an error.)
            pcall(eventFrame.RegisterEvent, eventFrame, event)
        end
        eventFrame:SetScript("OnEvent", function()
            D.InvalidateActive()
        end)
        return
    end
    if not eventFrame then
        return
    end
    for _, event in ipairs(EVENTS) do
        pcall(eventFrame.UnregisterEvent, eventFrame, event)
    end
    eventFrame = nil
end

-- DaylightUI's rich card asks RichForeign.Chance for an objective's chance
-- before its own; wrapping it puts our rate after the item name on the row the
-- card already draws. Everything is resolved per call, so the modules may load
-- in any order and a missing one only means no inline rate.
local function inlineTargets()
    local get = DUI.GetModule
    if type(get) ~= "function" then
        return nil
    end
    local ok, mod = pcall(get, DUI, "Tooltip")
    local parts = ok and type(mod) == "table" and mod.ns or nil
    local foreign = type(parts) == "table" and parts.RichForeign or nil
    local read = type(parts) == "table" and parts.RichRead or nil
    if type(foreign) ~= "table" or type(foreign.Chance) ~= "function" then
        return nil
    end
    if type(read) ~= "table" or type(read.Unit) ~= "function" then
        return nil
    end
    return foreign, read
end

local function inlineChance(original, read, p, quest, name)
    local found = original(p, quest, name)
    if found ~= nil then
        return found
    end
    if type(name) ~= "string" or ns.IsSecret(name) then
        return nil
    end
    local tip = type(p) == "table" and p.tip or nil
    local unit = type(tip) == "table" and read.Unit(tip) or nil
    local npc = D.Npc(unit)
    if not npc then
        return nil
    end
    local rates = D.Rates(npc)
    return rates and rates[name:lower()] or nil
end

local function dropInline()
    local hook = inlineHook
    inlineHook = nil
    local me = ns.me
    if hook ~= nil and type(me) == "table" and type(me.Unhook) == "function" then
        pcall(me.Unhook, hook)
    end
end

local function installInline()
    if inlineHook ~= nil then
        return true
    end
    local foreign, read = inlineTargets()
    if foreign == nil then
        return false
    end
    local me = ns.me
    if type(me) ~= "table" or type(me.Wrap) ~= "function" then
        return false
    end
    local wrapped = me.Wrap(foreign, "Chance", function(original, p, quest, name)
        return inlineChance(original, read, p, quest, name)
    end)
    if type(wrapped) ~= "table" then
        return false
    end
    inlineHook = wrapped
    return true
end

local function dropHandle()
    if handle == nil then
        return
    end
    pcall(API.Off, handle)
    handle = nil
end

local function stop()
    watch(false)
    dropInline()
    dropHandle()
end

local function apply()
    local want = db ~= nil and db.on == true
    if not want then
        stop()
        return
    end
    if not D.Tables() then
        refuseData()
        stop()
        return
    end
    watch(true)
    -- Retried on every apply: DaylightUI's Tooltip module may load later.
    installInline()
    if handle ~= nil then
        return
    end
    local me = ns.me
    local add = type(me) == "table" and me.AddTooltipLines or nil
    if type(add) ~= "function" then
        -- An installed inline hook still marks the rich card, so the simple
        -- style alone is what is missing then.
        if inlineHook == nil then
            refuseHandle()
        end
        return
    end
    local ok, taken = pcall(add, "unit", handler)
    if not ok or taken == nil then
        if inlineHook == nil then
            refuseHandle()
        end
        return
    end
    handle = taken
end

function M.Enable(mod)
    db = type(mod) == "table" and mod.db or nil
    apply()
end

function M.SettingChanged()
    apply()
end

ns.DropsOptions = {
    pages = {
        {
            id = "main",
            label = "Drop rates",
            desc = "Quest item drop rates on creature tooltips, in DaylightUI's look. Off until you turn it on.",
            groups = {
                {
                    label = "Creature tooltips",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Show quest item drop rates",
                            desc = "Adds the drop rate of each quest item this creature drops for a quest in your log "
                                .. "after its name on DaylightUI's rich creature card. The simple tooltip style "
                                .. "keeps a Quest drops section, up to three, highest chance first.",
                            search = "drop rates drops questie questiedb item chance creature tooltip",
                            disabled = function()
                                return not D.Available()
                            end,
                        },
                        {
                            type = "text",
                            label = "Needs QuestieDB. Rates follow Questie's order: a manual correction, then "
                                .. "CMaNGOS, then Wowhead. QuestieDB's drop tables cover quest items.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_DROPS, {
    plugin = ns.ADDON,
    label = "Drop rates",
    pageOrder = 300,
    defaults = { on = false },
    options = ns.DropsOptions,
    OnEnable = function(mod)
        M.Enable(mod)
    end,
    OnSettingChanged = function()
        M.SettingChanged()
    end,
})
