local _, ns = ...

-- The step markers: a tiny chain-link "2/5" after a chain quest's title in
-- DaylightUI's journal, and a slot at the right end of the tracker's title.
local API, DUI = ns.API, ns.DUI
local D = ns.QuestsData
local Pane = ns.QuestsPane

local Tags = {}
ns.QuestsTags = Tags

local ICON = "|TInterface\\AddOns\\PsaltsPrism\\Media\\link.png:10:10|t"
local COUNTER_GAP = 4

local function journal()
    local j = ns.JournalNS()
    return j and j.Journal or nil
end

function Tags.On()
    local Q = ns.Quests
    return Q ~= nil and Q.TagsOn()
end

-- The marker is its own font string, memoised on the row the way the tracker's
-- slot is: the title itself is never edited.
local function counterOf(row)
    if row.chainCounter then
        return row.chainCounter
    end
    local text = API.Text(row, "tiny", "LEFT")
    local ink = DUI.Style and DUI.Style.INK and DUI.Style.INK.LABEL
    if type(ink) == "table" then
        text:SetTextColor(ink[1], ink[2], ink[3])
    end
    text:Hide()
    row.chainCounter = text
    return text
end

-- The tag DUI puts after a title is anchored to the title's width, so a
-- changed title moves it. The marker follows the tag, or takes its place.
function Tags.Reanchor(row)
    local title = type(row) == "table" and row.title or nil
    if type(title) ~= "table" then
        return
    end
    local j = ns.JournalNS()
    local Look = j and j.Look
    local gap = type(Look) == "table" and tonumber(Look.TAG_GAP) or 5
    local width = 0
    if type(title.GetStringWidth) == "function" then
        local ok, got = pcall(title.GetStringWidth, title)
        if ok and type(got) == "number" then
            width = got
        end
    end
    local tag = row.tag
    local tagged = type(tag) == "table" and type(tag.IsShown) == "function" and tag:IsShown()
    if tagged then
        tag:ClearAllPoints()
        tag:SetPoint("LEFT", title, "LEFT", width + (gap or 5), 0)
    end
    local counter = row.chainCounter
    if type(counter) == "table" and counter:IsShown() then
        counter:ClearAllPoints()
        if tagged then
            counter:SetPoint("LEFT", tag, "RIGHT", COUNTER_GAP, 0)
        else
            counter:SetPoint("LEFT", title, "LEFT", width + (gap or 5), 0)
        end
    end
end

local function titleOf(row)
    if type(row) ~= "table" or type(row.title) ~= "table" then
        return nil
    end
    if type(row.title.GetText) ~= "function" or type(row.title.SetText) ~= "function" then
        return nil
    end
    local text = row.title:GetText()
    if type(text) ~= "string" or ns.IsSecret(text) then
        return nil
    end
    return text
end

function Tags.TagRow(row)
    local text = titleOf(row)
    if not text then
        return
    end
    local id = type(row.quest) == "table" and row.quest.id or nil
    local step, total = nil, nil
    if type(id) == "number" then
        step, total = D.Step(id)
    end
    local counter = counterOf(row)
    if type(total) == "number" and total >= 2 and type(step) == "number" then
        counter:SetText(ICON .. " " .. tostring(step) .. "/" .. tostring(total))
        counter:Show()
    else
        counter:Hide()
    end
    Tags.Reanchor(row)
end

function Tags.UntagRow(row)
    local text = titleOf(row)
    if not text then
        return
    end
    if type(row.chainCounter) == "table" then
        row.chainCounter:Hide()
    end
end

local function pieces(ofJournal)
    local f = type(ofJournal) == "table" and ofJournal.frame or nil
    local list = type(f) == "table" and f.list or nil
    local stack = type(list) == "table" and list.stack or nil
    local all = type(stack) == "table" and stack.pieces or nil
    return type(all) == "table" and all or nil
end

function Tags.TagRows(ofJournal)
    local all = pieces(ofJournal)
    if not all then
        return
    end
    for i = 1, #all do
        Tags.TagRow(all[i])
    end
end

function Tags.UntagRows(ofJournal)
    local all = pieces(ofJournal)
    if not all then
        return
    end
    for i = 1, #all do
        Tags.UntagRow(all[i])
    end
end

local wraps = {}
local attached = nil

function Tags.Detach()
    local me = ns.me
    for i = #wraps, 1, -1 do
        if type(me) == "table" and type(me.Unhook) == "function" then
            pcall(me.Unhook, wraps[i])
        end
        wraps[i] = nil
    end
    attached = nil
end

-- Hooks on DaylightUI's journal. False when any of them is refused: the
-- journal's own parts are then off, and everything else keeps working.
function Tags.Attach(ofJournal)
    if type(ofJournal) ~= "table" then
        return false
    end
    if attached == ofJournal and #wraps > 0 then
        return true
    end
    Tags.Detach()
    local me = ns.me
    if type(me) ~= "table" or type(me.Wrap) ~= "function" then
        return false
    end
    local wanted, made = 0, 0
    local function wrap(name, fn)
        wanted = wanted + 1
        local handle = me.Wrap(ofJournal, name, fn)
        if type(handle) == "table" then
            made = made + 1
            wraps[#wraps + 1] = handle
        end
    end

    wrap("ShowQuest", function(original, id, there)
        original(id, there)
        local Q = ns.Quests
        local S = ofJournal.S
        if Q and Q.PaneOn() and type(S) == "table" and S.page == "quest" and S.quest == id then
            Pane.Show(id)
        else
            Pane.Hide()
        end
    end)

    wrap("ShowList", function(original, ...)
        original(...)
        Pane.Hide()
    end)

    wrap("FillQuest", function(original, ...)
        original(...)
        if Pane.IsShown() then
            Pane.Refresh()
        end
    end)

    wrap("FillList", function(original, ...)
        original(...)
        if Tags.On() then
            Tags.TagRows(ofJournal)
        else
            Tags.UntagRows(ofJournal)
        end
    end)

    -- Every open of the journal runs Journal.Arrive (DaylightUI_Quests/Journal.lua:1595-1607),
    -- so the pane's source switch lasts one visit. Optional: an older DaylightUI without
    -- Arrive keeps the switch and nothing breaks.
    local arrive = me.Wrap(ofJournal, "Arrive", function(original, ...)
        original(...)
        local Q = ns.Quests
        if Q and Q.ResetSource then
            Q.ResetSource()
        end
    end)
    if type(arrive) == "table" then
        wraps[#wraps + 1] = arrive
    end

    if made < wanted then
        ns.Print("DaylightUI's journal would not take our hooks; the chain pane and counters stay off.")
        Tags.Detach()
        return false
    end
    attached = ofJournal
    return true
end

-- The tracker's slot. Slots are reused, so every piece is made once and set
-- from the quest each time.
local tracker = false

local function slotText(slot)
    if slot.chainText then
        return slot.chainText
    end
    local text = API.Text(slot, "tiny", "CENTER")
    text:SetPoint("CENTER")
    slot.chainText = text
    return text
end

local function openJournal(id)
    local J = journal()
    if type(J) == "table" and type(J.OpenTo) == "function" then
        J.OpenTo(id)
    end
end

local function slotButton(slot)
    if slot.chainButton then
        return slot.chainButton
    end
    local button = CreateFrame("Button", nil, slot)
    button:SetAllPoints(slot)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp")
    button:SetScript("OnEnter", function(self)
        if type(GameTooltip) ~= "table" or not self.part then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Quest chain", 1, 1, 1)
        GameTooltip:AddLine(
            string.format("Part %d of %d. Click to open the chain.", self.part, self.total),
            0.949,
            0.933,
            0.902
        )
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function(self)
        if type(GameTooltip) == "table" and type(GameTooltip.IsOwned) == "function" and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
    button:SetScript("OnClick", function(self)
        if self.questID then
            openJournal(self.questID)
        end
    end)
    slot.chainButton = button
    return button
end

local SPEC = {
    width = 26,
    show = function(quest)
        local Q = ns.Quests
        if not (Q and Q.TrackerOn()) then
            return false
        end
        local id = type(quest) == "table" and quest.questID or nil
        if type(id) ~= "number" then
            return false
        end
        local _, total = D.Step(id)
        return type(total) == "number" and total >= 2
    end,
    draw = function(slot, quest)
        local id = type(quest) == "table" and quest.questID or nil
        if type(id) ~= "number" then
            return
        end
        local step, total = D.Step(id)
        if type(total) ~= "number" or total < 2 then
            return
        end
        local text = slotText(slot)
        text:SetText(tostring(step) .. "/" .. tostring(total))
        local colors = API.Colors() or {}
        local label = colors.LABEL or { 0.76, 0.71, 0.62 }
        text:SetTextColor(label[1], label[2], label[3])
        local button = slotButton(slot)
        button.questID, button.part, button.total = id, step, total
    end,
}

function Tags.SetTracker(on)
    local me = ns.me
    if type(me) ~= "table" then
        return
    end
    on = on == true
    if on == tracker then
        return
    end
    if on then
        if type(me.AddQuestSlot) ~= "function" then
            return
        end
        me.AddQuestSlot("chainstep", SPEC)
        tracker = true
    else
        if type(me.RemoveQuestSlot) == "function" then
            me.RemoveQuestSlot("chainstep")
        end
        tracker = false
    end
end
