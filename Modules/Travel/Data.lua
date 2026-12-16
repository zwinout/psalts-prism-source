local _, ns = ...

-- Pure status extraction for the travel and layers pane: no frames and no
-- SavedVariables globals. Module.lua passes the addons' tables in.
local D = {}
ns.TravelData = D

-- Scroll of Liminal Passage.
D.SCROLL_ID = 213548

-- The four rows in fixed display order.
D.ROWS = {
    { key = "layerAnarchy", label = "Layer Anarchy", addon = "LayerAnarchy" },
    { key = "layerSwap", label = "LayerSwap", addon = "LayerSwap" },
    { key = "llpn", label = "LLPN", addon = "LLPN" },
    { key = "liminalPassage", label = "Liminal Passage", addon = "LiminalPassage" },
    { key = "magetunnel", label = "Magetunnel", addon = "Liminal" },
    { key = "liminalLink", label = "Liminal Link", addon = "LiminalLink" },
}

local function knownKey(key)
    for _, spec in ipairs(D.ROWS) do
        if spec.key == key then
            return true
        end
    end
    return false
end

-- The saved order is a comma-separated key list. Unknown keys and duplicates
-- are dropped, and any known addon missing from the list joins in default
-- order, so an old profile still gets every row.
function D.OrderKeys(value)
    local out, seen = {}, {}
    if type(value) == "string" and not ns.IsSecret(value) then
        for key in value:gmatch("[^,]+") do
            key = key:match("^%s*(.-)%s*$")
            if knownKey(key) and not seen[key] then
                out[#out + 1] = key
                seen[key] = true
            end
        end
    end
    for _, spec in ipairs(D.ROWS) do
        if not seen[spec.key] then
            out[#out + 1] = spec.key
            seen[spec.key] = true
        end
    end
    return out
end

function D.MoveKey(value, key, delta)
    if (delta ~= -1 and delta ~= 1) or not knownKey(key) then
        return table.concat(D.OrderKeys(value), ",")
    end
    local keys = D.OrderKeys(value)
    local from = nil
    for index, current in ipairs(keys) do
        if current == key then
            from = index
            break
        end
    end
    local to = from and from + delta or nil
    if not from or to < 1 or to > #keys then
        return table.concat(keys, ",")
    end
    keys[from], keys[to] = keys[to], keys[from]
    return table.concat(keys, ",")
end

function D.MoveTo(value, key, slot)
    local keys = D.OrderKeys(value)
    local from = nil
    for index, current in ipairs(keys) do
        if current == key then
            from = index
            break
        end
    end
    if not from or type(slot) ~= "number" or slot ~= slot then
        return table.concat(keys, ",")
    end
    local to = math.floor(slot)
    if to < 1 then
        to = 1
    elseif to > #keys then
        to = #keys
    end
    if to == from then
        return table.concat(keys, ",")
    end
    local moved = table.remove(keys, from)
    table.insert(keys, to, moved)
    return table.concat(keys, ",")
end

D.DEFAULT_ORDER = table.concat(D.OrderKeys(nil), ",")

local RULESETS = {
    ["PvE"] = true,
    ["PvP"] = true,
    ["RP-PvE"] = true,
    ["RP-PvP"] = true,
}

local function plainNumber(value)
    return type(value) == "number" and not ns.IsSecret(value)
end

local function plainString(value)
    return type(value) == "string" and not ns.IsSecret(value)
end

local function plainBoolean(value)
    return type(value) == "boolean" and not ns.IsSecret(value)
end

local function isTrue(value)
    return plainBoolean(value) and value == true
end

-- Walk from a map id up to its zone, up to ten steps, the way Layer Anarchy
-- keys its zone store. Any malformed link returns the original map id.
function D.ClimbToZone(getInfo, zoneType, mapID)
    if not plainNumber(mapID) or mapID <= 0 then
        return nil
    end
    if type(getInfo) ~= "function" or not plainNumber(zoneType) then
        return mapID
    end
    local id = mapID
    for _ = 1, 10 do
        local ok, info = pcall(getInfo, id)
        if not ok or type(info) ~= "table" then
            return mapID
        end
        local mapType = info.mapType
        if not plainNumber(mapType) or mapType < zoneType then
            return mapID
        end
        if mapType == zoneType then
            return id
        end
        local parent = info.parentMapID
        if not plainNumber(parent) or parent <= 0 then
            return mapID
        end
        id = parent
    end
    return mapID
end

-- Layer Anarchy's zone store: db.layers[realm].zones[zoneID], with the
-- current layer letter, its record and the provisional flag.
function D.LayerStatus(db, realm, zoneID)
    if type(db) ~= "table" or not plainString(realm) or not plainNumber(zoneID) then
        return nil
    end
    local layers = db.layers
    if type(layers) ~= "table" then
        return nil
    end
    local entry = layers[realm]
    if type(entry) ~= "table" then
        return nil
    end
    local zones = entry.zones
    if type(zones) ~= "table" then
        return nil
    end
    local store = zones[zoneID]
    if type(store) ~= "table" then
        return nil
    end
    local letter = store.current
    if not plainString(letter) or #letter ~= 1 then
        return nil
    end
    local records = store.records
    if type(records) ~= "table" then
        return nil
    end
    local rec = records[letter]
    if type(rec) ~= "table" then
        return nil
    end
    return "Layer " .. letter .. (isTrue(rec.provisional) and "?" or "")
end

-- Layer Anarchy's "Host for others" setting defaults to on when not saved.
function D.LayerHosting(db)
    if type(db) ~= "table" then
        return true
    end
    local settings = db.settings
    if type(settings) == "table" and plainBoolean(settings.help) then
        return settings.help
    end
    return true
end

-- LayerSwap's hosting starts on unless LayerSwapDB.hosting was saved false.
function D.LayerSwapHosting(db)
    if type(db) ~= "table" then
        return true
    end
    if plainBoolean(db.hosting) then
        return db.hosting
    end
    return true
end

function D.LayerSwapStatus(db)
    if type(db) ~= "table" then
        return nil
    end
    if D.LayerSwapHosting(db) then
        return "Hosting", "good", true
    end
    return "Not hosting", "label", false
end

-- LLPN's own freshness check: a host is live while now - t is within its
-- stale window (600 s unless the record carries one).
function D.LLPNHosts(hosts, now)
    if type(hosts) ~= "table" or not plainNumber(now) then
        return 0
    end
    local count = 0
    for _, h in pairs(hosts) do
        if type(h) == "table" and plainNumber(h.t) then
            local stale = plainNumber(h.stale) and h.stale or 600
            if now - h.t <= stale then
                count = count + 1
            end
        end
    end
    return count
end

function D.LLPNState(llpn, now)
    if type(llpn) ~= "table" then
        return nil
    end
    local hosting = nil
    local isHosting = llpn.IsHosting
    if type(isHosting) == "function" then
        local ok, value = pcall(isHosting, llpn)
        if ok and plainBoolean(value) then
            hosting = value
        end
    end
    local hosts = nil
    if type(llpn.hosts) == "table" then
        hosts = D.LLPNHosts(llpn.hosts, now)
    end
    if hosting == nil and hosts == nil then
        return nil
    end
    local text = nil
    if hosting == true then
        text = "Hosting"
    elseif hosting == false then
        text = "Not hosting"
    end
    if hosts ~= nil then
        local summary = tostring(hosts) .. (hosts == 1 and " host" or " hosts")
        if text then
            text = text .. " \194\183 " .. summary
        else
            text = summary
        end
    end
    local tone = hosting == true and "good" or "label"
    return text, tone, hosting
end

function D.LiminalPassageStatus(isMage, scrolls)
    if not isTrue(isMage) then
        return "Mage only", "off"
    end
    if plainNumber(scrolls) and scrolls <= 0 then
        return "No scrolls", "warn"
    end
    return "Mage travel planner", "label"
end

-- Liminal Link keeps hosting per character in LiminalLinkCharDB.
function D.LiminalLinkStatus(charDb)
    if type(charDb) ~= "table" then
        return nil
    end
    local hosting = charDb.hosting
    if not plainBoolean(hosting) then
        return nil
    end
    if hosting == true then
        return "Hosting", "good", true
    end
    return "Not hosting", "label", false
end

local SNAP_SIDES = { "left", "right", "top", "bottom" }

-- Pick the nearest dock edge and the tab's 0..1 place along it. Coordinates
-- are any consistent screen rect; tabW/tabH are the button's own size.
function D.SnapButton(centerX, centerY, tabW, tabH, left, right, bottom, top)
    if
        not (
            plainNumber(centerX)
            and plainNumber(centerY)
            and plainNumber(tabW)
            and plainNumber(tabH)
            and plainNumber(left)
            and plainNumber(right)
            and plainNumber(bottom)
            and plainNumber(top)
        )
    then
        return nil
    end
    if right < left then
        left, right = right, left
    end
    if top < bottom then
        bottom, top = top, bottom
    end
    local distances = {
        left = math.abs(centerX - left),
        right = math.abs(centerX - right),
        top = math.abs(centerY - top),
        bottom = math.abs(centerY - bottom),
    }
    local side, best = nil, nil
    for _, key in ipairs(SNAP_SIDES) do
        local distance = distances[key]
        if best == nil or distance < best then
            side, best = key, distance
        end
    end
    local pos
    if side == "left" or side == "right" then
        local travel = (top - bottom) - tabH
        if travel > 0 then
            pos = (top - (centerY + tabH / 2)) / travel
        else
            pos = 0
        end
    else
        local travel = (right - left) - tabW
        if travel > 0 then
            pos = ((centerX - tabW / 2) - left) / travel
        else
            pos = 0
        end
    end
    if pos < 0 then
        pos = 0
    elseif pos > 1 then
        pos = 1
    end
    return side, pos
end

-- Magetunnel's HostStatus order: hosting off, ruleset, invisibility, resting.
function D.MagetunnelStatus(db, global, resting)
    if type(db) ~= "table" then
        return nil
    end
    if not isTrue(db.open) then
        return "Hosting off", "label"
    end
    local ruleset = db.ruleset
    if not plainString(ruleset) or not RULESETS[ruleset] then
        return "Choose a ruleset", "warn"
    end
    if type(global) == "table" and isTrue(global.invisible) then
        return "Invisible", "warn"
    end
    if not isTrue(resting) then
        return "Hosts when resting", "label"
    end
    return "Hosting while resting", "good"
end
