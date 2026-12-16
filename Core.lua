local ADDON, ns = ...

-- A value the client keeps secret in a fight or under its restrictions: never
-- compared, never used as a key.
function ns.IsSecret(value)
    local check = issecretvalue
    return type(check) == "function" and check(value) == true
end

local DUI = _G.DaylightUI
if type(DUI) ~= "table" or type(DUI.API) ~= "table" or DUI.API.major ~= 1 then
    return
end
if (tonumber(DUI.API.minor) or 0) < 23 then
    return
end

local API = DUI.API
ns.ADDON, ns.DUI, ns.API = ADDON, DUI, API

ns.MODULE_QUESTS = "PsaltsPrismQuests"
ns.MODULE_TOOLTIPS = "PsaltsPrismTooltips"
ns.MODULE_CLASSCODEX = "PsaltsPrismClassCodex"
ns.MODULE_WEIGHTS = "PsaltsPrismGearWeights"
ns.MODULE_VOLUME = "PsaltsPrismVolume"
ns.MODULE_DROPS = "PsaltsPrismDrops"
ns.MODULE_GIVERS = "PsaltsPrismGivers"
ns.MODULE_TRAVEL = "PsaltsPrismTravel"
ns.MODULE_OVERLAPS = "PsaltsPrismOverlaps"
ns.MODULE_ABOUT = "PsaltsPrismAbout"

local PREFIX = "|cffd4af37Psalt's Prism|r: "

function ns.Print(text)
    print(PREFIX .. tostring(text))
end

-- A DaylightUI module's ns table, or nil while that module is off or absent.
function ns.ModuleNS(name)
    local get = DUI.GetModule
    if type(get) ~= "function" then
        return nil
    end
    local ok, mod = pcall(get, DUI, name)
    if not ok or type(mod) ~= "table" or not mod.enabled then
        return nil
    end
    return type(mod.ns) == "table" and mod.ns or nil
end

-- DaylightUI's quest journal, which our chain pane sits beside and whose rows
-- carry our counters. nil while that module is off or not built yet.
function ns.JournalNS()
    local get = DUI.GetModule
    if type(get) ~= "function" then
        return nil
    end
    local ok, mod = pcall(get, DUI, "Quests")
    if not ok or type(mod) ~= "table" or not mod.enabled then
        return nil
    end
    return type(mod.ns) == "table" and mod.ns or nil
end

-- DaylightUI_Quests' journal controller (Journal.lua): its own functions carry
-- the counters, and its frame is the one the chain pane sits beside.
function ns.JournalTable()
    local j = ns.JournalNS()
    local Journal = type(j) == "table" and j.Journal or nil
    return type(Journal) == "table" and Journal or nil
end

-- Plugin settings (me.Get/me.Set) are 1.23; quest title slots and custom
-- option rows are 1.22.
DUI:RegisterPlugin(ADDON, {
    needs = { 1, 23 },
    icon = "Interface\\AddOns\\PsaltsPrism\\Media\\prism-glyph.png",
    color = "d4af37",
    short = "Prism",
    blurb = "DaylightUI-native integration for other addons.",
})

ns.me = API.For(ADDON)

-- The plugin's own page. The version is the .toc's Version field, which the
-- release build rewrites from the tag; a folder synced straight from the
-- repository keeps the 0.0.0 placeholder, and the page names the newest
-- release in the generated changelog so the copy still has a baseline.
local function meta(field)
    local get = _G.C_AddOns and _G.C_AddOns.GetAddOnMetadata
    if type(get) ~= "function" then
        return nil
    end
    local ok, value = pcall(get, ADDON, field)
    if not ok or type(value) ~= "string" or ns.IsSecret(value) then
        return nil
    end
    value = value:match("^%s*(.-)%s*$")
    return value ~= "" and value or nil
end

local VERSION = meta("Version")
local AUTHOR = meta("Author")
local LICENSE = meta("X-License")
local WEBSITE = meta("X-Website")
local release = ns.Changelog

local versionLine
if VERSION == nil then
    versionLine = "Version unknown: the .toc could not be read."
elseif VERSION == "0.0.0" then
    versionLine = "Version 0.0.0: a development copy, not a release. Newest release in its changelog: "
        .. release.version
        .. " ("
        .. release.date
        .. ")."
else
    versionLine = "Version " .. VERSION .. "."
end

local aboutItems = {
    {
        type = "text",
        label = "DaylightUI-native integration for other addons: quest chains, tooltips, drop rates, "
            .. "quest giver tooltips, a class codex, gear weights and minimap volume. "
            .. "Every feature is off until you turn it on.",
    },
    { type = "text", label = versionLine },
}

-- Someone who lands here first should not have to guess where the switches are.
aboutItems[#aboutItems + 1] = {
    type = "text",
    label = "The Features page lists every module with a button to open it. /prism opens Features; add "
        .. "quests, tooltips, givers, classcodex, weights, volume, travel, overlaps or about to open another.",
}
aboutItems[#aboutItems + 1] = {
    type = "button",
    label = "Open changelog",
    text = "Open",
    desc = "What changed in the newest release.",
    search = "changelog release notes version changes",
    func = function()
        API.OpenOptions(ns.MODULE_ABOUT .. ".changelog")
    end,
}
if AUTHOR then
    aboutItems[#aboutItems + 1] = { type = "text", label = "By " .. AUTHOR .. "." }
end
if LICENSE then
    aboutItems[#aboutItems + 1] = { type = "text", label = "Licensed " .. LICENSE .. "." }
end
if WEBSITE then
    aboutItems[#aboutItems + 1] = { type = "text", label = "Source and releases: " .. WEBSITE }
end

local changelogItems = {}
for _, section in ipairs(release.sections) do
    changelogItems[#changelogItems + 1] = { type = "text", label = string.upper(section.label) .. ":" }
    for _, item in ipairs(section.items) do
        changelogItems[#changelogItems + 1] = { type = "text", label = "- " .. item }
    end
end

-- The Features page opens first in the plugin section and lists every module
-- in alphabetical order. Buttons are real DaylightUI option rows, so search
-- finds each module by name and opens it.
local function moduleButton(moduleId, label, desc, search)
    return {
        type = "button",
        label = label,
        text = "Open",
        desc = desc,
        search = search,
        func = function()
            API.OpenOptions(moduleId .. ".main")
        end,
    }
end

local featureItems = {
    moduleButton(
        ns.MODULE_ABOUT,
        "About",
        "What this addon is, its loaded version, author, licence and changelog.",
        "about version author license licence changelog release notes"
    ),
    moduleButton(
        ns.MODULE_CLASSCODEX,
        "Class Codex",
        "Character panel sidebar, talent build overlay and the ClassCodex compendium shell.",
        "classcodex class codex talent build overlay sidebar compendium"
    ),
    moduleButton(
        ns.MODULE_DROPS,
        "Drop rates",
        "Quest item drop rates from QuestieDB on creature tooltips.",
        "drop rates drops questie questiedb item chance creature tooltip"
    ),
    moduleButton(
        ns.MODULE_WEIGHTS,
        "Gear Weights",
        "Fills Glowey's Gear Custom stat weights from Forever Leveling BiS.",
        "gear weights stat weights glowey forever leveling bis custom spec"
    ),
    moduleButton(
        ns.MODULE_VOLUME,
        "Minimap volume",
        "Modifier + scroll over the minimap changes volume; modifier + middle-click toggles music.",
        "minimap volume sound audio music scroll wheel master speaker"
    ),
    moduleButton(
        ns.MODULE_OVERLAPS,
        "Overlaps",
        "Lists addons doing the same job and lets you choose which one to use.",
        "overlaps overlap conflict questchain btwquests addons"
    ),
    moduleButton(
        ns.MODULE_QUESTS,
        "Quest Chains",
        "A quest chain pane beside the journal, step counters, NPC offer icon and BtWQuests menu rows.",
        "quest chains questchain btwquests tracker counters chain pane"
    ),
    moduleButton(
        ns.MODULE_GIVERS,
        "Quest givers",
        "Lists an NPC's offered quests and turn-ins on its unit tooltip, with a details modifier.",
        "quest givers npc tooltip questie questiedb turn-in"
    ),
    moduleButton(
        ns.MODULE_TOOLTIPS,
        "Spell tooltips",
        "DPS, HPS, damage per mana and healing per mana on DaylightUI spell tooltips.",
        "spell tooltips tooltip efficiency dps dpm hps hpm damage healing"
    ),
    moduleButton(
        ns.MODULE_TRAVEL,
        "Travel & layers",
        "A fold-out pane for Layer Anarchy, LayerSwap, LLPN, Liminal Passage, Magetunnel and Liminal Link.",
        "travel layers layer anarchy layerswap llpn liminal passage magetunnel liminal link mage"
    ),
}

-- pageOrder orders the plugin section alphabetically after Features:
-- About, Changelog, Class Codex, Drop rates, Gear Weights, Minimap volume,
-- Overlaps, Quest Chains, Quest givers, Spell tooltips, Travel & layers.
DUI:RegisterModule(ns.MODULE_ABOUT, {
    plugin = ADDON,
    label = "About",
    pageOrder = 100,
    options = {
        pages = {
            {
                id = "features",
                label = "Features",
                order = 0,
                desc = "Every Psalt's Prism module, in alphabetical order, with a button to open it.",
                groups = { { label = "Modules", items = featureItems } },
            },
            {
                id = "main",
                label = "About",
                order = 100,
                desc = "What this addon is, which version is loaded, where it comes from, and how to open each page.",
                groups = {
                    { label = "Psalt's Prism", items = aboutItems },
                },
            },
            {
                id = "changelog",
                label = "Changelog",
                order = 110,
                desc = "What changed in the newest release.",
                groups = {
                    {
                        label = "Version " .. release.version .. " (" .. release.date .. ")",
                        items = changelogItems,
                    },
                },
            },
        },
    },
})

local function openQuests()
    API.OpenOptions(ns.MODULE_QUESTS .. ".main")
end

local function openTooltips()
    API.OpenOptions(ns.MODULE_TOOLTIPS .. ".main")
end

local function openFeatures()
    API.OpenOptions(ns.MODULE_ABOUT .. ".features")
end

local function command(msg)
    msg = type(msg) == "string" and msg:match("^%s*(.-)%s*$") or ""
    if msg == "" or msg == "features" then
        openFeatures()
    elseif msg == "quests" then
        openQuests()
    elseif msg == "tooltips" then
        openTooltips()
    elseif msg == "givers" then
        API.OpenOptions(ns.MODULE_GIVERS .. ".main")
    elseif msg == "classcodex" then
        API.OpenOptions(ns.MODULE_CLASSCODEX .. ".main")
    elseif msg == "weights" then
        API.OpenOptions(ns.MODULE_WEIGHTS .. ".main")
    elseif msg == "volume" then
        API.OpenOptions(ns.MODULE_VOLUME .. ".main")
    elseif msg == "travel" then
        API.OpenOptions(ns.MODULE_TRAVEL .. ".main")
    elseif msg == "overlaps" then
        if ns.Overlaps then
            ns.Overlaps.Show()
        end
    elseif msg == "about" then
        API.OpenOptions(ns.MODULE_ABOUT .. ".main")
    else
        ns.Print(
            "/prism, /prism features, /prism quests, /prism tooltips, /prism givers, /prism classcodex, "
                .. "/prism weights, /prism volume, /prism travel, /prism overlaps, /prism about"
        )
    end
end

-- "/dui prism" too; the word may already belong to another plugin.
ns.me.RegisterCommand("prism", command, "Psalt's Prism options")

if SlashCmdList and SlashCmdList.PRISM == nil then
    SLASH_PRISM1 = "/prism"
    SLASH_PRISM2 = "/psalt"
    SlashCmdList.PRISM = command
end

-- The overlap box waits for login, when every addon's state is settled.
C_Timer.After(3, function()
    if ns.Overlaps then
        ns.Overlaps.LoginCheck()
    end
end)
