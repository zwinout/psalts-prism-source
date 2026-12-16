local _, ns = ...

-- Quest giver data: the quests an NPC starts or ends, filtered by what the
-- player can actually take, plus the objectives and rewards the tooltip shows
-- while the details modifier is held. No frames here and no writes; every
-- client and addon call is guarded and a secret value reads as absent.
local D = {}
ns.GiversData = D

D.SHOWN = 6
D.MODIFIERS = { "shift", "ctrl", "alt" }
D.LABELS = { shift = "Shift", ctrl = "Ctrl", alt = "Alt" }

local isSecret = ns.IsSecret

-- npcID -> quest id list from QuestieDB's questStarts/questEnds. Static facts
-- keyed by NPC, so they stay until D.Invalidate.
local startsCache = {}
local endsCache = {}

local function secretTable(value)
    local check = _G.issecrettable
    return type(check) == "function" and check(value) == true
end

local function numberAt(value)
    if type(value) ~= "number" or value ~= value or isSecret(value) then
        return nil
    end
    return value
end

-- Calls an entity getter as a plain function: value, or nil when it is absent,
-- errored, secret or a secret table.
local function read(entity, name, id)
    local fn = type(entity) == "table" and entity[name] or nil
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, id)
    if not ok then
        return nil
    end
    if type(value) == "table" then
        if secretTable(value) then
            return nil
        end
        return value
    end
    if isSecret(value) then
        return nil
    end
    return value
end

local function readNumber(entity, name, id)
    return numberAt(read(entity, name, id))
end

local function readList(entity, name, id)
    local list = read(entity, name, id)
    if type(list) ~= "table" then
        return {}
    end
    local out = {}
    for _, value in ipairs(list) do
        if type(value) == "number" and not isSecret(value) then
            out[#out + 1] = value
        end
    end
    return out
end

local function readPair(value)
    if type(value) ~= "table" or secretTable(value) then
        return nil
    end
    local first, second = numberAt(value[1]), numberAt(value[2])
    if first == nil or second == nil then
        return nil
    end
    return first, second
end

local function hasBit(mask, bitValue)
    if type(mask) ~= "number" or isSecret(mask) then
        return false
    end
    if type(bitValue) ~= "number" or bitValue <= 0 then
        return false
    end
    return math.floor(mask / bitValue) % 2 == 1
end

local function playerBit(index)
    if type(index) ~= "number" or index < 1 then
        return nil
    end
    local bitValue = 2 ^ (index - 1)
    if bitValue < 1 then
        return nil
    end
    return bitValue
end

function D.Invalidate()
    startsCache, endsCache = {}, {}
end

function D.Library()
    local drops = ns.DropsData
    if type(drops) ~= "table" or type(drops.Library) ~= "function" then
        return nil
    end
    local ok, lib = pcall(drops.Library)
    if not ok or type(lib) ~= "table" then
        return nil
    end
    return lib
end

function D.Available()
    local lib = D.Library()
    local npc = lib and lib.Npc
    local quest = lib and lib.Quest
    if type(npc) ~= "table" or type(quest) ~= "table" then
        return false
    end
    return type(npc.questStarts) == "function"
        and type(npc.questEnds) == "function"
        and type(quest.name) == "function"
        and type(quest.questLevel) == "function"
end

local function completed(id)
    local log = C_QuestLog
    local fn = type(log) == "table" and log.IsQuestFlaggedCompleted or nil
    if type(fn) ~= "function" then
        return false
    end
    local ok, done = pcall(fn, id)
    return ok and done == true and not isSecret(done)
end

local function loggedQuests()
    local qd = ns.QuestsData
    local fn = type(qd) == "table" and qd.InLog or nil
    if type(fn) ~= "function" then
        return {}
    end
    local ok, log = pcall(fn)
    if ok and type(log) == "table" then
        return log
    end
    return {}
end

local function currentPlayerLevel()
    if type(UnitLevel) ~= "function" then
        return nil
    end
    local ok, level = pcall(UnitLevel, "player")
    if not ok then
        return nil
    end
    return numberAt(level)
end

local function raceIndex()
    if type(UnitRace) ~= "function" then
        return nil
    end
    local ok, _, _, index = pcall(UnitRace, "player")
    if not ok then
        return nil
    end
    return numberAt(index)
end

local function classIndex()
    if type(UnitClass) ~= "function" then
        return nil
    end
    local ok, _, _, index = pcall(UnitClass, "player")
    if not ok then
        return nil
    end
    return numberAt(index)
end

local function raceBit(lib, index)
    if type(index) ~= "number" or index < 1 then
        return nil
    end
    local enum = lib and lib.Enum
    local masks = type(enum) == "table" and enum.raceMaskById or nil
    local mask = type(masks) == "table" and numberAt(masks[index]) or nil
    if mask and mask > 0 then
        return mask
    end
    return playerBit(index)
end

local function skillRank(skillId)
    local info = C_SkillInfo
    local fn = type(info) == "table" and info.GetSkillLineInfoByID or nil
    if type(fn) ~= "function" then
        return nil
    end
    local ok, line = pcall(fn, skillId)
    if not ok or type(line) ~= "table" or secretTable(line) then
        return nil
    end
    return numberAt(line.rank)
end

local function standingOf(factionId)
    local rep = C_Reputation
    local fn = type(rep) == "table" and rep.GetFactionDataByID or nil
    if type(fn) ~= "function" then
        return nil
    end
    local ok, data = pcall(fn, factionId)
    if not ok or type(data) ~= "table" or secretTable(data) then
        return nil
    end
    return numberAt(data.currentStanding)
end

local function spellKnown(spellId)
    local book = C_SpellBook
    local fn = type(book) == "table" and book.IsSpellKnown or nil
    if type(fn) ~= "function" then
        return nil
    end
    local ok, known = pcall(fn, spellId)
    if not ok or isSecret(known) then
        return nil
    end
    return known == true
end

local function skillsPass(quest, id)
    local skillRaw = read(quest, "requiredSkill", id)
    if skillRaw ~= nil then
        local skillId, value = readPair(skillRaw)
        if skillId == nil or value == nil then
            return false
        end
        local rank = skillRank(skillId)
        if rank == nil or rank < value then
            return false
        end
    end
    local ranksRaw = read(quest, "requiredRanks", id)
    if ranksRaw ~= nil then
        if type(ranksRaw) ~= "table" or secretTable(ranksRaw) then
            return false
        end
        if #ranksRaw > 0 then
            local any = false
            for _, pair in ipairs(ranksRaw) do
                local skillId, value = readPair(pair)
                if skillId ~= nil and value ~= nil then
                    local rank = skillRank(skillId)
                    if rank ~= nil and rank >= value then
                        any = true
                        break
                    end
                end
            end
            if not any then
                return false
            end
        end
    end
    return true
end

local function reputationPass(quest, id)
    local minRaw = read(quest, "requiredMinRep", id)
    if minRaw ~= nil then
        local factionId, value = readPair(minRaw)
        if factionId == nil or value == nil then
            return false
        end
        local standing = standingOf(factionId)
        if standing == nil or standing < value then
            return false
        end
    end
    local maxRaw = read(quest, "requiredMaxRep", id)
    if maxRaw ~= nil then
        local factionId, value = readPair(maxRaw)
        if factionId == nil or value == nil then
            return false
        end
        local standing = standingOf(factionId)
        if standing == nil or standing > value then
            return false
        end
    end
    return true
end

local function startEligible(lib, quest, id, log, playerLevel, race, class)
    local requiredLevel = readNumber(quest, "requiredLevel", id) or 0
    if requiredLevel > playerLevel then
        return false
    end
    local requiredMax = readNumber(quest, "requiredMaxLevel", id) or 0
    if requiredMax > 0 and playerLevel > requiredMax then
        return false
    end

    local races = readNumber(quest, "requiredRaces", id) or 0
    if races > 0 and not hasBit(races, raceBit(lib, race)) then
        return false
    end
    local classes = readNumber(quest, "requiredClasses", id) or 0
    if classes > 0 then
        local bitValue = playerBit(class)
        if bitValue == nil or not hasBit(classes, bitValue) then
            return false
        end
    end

    if completed(id) then
        local special = readNumber(quest, "specialFlags", id) or 0
        local flags = readNumber(quest, "questFlags", id) or 0
        local repeatable = hasBit(special, 1) or hasBit(flags, 4096) or hasBit(flags, 32768) or hasBit(flags, 65536)
        if not repeatable then
            return false
        end
    end

    local group = readList(quest, "preQuestGroup", id)
    for _, pre in ipairs(group) do
        if not completed(pre) then
            return false
        end
    end
    local single = readList(quest, "preQuestSingle", id)
    if #single > 0 then
        local any = false
        for _, pre in ipairs(single) do
            if completed(pre) then
                any = true
                break
            end
        end
        if not any then
            return false
        end
    end
    local exclusive = readList(quest, "exclusiveTo", id)
    for _, other in ipairs(exclusive) do
        if completed(other) then
            return false
        end
    end
    local disabledBy = readNumber(quest, "disabledByQuest", id)
    if disabledBy and disabledBy > 0 and log[disabledBy] then
        return false
    end
    local untilCompleted = readNumber(quest, "availableUntilCompleted", id)
    if untilCompleted and untilCompleted > 0 and completed(untilCompleted) then
        return false
    end
    local startingWith = readNumber(quest, "availableStartingWith", id)
    if startingWith and startingWith > 0 then
        if not log[startingWith] and not completed(startingWith) then
            return false
        end
    end
    local parent = readNumber(quest, "parentQuest", id)
    if parent and parent > 0 and not log[parent] then
        return false
    end

    if not skillsPass(quest, id) then
        return false
    end
    if not reputationPass(quest, id) then
        return false
    end
    local spell = readNumber(quest, "requiredSpell", id)
    if spell and spell > 0 and spellKnown(spell) ~= true then
        return false
    end
    local spec = readNumber(quest, "requiredSpecialization", id)
    if spec and spec > 0 then
        return false
    end
    return true
end

local function questName(quest, id)
    local name = read(quest, "name", id)
    if type(name) == "string" and name ~= "" then
        return name
    end
    local log = C_QuestLog
    local get = type(log) == "table" and log.GetTitleForQuestID or nil
    if type(get) == "function" then
        local ok, title = pcall(get, id)
        if ok and type(title) == "string" and title ~= "" and not isSecret(title) then
            return title
        end
    end
    return nil
end

local function questColor(level)
    if type(level) ~= "number" or level <= 0 then
        return { 1, 1, 1 }
    end
    local fn = GetQuestDifficultyColor
    if type(fn) == "function" then
        local ok, color = pcall(fn, level)
        if ok and type(color) == "table" and not secretTable(color) then
            local r, g, b = numberAt(color.r), numberAt(color.g), numberAt(color.b)
            if r and g and b then
                return { r, g, b }
            end
        end
    end
    return { 1, 1, 1 }
end

local function readyForTurnIn(id)
    local log = C_QuestLog
    local function ask(name)
        local fn = type(log) == "table" and log[name] or nil
        if type(fn) ~= "function" then
            return nil
        end
        local ok, value = pcall(fn, id)
        if not ok or isSecret(value) or type(value) ~= "boolean" then
            return nil
        end
        return value
    end
    local done = ask("ReadyForTurnIn")
    if done == nil then
        done = ask("IsComplete")
    end
    return done == true
end

local function npcList(lib, field, cache, npc)
    local cached = cache[npc]
    if cached ~= nil then
        return cached
    end
    local list = readList(lib.Npc, field, npc)
    cache[npc] = list
    return list
end

local function kindRank(kind)
    if kind == "?" then
        return 1
    end
    if kind == "!" then
        return 2
    end
    return 3
end

local function before(a, b)
    local ra, rb = kindRank(a.kind), kindRank(b.kind)
    if ra ~= rb then
        return ra < rb
    end
    local la = type(a.level) == "number" and a.level or 0
    local lb = type(b.level) == "number" and b.level or 0
    if la ~= lb then
        return la < lb
    end
    return a.name < b.name
end

local function startRecord(quest, id)
    local name = questName(quest, id)
    if not name then
        return nil
    end
    local level = readNumber(quest, "questLevel", id) or 0
    if level < 0 then
        level = 0
    end
    local requiredLevel = readNumber(quest, "requiredLevel", id) or 0
    if requiredLevel < 0 then
        requiredLevel = 0
    end
    return {
        id = id,
        kind = "!",
        name = name,
        level = level,
        requiredLevel = requiredLevel,
        color = questColor(level),
    }
end

local function endRecord(quest, id)
    local name = questName(quest, id)
    if not name then
        return nil
    end
    local level = readNumber(quest, "questLevel", id) or 0
    if level < 0 then
        level = 0
    end
    local requiredLevel = readNumber(quest, "requiredLevel", id) or 0
    if requiredLevel < 0 then
        requiredLevel = 0
    end
    return {
        id = id,
        kind = readyForTurnIn(id) and "?" or "~",
        name = name,
        level = level,
        requiredLevel = requiredLevel,
        color = questColor(level),
    }
end

-- The quests an NPC has for the player: available starts the player can take
-- and turn-ins for logged quests, sorted turn-ins first, then starts, then
-- quests in progress.
function D.Quests(npc)
    if type(npc) ~= "number" or isSecret(npc) then
        return {}
    end
    if not D.Available() then
        return {}
    end
    local lib = D.Library()
    local quest = lib.Quest
    local log = loggedQuests()
    local playerLevel = currentPlayerLevel() or 0
    local race, class = raceIndex(), classIndex()
    local out = {}
    local starts = npcList(lib, "questStarts", startsCache, npc)
    for _, id in ipairs(starts) do
        if not log[id] and startEligible(lib, quest, id, log, playerLevel, race, class) then
            local record = startRecord(quest, id)
            if record then
                out[#out + 1] = record
            end
        end
    end
    local ends = npcList(lib, "questEnds", endsCache, npc)
    for _, id in ipairs(ends) do
        if log[id] then
            local record = endRecord(quest, id)
            if record then
                out[#out + 1] = record
            end
        end
    end
    table.sort(out, before)
    return out
end

local function addObjective(out, seen, text)
    if type(text) ~= "string" or text == "" or isSecret(text) then
        return
    end
    if seen[text] then
        return
    end
    seen[text] = true
    out[#out + 1] = text
end

local function itemName(itemId)
    if type(itemId) ~= "number" or isSecret(itemId) then
        return nil
    end
    local items = _G.QuestChainItems
    local entry = type(items) == "table" and items[itemId] or nil
    local name = type(entry) == "table" and entry[1] or nil
    if type(name) == "string" and name ~= "" and not isSecret(name) then
        return name
    end
    return nil
end

local function itemList(ids)
    if type(ids) ~= "table" or #ids == 0 then
        return nil
    end
    local names = {}
    for i = 1, #ids do
        local name = itemName(ids[i])
        if name then
            names[#names + 1] = name
        end
    end
    if #names > 0 then
        return table.concat(names, ", ")
    end
    local count = #ids
    return tostring(count) .. (count == 1 and " item" or " items")
end

local function moneyText(copper)
    local qd = ns.QuestsData
    local fn = type(qd) == "table" and qd.Money or nil
    if type(fn) ~= "function" then
        return nil
    end
    local ok, text = pcall(fn, copper)
    if ok and type(text) == "string" then
        return text
    end
    return nil
end

local function factionName(factionId)
    local rep = C_Reputation
    local fn = type(rep) == "table" and rep.GetFactionDataByID or nil
    if type(fn) == "function" then
        local ok, data = pcall(fn, factionId)
        if ok and type(data) == "table" and not secretTable(data) then
            local name = data.name
            if type(name) == "string" and name ~= "" and not isSecret(name) then
                return name
            end
        end
    end
    return "faction " .. tostring(factionId)
end

local function btAmount(reward, playerLevel)
    local amount = numberAt(reward.amount)
    if amount ~= nil then
        return amount
    end
    local amounts = reward.amounts
    if type(amounts) ~= "table" or secretTable(amounts) then
        return nil
    end
    local minLevel = numberAt(reward.minLevel) or 1
    local maxLevel = numberAt(reward.maxLevel) or (minLevel + #amounts - 1)
    local level = playerLevel
    if level < minLevel then
        level = minLevel
    elseif level > maxLevel then
        level = maxLevel
    end
    local index = level - minLevel + 1
    if index < 1 or index > #amounts then
        return nil
    end
    return numberAt(amounts[index])
end

-- The quest's level, required level, objective lines and rewards. QuestieDB
-- supplies objectives, reputation and XP; QuestChain and BtWQuests fill in
-- money, XP and items when they are installed.
function D.Details(id)
    local details = { level = 0, requiredLevel = 0, objectives = {}, rewards = {} }
    if type(id) ~= "number" or isSecret(id) then
        return details
    end
    local lib = D.Library()
    local quest = lib and lib.Quest
    if type(quest) ~= "table" then
        return details
    end
    details.level = readNumber(quest, "questLevel", id) or 0
    if details.level < 0 then
        details.level = 0
    end
    details.requiredLevel = readNumber(quest, "requiredLevel", id) or 0
    if details.requiredLevel < 0 then
        details.requiredLevel = 0
    end

    local seenObjectives = {}
    local textList = read(quest, "objectivesText", id)
    if type(textList) == "table" then
        for _, line in ipairs(textList) do
            addObjective(details.objectives, seenObjectives, line)
        end
    end
    if #details.objectives == 0 then
        local groups = read(quest, "objectives", id)
        if type(groups) == "table" then
            for _, group in ipairs({ 1, 2, 3 }) do
                local entries = groups[group]
                if type(entries) == "table" then
                    for _, entry in ipairs(entries) do
                        if type(entry) == "table" then
                            addObjective(details.objectives, seenObjectives, entry[2])
                        end
                    end
                end
            end
            local kills = groups[5]
            if type(kills) == "table" then
                for _, entry in ipairs(kills) do
                    if type(entry) == "table" then
                        addObjective(details.objectives, seenObjectives, entry[3])
                    end
                end
            end
        end
    end
    if #details.objectives == 0 then
        local qd = ns.QuestsData
        local get = type(qd) == "table" and qd.Quest or nil
        if type(get) == "function" then
            local ok, q = pcall(get, id)
            if ok and type(q) == "table" and type(q.objective) == "string" then
                addObjective(details.objectives, seenObjectives, q.objective)
            end
        end
    end

    local seenRep = {}
    local hasXP, hasMoney = false, false
    local function addReward(label, text, kind, amount)
        if type(text) ~= "string" or text == "" then
            return
        end
        details.rewards[#details.rewards + 1] = { label = label, text = text, kind = kind, amount = amount }
    end
    local function addRep(factionId, value)
        if type(factionId) ~= "number" or isSecret(factionId) then
            return
        end
        if type(value) ~= "number" or value ~= value or isSecret(value) or value == 0 then
            return
        end
        if seenRep[factionId] then
            return
        end
        seenRep[factionId] = true
        local sign = value > 0 and "+" or ""
        addReward(
            "Reward",
            sign .. tostring(value) .. " reputation with " .. factionName(factionId),
            "reputation",
            value
        )
    end

    local reputationRewards = read(quest, "reputationReward", id)
    if type(reputationRewards) == "table" then
        for _, pair in ipairs(reputationRewards) do
            local factionId, value = readPair(pair)
            if factionId ~= nil and value ~= nil then
                addRep(factionId, value)
            end
        end
    end

    local support = lib and lib.Support
    local supportGet = type(support) == "table" and support.Get or nil
    if type(supportGet) == "function" then
        local ok, module = pcall(supportGet, "QuestXP")
        local db = ok and type(module) == "table" and module.db or nil
        local row = type(db) == "table" and db[id] or nil
        local xp = type(row) == "table" and not secretTable(row) and numberAt(row[2]) or nil
        if xp and xp > 0 then
            addReward("Reward", tostring(xp) .. " XP", "xp", xp)
            hasXP = true
        end
    end

    local qd = ns.QuestsData
    local questGet = type(qd) == "table" and qd.Quest or nil
    local chainQuest = nil
    if type(questGet) == "function" then
        local ok, value = pcall(questGet, id)
        if ok and type(value) == "table" then
            chainQuest = value
        end
    end
    if chainQuest then
        local xp = numberAt(chainQuest.xp)
        if not hasXP and xp and xp > 0 then
            addReward("Reward", tostring(xp) .. " XP", "xp", xp)
            hasXP = true
        end
        local money = numberAt(chainQuest.money)
        if not hasMoney and money and money > 0 then
            local text = moneyText(money)
            if text then
                addReward("Reward", text, "money", money)
                hasMoney = true
            end
        end
        if type(chainQuest.given) == "table" and #chainQuest.given > 0 then
            local list = itemList(chainQuest.given)
            if list then
                addReward("Reward", list, "item")
            end
        end
        if type(chainQuest.choice) == "table" and #chainQuest.choice > 0 then
            local list = itemList(chainQuest.choice)
            if list then
                addReward("Choice", "one of: " .. list, "choice")
            end
        end
    end

    local database, characters = _G.BtWQuestsDatabase, _G.BtWQuestsCharacters
    local getQuest = type(database) == "table" and database.GetQuestByID or nil
    if type(getQuest) == "function" and type(characters) == "table" then
        local playerLevel = currentPlayerLevel() or 1
        local ok, questData = pcall(getQuest, database, id)
        local rewards = ok and type(questData) == "table" and questData.rewards or nil
        if type(rewards) == "table" and not secretTable(rewards) then
            for _, reward in ipairs(rewards) do
                if type(reward) == "table" then
                    local kind = reward.type
                    if kind == "experience" then
                        if not hasXP then
                            local amount = btAmount(reward, playerLevel)
                            if amount and amount > 0 then
                                addReward("Reward", tostring(amount) .. " XP", "xp", amount)
                                hasXP = true
                            end
                        end
                    elseif kind == "money" then
                        if not hasMoney then
                            local amount = btAmount(reward, playerLevel)
                            if amount and amount > 0 then
                                local text = moneyText(amount)
                                if text then
                                    addReward("Reward", text, "money", amount)
                                    hasMoney = true
                                end
                            end
                        end
                    elseif kind == "reputation" then
                        local factionId = numberAt(reward.id)
                        local amount = numberAt(reward.amount)
                        if amount == nil then
                            amount = btAmount(reward, playerLevel)
                        end
                        if factionId ~= nil and amount ~= nil then
                            addRep(factionId, amount)
                        end
                    end
                end
            end
        end
    end

    return details
end

function D.ModifierKey(value)
    if value == "shift" or value == "ctrl" or value == "alt" then
        return value
    end
    return "shift"
end

function D.ModifierDown(key)
    key = D.ModifierKey(key)
    local fn
    if key == "ctrl" then
        fn = IsControlKeyDown
    elseif key == "alt" then
        fn = IsAltKeyDown
    else
        fn = IsShiftKeyDown
    end
    if type(fn) ~= "function" then
        return false
    end
    local ok, down = pcall(fn)
    return ok and down == true and not isSecret(down)
end
