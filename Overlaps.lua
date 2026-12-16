local _, ns = ...

local API = ns.API

-- Other addons doing the same job as one of our features. We detect, say so,
-- and wait for the player's pick: nothing is switched before it. The pick is
-- saved in the player's DaylightUI profile.
local O = {}
ns.Overlaps = O

O.specs, O.order = {}, {}
O.SIDES = { "ours", "theirs", "both" }

-- spec: label, featureOn(), rival = { addon, label, status(), use(side) }.
-- Declaring a key again replaces its spec, so features can re-declare.
function O.Declare(key, spec)
    if type(key) ~= "string" or type(spec) ~= "table" then
        return false
    end
    if not O.specs[key] then
        O.order[#O.order + 1] = key
    end
    O.specs[key] = spec
    return true
end

local function addonLoaded(folder)
    local isAddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded
    if type(isAddOnLoaded) ~= "function" then
        return false
    end
    local ok, loaded = pcall(isAddOnLoaded, folder)
    return ok and loaded == true
end

O.Loaded = addonLoaded

-- The player's saved pick for one row, or nil.
function O.Saved(key)
    local me = ns.me
    if type(me) ~= "table" or type(me.Get) ~= "function" then
        return nil
    end
    return me.Get(ns.MODULE_OVERLAPS, "picks." .. key)
end

-- One row per declared overlap whose feature is on and whose rival is loaded:
-- { key, label, spec, saved, status }.
function O.Rows()
    local rows = {}
    for _, key in ipairs(O.order) do
        local spec = O.specs[key]
        local rival = type(spec) == "table" and spec.rival or nil
        local on = false
        if type(spec.featureOn) == "function" then
            local ok, got = pcall(spec.featureOn)
            on = ok and got == true
        end
        if on and type(rival) == "table" and addonLoaded(rival.addon) then
            local status = "none"
            if type(rival.status) == "function" then
                local ok, got = pcall(rival.status)
                if ok and type(got) == "string" then
                    status = got
                end
            end
            rows[#rows + 1] = {
                key = key,
                label = spec.label or key,
                spec = spec,
                saved = O.Saved(key),
                status = status,
            }
        end
    end
    return rows
end

local frame, rows = nil, nil

-- Top inset, one row's room (label, line, chips), the empty-list room, and the
-- footer strip holding the Done button below the last row.
local TOP, ROW_H, EMPTY_H, FOOTER = 46, 64, 30, 56

local function statusLine(row)
    local rival = row.spec.rival
    local other = rival.label or rival.addon
    if row.status == "both" then
        return other .. " draws its own too. Pick one."
    elseif row.status == "ours" then
        return "Only Psalt's Prism is drawing it; " .. other .. " is off."
    elseif row.status == "theirs" then
        return "Only " .. other .. " is drawing it; Psalt's Prism is off."
    elseif row.status == "none" then
        return "Neither Psalt's Prism nor " .. other .. " is drawing it."
    end
    return other .. " is installed; pick who draws it."
end

local function rowFrame(index)
    if rows[index] then
        return rows[index]
    end
    local row = CreateFrame("Frame", nil, frame)
    row:SetHeight(ROW_H)
    row.label = API.Text(row, "body")
    row.label:SetPoint("TOPLEFT", 0, 0)
    row.line = API.Text(row, "small")
    row.line:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -2)
    row.chips = {}
    rows[index] = row
    return row
end

local function paint()
    if not frame then
        return
    end
    local list = O.Rows()
    local count = #list
    frame:SetHeight(TOP + (count == 0 and EMPTY_H or count * ROW_H) + FOOTER)
    frame.empty:SetShown(count == 0)
    for i = 1, #rows do
        rows[i]:Hide()
    end
    for i, row in ipairs(list) do
        local line = rowFrame(i)
        line:Show()
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", 16, -TOP - (i - 1) * ROW_H)
        line:SetPoint("TOPRIGHT", -16, -TOP - (i - 1) * ROW_H)
        local rival = row.spec.rival
        local rivalLabel = rival.label or rival.addon
        line.label:SetText(row.label)
        line.line:SetText(statusLine(row))
        local words = { "Psalt's Prism", rivalLabel, "Keep both" }
        local previous
        for c = 1, #O.SIDES do
            local chip = line.chips[c]
            if not chip then
                chip = API.Chip(line, words[c])
                chip:SetScript("OnClick", function(self)
                    O.Pick(self.key, self.side)
                end)
                line.chips[c] = chip
            end
            chip.key, chip.side = row.key, O.SIDES[c]
            if chip.text and type(chip.text.SetText) == "function" then
                chip.text:SetText(words[c])
            end
            if type(chip.FitWidth) == "function" then
                chip.FitWidth()
            end
            chip:ClearAllPoints()
            if previous then
                chip:SetPoint("LEFT", previous, "RIGHT", 8, 0)
            else
                chip:SetPoint("TOPLEFT", line.line, "BOTTOMLEFT", 0, -6)
            end
            -- W.Chip's SetOn is a one-arg closure: a colon call would pick every chip.
            chip.SetOn(row.saved == O.SIDES[c])
            previous = chip
        end
    end
    API.Skin(frame, { window = true })
end

function O.Repaint()
    if frame and frame:IsShown() then
        paint()
    end
end

-- The player's pick: turn that side on, save it, and nothing else.
function O.Pick(key, side)
    local spec = O.specs[key]
    local rival = type(spec) == "table" and spec.rival or nil
    if type(rival) ~= "table" or type(rival.use) ~= "function" then
        return false
    end
    local known = false
    for _, option in ipairs(O.SIDES) do
        if side == option then
            known = true
            break
        end
    end
    if not known then
        return false
    end
    local ok, err = pcall(rival.use, side)
    if not ok then
        ns.Print(tostring(err))
        return false
    end
    local me = ns.me
    if type(me) ~= "table" or type(me.Set) ~= "function" then
        ns.Print("Overlaps: the pick could not be saved.")
        return false
    end
    local saved, result = pcall(me.Set, ns.MODULE_OVERLAPS, "picks." .. key, side)
    if not saved or result == nil or result == false then
        ns.Print("Overlaps: the pick could not be saved.")
        return false
    end
    O.Repaint()
    return true
end

local function build()
    if frame then
        return frame
    end
    frame = CreateFrame("Frame", "PsaltsPrismOverlapsWindow", UIParent)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetSize(460, 120)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
    end)
    frame:SetPoint("CENTER")
    API.Skin(frame, { window = true })

    frame.title = API.Text(frame, "head")
    frame.title:SetPoint("TOPLEFT", 16, -14)
    frame.title:SetText("Overlaps")

    local close = API.Close(frame, function()
        frame:Hide()
    end)
    close:SetPoint("TOPRIGHT", -10, -10)

    frame.empty = API.Text(frame, "body")
    frame.empty:SetPoint("TOPLEFT", 16, -46)
    frame.empty:SetText("No overlaps found.")

    frame.done = API.Button(frame, "Done", 24)
    frame.done:SetSize(100, 24)
    frame.done:SetPoint("BOTTOM", 0, 16)
    frame.done:SetScript("OnClick", function()
        frame:Hide()
    end)

    rows = {}
    UISpecialFrames[#UISpecialFrames + 1] = "PsaltsPrismOverlapsWindow"
    frame:Hide()
    return frame
end

function O.Show()
    build()
    paint()
    frame:Show()
    return true
end

local function shown(check)
    if type(check) ~= "function" then
        return false
    end
    local ok, got = pcall(check)
    return ok and got == true
end

local asked, tries = false, 0
local WAIT, TRIES = 5, 24

-- At login: say so once when another addon draws what we do. Waits for
-- DaylightUI's own setup guide and options window to close first, checking
-- again every WAIT seconds for up to TRIES tries.
function O.LoginCheck()
    if asked then
        return false
    end
    if shown(API.IsSetupShown) or shown(API.IsOptionsShown) then
        tries = tries + 1
        if tries < TRIES then
            C_Timer.After(WAIT, O.LoginCheck)
            return false
        end
        asked = true
        return false
    end
    asked = true
    for _, row in ipairs(O.Rows()) do
        if row.status == "both" and row.saved == nil then
            return O.Show()
        end
    end
    return false
end
