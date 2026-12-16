local _, ns = ...

-- Forever Leveling BiS's stat weights, read through its public API and named the
-- way Glowey's Gear names the stats it scores. Pure: no frames, no writes, and
-- every cross-addon call guarded, so this file is the whole contract and a test
-- can read it without a client.
local D = {}
ns.GloweyData = D

-- Every spec Glowey's Gear scores, in its own upper-case keys, per class.
D.SPECS = {
    WARRIOR = { "ARMS", "FURY", "PROTECTION", "LEVELING" },
    PALADIN = { "HOLY", "PROTECTION", "RETRIBUTION", "LEVELING" },
    HUNTER = { "BEAST_MASTERY", "MARKSMANSHIP", "SURVIVAL", "LEVELING" },
    ROGUE = { "ASSASSINATION", "COMBAT", "SUBTLETY", "LEVELING" },
    PRIEST = { "DISCIPLINE", "HOLY", "SHADOW", "LEVELING" },
    SHAMAN = { "ELEMENTAL", "ENHANCEMENT", "RESTORATION", "LEVELING" },
    MAGE = { "ARCANE", "FIRE", "FROST", "LEVELING" },
    WARLOCK = { "AFFLICTION", "DEMONOLOGY", "DESTRUCTION", "LEVELING" },
    DRUID = { "BALANCE", "FERAL_CAT", "FERAL_BEAR", "RESTORATION", "LEVELING" },
}

-- The 37 keys Glowey's own Data/Weights.lua names, plus BONUS_ARMOR, MH_SPEED,
-- OH_SPEED and RANGED_SPEED (added by Glowey's withBonusArmor/withSpeed; ranged
-- speed counts for nothing, so it stays 0 and still clears a weight set by hand).
D.KEYS = {
    "STR",
    "AGI",
    "STA",
    "INT",
    "SPI",
    "AP",
    "RAP",
    "FERAL_AP",
    "SPELL_DMG",
    "HEAL",
    "SPELL_DMG_ARCANE",
    "SPELL_DMG_FIRE",
    "SPELL_DMG_FROST",
    "SPELL_DMG_HOLY",
    "SPELL_DMG_NATURE",
    "SPELL_DMG_SHADOW",
    "HIT",
    "CRIT",
    "SPELL_HIT",
    "SPELL_CRIT",
    "HASTE",
    "EXPERTISE",
    "ARMOR_PEN",
    "MH_DPS",
    "OH_DPS",
    "RANGED_DPS",
    "MH_SPEED",
    "OH_SPEED",
    "RANGED_SPEED",
    "ARMOR",
    "BONUS_ARMOR",
    "HEALTH",
    "MANA",
    "DODGE",
    "PARRY",
    "BLOCK",
    "BLOCK_VALUE",
    "DEFENSE",
    "MP5",
    "HP5",
    "SPELL_PEN",
}

-- FLB's key spelled as Glowey's: one stat, one weight, no conversion.
local FLB_KEY = {
    str = "STR",
    agi = "AGI",
    sta = "STA",
    int = "INT",
    spi = "SPI",
    atkpwr = "AP",
    rgdatkpwr = "RAP",
    feratkpwr = "FERAL_AP",
    arcsplpwr = "SPELL_DMG_ARCANE",
    firsplpwr = "SPELL_DMG_FIRE",
    frosplpwr = "SPELL_DMG_FROST",
    holsplpwr = "SPELL_DMG_HOLY",
    natsplpwr = "SPELL_DMG_NATURE",
    shasplpwr = "SPELL_DMG_SHADOW",
    hitPct = "HIT",
    critPct = "CRIT",
    hastePct = "HASTE",
    expPct = "EXPERTISE",
    dodgePct = "DODGE",
    parryPct = "PARRY",
    blockPct = "BLOCK",
    block = "BLOCK_VALUE",
    defrtng = "DEFENSE",
    armor = "ARMOR",
    armorbonus = "BONUS_ARMOR",
    manargn = "MP5",
    healthrgn = "HP5",
    dps = "MH_DPS",
    ohDps = "OH_DPS",
    rangedDps = "RANGED_DPS",
    splpen = "SPELL_PEN",
    health = "HEALTH",
    mana = "MANA",
}

local function finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- A weight as Glowey's Spec.Effective takes it: a finite number, negatives are
-- no preference (Glowey ignores them), so they count as 0 here.
local function weight(n)
    if not finite(n) then
        return 0
    end
    return n > 0 and n or 0
end

-- Forever Leveling BiS's public API, or nil while it is absent or too old.
function D.FLB()
    local api = _G.ForeverLevelingBiS_API
    if type(api) ~= "table" then
        return nil
    end
    if (tonumber(api.version) or 0) < 2 then
        return nil
    end
    if type(api.GetWeights) ~= "function" or type(api.GetSpec) ~= "function" then
        return nil
    end
    if type(api.GetSpecs) ~= "function" then
        return nil
    end
    return api
end

function D.Glowey()
    local api = _G.GloweyGearAPI
    return type(api) == "table" and api or nil
end

function D.DB()
    local db = _G.GloweyGearDB
    return type(db) == "table" and db or nil
end

function D.Available()
    return D.FLB() ~= nil and D.Glowey() ~= nil
end

-- Both addons are here and Glowey has its saved Custom table to write into.
function D.Ready()
    if not D.Available() then
        return false
    end
    local db = D.DB()
    return db ~= nil and type(db.custom) == "table"
end

-- The class and FLB spec Forever Leveling BiS scores for now, or nil.
function D.Active()
    local api = D.FLB()
    if not api then
        return nil
    end
    local ok, spec, _, class = pcall(api.GetSpec)
    if not ok or type(spec) ~= "string" or type(class) ~= "string" then
        return nil
    end
    if not D.SPECS[class] then
        return nil
    end
    return class, spec
end

-- A value Glowey's Spec picker answers with: Auto, Custom, or a spec key.
function D.ChoiceKey(value)
    if value == "auto" or value == "CUSTOM" then
        return true
    end
    if type(value) ~= "string" then
        return false
    end
    for _, specs in pairs(D.SPECS) do
        for _, key in ipairs(specs) do
            if key == value then
                return true
            end
        end
    end
    return false
end

-- One FLB weights table as a Glowey one: every key Glowey scores is present, at
-- 0 unless FLB weights it, so the numbers make up a whole table for Glowey's
-- Custom record.
-- `refDps` = { mh = <hand DPS>, oh = <hand DPS> } is the hand DPS the speed
-- weights are converted at; see below. Without it the speed weights stay 0.
function D.Map(stats, refDps)
    local out = {}
    for _, key in ipairs(D.KEYS) do
        out[key] = 0
    end
    if type(stats) ~= "table" then
        return out
    end
    for flb, key in pairs(FLB_KEY) do
        out[key] = weight(stats[flb])
    end
    -- Glowey folds a generic spell power item into both SPELL_DMG and HEAL, and
    -- FLB's own table spells that as damage + heal for a generic weight.
    local damage, heal = weight(stats.spldmg), weight(stats.splheal)
    local generic = weight(stats.splpwr)
    out.SPELL_DMG = damage + math.max(0, generic - damage - heal)
    out.HEAL = heal
    -- FLB weighs weapon speed in points per 0.1 s, a flat number whatever the
    -- weapon's DPS. Glowey weighs it in percent of the hand's own DPS per second
    -- (Score.SpeedWorth: hand DPS x its weight x percent / 100 x seconds), so the
    -- conversion needs that hand's DPS: a second slower is 10 x FLB's weight,
    -- which at hand DPS D is 1000 x weight / (D x MH_DPS) percent. Off hand: the
    -- sign flips, because Glowey counts seconds faster there.
    local ref = type(refDps) == "table" and refDps or {}
    local mhRef = finite(ref.mh) and ref.mh > 0 and ref.mh or nil
    local ohRef = finite(ref.oh) and ref.oh > 0 and ref.oh or nil
    local dps, speed = out.MH_DPS, stats.speed
    out.MH_SPEED = (dps > 0 and mhRef and finite(speed)) and math.max(0, 1000 * speed / (dps * mhRef)) or 0
    local ohDps, ohSpeed = out.OH_DPS, stats.ohSpeed
    out.OH_SPEED = (ohDps > 0 and ohRef and finite(ohSpeed)) and math.max(0, -1000 * ohSpeed / (ohDps * ohRef)) or 0
    return out
end

-- The weights Forever Leveling BiS is set to now, as Glowey's Custom table:
-- the mapped weights, the class and the FLB spec, or nil.
function D.ChosenWeights(level, refDps)
    local class, spec = D.Active()
    if not class then
        return nil
    end
    local ok, stats = pcall(D.FLB().GetWeights, class, spec, level)
    if not ok or type(stats) ~= "table" then
        return nil
    end
    return D.Map(stats, refDps), class, spec
end
