local _, ns = ...

-- Spell math: what a spell's tooltip says it does, turned into per-second and
-- per-mana rates. Pure string work; the client is read only in Stats.
local D = {}
ns.TooltipsData = D

local BASE_GCD = 1.5
local MIN_GCD = 0.75
local MAX_CACHE = 256

-- The cooldown an instant spell waits for: 1.5 sec shortened by haste, never
-- under 0.75. The client exposes no per-spell GCD (Wow.exe has no GetSpellGCD,
-- only UnitSpellHaste and GetSpellCooldown), so an ability with a shorter one of
-- its own is measured at the player's.
function D.GCD()
    local read = _G.UnitSpellHaste
    if type(read) ~= "function" then
        return BASE_GCD
    end
    local ok, haste = pcall(read, "player")
    if not ok or type(haste) ~= "number" or ns.IsSecret(haste) or haste <= 0 then
        return BASE_GCD
    end
    local gcd = BASE_GCD / (1 + haste / 100)
    if gcd < MIN_GCD then
        return MIN_GCD
    end
    return gcd
end

-- Tooltip markup (colour, texture, atlas, link), then line breaks, which end a
-- sentence rather than a clause.
local STRIP = { "|c%x%x%x%x%x%x%x%x", "|r", "|T.-|t", "|A.-|a", "|H.-|h", "|h" }
local BOUNDARY = "[.;!?,]"
local SEPARATORS = { "and", "but", "then" }

-- A number followed by one of these words is a count or a duration, never an
-- amount of damage or healing.
local UNITS = {
    sec = true,
    secs = true,
    second = true,
    seconds = true,
    min = true,
    mins = true,
    minute = true,
    minutes = true,
    hour = true,
    hours = true,
    hr = true,
    hrs = true,
    day = true,
    days = true,
    yard = true,
    yards = true,
    yd = true,
    yds = true,
    meter = true,
    meters = true,
    metre = true,
    metres = true,
    target = true,
    targets = true,
    enemy = true,
    enemies = true,
    ally = true,
    allies = true,
    charge = true,
    charges = true,
    stack = true,
    stacks = true,
    point = true,
    points = true,
    level = true,
    levels = true,
    mana = true,
    rage = true,
    energy = true,
    focus = true,
    runic = true,
    power = true,
    combo = true,
    combos = true,
    application = true,
    applications = true,
    time = true,
    times = true,
    percent = true,
}

-- "Absorbs 100 damage" is a shield, not a hit.
local MITIGATION = { "absorb", "prevent", "reduc", "mitigat", "resist", "block", "dodge", "parry" }

local function clean(text)
    for _, pattern in ipairs(STRIP) do
        text = text:gsub(pattern, " ")
    end
    text = text:gsub("|n", ". "):gsub("\r", ". "):gsub("\n", ". ")
    text = text:gsub("\194\160", " "):gsub("\226\128\175", " ")
    for _ = 1, 3 do
        text = text:gsub("(%d),(%d%d%d)%f[%D]", "%1%2")
    end
    return text:lower()
end

-- The clause a number sits in: from the last of [.;!?,], "and", "but" or
-- "then", to the first of them after the number. A keyword in a later clause
-- must not classify an earlier amount.
local function clauseStart(text, position)
    local start = 1
    local index = 1
    while true do
        local at = text:find(BOUNDARY, index)
        if not at or at >= position then
            break
        end
        start = at + 1
        index = at + 1
    end
    for _, word in ipairs(SEPARATORS) do
        local edge = "%f[%a]" .. word .. "%f[%A]"
        local index2 = 1
        while true do
            local from, to = text:find(edge, index2)
            if not from or from >= position then
                break
            end
            if to + 1 > start then
                start = to + 1
            end
            index2 = to + 1
        end
    end
    return start
end

local function clauseStop(text, position)
    local stop = #text + 1
    local at = text:find(BOUNDARY, position)
    if at and at < stop then
        stop = at
    end
    for _, word in ipairs(SEPARATORS) do
        local from = text:find("%f[%a]" .. word .. "%f[%A]", position)
        if from and from < stop then
            stop = from
        end
    end
    return stop
end

local function sentenceStart(text, position)
    local start = 1
    local index = 1
    while true do
        local at = text:find("[.;!?]", index)
        if not at or at >= position then
            break
        end
        start = at + 1
        index = at + 1
    end
    return start
end

local function sentenceStop(text, position)
    return text:find("[.;!?]", position) or (#text + 1)
end

local function mitigates(before)
    local tail = before:sub(-24)
    for _, word in ipairs(MITIGATION) do
        if tail:find(word, 1, true) then
            return true
        end
    end
    return false
end

-- A percentage, a count, a shield or a buff's "increases it by 50" is not an
-- amount the spell deals or heals.
local function excluded(before, after)
    if after:find("^%s*%%") then
        return true
    end
    local word = after:match("^%s*([%a]+)")
    if word and UNITS[word] then
        return true
    end
    if mitigates(before) then
        return true
    end
    return before:find("%f[%a]%a*by%s*$") ~= nil
end

local function collect(text)
    local kept = {}
    for s, digits, e in text:gmatch("()(%d+%.?%d*)()") do
        if digits:sub(-1) == "." then
            digits = digits:sub(1, -2)
            e = e - 1
        end
        local value = tonumber(digits)
        if value then
            local before = text:sub(clauseStart(text, s), s - 1)
            local after = text:sub(e + 1, clauseStop(text, e) - 1)
            if not excluded(before, after) then
                kept[#kept + 1] = { s = s, e = e, value = value, before = before, after = after }
            end
        end
    end
    return kept
end

local function classify(text, kept)
    for _, span in ipairs(kept) do
        if span.after:find("%f[%a]damage%f[%A]") then
            span.kind = "damage"
        elseif span.before:find("%f[%a]heals?%f[%A]") or span.before:find("restor", 1, true) then
            span.kind = "heal"
        elseif span.after:find("%f[%a]heals?%f[%A]") then
            span.kind = "heal"
        else
            -- A heal over time states its total once: "Heals the target for 300
            -- over 15 sec" has no keyword beside the second amount.
            local sentence = text:sub(sentenceStart(text, span.s), sentenceStop(text, span.e) - 1)
            if not sentence:find("%f[%a]damage%f[%A]") then
                if sentence:find("%f[%a]heals?%f[%A]") or sentence:find("restor", 1, true) then
                    span.kind = "heal"
                end
            end
        end
    end
end

local function link(text, a, b)
    local between = text:sub(a.e + 1, b.s - 1)
    return (between:gsub("^%s*(.-)%s*$", "%1"))
end

local function isLink(value)
    return value == "to" or value == "-"
end

-- "100 to 120 damage": whichever end carries the keyword, the pair is one
-- amount.
local function inherit(text, kept)
    for index = 1, #kept - 1 do
        local a, b = kept[index], kept[index + 1]
        if isLink(link(text, a, b)) and (a.kind == nil) ~= (b.kind == nil) then
            a.kind = a.kind or b.kind
            b.kind = b.kind or a.kind
        end
    end
end

local function amounts(text, kept)
    local out = {}
    local index = 1
    while index <= #kept do
        local span = kept[index]
        local following = kept[index + 1]
        if following and span.kind == following.kind and isLink(link(text, span, following)) then
            out[#out + 1] = {
                kind = span.kind,
                value = (span.value + following.value) / 2,
                s = span.s,
                e = following.e,
            }
            index = index + 2
        else
            out[#out + 1] = { kind = span.kind, value = span.value, s = span.s, e = span.e }
            index = index + 1
        end
    end
    return out
end

local function secondsOf(value, unit)
    if type(value) ~= "number" or value <= 0 then
        return nil
    end
    if unit:find("^sec") then
        return value
    elseif unit:find("^min") then
        return value * 60
    elseif unit:find("^hou") or unit:find("^hr") then
        return value * 3600
    end
    return nil
end

-- "every 2 sec for 10 sec" repeats, so its amount is multiplied; "over 10 sec"
-- states the total already. A bare "for 8 sec" is a debuff's own duration and
-- says nothing about the amount.
local function readTime(window)
    local periodic, multiplier, duration = false, 1, nil
    local everyStart, everyEnd, everyValue, everyUnit = window:find("every (%d+%.?%d*)%s*(%a+)")
    if everyStart then
        periodic = true
        local interval = secondsOf(tonumber(everyValue), everyUnit)
        local _, _, totalValue, totalUnit = window:find("for (%d+%.?%d*)%s*(%a+)", everyEnd + 1)
        local total = secondsOf(tonumber(totalValue), totalUnit)
        if interval and total then
            multiplier = math.max(1, math.floor(total / interval + 0.5))
            duration = total
        end
    else
        local overStart, _, overValue, overUnit = window:find("over (%d+%.?%d*)%s*(%a+)")
        if overStart then
            periodic = true
            duration = secondsOf(tonumber(overValue), overUnit)
        end
    end
    return periodic, multiplier, duration
end

function D.Parse(text)
    if type(text) ~= "string" or text == "" or ns.IsSecret(text) then
        return nil
    end
    local scan = clean(text)
    local kept = collect(scan)
    if #kept == 0 then
        return nil
    end
    classify(scan, kept)
    inherit(scan, kept)
    local damage, healing = nil, nil
    local directDamage, directHealing = nil, nil
    local periodicDamage, periodicHealing = nil, nil
    local duration = nil
    local list = amounts(scan, kept)
    for index, amount in ipairs(list) do
        if amount.kind then
            local following = list[index + 1]
            local stop = sentenceStop(scan, amount.e)
            if following and following.s < stop then
                stop = following.s
            end
            local isPeriodic, multiplier, stated = readTime(scan:sub(amount.e + 1, stop - 1))
            if stated and (duration == nil or stated > duration) then
                duration = stated
            end
            local total = amount.value * multiplier
            if amount.kind == "damage" then
                damage = (damage or 0) + total
                if isPeriodic then
                    periodicDamage = (periodicDamage or 0) + total
                else
                    directDamage = (directDamage or 0) + total
                end
            else
                healing = (healing or 0) + total
                if isPeriodic then
                    periodicHealing = (periodicHealing or 0) + total
                else
                    directHealing = (directHealing or 0) + total
                end
            end
        end
    end
    if not damage and not healing then
        return nil
    end
    return {
        damage = damage,
        healing = healing,
        directDamage = directDamage,
        directHealing = directHealing,
        periodicDamage = periodicDamage,
        periodicHealing = periodicHealing,
        duration = duration,
    }
end

local function rate(part, seconds)
    if part and seconds then
        return part / seconds
    end
end

local function add(a, b)
    if a and b then
        return a + b
    end
    return a or b
end

-- A direct part is measured over the cast, or the GCD for an instant; a tick is
-- measured over its own duration. Adding the two keeps Fireball's 40 DPS hit
-- visible instead of dividing the whole spell by its 8 sec tick window.
-- Cooldowns stay out: DPS describes the spell's own cast/effect window.
function D.Rates(parsed, castMs, mana, gcd)
    if type(parsed) ~= "table" then
        return nil
    end
    local cast = type(castMs) == "number" and not ns.IsSecret(castMs) and castMs > 0 and castMs / 1000 or nil
    local instant = type(gcd) == "number" and not ns.IsSecret(gcd) and gcd > 0 and gcd or D.GCD()
    local duration = parsed.duration
    if duration and cast and cast > duration then
        duration = cast
    end
    local pool = type(mana) == "number" and not ns.IsSecret(mana) and mana > 0 and mana or nil
    local out = { damage = parsed.damage, healing = parsed.healing, mana = pool }
    out.dps = add(rate(parsed.directDamage, cast or instant), rate(parsed.periodicDamage, duration))
    out.dpm = rate(parsed.damage, pool)
    out.hps = add(rate(parsed.directHealing, cast or instant), rate(parsed.periodicHealing, duration))
    out.hpm = rate(parsed.healing, pool)
    return out
end

local function secretTable(value)
    local check = _G.issecrettable
    return type(check) == "function" and check(value) == true
end

local function readCast(C, spellID)
    local getInfo = C.GetSpellInfo
    if type(getInfo) ~= "function" then
        return nil
    end
    local ok, info = pcall(getInfo, spellID)
    if not ok or type(info) ~= "table" or secretTable(info) then
        return nil
    end
    local cast = info.castTime
    if type(cast) ~= "number" or ns.IsSecret(cast) or cast <= 0 then
        return nil
    end
    return cast
end

local function readMana(C, spellID)
    local getCost = C.GetSpellPowerCost
    if type(getCost) ~= "function" then
        return nil
    end
    local ok, costs = pcall(getCost, spellID)
    if not ok or type(costs) ~= "table" or secretTable(costs) then
        return nil
    end
    local manaType = 0
    local enum = _G.Enum
    if type(enum) == "table" and type(enum.PowerType) == "table" and enum.PowerType.Mana ~= nil then
        manaType = enum.PowerType.Mana
    end
    for _, cost in ipairs(costs) do
        if type(cost) == "table" and not secretTable(cost) then
            local kind, amount = cost.type, cost.cost
            if not ns.IsSecret(kind) and not ns.IsSecret(amount) and kind == manaType then
                if type(amount) == "number" and amount > 0 then
                    return amount
                end
            end
        end
    end
    return nil
end

local cache, cached = {}, 0

local function remember(spellID, entry)
    if cache[spellID] == nil then
        if cached >= MAX_CACHE then
            cache, cached = {}, 0
        end
        cached = cached + 1
    end
    cache[spellID] = entry
end

function D.Invalidate()
    cache, cached = {}, 0
end

-- The client's own description already carries spell power, talents and
-- downranking: the numbers on the tooltip are the numbers we divide.
function D.Stats(spellID)
    if type(spellID) ~= "number" or ns.IsSecret(spellID) then
        return nil
    end
    local C = _G.C_Spell
    if type(C) ~= "table" then
        return nil
    end
    local getDescription = C.GetSpellDescription
    if type(getDescription) ~= "function" then
        return nil
    end
    -- A talent or a passive aura is not something the player casts, whatever
    -- its description claims it deals.
    local passive = C.IsSpellPassive
    if type(passive) == "function" then
        local ok, answer = pcall(passive, spellID)
        if ok and answer == true and not ns.IsSecret(answer) then
            return nil
        end
    end
    local ok, text = pcall(getDescription, spellID)
    if not ok or type(text) ~= "string" or text == "" or ns.IsSecret(text) then
        return nil
    end
    local hit = cache[spellID]
    if hit and hit.text == text and not hit.rates then
        return nil
    end
    local parsed = D.Parse(text)
    if not parsed then
        remember(spellID, { text = text, rates = false })
        return nil
    end
    local cast, mana = readCast(C, spellID), readMana(C, spellID)
    -- The GCD moves with haste, so a cached rate set is only reused while it is
    -- the same: a haste proc shows on the next hover.
    local gcd = D.GCD()
    if hit and hit.rates and hit.text == text and hit.cast == cast and hit.mana == mana and hit.gcd == gcd then
        return hit.rates
    end
    local rates = D.Rates(parsed, cast, mana, gcd)
    remember(spellID, { text = text, cast = cast, mana = mana, gcd = gcd, rates = rates })
    return rates
end

local function finite(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function D.PerSecond(value)
    if not finite(value) or value < 0 then
        return nil
    end
    if value >= 10 then
        return string.format("%.0f", value)
    end
    return string.format("%.1f", value)
end

function D.PerMana(value)
    if not finite(value) or value < 0 then
        return nil
    end
    if value >= 100 then
        return string.format("%.0f", value)
    end
    if value >= 10 then
        return string.format("%.1f", value)
    end
    return string.format("%.2f", value)
end
