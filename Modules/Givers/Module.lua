local _, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local API = ns.API
local D = ns.GiversData

-- The module's life: one handler on unit tooltips, one event frame for the
-- modifier refill, DaylightUI's own Questie quest list held off while we draw,
-- and the print-once lines when QuestieDB's quest data or DaylightUI's
-- tooltip lines are not there.
local M = {}
ns.Givers = M

local db = nil
local handle = nil
local override = nil
local eventFrame = nil
local hover = nil
local printedData = false
local printedHandle = false

local function refuseData()
    if printedData then
        return
    end
    printedData = true
    ns.Print("QuestieDB's quest data is missing or unreadable; quest giver tooltips stay off.")
end

local function refuseHandle()
    if printedHandle then
        return
    end
    printedHandle = true
    ns.Print("DaylightUI would not take the unit tooltip lines; quest giver tooltips stay off.")
end

local function palette()
    local colors = {}
    local ok, list = pcall(API.Colors)
    if ok and type(list) == "table" then
        colors = list
    end
    local function pick(key, fallback)
        local color = colors[key]
        if type(color) == "table" and type(color[1]) == "number" then
            return color
        end
        return fallback
    end
    local accent
    local gotAccent, r, g, b = pcall(API.Accent)
    if gotAccent and type(r) == "number" and type(g) == "number" and type(b) == "number" then
        accent = { r, g, b }
    end
    return {
        text = pick("TEXT", { 0.949, 0.933, 0.902 }),
        value = pick("VALUE", { 1, 1, 1 }),
        label = pick("LABEL", { 0.76, 0.71, 0.62 }),
        good = pick("GOOD", { 0.55, 0.85, 0.55 }),
        warn = pick("WARN", { 0.95, 0.72, 0.32 }),
        bad = pick("BAD", { 0.93, 0.36, 0.30 }),
        money = pick("MONEY", { 1, 0.82, 0 }),
        accent = accent or pick("LABEL", { 0.76, 0.71, 0.62 }),
    }
end

local function hexColor(color)
    local function byte(value)
        value = type(value) == "number" and value or 1
        if value < 0 then
            value = 0
        elseif value > 1 then
            value = 1
        end
        return string.format("%02x", math.floor(value * 255 + 0.5))
    end
    return byte(color and color[1]) .. byte(color and color[2]) .. byte(color and color[3])
end

local function tint(color, text)
    return "|cff" .. hexColor(color) .. tostring(text) .. "|r"
end

local function levelText(level, requiredLevel)
    local hasLevel = type(level) == "number" and level > 0
    local hasRequired = type(requiredLevel) == "number" and requiredLevel > 0
    if hasLevel and hasRequired then
        return tostring(level) .. " (minimum " .. tostring(requiredLevel) .. ")"
    end
    if hasLevel then
        return tostring(level)
    end
    if hasRequired then
        return "minimum " .. tostring(requiredLevel)
    end
    return nil
end

local function recordText(record, p)
    local suffix = record.level > 0 and (" (" .. tostring(record.level) .. ")") or ""
    local body = tint(record.color or p.value, record.name .. suffix)
    if record.kind == "?" then
        return tint(p.good, "?") .. " " .. body .. " " .. tint(p.good, "- ready")
    end
    if record.kind == "~" then
        return tint(p.warn, "~") .. " " .. body .. " " .. tint(p.warn, "- in progress")
    end
    return tint(p.money, "!") .. " " .. body
end

local function rewardColor(p, reward)
    if reward.kind == "money" then
        return p.money
    end
    if reward.kind == "reputation" then
        if type(reward.amount) == "number" and reward.amount < 0 then
            return p.bad
        end
        return p.good
    end
    return p.value
end

local function renderRecords(lines, records, expanded, p)
    local shown = math.min(#records, D.SHOWN)
    for i = 1, shown do
        local record = records[i]
        lines.Text(recordText(record, p), record.color)
    end
    if #records > D.SHOWN then
        lines.Text("And " .. tostring(#records - D.SHOWN) .. " more", p.label)
    end
    if not expanded then
        return
    end
    for i = 1, shown do
        local record = records[i]
        local details = D.Details(record.id)
        local entries = {}
        if type(details) == "table" then
            local level = levelText(details.level, details.requiredLevel)
            if level then
                entries[#entries + 1] = { label = "Level", text = level, color = record.color }
            end
            for _, objective in ipairs(details.objectives or {}) do
                entries[#entries + 1] = {
                    text = tint(p.accent, "Objective:") .. " " .. tint(p.text, objective),
                }
            end
            local rewardOrder, rewardParts = {}, {}
            for _, reward in ipairs(details.rewards or {}) do
                local label = reward.label
                local parts = rewardParts[label]
                if not parts then
                    parts = {}
                    rewardParts[label] = parts
                    rewardOrder[#rewardOrder + 1] = label
                end
                parts[#parts + 1] = { text = reward.text, color = rewardColor(p, reward) }
            end
            for _, label in ipairs(rewardOrder) do
                local parts = rewardParts[label]
                entries[#entries + 1] = {
                    text = tint(p.accent, label .. ":") .. " " .. tint(parts[1].color, parts[1].text),
                }
                for j = 2, #parts do
                    entries[#entries + 1] = { text = "  " .. parts[j].text, color = parts[j].color }
                end
            end
        end
        if #entries > 0 then
            if type(lines.Gap) == "function" then
                lines.Gap()
            end
            if type(lines.Section) == "function" then
                lines.Section(record.name)
            end
            for _, entry in ipairs(entries) do
                if entry.label and type(lines.Row) == "function" then
                    lines.Row(entry.label, entry.text, entry.color)
                elseif entry.label then
                    lines.Text(tint(p.accent, entry.label .. ":") .. " " .. tint(entry.color, entry.text))
                else
                    lines.Text(entry.text, entry.color)
                end
            end
        end
    end
end

local function handler(lines, data)
    hover = nil
    if not db or db.on ~= true then
        return
    end
    if type(lines) ~= "table" or type(lines.Text) ~= "function" then
        return
    end
    local drops = ns.DropsData
    local npcOf = type(drops) == "table" and drops.Npc or nil
    if type(npcOf) ~= "function" then
        return
    end
    local unit = type(data) == "table" and data.unit or nil
    local okNpc, npc = pcall(npcOf, unit)
    if not okNpc or type(npc) ~= "number" or ns.IsSecret(npc) then
        return
    end
    local records = D.Quests(npc)
    if type(records) ~= "table" or #records == 0 then
        return
    end
    local key = D.ModifierKey(db.modifier)
    local expanded = D.ModifierDown(key)
    hover = { unit = unit, npc = npc, expanded = expanded }
    local p = palette()

    if type(lines.Section) == "function" then
        lines.Section("Quests")
    end
    renderRecords(lines, records, expanded, p)
    if not expanded and type(lines.Hint) == "function" then
        lines.Hint("Hold " .. D.LABELS[key] .. " for details")
    end
end

local function onModifier()
    if not db or db.on ~= true or not hover then
        return
    end
    local tip = GameTooltip
    if type(tip) ~= "table" then
        return
    end
    local shownFn = tip.IsShown
    if type(shownFn) ~= "function" then
        return
    end
    local okShown, shown = pcall(shownFn, tip)
    if not okShown or shown ~= true then
        return
    end
    local getUnit = tip.GetUnit
    if type(getUnit) ~= "function" then
        return
    end
    -- GameTooltip:GetUnit() returns name, unit token, guid.
    local okUnit, _, unit = pcall(getUnit, tip)
    if not okUnit or type(unit) ~= "string" or ns.IsSecret(unit) or unit ~= hover.unit then
        return
    end
    local drops = ns.DropsData
    local npcOf = type(drops) == "table" and drops.Npc or nil
    if type(npcOf) ~= "function" then
        return
    end
    local okNpc, npc = pcall(npcOf, hover.unit)
    if not okNpc or npc ~= hover.npc then
        return
    end
    local down = D.ModifierDown(D.ModifierKey(db.modifier))
    if down == hover.expanded then
        return
    end
    local setUnit = tip.SetUnit
    if type(setUnit) ~= "function" then
        return
    end
    pcall(setUnit, tip, hover.unit)
end

local function watch(on)
    if on then
        if eventFrame then
            return
        end
        eventFrame = CreateFrame("Frame")
        pcall(eventFrame.RegisterEvent, eventFrame, "MODIFIER_STATE_CHANGED")
        eventFrame:SetScript("OnEvent", onModifier)
        return
    end
    if not eventFrame then
        return
    end
    pcall(eventFrame.UnregisterEvent, eventFrame, "MODIFIER_STATE_CHANGED")
    eventFrame = nil
end

local function dropHandle()
    if handle == nil then
        return
    end
    pcall(API.Off, handle)
    handle = nil
end

local function dropOverride()
    if override == nil then
        return
    end
    pcall(API.Off, override)
    override = nil
end

local function stop()
    dropHandle()
    dropOverride()
    watch(false)
    hover = nil
end

local function holdOverride()
    if override ~= nil then
        return
    end
    local me = ns.me
    local over = type(me) == "table" and me.Override or nil
    if type(over) ~= "function" then
        return
    end
    local ok, held = pcall(over, "Quests", "mapQuests.tooltip", false)
    if ok and held ~= nil then
        override = held
    end
end

local function apply()
    local want = db ~= nil and db.on == true
    if not want then
        stop()
        return
    end
    if not D.Available() then
        refuseData()
        stop()
        return
    end
    if handle == nil then
        local me = ns.me
        local add = type(me) == "table" and me.AddTooltipLines or nil
        if type(add) ~= "function" then
            refuseHandle()
            stop()
            return
        end
        local ok, taken = pcall(add, "unit", handler)
        if not ok or taken == nil then
            refuseHandle()
            stop()
            return
        end
        handle = taken
    end
    watch(true)
    holdOverride()
end

function M.Enable(mod)
    db = type(mod) == "table" and mod.db or nil
    apply()
end

function M.SettingChanged()
    apply()
end

ns.GiversOptions = {
    pages = {
        {
            id = "main",
            label = "Quest givers",
            desc = "Quests an NPC gives or takes on its DaylightUI unit tooltip. Off until you turn it on.",
            groups = {
                {
                    label = "Quest giver tooltips",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Show quests on quest giver tooltips",
                            desc = "Lists available quests and ready or in-progress turn-ins on a quest giver's "
                                .. "unit tooltip, in the difficulty color. Hold the details modifier for "
                                .. "objectives and rewards.",
                            search = "quest givers npc tooltip questie questiedb turn-in difficulty",
                            disabled = function()
                                return not D.Available()
                            end,
                        },
                        {
                            type = "dropdown",
                            key = "modifier",
                            label = "Details modifier",
                            desc = "Hold this key while hovering to expand each quest's level, objectives and "
                                .. "rewards.",
                            values = { shift = "Shift", ctrl = "Ctrl", alt = "Alt" },
                            order = { "shift", "ctrl", "alt" },
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "text",
                            label = "Needs QuestieDB. QuestChain or BtWQuests adds money and item rewards when "
                                .. "installed; quest descriptions are not available from them.",
                        },
                        {
                            type = "text",
                            label = "While this is on, DaylightUI's own Quests in NPC tooltips list is hidden so "
                                .. "the two lists do not stack.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_GIVERS, {
    plugin = ns.ADDON,
    label = "Quest givers",
    pageOrder = 700,
    defaults = { on = false, modifier = "shift" },
    options = ns.GiversOptions,
    OnEnable = function(mod)
        M.Enable(mod)
    end,
    OnSettingChanged = function()
        M.SettingChanged()
    end,
})
