local _, ns = ...

-- QuestieDB's quest item drop tables, read through the library QuestieDB
-- publishes. Rates follow Questie's own order (a manual correction, then
-- CMaNGOS, then Wowhead), so a number here matches what Questie would show.
-- No frames here and no writes: no QuestieDB, no rows, never an error.
local D = {}
ns.DropsData = D

-- How many rows the simple tooltip style's `Quest drops` section gets, highest
-- chances first. The rich card marks each objective it already shows instead.
D.SHOWN = 3

-- The library is asked for the contract this addon was written against:
-- 6 (Support.Get and Enum.dropCorrectionKeys). A refused contract returns
-- nil and prints its own reason; nil is not cached, so a later enable retries.
local library = nil
-- The decoded drop tables, built on the first tooltip and kept.
local tables = nil
-- questID -> its item objective ids, and every item the logged quests ask for.
local questItems = {}
local activeItems = nil
-- itemID -> its name, or false for a miss: a tooltip fill asks for each active
-- item and a name does not change in a session.
local names = {}

function D.Library()
    if library ~= nil then
        return library
    end
    local get = _G.GetLibQuestieDB
    if type(get) ~= "function" then
        return nil
    end
    local ok, lib = pcall(get, 6, ns.ADDON)
    if ok and type(lib) == "table" then
        library = lib
    end
    return library
end

-- Cheap and undecoded: the option row only needs to know the data is there.
function D.Available()
    local lib = D.Library()
    local support = lib and lib.Support
    local get = type(support) == "table" and support.Get or nil
    if type(get) ~= "function" then
        return false
    end
    local ok, drops = pcall(get, "QuestieClassicItemDrops")
    return ok and type(drops) == "table"
end

-- A drop table is a Lua source string ("return { ... }"), as Questie stores it.
local function decode(source)
    if type(source) ~= "string" then
        return nil
    end
    local chunk = loadstring(source, "=QuestieDB drops")
    if type(chunk) ~= "function" then
        return nil
    end
    local ok, value = pcall(chunk)
    if not ok or type(value) ~= "table" then
        return nil
    end
    return value
end

-- The three sources in one table, decoded once. nil when Wowhead's table is
-- missing or unreadable: without it there is no rate to show.
function D.Tables()
    if tables ~= nil then
        return tables
    end
    local lib = D.Library()
    local support = lib and lib.Support
    local get = type(support) == "table" and support.Get or nil
    if type(get) ~= "function" then
        return nil
    end
    local got, drops = pcall(get, "QuestieClassicItemDrops")
    if not got or type(drops) ~= "table" then
        return nil
    end
    local wowhead = decode(drops.wowheadData)
    if not wowhead then
        return nil
    end
    -- CMaNGOS only adds the quest-only items it knows: a bad table costs those
    -- rates, not corrections and Wowhead.
    local cmangos = decode(drops.cmangosData) or {}
    local corrections = {}
    local gotCorrections, raw = pcall(get, "QuestieItemDropCorrections")
    if gotCorrections and type(raw) == "table" and type(raw.Era) == "table" then
        corrections = raw.Era
    end
    local enum = lib.Enum
    local keys = type(enum) == "table" and enum.dropCorrectionKeys or nil
    local wowheadKey = type(keys) == "table" and keys.WOWHEAD or nil
    local pserverKey = type(keys) == "table" and keys.PSERVER or nil
    tables = {
        wowhead = wowhead,
        cmangos = cmangos,
        corrections = corrections,
        wowheadKey = type(wowheadKey) == "number" and wowheadKey or -1,
        pserverKey = type(pserverKey) == "number" and pserverKey or -2,
    }
    return tables
end

local function pair(source, item, npc)
    local row = source[item]
    return type(row) == "table" and row[npc] or nil
end

-- Questie's own composition (Database/DropTables/dropDB.lua, GetItemDroprate):
-- a manual correction first, then CMaNGOS, then Wowhead. A reference
-- correction pointing at a table with no pair for this creature falls through
-- to the same two sources, as Questie's does.
function D.Rate(item, npc)
    if type(item) ~= "number" or type(npc) ~= "number" then
        return nil
    end
    local data = D.Tables()
    if not data then
        return nil
    end
    local correction = pair(data.corrections, item, npc)
    if type(correction) == "number" then
        if correction >= 0 then
            return correction
        end
        local source = nil
        if correction == data.wowheadKey then
            source = data.wowhead
        elseif correction == data.pserverKey then
            source = data.cmangos
        end
        local rate = source and pair(source, item, npc) or nil
        if type(rate) == "number" then
            return rate
        end
    end
    local cmangos = pair(data.cmangos, item, npc)
    if type(cmangos) == "number" then
        return cmangos
    end
    local wowhead = pair(data.wowhead, item, npc)
    if type(wowhead) == "number" then
        return wowhead
    end
    return nil
end

-- QuestieLib.FormatDropRate, thresholds included.
function D.Format(rate)
    if type(rate) ~= "number" or rate ~= rate or rate < 0 then
        return nil
    end
    if rate >= 10 then
        return string.format("%.0f", rate)
    elseif rate >= 2 then
        return string.format("%.1f", rate)
    elseif rate >= 0.01 then
        return string.format("%.2f", rate)
    end
    return string.format("%.3f", rate)
end

local function itemName(item)
    local lib = D.Library()
    local entity = lib and lib.Item
    local read = type(entity) == "table" and entity.name or nil
    if type(read) ~= "function" then
        return nil, true
    end
    local ok, value = pcall(read, item)
    if not ok then
        return nil, false
    end
    if ns.IsSecret(value) then
        return nil, false
    end
    if type(value) ~= "string" or value == "" then
        return nil, true
    end
    return value, true
end

-- The item's name, read once per item and kept, cacheable misses included.
function D.ItemName(item)
    local cached = names[item]
    if cached ~= nil then
        return cached or nil
    end
    local value, cacheable = itemName(item)
    if cacheable then
        names[item] = value or false
    end
    return value
end

-- The creature id in a GUID ("Creature-0-...-<npc>-<spawn>"), or nil for a
-- player, a pet and a GUID the client keeps secret.
function D.NpcFromGUID(guid)
    if type(guid) ~= "string" or ns.IsSecret(guid) then
        return nil
    end
    local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    if not id then
        return nil
    end
    return tonumber(id)
end

-- The creature id in a unit's GUID, or nil for a player, a pet, an unknown
-- unit and a GUID the client keeps secret.
function D.Npc(unit)
    if type(unit) ~= "string" then
        return nil
    end
    local get = _G.UnitGUID
    if type(get) ~= "function" then
        return nil
    end
    local ok, guid = pcall(get, unit)
    if not ok then
        return nil
    end
    return D.NpcFromGUID(guid)
end

-- The quests in the player's log, through the reader the Quests module uses, so
-- both modules agree on what is active.
local function inLog()
    local data = ns.QuestsData
    local read = type(data) == "table" and data.InLog or nil
    if type(read) ~= "function" then
        return {}
    end
    local ok, log = pcall(read)
    if not ok or type(log) ~= "table" then
        return {}
    end
    return log
end

-- The item objectives of one quest: objectives[3] is the item group, each
-- entry { itemID, text, count }.
local function itemsFor(questID)
    local cached = questItems[questID]
    if cached ~= nil then
        return cached
    end
    local list = {}
    local lib = D.Library()
    local entity = lib and lib.Quest
    local objectives = type(entity) == "table" and entity.objectives or nil
    if type(objectives) == "function" then
        local ok, groups = pcall(objectives, questID)
        local items = ok and type(groups) == "table" and groups[3] or nil
        if type(items) == "table" then
            for _, objective in ipairs(items) do
                local item = type(objective) == "table" and objective[1] or nil
                if type(item) == "number" and not ns.IsSecret(item) then
                    list[#list + 1] = item
                end
            end
        end
    end
    questItems[questID] = list
    return list
end

-- Every item an active quest asks for, deduped. Rebuilt after a quest event.
function D.ActiveItems()
    if activeItems ~= nil then
        return activeItems
    end
    local quests = {}
    for id in pairs(inLog()) do
        if type(id) == "number" and id > 0 then
            quests[#quests + 1] = id
        end
    end
    table.sort(quests)
    local list, seen = {}, {}
    for _, id in ipairs(quests) do
        for _, item in ipairs(itemsFor(id)) do
            if not seen[item] then
                seen[item] = true
                list[#list + 1] = item
            end
        end
    end
    activeItems = list
    return list
end

function D.InvalidateActive()
    activeItems = nil
end

-- Tests and a full refresh: forget the library and every cached table.
function D.Invalidate()
    library, tables, questItems, activeItems, names = nil, nil, {}, nil, {}
end

-- The rows one creature tooltip shows: the best chances among the items the
-- player's active quests ask for, highest first, at most D.SHOWN.
function D.Rows(npc)
    local items = D.ActiveItems()
    if #items == 0 then
        return nil
    end
    local rows = {}
    for _, item in ipairs(items) do
        local rate = D.Rate(item, npc)
        local text = rate ~= nil and D.Format(rate) or nil
        local name = text ~= nil and D.ItemName(item) or nil
        if name ~= nil and not ns.IsSecret(name) then
            rows[#rows + 1] = { name = name, rate = rate, text = text .. "%" }
        end
    end
    if #rows == 0 then
        return nil
    end
    table.sort(rows, function(a, b)
        if a.rate == b.rate then
            return a.name < b.name
        end
        return a.rate > b.rate
    end)
    for i = #rows, D.SHOWN + 1, -1 do
        rows[i] = nil
    end
    return rows
end

-- Every active quest item this creature drops, keyed by the item's name in
-- lower case, in the `[13%]` form DUI reads from an objective line. Unlike
-- D.Rows there is no cap: the card only shows the objectives it already has.
function D.Rates(npc)
    local items = D.ActiveItems()
    if #items == 0 then
        return nil
    end
    local out
    for _, item in ipairs(items) do
        local rate = D.Rate(item, npc)
        local text = rate ~= nil and D.Format(rate) or nil
        local name = text ~= nil and D.ItemName(item) or nil
        if type(name) == "string" and not ns.IsSecret(name) then
            out = out or {}
            out[name:lower()] = "[" .. text .. "%]"
        end
    end
    return out
end
