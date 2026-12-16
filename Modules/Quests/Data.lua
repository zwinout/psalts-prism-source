local _, ns = ...

-- Quest chain data, read from QuestChain's or BtWQuests' own tables and
-- functions, plus QuestieDB's contract-6 quest facts when QuestChain has no
-- row for a quest. No frames here and no writes: a broken or missing addon
-- turns its source off, never an error in the journal.
local D = {}
ns.QuestsData = D

-- DB row layout, QuestChain/QuestChain.lua:10-12 and QuestChain/Data.lua:3-4:
-- NAME, LEVEL, MINLEVEL, SIDE, REQ, REQANY, GIVER, ZONE, X, Y, FINISH, SIDE,
-- NEXT, DONE, OBJECTIVE, XP, MONEY, CHOICE, GIVEN, FX, FY, FZONE.
local NAME, LEVEL, MINLEVEL, GIVER, ZONE, X, Y, FINISH, OBJECTIVE, XP, MONEY, CHOICE, GIVEN, FX, FY, FZONE =
    1, 2, 3, 7, 8, 9, 10, 11, 15, 16, 17, 18, 19, 20, 21, 22

local SOURCE_KEYS = { "questchain", "btwquests" }
local LABELS = { questchain = "QuestChain", btwquests = "BtWQuests" }

local isSecret = ns.IsSecret

-- Which source answers first; the other one fills in chains it has no answer
-- for. Chosen in the module's settings and saved there.
local prefer = "questchain"

-- cache[key][id] = ids, or false for a miss. Misses are cached too: the
-- tracker asks for every quest on every layout.
local cache = {}

-- QuestieDB's contract-6 library, asked for on the first quest without a
-- QuestChain row. A refused or absent library is retried after Invalidate.
local qdb = nil
local qdbChecked = false
local zoneNames = nil

function D.Invalidate()
    cache = {}
    zoneNames = nil
    qdb = nil
    qdbChecked = false
end

function D.SetSource(key)
    if LABELS[key] then
        prefer = key
    end
end

function D.SourceLabel(key)
    return LABELS[key]
end

-- Copper as QuestChain's own tooltip spells it: 1/100/10000 per silver/gold.
-- nil for a non-number or a negative value, "0c" for nothing.
function D.Money(copper)
    if type(copper) ~= "number" or copper ~= copper or copper < 0 then
        return nil
    end
    copper = math.floor(copper)
    local gold = math.floor(copper / 10000)
    local silver = math.floor(copper % 10000 / 100)
    local rest = copper % 100
    local parts = {}
    if gold > 0 then
        parts[#parts + 1] = gold .. "g"
    end
    if silver > 0 then
        parts[#parts + 1] = silver .. "s"
    end
    if rest > 0 or #parts == 0 then
        parts[#parts + 1] = rest .. "c"
    end
    return table.concat(parts, " ")
end

function D.Available(key)
    if key == "questchain" then
        local addon, chainDB = _G.QuestChain, _G.QuestChainDB
        return type(addon) == "table" and type(addon.buildChain) == "function" and type(chainDB) == "table"
    end
    if key == "btwquests" then
        local db, chars = _G.BtWQuestsDatabase, _G.BtWQuestsCharacters
        return type(db) == "table"
            and type(db.LoadChain) == "function"
            and type(db.QuestIDToItem) == "table"
            and type(chars) == "table"
            and type(chars.GetPlayer) == "function"
    end
    return false
end

-- The preferred source first, the other one second.
local function order()
    if prefer == "btwquests" then
        return "btwquests", "questchain"
    end
    return "questchain", "btwquests"
end

-- QuestChain's chain around a quest, in order, without the optional lead-ins
-- (buildChain's `soft` set). Two steps at least, or nil.
local function questchainChain(id)
    local addon = _G.QuestChain
    local build = type(addon) == "table" and addon.buildChain or nil
    if type(build) ~= "function" then
        return nil
    end
    -- The third argument is noLeads: a lone breadcrumb does not absorb the
    -- chain it points at, which is what QuestChain's own chainOf does.
    local ok, list, soft = pcall(build, id, {}, true)
    if not ok or type(list) ~= "table" then
        return nil
    end
    if type(soft) ~= "table" then
        soft = {}
    end
    local real = {}
    for i = 1, #list do
        local quest = list[i]
        if type(quest) == "number" and not isSecret(quest) and not soft[quest] then
            real[#real + 1] = quest
        end
    end
    if #real < 2 then
        return nil
    end
    return real
end

-- BtWQuests keeps its groups in tables with methods; every call is guarded and
-- a refused one reads as no value.
local function btwCall(obj, name, ...)
    local fn = type(obj) == "table" and obj[name] or nil
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, obj, ...)
    if not ok then
        return nil
    end
    return value
end

-- The quest's name as BtWQuests spells it, for installs without QuestChain's
-- own database. GetQuestItem answers with the chain target, whose name is the
-- chain's, so the name comes from db:GetQuestName(id) instead.
local function btwQuestName(id)
    local name = btwCall(_G.BtWQuestsDatabase, "GetQuestName", id)
    if type(name) ~= "string" or name == "" or isSecret(name) then
        return nil
    end
    return name
end

-- The quests a BtWQuests chain lists, in order: quest items the character can
-- see and take, without the breadcrumbs and the asides. Two at least, or nil.
local function btwQuests(chain, player, wanted)
    local count = btwCall(chain, "GetNumItems")
    if type(count) ~= "number" then
        return nil
    end
    local seen, ids = {}, {}
    for i = 1, count do
        local item = btwCall(chain, "GetItem", i, player)
        if type(item) == "table" and btwCall(item, "GetType") == "quest" then
            if
                btwCall(item, "IsValidForCharacter", player) == true
                and btwCall(item, "Visible", player) == true
                and btwCall(item, "IsBreadcrumb", player) ~= true
                and btwCall(item, "IsAside", player) ~= true
            then
                -- A group of mutually exclusive quests is one step: the id asked
                -- about names the step, whichever member the character can take.
                local id = nil
                local group = type(item.item) == "table" and item.item.ids or nil
                if type(group) == "table" then
                    for j = 1, #group do
                        if group[j] == wanted then
                            id = wanted
                            break
                        end
                    end
                end
                if not id then
                    id = btwCall(item, "GetID")
                end
                if type(id) == "number" and not isSecret(id) and not seen[id] then
                    seen[id] = true
                    ids[#ids + 1] = id
                end
            end
        end
    end
    if #ids < 2 then
        return nil
    end
    return ids
end

-- BtWQuests' chain around a quest: every chain the quest's item belongs to is
-- loaded, and the shortest one wins, the way QuestChain hands back the tight
-- chain rather than the whole expansion.
local function btwChain(id)
    if not D.Available("btwquests") then
        return nil
    end
    local db, chars = _G.BtWQuestsDatabase, _G.BtWQuestsCharacters
    local ok, best = pcall(function()
        local targets = db.QuestIDToItem[id]
        if type(targets) ~= "table" then
            return nil
        end
        local player = chars.GetPlayer(chars)
        local shortest = nil
        for i = 1, #targets do
            local target = targets[i]
            local targetID = type(target) == "table" and target.id or nil
            if type(targetID) == "number" then
                -- LoadChain, not GetChainByID: it loads the expansion's data first.
                local ids = btwQuests(db.LoadChain(db, targetID), player, id)
                if ids and (shortest == nil or #ids < #shortest) then
                    shortest = ids
                end
            end
        end
        return shortest
    end)
    if not ok then
        return nil
    end
    return best
end

-- One source's chain around a quest: ids, or nil. Cached per source, misses
-- included.
function D.ChainFrom(key, id)
    if not LABELS[key] or type(id) ~= "number" or isSecret(id) then
        return nil
    end
    local source = cache[key]
    if not source then
        source = {}
        cache[key] = source
    end
    local cached = source[id]
    if cached ~= nil then
        return cached or nil
    end
    local ids
    if key == "questchain" then
        ids = questchainChain(id)
    else
        ids = btwChain(id)
    end
    source[id] = ids or false
    return ids
end

-- The chain around a quest and the source that answered: ids, key. The
-- preferred source first; the other one fills in what it cannot answer.
function D.Chain(id)
    local first, second = order()
    local ids = D.ChainFrom(first, id)
    if ids then
        return ids, first
    end
    ids = D.ChainFrom(second, id)
    if ids then
        return ids, second
    end
    return nil
end

-- Where a quest sits in its chain: index, count; nil when it has no chain.
function D.Step(id)
    local chain, key = D.Chain(id)
    if not chain then
        return nil
    end
    for i = 1, #chain do
        if chain[i] == id then
            return i, #chain, key
        end
    end
    return nil
end

local function questieLibrary()
    if qdb ~= nil then
        return qdb
    end
    if qdbChecked then
        return nil
    end
    qdbChecked = true
    local get = _G.GetLibQuestieDB
    if type(get) ~= "function" then
        return nil
    end
    local ok, lib = pcall(get, 6, ns.ADDON)
    if ok and type(lib) == "table" then
        qdb = lib
    end
    return qdb
end

local function qCall(obj, name, ...)
    local fn = type(obj) == "table" and obj[name] or nil
    if type(fn) ~= "function" then
        return nil
    end
    -- QuestieDB's entity getters are dot-called: Quest.name(id), not Quest:name(id).
    local ok, value = pcall(fn, ...)
    if not ok then
        return nil
    end
    return value
end

local function cleanString(value)
    if type(value) == "string" and value ~= "" and not isSecret(value) then
        return value
    end
    return nil
end

local function cleanNumber(value)
    if type(value) == "number" and value == value and not isSecret(value) then
        return value
    end
    return nil
end

local function zoneName(lib, areaID)
    if not cleanNumber(areaID) or areaID <= 0 then
        return nil
    end
    local getAreaInfo = type(C_Map) == "table" and C_Map.GetAreaInfo or nil
    if type(getAreaInfo) == "function" then
        local ok, name = pcall(getAreaInfo, areaID)
        if ok then
            name = cleanString(name)
            if name then
                return name
            end
        end
    end
    if not zoneNames then
        zoneNames = {}
        local zones = type(lib.Enum) == "table" and lib.Enum.zoneIDs or nil
        if type(zones) == "table" then
            for key, value in pairs(zones) do
                if type(key) == "string" and type(value) == "number" and zoneNames[value] == nil then
                    local pretty = key:gsub("_", " ")
                    zoneNames[value] = pretty
                end
            end
        end
    end
    return zoneNames[areaID]
end

local function firstNumber(list)
    if type(list) ~= "table" then
        return nil
    end
    for i = 1, #list do
        local value = cleanNumber(list[i])
        if value then
            return value
        end
    end
    return nil
end

local function spawnPoint(spawns, areaID)
    if type(spawns) ~= "table" then
        return nil
    end
    local zoneID, list = nil, nil
    if areaID and type(spawns[areaID]) == "table" then
        zoneID, list = areaID, spawns[areaID]
    else
        for zone, coords in pairs(spawns) do
            local id = cleanNumber(zone)
            if id and type(coords) == "table" and type(coords[1]) == "table" then
                if zoneID == nil or id < zoneID then
                    zoneID, list = id, coords
                end
            end
        end
    end
    local point = type(list) == "table" and list[1] or nil
    if type(point) ~= "table" then
        return nil
    end
    local x, y = cleanNumber(point[1]), cleanNumber(point[2])
    if not x or not y then
        return nil
    end
    return x, y, zoneID
end

local function endpoint(lib, by, areaID)
    if type(by) ~= "table" then
        return nil
    end
    local npcID = firstNumber(by[1])
    if npcID then
        local npc = lib.Npc
        local name = cleanString(qCall(npc, "name", npcID))
        local x, y, zoneID = spawnPoint(qCall(npc, "spawns", npcID), areaID)
        return name, x, y, zoneID and zoneName(lib, zoneID) or nil
    end
    local objectID = firstNumber(by[2])
    if objectID then
        local object = lib.Object
        local name = cleanString(qCall(object, "name", objectID))
        local x, y, zoneID = spawnPoint(qCall(object, "spawns", objectID), areaID)
        return name, x, y, zoneID and zoneName(lib, zoneID) or nil
    end
    local itemID = firstNumber(by[3])
    if itemID then
        return cleanString(qCall(lib.Item, "name", itemID)), nil, nil, nil
    end
    return nil
end

local function objectiveText(lines)
    if cleanString(lines) then
        return lines
    end
    if type(lines) ~= "table" then
        return nil
    end
    local out = {}
    for i = 1, #lines do
        local line = cleanString(lines[i])
        if line then
            out[#out + 1] = line
        end
    end
    if #out == 0 then
        return nil
    end
    return table.concat(out, "\n")
end

local function questieXP(lib, id)
    local support = type(lib.Support) == "table" and lib.Support or nil
    local get = type(support) == "table" and support.Get or nil
    if type(get) ~= "function" then
        return nil
    end
    local ok, module = pcall(get, "QuestXP")
    if not ok or type(module) ~= "table" or type(module.db) ~= "table" then
        return nil
    end
    local entry = module.db[id]
    return type(entry) == "table" and cleanNumber(entry[2]) or nil
end

local function questieFacts(id)
    local lib = questieLibrary()
    local quest = lib and lib.Quest or nil
    if type(quest) ~= "table" or qCall(quest, "Exists", id) == false then
        return nil
    end
    local title = cleanString(qCall(quest, "name", id))
    local level = cleanNumber(qCall(quest, "questLevel", id))
    local required = cleanNumber(qCall(quest, "requiredLevel", id))
    local zoneID = cleanNumber(qCall(quest, "zoneOrSort", id))
    local areaID = zoneID and zoneID > 0 and zoneID or nil
    local zone = areaID and zoneName(lib, areaID) or nil
    local objective = objectiveText(qCall(quest, "objectivesText", id))
    local xp = questieXP(lib, id)
    local giver, x, y, giverZone = endpoint(lib, qCall(quest, "startedBy", id), areaID)
    local finish, fx, fy, finishZone = endpoint(lib, qCall(quest, "finishedBy", id), areaID)
    zone = zone or giverZone
    local fzone = finishZone or zone
    if not (title or level or required or zone or objective or xp or giver or finish) then
        return nil
    end
    return {
        title = title,
        level = level,
        zone = zone,
        required = required,
        giver = giver,
        x = x,
        y = y,
        finish = finish,
        fx = fx,
        fy = fy,
        fzone = fzone,
        objective = objective,
        xp = xp,
    }
end

-- What the addons know about a quest: the title always, plus the facts the
-- tooltip shows. QuestChain's own row wins; without it, QuestieDB fills in
-- what it knows. A title alone marks the facts titleOnly.
function D.Quest(id, key)
    local db = _G.QuestChainDB
    local row = type(db) == "table" and db[id] or nil
    local title = nil
    if type(row) == "table" then
        title = row[NAME]
        if type(title) ~= "string" or title == "" or isSecret(title) then
            title = nil
        end
    end
    if not title and key == "btwquests" then
        title = btwQuestName(id)
    end
    if type(row) ~= "table" then
        local facts = questieFacts(id)
        if not title and facts then
            title = facts.title
        end
        title = title or ("Quest " .. tostring(id))
        if not facts then
            return { title = title, titleOnly = true }
        end
        facts.title = title
        local detailed = facts.level
            or facts.zone
            or facts.objective
            or facts.giver
            or facts.finish
            or facts.xp
            or facts.x
            or facts.required
        if not detailed then
            facts.titleOnly = true
        end
        return facts
    end
    title = title or ("Quest " .. tostring(id))
    return {
        title = title,
        level = row[LEVEL],
        zone = row[ZONE],
        required = row[MINLEVEL],
        giver = row[GIVER],
        x = row[X],
        y = row[Y],
        finish = row[FINISH],
        fx = row[FX],
        fy = row[FY],
        fzone = row[FZONE],
        objective = row[OBJECTIVE],
        xp = row[XP],
        money = row[MONEY],
        choice = row[CHOICE],
        given = row[GIVEN],
    }
end

function D.IsDone(id)
    local isDone = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
    if type(isDone) ~= "function" or type(id) ~= "number" or isSecret(id) then
        return false
    end
    local ok, done = pcall(isDone, id)
    return ok and not isSecret(done) and done == true
end

-- The quests in the player's log, by id: what chainInfo needs to tell a step
-- you can take from one you are on.
function D.InLog()
    local log = {}
    local count, info = C_QuestLog and C_QuestLog.GetNumQuestLogEntries, C_QuestLog and C_QuestLog.GetInfo
    if type(count) ~= "function" or type(info) ~= "function" then
        return log
    end
    local ok, n = pcall(count)
    if not ok or type(n) ~= "number" then
        return log
    end
    for i = 1, n do
        local got, entry = pcall(info, i)
        local id = got and type(entry) == "table" and entry.questID or nil
        if type(id) == "number" and not isSecret(id) then
            log[id] = true
        end
    end
    return log
end

local function finiteInt(value)
    return type(value) == "number"
        and value == value
        and value < math.huge
        and value > -math.huge
        and value == math.floor(value)
        and not isSecret(value)
end

local function cleanStep(nextStep, done, steps)
    if not (finiteInt(nextStep) and nextStep > 0) then
        nextStep = nil
    end
    if not finiteInt(done) then
        done = nil
    end
    if not (finiteInt(steps) and steps > 0) then
        steps = nil
    end
    return nextStep, done, steps
end

-- The next step of a chain and how far it is: nextStep, done, steps. nil when
-- the source cannot answer, so the caller falls back to counting completed.
function D.NextStep(id, log, key)
    if key == "btwquests" then
        local chain = D.ChainFrom("btwquests", id)
        if not chain then
            return nil
        end
        local index = nil
        for i = 1, #chain do
            if chain[i] == id then
                index = i
                break
            end
        end
        if not index then
            return nil
        end
        if type(log) ~= "table" then
            log = {}
        end
        -- nil `done` makes the caller count the steps already completed, which
        -- works for any source.
        for i = index + 1, #chain do
            if not D.IsDone(chain[i]) and not log[chain[i]] then
                return cleanStep(chain[i], nil, #chain)
            end
        end
        return cleanStep(nil, nil, #chain)
    end
    local addon = _G.QuestChain
    local info = type(addon) == "table" and addon.Info or nil
    local chainInfo = type(info) == "table" and info.chainInfo or nil
    if type(chainInfo) ~= "function" or type(id) ~= "number" or isSecret(id) then
        return nil
    end
    local level = UnitLevel("player")
    if type(level) ~= "number" or isSecret(level) then
        level = 1
    end
    local ok, got = pcall(chainInfo, id, log or {}, level)
    if not ok or type(got) ~= "table" then
        return nil
    end
    return cleanStep(got.nextStep, got.done, got.steps)
end

-- The other source that could answer for this quest too, or nil: the pane
-- offers a click to switch when there is one.
function D.CanSwitch(id, key)
    for i = 1, #SOURCE_KEYS do
        local other = SOURCE_KEYS[i]
        if other ~= key and D.Available(other) and D.ChainFrom(other, id) then
            return other
        end
    end
    return nil
end

-- "done", "log", "next" or "locked".
function D.State(id, log, nextStep)
    if D.IsDone(id) then
        return "done"
    end
    if type(log) == "table" and log[id] then
        return "log"
    end
    if nextStep ~= nil and id == nextStep then
        return "next"
    end
    return "locked"
end

function D.BtWItem(id)
    local db, chars = _G.BtWQuestsDatabase, _G.BtWQuestsCharacters
    if type(db) ~= "table" or type(chars) ~= "table" then
        return nil
    end
    local getItem, getPlayer = db.GetQuestItem, chars.GetPlayer
    if type(getItem) ~= "function" or type(getPlayer) ~= "function" then
        return nil
    end
    local ok, item = pcall(function()
        return getItem(db, id, getPlayer(chars))
    end)
    if not ok or type(item) ~= "table" then
        return nil
    end
    return item.item
end

-- BtWQuests on this quest's chain, the way its own menu row does it.
-- True only when the quest is known and every call went through.
function D.OpenBtW(id)
    local item = D.BtWItem(id)
    local frame = _G.BtWQuestsFrame
    if not item or type(frame) ~= "table" then
        return false
    end
    local ok = pcall(function()
        local name, surname = UnitName("player")
        if _G.WOW_PROJECT_ID == _G.WOW_PROJECT_CAMELOT then
            name = name .. " " .. surname
        end
        frame:Show()
        frame:SelectCharacter(name, GetRealmName())
        frame:SelectItem(item)
    end)
    return ok
end
