local _, ns = ...

-- Writing Forever Leveling BiS's weights into Glowey's Gear's own saved tables,
-- and putting the player's back when the feature goes off. Only Glowey's Custom
-- record is written; Auto, the named specs and Leveling keep Glowey's numbers.
-- Two records per class: what the player had (saved) and what we last wrote
-- (wrote), so a stat the player changed while the feature was on survives the
-- restore.
local DUI = ns.DUI
local D = ns.GloweyData

local S = {}
ns.GloweySync = S

local function finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- One level of a weights table, numbers only (a Glowey weight is a number).
local function copy(t)
    local out = {}
    if type(t) == "table" then
        for k, v in pairs(t) do
            if finite(v) then
                out[k] = v
            end
        end
    end
    return out
end

-- GloweyGearDB.custom[class]: { base = "auto" | "none" | <spec key>, weights = {} }.
local function copyRecord(rec)
    local weights = type(rec) == "table" and type(rec.weights) == "table" and copy(rec.weights) or {}
    return { base = type(rec) == "table" and rec.base or nil, weights = weights }
end

-- The same keys and the same numbers, exactly.
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    for k, v in pairs(a) do
        if b[k] ~= v then
            return false
        end
    end
    for k in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end

local function sameRecord(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    if a.base ~= b.base then
        return false
    end
    return same(type(a.weights) == "table" and a.weights or {}, type(b.weights) == "table" and b.weights or {})
end

-- Glowey's own option pages: the "gear" page's Spec picker and the "weights"
-- page's Based On row are the two rows whose setters clear Glowey's caches.
local function gloweyPages()
    local ok, mod = pcall(DUI.GetModule, DUI, "GloweyGear")
    if not ok or type(mod) ~= "table" or type(mod.options) ~= "table" then
        return nil
    end
    local pages = mod.options.pages
    return type(pages) == "table" and pages or nil
end

local function eachItem(page, fn)
    for _, group in ipairs(page.groups) do
        if type(group) == "table" and type(group.items) == "table" then
            for _, item in ipairs(group.items) do
                if fn(item) then
                    return true
                end
            end
        end
    end
    return false
end

-- A dropdown with a getter and a setter whose value is Auto, Custom or a spec
-- key: the Spec picker, on the "gear" page.
local function specRow()
    local pages = gloweyPages()
    if not pages then
        return nil
    end
    for _, page in ipairs(pages) do
        if type(page) == "table" and page.id == "gear" and type(page.groups) == "table" then
            local found = nil
            eachItem(page, function(item)
                if type(item) ~= "table" or type(item.get) ~= "function" or type(item.set) ~= "function" then
                    return false
                end
                local ok, value = pcall(item.get)
                if ok and D.ChoiceKey(value) then
                    found = item
                    return true
                end
                return false
            end)
            if found then
                return found
            end
        end
    end
    return nil
end

-- The "Based On" row: the second row of the first group of the "weights" page
-- (the first is "Weights to Edit").
local function baseRow()
    local pages = gloweyPages()
    if not pages then
        return nil
    end
    for _, page in ipairs(pages) do
        if type(page) == "table" and page.id == "weights" and type(page.groups) == "table" then
            local group = page.groups[1]
            local items = type(group) == "table" and group.items
            local item = type(items) == "table" and items[2]
            if type(item) ~= "table" or item.type ~= "dropdown" then
                return nil
            end
            if type(item.get) ~= "function" or type(item.set) ~= "function" then
                return nil
            end
            return item
        end
    end
    return nil
end

-- What Glowey's Spec picker answers now: "auto", "CUSTOM", or a spec key.
function S.Choice()
    local pages = gloweyPages()
    if not pages then
        return nil
    end
    for _, page in ipairs(pages) do
        if type(page) == "table" and page.id == "gear" and type(page.groups) == "table" then
            local choice = nil
            eachItem(page, function(item)
                if type(item) ~= "table" then
                    return false
                end
                if item.type ~= "dropdown" or type(item.get) ~= "function" then
                    return false
                end
                if type(item.set) ~= "function" then
                    return false
                end
                local ok, value = pcall(item.get)
                if ok and D.ChoiceKey(value) then
                    choice = value
                    return true
                end
                return false
            end)
            if choice then
                return choice
            end
        end
    end
    return nil
end

local printedReload = false

-- Glowey builds its scoring weights once and repaints its options page through a
-- guarded DaylightUI call. A write past its own setters leaves both behind, so
-- one of its own setters is called: "Based On" for a Custom change (it empties
-- every cache), the Spec picker otherwise (it clears the who/context pair).
function S.Nudge(clearSpecCache, class, finalCustom)
    local G = D.DB()
    local cleared = false
    if clearSpecCache then
        local row = baseRow()
        if row then
            local ok, value = pcall(row.get)
            if ok and (value == "auto" or value == "none" or D.ChoiceKey(value)) then
                local wrote, applied = pcall(row.set, value == "none" and "auto" or "none")
                if wrote and applied == true then
                    -- (The setter leaves Based On where it was given it: None.)
                    pcall(row.set, "none")
                    cleared = true
                end
            end
        end
        -- (A Custom record the player never had is created by SetBase; and
        -- SetBase's own clear left this class's record where we want it.)
        if G and type(class) == "string" then
            if finalCustom ~= nil then
                if type(G.custom) ~= "table" then
                    G.custom = {}
                end
                G.custom[class] = copyRecord(finalCustom)
            elseif type(G.custom) == "table" then
                G.custom[class] = nil
            end
        end
    end
    if not cleared then
        local row = specRow()
        local nudged = false
        if row then
            local ok, value = pcall(row.get)
            if ok and D.ChoiceKey(value) then
                pcall(row.set, value)
                nudged = true
            end
        end
        if not nudged and not printedReload then
            printedReload = true
            ns.Print("Gear Weights: Glowey's Gear will use the new weights after /reload.")
        end
    end
    -- (Glowey's MyWeights.RefreshPanel redraws the same page after a write of its
    -- own; its rows are ours to refresh here, guarded the same way.)
    local P = type(DUI) == "table" and rawget(DUI, "OptionsPanel") or nil
    if type(P) == "table" and type(P.IsShown) == "function" and type(P.Refresh) == "function" then
        pcall(function()
            if P:IsShown() then
                P:Refresh()
            end
        end)
    end
end

-- Put one spec's table back: the stats the player changed or added since stay,
-- the ones we wrote and they did not touch go back to what they were, and the
-- ones they deleted stay deleted.
local function restoreSpec(G, saved, wrote, class, spec)
    local wClass = type(G.weights) == "table" and G.weights[class] or nil
    local orig = type(saved[class]) == "table" and saved[class][spec] or nil
    local written = (type(wrote[class]) == "table" and wrote[class][spec]) or {}
    local cur = type(wClass) == "table" and wClass[spec] or nil
    if type(saved[class]) == "table" then
        saved[class][spec] = nil
    end
    if type(wrote[class]) == "table" then
        wrote[class][spec] = nil
    end
    if wClass ~= nil and type(wClass) ~= "table" then
        return false
    end
    if cur == nil or type(cur) ~= "table" then
        return false
    end
    local out = copy(orig)
    for k, v in pairs(cur) do
        if written[k] ~= v then
            out[k] = v
        end
    end
    for k in pairs(written) do
        if cur[k] == nil then
            out[k] = nil
        end
    end
    if same(out, cur) then
        return false
    end
    if next(out) == nil then
        G.weights[class][spec] = nil
    else
        G.weights[class][spec] = out
    end
    return true
end

-- Put Custom back the same way: its Base On, and each stat.
local function restoreCustom(G, saved, wrote, class)
    local record = type(saved[class]) == "table" and saved[class].custom
    local written = (type(wrote[class]) == "table" and wrote[class].custom) or {}
    local cur = type(G.custom) == "table" and G.custom[class] or nil
    if type(saved[class]) == "table" then
        saved[class].custom = nil
    end
    if type(wrote[class]) == "table" then
        wrote[class].custom = nil
    end
    if type(cur) ~= "table" then
        return false, nil
    end
    local writtenW = type(written.weights) == "table" and written.weights or {}
    local curW = type(cur.weights) == "table" and cur.weights or {}
    local orig = type(record) == "table" and record or {}
    local outBase = orig.base
    local outWeights = copy(orig.weights)
    if cur.base ~= written.base then
        outBase = cur.base
    end
    for k, v in pairs(curW) do
        if writtenW[k] ~= v then
            outWeights[k] = v
        end
    end
    for k in pairs(writtenW) do
        if curW[k] == nil then
            outWeights[k] = nil
        end
    end
    local out = { base = outBase, weights = outWeights }
    if record == false and outBase == nil and next(outWeights) == nil then
        out = nil
    end
    local changed = false
    if out == nil then
        if G.custom[class] ~= nil then
            G.custom[class] = nil
            changed = true
        end
    elseif not sameRecord(cur, out) then
        G.custom[class] = out
        changed = true
    end
    local final = type(G.custom) == "table" and G.custom[class] or nil
    return changed, final ~= nil and copyRecord(final) or nil
end

-- The previous version wrote every spec's table. Put those back once, so the
-- only table this version owns is Custom.
local function restoreLegacySpecs(G, saved, wrote, class)
    local records = type(saved[class]) == "table" and saved[class] or nil
    if not records then
        return false
    end
    local specs = {}
    for spec in pairs(records) do
        if spec ~= "custom" then
            specs[#specs + 1] = spec
        end
    end
    table.sort(specs)
    local changed = false
    for _, spec in ipairs(specs) do
        if restoreSpec(G, saved, wrote, class, spec) then
            changed = true
        end
    end
    return changed
end

local function level(value)
    local n = tonumber(value) or tonumber(UnitLevel("player")) or 1
    return math.max(1, math.min(n, 60))
end

-- A hand's DPS from a hand's min, max and attack speed.
local function handDps(min, max, speed)
    if type(min) ~= "number" or type(max) ~= "number" or type(speed) ~= "number" then
        return nil
    end
    if ns.IsSecret(min) or ns.IsSecret(max) or ns.IsSecret(speed) then
        return nil
    end
    if speed <= 0 or max <= 0 then
        return nil
    end
    return ((min + max) / 2) / speed
end

-- The worn hands' DPS: the figure FLB's flat speed weight is converted at
-- (Data.lua Map). UnitDamage returns main-hand min/max then off-hand min/max
-- (its bonus values are ignored); UnitAttackSpeed returns each hand's speed.
-- Unreadable hands leave the speed weights at 0, which is a missing preference
-- rather than a number off by the whole DPS figure.
local function referenceDps()
    if type(UnitDamage) ~= "function" or type(UnitAttackSpeed) ~= "function" then
        return nil
    end
    local okDamage, min, max, ohMin, ohMax = pcall(UnitDamage, "player")
    if not okDamage then
        return nil
    end
    local okSpeed, mainSpeed, offSpeed = pcall(UnitAttackSpeed, "player")
    if not okSpeed then
        return nil
    end
    return { mh = handDps(min, max, mainSpeed), oh = handDps(ohMin, ohMax, offSpeed) }
end

-- Write Forever Leveling BiS's weights for the class into Glowey's Custom record
-- (and put back any table the previous version wrote). Returns true when
-- Glowey's tables changed.
function S.Apply(db, atLevel, force)
    if type(db) ~= "table" or not D.Available() or not D.Ready() then
        return false
    end
    local want, class, spec = D.ChosenWeights(level(atLevel), referenceDps())
    if type(want) ~= "table" or type(class) ~= "string" or type(spec) ~= "string" then
        return false
    end
    local G = D.DB()
    db.gloweySaved = type(db.gloweySaved) == "table" and db.gloweySaved or {}
    db.gloweyWrote = type(db.gloweyWrote) == "table" and db.gloweyWrote or {}
    local saved, wrote = db.gloweySaved, db.gloweyWrote
    saved[class] = type(saved[class]) == "table" and saved[class] or {}
    wrote[class] = type(wrote[class]) == "table" and wrote[class] or {}
    local changed = restoreLegacySpecs(G, saved, wrote, class)
    local record = { base = "none", weights = copy(want) }
    -- (A new table each time: Glowey's cache is keyed by the table.)
    local cur = G.custom[class]
    if cur ~= nil and type(cur) ~= "table" then
        -- (Data we cannot write: leave it, and keep no record of it.)
        saved[class].custom = nil
        wrote[class].custom = nil
        return changed
    end
    if saved[class].custom == nil then
        saved[class].custom = type(cur) == "table" and copyRecord(cur) or false
    end
    if not sameRecord(cur, record) then
        G.custom[class] = copyRecord(record)
        changed = true
    end
    wrote[class].custom = copyRecord(record)
    -- (Silent while Glowey's Spec picker is not Custom: nothing scores from
    -- Custom until the player picks it, and picking it clears Glowey's caches.)
    if (changed or force) and S.Choice() == "CUSTOM" then
        S.Nudge(true, class, copyRecord(record))
    end
    return changed
end

-- Put every record back. Returns true when Glowey's tables changed.
function S.Restore(db)
    if type(db) ~= "table" then
        return false
    end
    local G = D.DB()
    if not G then
        return false
    end
    local saved = type(db.gloweySaved) == "table" and db.gloweySaved or nil
    if not saved then
        return false
    end
    local wrote = type(db.gloweyWrote) == "table" and db.gloweyWrote or {}
    local ok, _, me = pcall(UnitClass, "player")
    if not ok or type(me) ~= "string" then
        me = nil
    end
    local changed, customMe, finalCustom = false, false, nil
    for class, records in pairs(saved) do
        if type(class) == "string" and type(records) == "table" then
            wrote[class] = type(wrote[class]) == "table" and wrote[class] or {}
            if restoreLegacySpecs(G, saved, wrote, class) then
                changed = true
            end
            if records.custom ~= nil then
                local restored, final = restoreCustom(G, saved, wrote, class)
                if restored then
                    changed = true
                end
                -- (Only a Custom restore for this character may hand Nudge its
                -- record: Nudge's own branch deletes what it is not given.)
                if class == me then
                    customMe, finalCustom = true, final
                end
            end
            saved[class] = nil
            wrote[class] = nil
        end
    end
    if changed then
        S.Nudge(customMe and S.Choice() == "CUSTOM", me, finalCustom)
        return true
    end
    return false
end
