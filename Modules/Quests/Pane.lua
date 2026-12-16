local _, ns = ...

-- The chain pane: a DaylightUI-shelled frame beside DaylightUI's quest journal
-- with every step of the chosen quest's chain. QuestChain or BtWQuests supplies
-- the data; the drawing and the anchors are ours.
local API = ns.API
local D = ns.QuestsData
local isSecret = ns.IsSecret

local Pane = {}
ns.QuestsPane = Pane

-- DaylightUI's style sizes are not guaranteed: fall back to pixel numbers so
-- API.Link always receives a number.
local function size(name, fallback)
    local sizes = ns.DUI and ns.DUI.Style and ns.DUI.Style.SIZE
    local value = type(sizes) == "table" and sizes[name] or nil
    if type(value) == "number" and value == value and value > 0 then
        return value
    end
    return fallback
end

local WIDTH, GAP, PAD, ROW_H = 260, 8, 12, 18
local HEADER, FOOTER = 58, 34
local SCROLL_GAP = 18
local MIN_HEIGHT = 240

local ICONS = {
    done = "Interface\\RAIDFRAME\\ReadyCheck-Ready",
    log = "Interface\\GossipFrame\\ActiveQuestIcon",
    next = "Interface\\GossipFrame\\AvailableQuestIcon",
    locked = "Interface\\GossipFrame\\IncompleteQuestIcon",
}

local STATE_WORDS = {
    done = "Done",
    log = "In your quest log",
    next = "Next step",
    locked = "Not available yet",
}

local frame, content, scrollBar, link, summary, rows
local sourceText, sourceLink
local enabled = false
-- The frame the pane is placed against right now: the journal, or the NPC
-- window while a quest offer is up. Nil while the pane is hidden.
local anchor = nil

Pane.HEADER, Pane.FOOTER, Pane.ROW_H = HEADER, FOOTER, ROW_H

function Pane.Row(index)
    return rows and rows[index] or nil
end

-- The frame the pane hangs off, or nil when it is not shown.
function Pane.Host()
    return anchor
end

function Pane.IsShown()
    return frame ~= nil and frame:IsShown() == true
end

-- Called at the end of a shown pane and whenever it is hidden, so a piece that
-- lights something while the pane is up (the NPC window's icon) can repaint.
Pane.onChange = nil

function Pane.Hide()
    if frame then
        frame:Hide()
    end
    anchor = nil
    if type(Pane.onChange) == "function" then
        Pane.onChange()
    end
end

local function journalFrame()
    local J = ns.JournalTable()
    local f = J and J.frame
    return type(f) == "table" and f or nil
end

local function openJournal(id)
    local J = ns.JournalTable()
    if type(J) == "table" and type(J.OpenTo) == "function" then
        J.OpenTo(id)
    end
end

local function makeRow(index)
    if rows[index] then
        return rows[index]
    end
    local row = CreateFrame("Button", nil, content)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_H)

    row.light = row:CreateTexture(nil, "BACKGROUND")
    row.light:SetAllPoints(row)
    row.light:SetColorTexture(1, 1, 1, 0.06)
    row.light:Hide()

    row.mark = row:CreateTexture(nil, "ARTWORK")
    row.mark:SetWidth(2)
    row.mark:SetPoint("TOPLEFT", 0, 0)
    row.mark:SetPoint("BOTTOMLEFT", 0, 0)
    row.mark:SetColorTexture(1, 1, 1, 1)
    row.mark:Hide()

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.icon:SetPoint("LEFT", 4, 0)

    row.title = API.Text(row, "body", "LEFT")
    row.title:SetPoint("LEFT", 20, 0)
    row.title:SetPoint("RIGHT", -34, 0)
    row.title:SetWordWrap(false)

    row.level = API.Text(row, "tiny", "RIGHT")
    row.level:SetPoint("RIGHT", -2, 0)

    row:SetScript("OnEnter", function(self)
        API.Light(self.light, true)
        Pane.Tip(self)
    end)
    row:SetScript("OnLeave", function(self)
        API.Light(self.light, false)
    end)
    row:SetScript("OnClick", function(self)
        if not self.questID then
            return
        end
        if self.inLog then
            openJournal(self.questID)
        else
            Pane.Show(self.questID, Pane.Host())
        end
    end)

    rows[index] = row
    return row
end

local function palette()
    local colors = API.Colors() or {}
    return {
        label = colors.LABEL or { 0.76, 0.71, 0.62 },
        value = colors.VALUE or { 1, 1, 1 },
        good = colors.GOOD or { 0.55, 0.85, 0.55 },
        off = colors.OFF or { 0.55, 0.51, 0.45 },
    }
end

-- "Giver in ZoneA (48.1, 42.9)", with whichever parts the row has.
local function where(npc, zone, x, y)
    local parts = {}
    if type(npc) == "string" and npc ~= "" then
        parts[#parts + 1] = npc
    end
    if type(zone) == "string" and zone ~= "" then
        if type(x) == "number" and type(y) == "number" then
            parts[#parts + 1] = string.format("%s (%.1f, %.1f)", zone, x, y)
        else
            parts[#parts + 1] = zone
        end
    elseif type(x) == "number" and type(y) == "number" then
        parts[#parts + 1] = string.format("(%.1f, %.1f)", x, y)
    end
    if #parts == 0 then
        return nil
    end
    return table.concat(parts, " \194\183 ")
end

-- Reward items by name, or how many there are when their names are unknown.
local function itemNames(ids)
    if type(ids) ~= "table" or #ids == 0 then
        return nil
    end
    local items = _G.QuestChainItems
    local names = {}
    for i = 1, #ids do
        local entry = type(items) == "table" and items[ids[i]] or nil
        local name = type(entry) == "table" and entry[1] or nil
        if type(name) == "string" and name ~= "" then
            names[#names + 1] = name
        end
    end
    if #names > 0 then
        return table.concat(names, ", ")
    end
    return tostring(#ids) .. (#ids == 1 and " item" or " items")
end

function Pane.Tip(row)
    if type(row) ~= "table" or not row.questID or type(GameTooltip) ~= "table" then
        return
    end
    local colors = palette()
    local lr, lg, lb = colors.label[1], colors.label[2], colors.label[3]
    local vr, vg, vb = colors.value[1], colors.value[2], colors.value[3]
    local facts = row.questFacts or {}
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(row.questTitle or "", 1, 1, 1)
    if facts.titleOnly then
        GameTooltip:AddLine("Quest details need QuestChain or QuestieDB.", lr, lg, lb)
    end

    local head = {}
    if type(facts.level) == "number" and facts.level > 0 then
        head[#head + 1] = "Level " .. tostring(facts.level)
    end
    if type(facts.zone) == "string" and facts.zone ~= "" then
        head[#head + 1] = facts.zone
    end
    if #head > 0 then
        GameTooltip:AddLine(table.concat(head, " \194\183 "), lr, lg, lb)
    end

    local objective = facts.objective
    if type(objective) == "string" and objective ~= "" then
        GameTooltip:AddLine(objective, vr, vg, vb, true)
    end

    local starts = where(facts.giver, facts.zone, facts.x, facts.y)
    if starts then
        GameTooltip:AddLine("Starts: " .. starts, lr, lg, lb)
    end
    -- Only when the turn-in is known and somewhere else than the start.
    local turnedIn = facts.finish ~= nil or facts.fx ~= nil or facts.fy ~= nil
    local moved = turnedIn and (facts.finish ~= facts.giver or facts.fx ~= facts.x or facts.fy ~= facts.y)
    local ends = where(facts.finish, facts.fzone or facts.zone, facts.fx, facts.fy)
    if ends and moved then
        GameTooltip:AddLine("Ends: " .. ends, lr, lg, lb)
    end

    local rewards = {}
    if type(facts.xp) == "number" and facts.xp > 0 then
        rewards[#rewards + 1] = tostring(facts.xp) .. " XP"
    end
    if type(facts.money) == "number" and facts.money > 0 then
        rewards[#rewards + 1] = D.Money(facts.money)
    end
    local given = itemNames(facts.given)
    if given then
        rewards[#rewards + 1] = given
    end
    local choice = itemNames(facts.choice)
    if choice then
        rewards[#rewards + 1] = "one of " .. choice
    end
    if #rewards > 0 then
        GameTooltip:AddLine("Rewards: " .. table.concat(rewards, " \194\183 "), lr, lg, lb)
    end

    GameTooltip:AddLine(STATE_WORDS[row.state] or "", vr, vg, vb)
    local hint = row.inLog and "Click: open it in the journal" or "Click: show this quest's chain"
    GameTooltip:AddLine(hint, lr, lg, lb)
    GameTooltip:Show()
end

-- Built once, against whichever frame asks for it first (the journal, or the
-- NPC window's quest page). Reparented by Show when the host changes.
function Pane.Create(host)
    if frame or type(host) ~= "table" then
        return frame
    end
    frame = CreateFrame("Frame", "PsaltsPrismQuestChainPane", host)
    frame:SetSize(WIDTH, MIN_HEIGHT)
    frame:SetFrameLevel((host:GetFrameLevel() or 1) + 30)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:Hide()
    API.Skin(frame, { window = true })

    local title = API.Text(frame, "head")
    title:SetPoint("TOPLEFT", PAD, -10)
    title:SetText("Quest chain")

    local close = API.Close(frame, Pane.Hide)
    close:SetPoint("TOPRIGHT", -6, -6)

    sourceText = API.Text(frame, "tiny", "RIGHT")
    sourceText:SetPoint("TOPRIGHT", -34, -13)
    local ink = ns.DUI.Style and ns.DUI.Style.INK and ns.DUI.Style.INK.LABEL
    if type(ink) == "table" then
        sourceText:SetTextColor(ink[1], ink[2], ink[3])
    end
    sourceText:Hide()

    sourceLink = API.Link(frame, size("tiny", 10))
    sourceLink:SetPoint("TOPRIGHT", -34, -13)
    sourceLink:SetScript("OnClick", function()
        if Pane.sourceOther then
            ns.Quests.SwitchSource(Pane.sourceOther)
        end
    end)
    -- The tooltip only says what a click would do when there is a switch to make.
    sourceLink:HookScript("OnEnter", function(self)
        if not Pane.sourceOther or type(GameTooltip) ~= "table" then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Chain data")
        GameTooltip:AddLine(
            string.format(
                "From %s. Click for %s.",
                D.SourceLabel(Pane.sourceKey) or "?",
                D.SourceLabel(Pane.sourceOther) or "?"
            ),
            0.949,
            0.933,
            0.902
        )
        GameTooltip:Show()
    end)
    sourceLink:HookScript("OnLeave", function(self)
        if type(GameTooltip) == "table" and type(GameTooltip.IsOwned) == "function" and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
    sourceLink:Hide()

    summary = API.Text(frame, "small")
    summary:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)

    local rule = API.Rule(frame)
    rule:SetPoint("TOPLEFT", PAD, -50)
    rule:SetPoint("TOPRIGHT", -PAD, -50)

    local scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", PAD, -HEADER)
    scroll:SetPoint("BOTTOMRIGHT", -(PAD + SCROLL_GAP), FOOTER)
    content = CreateFrame("Frame", nil, scroll)
    content:SetWidth(WIDTH - 2 * PAD - SCROLL_GAP)
    content:SetHeight(ROW_H)
    scroll:SetScrollChild(content)
    scrollBar = API.Scroll(scroll, { step = 54 })

    -- W.Link's size is pixels; a "small" key would reach SetFont as the height.
    link = API.Link(frame, size("small", 12))
    link:SetPoint("BOTTOMLEFT", PAD, 10)
    -- W.Link's SetLabel is a one-arg closure: DaylightUI calls it with a dot, and a
    -- colon would pass the button as the text.
    link.SetLabel("Open in BtWQuests")
    link:SetScript("OnClick", function()
        if Pane.selectedID then
            D.OpenBtW(Pane.selectedID)
        end
    end)
    link:Hide()

    rows = {}
    return frame
end

-- Right of the host when the screen has room, else left, else clamped.
local function place(host)
    local right, top = host:GetRight(), host:GetTop()
    if type(right) ~= "number" or type(top) ~= "number" then
        return false
    end
    local hostScale = host:GetEffectiveScale() or 1
    local paneScale = frame:GetEffectiveScale() or 1
    local screen = GetScreenWidth() or 0
    frame:ClearAllPoints()
    if right * hostScale + GAP * paneScale + WIDTH * paneScale <= screen then
        frame:SetPoint("TOPLEFT", host, "TOPRIGHT", GAP, 0)
    else
        frame:SetPoint("TOPRIGHT", host, "TOPLEFT", -GAP, 0)
    end
    return true
end

-- The pane is built the first time there is a frame to hang it on: DaylightUI
-- builds the journal when the quest log first opens, the talk window when the
-- first NPC page arrives.
local function ensure(host)
    if frame then
        return true
    end
    if type(host) ~= "table" then
        host = journalFrame()
    end
    if not host then
        return false
    end
    Pane.Create(host)
    return frame ~= nil
end

function Pane.Show(id, host)
    if type(host) ~= "table" then
        host = journalFrame()
    end
    if not enabled or type(id) ~= "number" or not host or not ensure(host) then
        Pane.Hide()
        return
    end
    local chain, sourceKey = D.Chain(id)
    if not chain then
        Pane.Hide()
        return
    end
    if frame:GetParent() ~= host then
        frame:SetParent(host)
    end
    frame:SetFrameLevel((host:GetFrameLevel() or 1) + 30)
    -- Exactly as tall as the chain needs, capped by the room the host gives.
    local avail = host:GetHeight()
    if type(avail) ~= "number" then
        avail = MIN_HEIGHT
    end
    frame:SetHeight(math.min(HEADER + #chain * ROW_H + FOOTER, math.max(avail, MIN_HEIGHT)))
    API.Skin(frame, { window = true })
    anchor = host
    if not place(host) then
        Pane.Hide()
        return
    end

    Pane.selectedID = id
    local colors = palette()
    local log = D.InLog()
    local nextStep, done, steps = D.NextStep(id, log, sourceKey)
    local function whole(value, min)
        return type(value) == "number"
            and value == value
            and value < math.huge
            and value >= min
            and value == math.floor(value)
            and not isSecret(value)
    end
    local total = whole(steps, 1) and steps or #chain
    local count = whole(done, 0) and done or nil
    if count == nil then
        count = 0
        for i = 1, #chain do
            if D.IsDone(chain[i]) then
                count = count + 1
            end
        end
    end
    summary:SetText(string.format("%d of %d done", count, total))
    summary:SetTextColor(colors.label[1], colors.label[2], colors.label[3])

    local accentR, accentG, accentB = API.Accent()
    for i = 1, #chain do
        local questID = chain[i]
        local quest = D.Quest(questID, sourceKey)
        local state = D.State(questID, log, nextStep)
        local row = makeRow(i)
        row.questID, row.state, row.inLog = questID, state, log[questID] == true
        row.questFacts = quest
        row.questTitle = quest.title
        row.icon:SetTexture(ICONS[state])
        row.title:SetText(quest.title)
        row.level:SetText(type(quest.level) == "number" and quest.level > 0 and tostring(quest.level) or "")
        if state == "done" then
            row.icon:SetVertexColor(colors.good[1], colors.good[2], colors.good[3])
        elseif state == "log" then
            row.icon:SetVertexColor(accentR, accentG, accentB)
        elseif state == "next" then
            row.icon:SetVertexColor(colors.value[1], colors.value[2], colors.value[3])
        else
            row.icon:SetVertexColor(colors.off[1], colors.off[2], colors.off[3])
        end
        if state == "done" then
            row.title:SetTextColor(colors.good[1], colors.good[2], colors.good[3])
        elseif questID == id then
            row.title:SetTextColor(accentR, accentG, accentB)
        elseif state == "locked" then
            row.title:SetTextColor(colors.off[1], colors.off[2], colors.off[3])
        else
            row.title:SetTextColor(colors.value[1], colors.value[2], colors.value[3])
        end
        row.mark:SetShown(questID == id)
        if questID == id then
            row.mark:SetVertexColor(accentR, accentG, accentB)
        end
        row:Show()
    end
    for i = #chain + 1, #rows do
        rows[i]:Hide()
    end
    content:SetHeight(#chain * ROW_H)
    if scrollBar then
        scrollBar.Update()
    end
    -- A dim name when one addon answered, a link naming it when the other one
    -- could answer too and a click would switch.
    local other = D.CanSwitch(id, sourceKey)
    Pane.sourceKey, Pane.sourceOther = sourceKey, other
    if other then
        sourceText:Hide()
        sourceLink.SetLabel(D.SourceLabel(sourceKey) or "")
        sourceLink:Show()
    else
        sourceLink:Hide()
        sourceText:SetText(D.SourceLabel(sourceKey) or "")
        sourceText:Show()
    end
    link:SetShown(D.BtWItem(id) ~= nil)
    frame:Show()
    if type(Pane.onChange) == "function" then
        Pane.onChange()
    end
end

-- A refresh redraws where the pane stands: the journal, or the NPC window's
-- offer page it was opened beside.
function Pane.Refresh()
    if Pane.IsShown() and Pane.selectedID then
        Pane.Show(Pane.selectedID, anchor)
    end
end

function Pane.SetEnabled(on)
    enabled = on == true
    if not enabled then
        Pane.Hide()
        Pane.selectedID = nil
        return
    end
    ensure()
end
