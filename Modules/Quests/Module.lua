local ADDON, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local D = ns.QuestsData
local Pane, Tags, Menus = ns.QuestsPane, ns.QuestsTags, ns.QuestsMenus
local Giver = ns.QuestsGiver
local Overlaps = ns.Overlaps

-- The module's life: which pieces are on, the events that invalidate the chain
-- cache, and the QuestChain panel we stand in for while the pane is on.
local Q = {}
ns.Quests = Q

local db = nil
-- The pane's source line is a switch for the current visit to the journal only;
-- the saved setting is what the next visit starts from.
local paneSource = nil
local eventFrame = nil
local printedMissing = false
local logPending = false
local declared = false

function Q.On()
    return db ~= nil and db.on == true
end

function Q.PaneOn()
    return Q.On() and db.pane == true
end

function Q.TagsOn()
    return Q.On() and db.tags == true
end

function Q.TrackerOn()
    return Q.On() and db.tracker == true
end

local function btwAddon()
    return type(_G.BtWQuestsDatabase) == "table"
        and type(_G.BtWQuestsCharacters) == "table"
        and type(_G.BtWQuestsFrame) == "table"
end

local function refreshQuestChain()
    local addon = _G.QuestChain
    if type(addon) == "table" and type(addon.refresh) == "function" then
        pcall(addon.refresh)
    end
end

-- QuestChain's own panel: off while ours stands in for it. Ownership lives in
-- db.questChainHeld (we wrote the hide) and db.questChainHadHidden (what their
-- setting was before we wrote it), so a fresh enable never mistakes a stale log
-- for our own write and an off module never touches their table.
local function syncPanel(desired)
    desired = desired == true
    if type(_G.QuestChain) ~= "table" or Q.overlapUse or not db then
        return
    end
    local held = db.questChainHeld == true
    if desired == held then
        return
    end
    local settings = _G.QuestChainSettings
    if desired then
        if Overlaps and type(Overlaps.Saved) == "function" then
            local ok, saved = pcall(Overlaps.Saved, "questChain")
            if ok and saved == "both" then
                return
            end
        end
        if type(settings) ~= "table" then
            settings = {}
            _G.QuestChainSettings = settings
        end
        db.questChainHadHidden = settings.hidden == true
        db.questChainHeld = true
        settings.hidden = true
    else
        db.questChainHeld = false
        if type(settings) == "table" then
            if db.questChainHadHidden == true then
                settings.hidden = true
            else
                settings.hidden = nil
            end
        end
    end
    refreshQuestChain()
end

local function stop()
    Menus.Register(false, false)
    Tags.SetTracker(false)
    -- The marker is our own font string, so it goes only when we hide it: DUI
    -- never repaints it when it reuses a row.
    Tags.UntagRows(ns.JournalTable())
    Tags.Detach()
    Giver.SetEnabled(false)
    Pane.SetEnabled(false)
    syncPanel(false)
end

Q.Stop = stop

local function apply()
    if not db then
        return
    end
    if not Q.On() then
        stop()
        return
    end
    -- The saved priority, or the one this journal visit switched to. SetSource
    -- ignores anything that is not a source, so a stale value is harmless.
    D.SetSource(paneSource or (type(db.chainSource) == "string" and db.chainSource or "questchain"))
    local chainOn = D.Available("questchain")
    local anyChain = chainOn or D.Available("btwquests")
    if not anyChain and not printedMissing then
        printedMissing = true
        ns.Print(
            "Neither QuestChain nor BtWQuests is installed; the chain pane and counters stay off. "
                .. "BtWQuests rows still work."
        )
    end
    local btwOn = btwAddon()
    Menus.Register(db.menus == true and anyChain, db.menus == true and db.btw == true and btwOn)
    Tags.SetTracker(db.tracker == true and anyChain)

    local journal = ns.JournalTable()
    local paneOn = db.pane == true and anyChain and journal ~= nil
    Pane.SetEnabled(paneOn)
    if chainOn then
        syncPanel(paneOn)
    end
    if journal and (db.pane == true or db.tags == true) then
        if not Tags.Attach(journal) then
            -- The journal's own parts are off, and so is everything that hangs
            -- on them, the NPC window's icon included.
            paneOn = false
            Pane.SetEnabled(false)
        end
    else
        Tags.Detach()
    end
    Giver.SetEnabled(paneOn)
    if db.tags == true then
        Tags.TagRows(journal)
    else
        Tags.UntagRows(journal)
    end
    Pane.Refresh()
    if Overlaps then
        Overlaps.Repaint()
    end
end

local function queueRefresh()
    if logPending then
        return
    end
    logPending = true
    C_Timer.After(0.1, function()
        logPending = false
        if not Q.On() then
            return
        end
        if Pane.IsShown() then
            Pane.Refresh()
        end
        if db.tags == true then
            Tags.TagRows(ns.JournalTable())
        end
    end)
end

local CACHE_EVENTS = {
    "PLAYER_LEVEL_UP",
    "UPDATE_FACTION",
    "PLAYER_ENTERING_WORLD",
    "ADDON_LOADED",
}
local LOG_EVENTS = { "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN" }
local WATCHED_ADDONS = { QuestChain = true, BtWQuests = true, BtWQuestsClassic = true, QuestieDB = true }
local cacheEvent = {}
for _, event in ipairs(CACHE_EVENTS) do
    cacheEvent[event] = true
end

-- The chain's shape does not depend on the quest log (buildChain is read with
-- an empty log), so the log's own events only redraw what is on screen.
function Q.Event(event, arg)
    if not Q.active then
        return
    end
    if event == "ADDON_LOADED" and not WATCHED_ADDONS[arg] then
        return
    end
    if not cacheEvent[event] then
        queueRefresh()
        return
    end
    D.Invalidate()
    apply()
    if Q.On() then
        Pane.Refresh()
        if db.tags == true then
            Tags.TagRows(ns.JournalTable())
        end
    end
end

function Q.SettingChanged(path)
    apply()
end

-- The pane's source line: a click switches for this visit to the journal only.
-- The saved setting (the options row) is what the next visit starts from.
function Q.SwitchSource(key)
    if key ~= "questchain" and key ~= "btwquests" then
        return false
    end
    paneSource = key
    apply()
    return true
end

function Q.ResetSource()
    if paneSource == nil then
        return
    end
    paneSource = nil
    apply()
end

-- The overlap with QuestChain's own panel: ours when we stand in, theirs when
-- their panel is on, both when both are.
local function overlapStatus()
    local settings = _G.QuestChainSettings
    local theirOn = type(settings) == "table" and settings.hidden ~= true
    local oursOn = db ~= nil and (db.pane == true or db.tags == true)
    if oursOn and theirOn then
        return "both"
    end
    if oursOn then
        return "ours"
    end
    if theirOn then
        return "theirs"
    end
    return "none"
end

local function useSide(side)
    Q.overlapUse = true
    local settings = _G.QuestChainSettings
    if type(settings) ~= "table" then
        settings = {}
        _G.QuestChainSettings = settings
    end
    if db then
        if side == "theirs" then
            db.pane, db.tags = false, false
            settings.hidden = false
            db.questChainHeld = false
        elseif side == "both" then
            db.pane, db.tags = true, true
            settings.hidden = false
            db.questChainHeld = false
        else
            if db.questChainHeld ~= true then
                db.questChainHadHidden = settings.hidden == true
            end
            db.pane, db.tags = true, true
            settings.hidden = true
            db.questChainHeld = true
        end
    end
    apply()
    Q.overlapUse = nil
    refreshQuestChain()
end

local function declareOverlap()
    if declared or not Overlaps then
        return
    end
    declared = true
    Overlaps.Declare("questChain", {
        label = "Quest chain display",
        featureOn = function()
            return Q.On()
        end,
        rival = {
            addon = "QuestChain",
            label = "QuestChain",
            status = overlapStatus,
            use = useSide,
        },
    })
end

function Q.Enable(mod)
    db = mod.db
    Q.active = true
    if not eventFrame then
        eventFrame = CreateFrame("Frame")
        eventFrame:SetScript("OnEvent", function(_, event, arg)
            Q.Event(event, arg)
        end)
    end
    local events = {}
    for _, event in ipairs(CACHE_EVENTS) do
        events[#events + 1] = event
    end
    for _, event in ipairs(LOG_EVENTS) do
        events[#events + 1] = event
    end
    for _, event in ipairs(events) do
        if type(eventFrame.RegisterEvent) == "function" then
            eventFrame:RegisterEvent(event)
        end
    end
    declareOverlap()
    apply()
end

ns.QuestsOptions = {
    pages = {
        {
            id = "main",
            label = "Quest Chains",
            desc = "Quest chains from QuestChain or BtWQuests, drawn in the DaylightUI look. "
                .. "Off until you turn it on.",
            groups = {
                {
                    label = "Quest chain pane",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Enable quest chain integration",
                            desc = "Off by default. Turns on the chain pane, step counters and right-click rows.",
                            search = "quest chains questchain btwquests tracker counters chain pane questie questiedb",
                        },
                        {
                            type = "dropdown",
                            key = "chainSource",
                            label = "Chain source",
                            values = { questchain = "QuestChain first", btwquests = "BtWQuests first" },
                            order = { "questchain", "btwquests" },
                            desc = "Which addon's chain data is read first. The other one fills in quests it has "
                                .. "no chain for.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "pane",
                            label = "Chain pane",
                            desc = "A pane beside the quest log, with every step of the chosen quest's chain, and a "
                                .. "Quest chain icon in DaylightUI's NPC window before you accept a quest. The chain "
                                .. "source picks the addon.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "text",
                            label = "When both addons can answer a quest, the pane names the one it used; clicking "
                                .. "that name switches for this visit to the journal. The saved Chain source comes "
                                .. "back next time.",
                        },
                    },
                },
                {
                    label = "Counters",
                    items = {
                        {
                            type = "toggle",
                            key = "tags",
                            label = "Step counters in the quest log",
                            desc = "A dim chain-link 3/6 after each chain quest's title.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "tracker",
                            label = "Step counters in the tracker",
                            desc = "A 3/6 at the right end of each chain quest. Click it to open that quest in the "
                                .. "journal.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                    },
                },
                {
                    label = "Right-click menus",
                    items = {
                        {
                            type = "toggle",
                            key = "menus",
                            label = "Quest menu rows",
                            desc = "Rows in a quest's right-click menu, in the tracker and the quest log.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "btw",
                            label = "Open in BtWQuests",
                            desc = "Adds a row that opens BtWQuests at the quest's chain. BtWQuests must have "
                                .. "that quest's zone data.",
                            disabled = function(get)
                                return not get("on") or not get("menus")
                            end,
                        },
                    },
                },
                {
                    label = "Other addons",
                    items = {
                        {
                            type = "button",
                            label = "Check for overlaps",
                            func = function()
                                Overlaps.Show()
                            end,
                        },
                        {
                            type = "text",
                            label = "When the chain pane is on, QuestChain's own pane is turned off. "
                                .. "/qc turns it back on.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_QUESTS, {
    plugin = ADDON,
    label = "Quest Chains",
    pageOrder = 600,
    defaults = {
        on = false,
        pane = true,
        tags = true,
        tracker = true,
        menus = true,
        btw = true,
        chainSource = "questchain",
        questChainHeld = false,
        questChainHadHidden = false,
    },
    options = ns.QuestsOptions,
    OnEnable = function(mod)
        Q.Enable(mod)
    end,
    OnSettingChanged = function(_, path)
        Q.SettingChanged(path)
    end,
})
