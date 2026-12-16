local _, ns = ...

-- ClassCodex's Icy Veins builds, read-only, plus the client's own talent tree so
-- a build can be matched to the nodes the player sees. Nothing here writes to
-- ClassCodex's tables or saved variables, and everything is cached: the talent
-- page repaints on every point spent and must not rebuild this data each time.
local Data = {}
ns.ClassCodexData = Data

local catalogs = {}
local nodeMap, nodeConfigID = nil, nil

-- A client API by name, or nil when this client has no such function.
local function trait(name)
    local traits = _G.C_Traits
    local fn = type(traits) == "table" and traits[name] or nil
    return type(fn) == "function" and fn or nil
end

function Data.Source()
    local source = _G.ClassCodexSource
    local icy = type(source) == "table" and source.icyveins
    local data = type(icy) == "table" and icy.data
    return type(data) == "table" and data or nil
end

function Data.Class()
    local ok, _, token = pcall(UnitClass, "player")
    if ok and type(token) == "string" then
        return token
    end
    return nil
end

-- The key a pick is saved under: a build's label, then its group.
function Data.BuildKey(build)
    if type(build) ~= "table" then
        return nil
    end
    return (build.label or "Build") .. "\0" .. (build.group or "")
end

local function sortedKeys(t)
    local keys = {}
    for key in pairs(t) do
        keys[#keys + 1] = key
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    return keys
end

-- "beast-mastery" as the guide's own slug spells it, shown as "Beast Mastery".
local function titleCase(text)
    local words = {}
    for word in tostring(text):gsub("-", " "):gmatch("%S+") do
        words[#words + 1] = word:sub(1, 1):upper() .. word:sub(2)
    end
    return table.concat(words, " ")
end

-- True when a table is already a list of builds rather than a context map.
local function isBuildList(t)
    local first = type(t) == "table" and t[1]
    return type(first) == "table" and type(first.picks) == "table"
end

-- Contexts in read order: the leveling guide first (the next-talent hint walks
-- it), then the rest by name, so the catalog is stable between sessions.
local function contextOrder(bucket)
    local order = {}
    if type(bucket.leveling) == "table" then
        order[#order + 1] = "leveling"
    end
    for _, key in ipairs(sortedKeys(bucket)) do
        if key ~= "leveling" then
            order[#order + 1] = key
        end
    end
    return order
end

-- The wrapper copies what the overlay needs. The picks list is read through, not
-- copied, and neither is ever written: ClassCodex's own data stays untouched.
local function wrapBuild(build, context, spec)
    return {
        label = build.label,
        group = build.group,
        picks = build.picks,
        order = build.order,
        total = build.total,
        context = context,
        spec = spec,
    }
end

local function addSpecBuilds(catalog, seen, specKey, specData)
    local forever = type(specData) == "table" and specData.foreverBuilds
    if type(forever) ~= "table" then
        return 0
    end
    local added = 0
    for _, heroKey in ipairs(sortedKeys(forever)) do
        local bucket = forever[heroKey]
        if type(bucket) == "table" then
            local contexts = isBuildList(bucket) and { "all" } or contextOrder(bucket)
            for _, context in ipairs(contexts) do
                local list = isBuildList(bucket) and bucket or bucket[context]
                for _, build in ipairs(type(list) == "table" and list or {}) do
                    local picks = type(build) == "table" and build.picks
                    if type(picks) == "table" and #picks > 0 then
                        local key = Data.BuildKey(build)
                        if key and not seen[key] then
                            seen[key] = true
                            catalog.builds[#catalog.builds + 1] = wrapBuild(build, context, specKey)
                            added = added + 1
                        end
                    end
                end
            end
        end
    end
    return added
end

-- One catalog per class: the specs that carry builds, in label order, and every
-- build in read order.
function Data.Catalog(class)
    if type(class) ~= "string" then
        return nil
    end
    local cached = catalogs[class]
    if cached then
        return cached
    end
    local catalog = { specs = {}, builds = {}, byKey = {} }
    catalogs[class] = catalog
    local source = Data.Source()
    local byClass = source and source[class]
    if type(byClass) ~= "table" then
        return catalog
    end
    local seen = {}
    for _, specKey in ipairs(sortedKeys(byClass)) do
        local added = addSpecBuilds(catalog, seen, specKey, byClass[specKey])
        if added > 0 then
            catalog.specs[#catalog.specs + 1] = { key = specKey, label = titleCase(specKey) }
        end
    end
    table.sort(catalog.specs, function(a, b)
        return a.label < b.label
    end)
    for _, build in ipairs(catalog.builds) do
        catalog.byKey[Data.BuildKey(build)] = build
    end
    return catalog
end

function Data.Specs(class)
    local catalog = Data.Catalog(class)
    return catalog and catalog.specs or {}
end

function Data.Builds(class, spec)
    local catalog = Data.Catalog(class)
    local out = {}
    for _, build in ipairs(catalog and catalog.builds or {}) do
        if build.spec == spec then
            out[#out + 1] = build
        end
    end
    return out
end

function Data.FindBuild(class, key)
    if type(key) ~= "string" then
        return nil
    end
    local catalog = Data.Catalog(class)
    return catalog and catalog.byKey[key] or nil
end

-- Node ids of one talent tree: by the pick's spell id, then by its English name.
-- nil when the client has no entry names yet (spell data still loading), so the
-- next paint reads again instead of caching an empty map.
function Data.NodeMap(configID)
    if type(configID) ~= "number" then
        return nil
    end
    if nodeMap and nodeConfigID == configID then
        return nodeMap
    end
    local getConfig, getNodes, getNode = trait("GetConfigInfo"), trait("GetTreeNodes"), trait("GetNodeInfo")
    local getEntry, getDef = trait("GetEntryInfo"), trait("GetDefinitionInfo")
    if not (getConfig and getNodes and getNode) then
        return nil
    end
    local okConfig, info = pcall(getConfig, configID)
    if not okConfig or type(info) ~= "table" then
        return nil
    end
    local map = { bySpell = {}, byName = {}, maxRanks = {} }
    local named = 0
    for _, treeID in ipairs(type(info.treeIDs) == "table" and info.treeIDs or {}) do
        local okNodes, nodes = pcall(getNodes, treeID)
        for _, nodeID in ipairs(okNodes and type(nodes) == "table" and nodes or {}) do
            local okNode, node = pcall(getNode, configID, nodeID)
            if okNode and type(node) == "table" then
                if type(node.maxRanks) == "number" then
                    map.maxRanks[nodeID] = node.maxRanks
                end
                local entries = {}
                local function addEntry(id)
                    if type(id) == "number" then
                        entries[#entries + 1] = id
                    end
                end
                for _, id in ipairs(type(node.IDs) == "table" and node.IDs or {}) do
                    addEntry(id)
                end
                for _, id in ipairs(type(node.entryIDs) == "table" and node.entryIDs or {}) do
                    addEntry(id)
                end
                addEntry(type(node.activeEntry) == "table" and node.activeEntry.entryID or nil)
                for _, entryID in ipairs(entries) do
                    local definitionID
                    if getEntry then
                        local okEntry, entry = pcall(getEntry, configID, entryID)
                        definitionID = okEntry and type(entry) == "table" and entry.definitionID or nil
                    end
                    local spellID, name
                    if definitionID and getDef then
                        local okDef, def = pcall(getDef, definitionID)
                        if okDef and type(def) == "table" then
                            spellID = type(def.spellID) == "number" and def.spellID or nil
                            if type(def.overrideName) == "string" and def.overrideName ~= "" then
                                name = def.overrideName
                            end
                        end
                    end
                    if spellID and not name then
                        local getSpellName = _G.C_Spell and _G.C_Spell.GetSpellName
                        if type(getSpellName) == "function" then
                            local okName, spellName = pcall(getSpellName, spellID)
                            name = okName and type(spellName) == "string" and spellName or nil
                        end
                    end
                    if spellID and map.bySpell[spellID] == nil then
                        map.bySpell[spellID] = nodeID
                    end
                    if type(name) == "string" and name ~= "" then
                        local key = name:lower()
                        if map.byName[key] == nil then
                            map.byName[key] = nodeID
                        end
                        named = named + 1
                    end
                end
            end
        end
    end
    if named == 0 then
        return nil
    end
    nodeMap, nodeConfigID = map, configID
    return map
end

-- One build against one config: the node each pick resolves to, how many picks
-- resolved, and how many picks the build has.
function Data.Match(build, configID)
    local picks = type(build) == "table" and build.picks or nil
    if type(picks) ~= "table" then
        return nil, 0, 0
    end
    local map = Data.NodeMap(configID)
    if not map then
        return nil, 0, 0
    end
    local match, matched = {}, 0
    for _, pick in ipairs(picks) do
        local nodeID = type(pick.spellId) == "number" and map.bySpell[pick.spellId] or nil
        if not nodeID and type(pick.name) == "string" then
            nodeID = map.byName[pick.name:lower()]
        end
        if nodeID and not match[nodeID] then
            local points = type(pick.points) == "number" and pick.points or pick.maxRank
            match[nodeID] = {
                points = points or 0,
                maxRank = type(pick.maxRank) == "number" and pick.maxRank or points,
                slug = pick.slug,
            }
            matched = matched + 1
        end
    end
    return match, matched, #picks
end

function Data.Score(_, matched, total)
    if type(total) ~= "number" or total <= 0 then
        return 0
    end
    return (matched or 0) / total
end

-- The build that fits the player's own tree best: most picks matched, then the
-- larger share of them. A build must match most of its picks to qualify at all,
-- so a tree of another spec never wins by accident; ties prefer the leveling
-- guide.
function Data.BestBuild(class, configID)
    local catalog = Data.Catalog(class)
    local best, bestMatch, bestMatched, bestTotal, bestScore = nil, nil, 0, 0, 0
    for _, build in ipairs(catalog and catalog.builds or {}) do
        local match, matched, total = Data.Match(build, configID)
        if match and total > 0 and matched >= math.max(1, math.floor(total * 0.75)) then
            local score = Data.Score(match, matched, total)
            local better
            if not best then
                better = true
            elseif matched ~= bestMatched then
                better = matched > bestMatched
            elseif score ~= bestScore then
                better = score > bestScore
            else
                better = build.context == "leveling" and best.context ~= "leveling"
            end
            if better then
                best, bestMatch, bestMatched, bestTotal, bestScore = build, match, matched, total, score
            end
        end
    end
    return best, bestMatch, bestMatched, bestTotal
end

-- The guide's next leveling talent: the first slug in the build's own order
-- whose rank is below the number of times the order has reached it.
function Data.NextNode(build, slugToNode, rankOf)
    local order = type(build) == "table" and build.order or nil
    if type(order) ~= "table" or #order == 0 or type(slugToNode) ~= "table" or type(rankOf) ~= "function" then
        return nil
    end
    local need = {}
    for _, slug in ipairs(order) do
        need[slug] = (need[slug] or 0) + 1
        local nodeID = slugToNode[slug]
        if nodeID and (rankOf(nodeID) or 0) < need[slug] then
            return nodeID
        end
    end
    return nil
end

-- True when there is nothing left to learn: the next-talent hint is for leveling.
function Data.IsMaxLevel()
    local max
    for _, name in ipairs({ "GetMaxLevelForPlayerExpansion", "GetMaxPlayerLevel" }) do
        local getMax = _G[name]
        if type(getMax) == "function" then
            local ok, value = pcall(getMax)
            if ok and type(value) == "number" then
                max = value
                break
            end
        end
    end
    if not max then
        return true
    end
    local okLevel, level = pcall(UnitLevel, "player")
    return not okLevel or type(level) ~= "number" or level >= max
end

-- Both caches read the client and ClassCodex; a talent change drops them.
function Data.Invalidate()
    catalogs = {}
    nodeMap, nodeConfigID = nil, nil
end
