local _, ns = ...

-- The talent overlay on DaylightUI's own talent page: a Codex chip and a build
-- button beside the Builds button, the guide's targets drawn on the page's
-- tiles, and the guide's next leveling talent marked in the accent. It only acts
-- while DaylightUI's spellbook owns the window; with the game's spellbook in
-- use, ClassCodex draws its own bar and we stay out of the way.
local O = {}
ns.ClassCodexOverlay = O

local D = ns.ClassCodexData

-- The build list: one column, a header per guide spec and then its builds.
local FLYOUT_W, HEADER_H, ROW_GAP = 260, 18, 4

local db, enabled, hooked = nil, false, nil
local book = nil
local page, build, match = nil, nil, nil
local lastPage = nil
local hookFill, hookTip = nil, nil
local hideSerial = 0
local printed = false

local function refuse()
    if printed then
        return
    end
    printed = true
    ns.Print("ClassCodex: DaylightUI's talent page would not take the overlay; the talent overlay stays off.")
end

local function colors()
    local out = ns.API.Colors()
    return type(out) == "table" and out or {}
end

local function rgb(color)
    if type(color) ~= "table" then
        return 1, 1, 1
    end
    return color[1] or 1, color[2] or 1, color[3] or 1
end

local function accent()
    return { ns.API.Accent() }
end

-- The build button is as wide as its label: the fixed 118 pixels ran the
-- longest build name under the Builds button. W.DressButton's FitWidth is a
-- one-arg closure, so it is called with a dot; no minimum, so the width follows
-- the label.
local function setButtonText(button, text)
    if type(button) ~= "table" then
        return
    end
    if type(button.text) == "table" and type(button.text.SetText) == "function" then
        button.text:SetText(text)
    elseif type(button.SetText) == "function" then
        button:SetText(text)
    end
    if type(button.FitWidth) == "function" then
        button.FitWidth(0)
    end
end

local function setChipText(chip, text)
    if type(chip) ~= "table" then
        return
    end
    if type(chip.text) == "table" and type(chip.text.SetText) == "function" then
        chip.text:SetText(text)
    end
end

-- nextName: the name of the guide's next leveling talent, when one is known.
local function showTip(owner, title, line, nextName)
    local tip = _G.GameTooltip
    if type(tip) ~= "table" or type(tip.AddLine) ~= "function" then
        return
    end
    if type(tip.SetOwner) == "function" then
        tip:SetOwner(owner, "ANCHOR_RIGHT")
    end
    tip:AddLine(title)
    tip:AddLine(line)
    if type(nextName) == "string" then
        local r, g, b = ns.API.Accent()
        tip:AddLine("Next: " .. nextName, r, g, b)
    end
    if type(tip.Show) == "function" then
        tip:Show()
    end
end

local function hideTip(owner)
    local tip = _G.GameTooltip
    if type(tip) ~= "table" or type(tip.Hide) ~= "function" then
        return
    end
    if type(tip.IsOwned) == "function" and tip:IsOwned(owner) ~= true then
        return
    end
    tip:Hide()
end

local function underMouse(region)
    return type(region) == "table" and type(region.IsMouseOver) == "function" and region:IsMouseOver() == true
end

-- The list's frame, its rows and the two pools they come from. Rows are kept and
-- repainted, like the page's own tiles: a hover must not make new frames.
local function flyoutFor(p)
    local flyout = type(p) == "table" and p.codexFlyout or nil
    if type(flyout) == "table" then
        return flyout
    end
    flyout = CreateFrame("Frame", nil, p)
    if type(flyout.SetFrameLevel) == "function" then
        flyout:SetFrameLevel(p:GetFrameLevel() + 30)
    end
    if type(flyout.EnableMouse) == "function" then
        flyout:EnableMouse(true)
    end
    ns.API.Skin(flyout, { window = true })
    flyout:HookScript("OnEnter", function()
        O.CancelHideSoon()
    end)
    flyout:HookScript("OnLeave", function()
        O.HideMenuSoon()
    end)
    flyout.headers, flyout.chips = {}, {}
    p.codexFlyout = flyout
    return flyout
end

local function headerFor(flyout, index)
    local header = flyout.headers[index]
    if type(header) ~= "table" then
        header = ns.API.Text(flyout, "small", "LEFT")
        flyout.headers[index] = header
    end
    return header
end

local function chipFor(flyout, index)
    local chip = flyout.chips[index]
    if type(chip) ~= "table" then
        chip = ns.API.Chip(flyout, "")
        chip:SetScript("OnClick", function(self)
            O.Pick(self.build)
        end)
        flyout.chips[index] = chip
    end
    return chip
end

-- The hooks stay installed for as long as DaylightUI's spellbook owns the
-- window: the Codex chip switches the marks on and off without a reload, so
-- they can no longer hang off the setting.
function O.Enable(database)
    if type(database) ~= "table" then
        O.Disable()
        return
    end
    db = database
    -- db.build is the module's own table; a saved-variable prune can drop it.
    if type(db.build) ~= "table" then
        db.build = {}
    end
    local bookNS = ns.ModuleNS("Book")
    local talents = type(bookNS) == "table" and bookNS.Talents or nil
    if _G.DaylightUI.bookOwnWindow ~= true or type(talents) ~= "table" then
        O.Disable()
        return
    end
    if type(talents.Fill) ~= "function" or type(talents.Tip) ~= "function" then
        O.Disable()
        refuse()
        return
    end
    -- Hooks already installed on another controller: only the database is new
    -- (the module turned off and on again).
    if enabled and hooked ~= talents then
        O.Disable()
    end
    book = bookNS
    if enabled then
        return
    end
    local me = ns.me
    if type(me) ~= "table" or type(me.Hook) ~= "function" or type(me.Wrap) ~= "function" then
        O.Disable()
        refuse()
        return
    end
    hookFill = me.Hook(talents, "Fill", function(filled)
        O.PageFilled(filled)
    end)
    hookTip = me.Wrap(talents, "Tip", function(original, tile)
        original(tile)
        O.Tip(tile)
    end)
    if type(hookFill) ~= "table" or type(hookTip) ~= "table" then
        O.Disable()
        refuse()
        return
    end
    enabled, hooked = true, talents
    if type(lastPage) == "table" then
        local shown = type(lastPage.IsShown) ~= "function" or lastPage:IsShown() == true
        if shown then
            page = lastPage
            O.EnsureControls(page)
        end
    end
    O.Paint()
end

function O.Disable()
    local me = ns.me
    if type(me) == "table" and type(me.Unhook) == "function" then
        if type(hookFill) == "table" then
            me.Unhook(hookFill)
        end
        if type(hookTip) == "table" then
            me.Unhook(hookTip)
        end
    end
    hookFill, hookTip = nil, nil
    enabled, hooked, book = false, nil, nil
    O.HideMenu()
    -- The page and its widgets are DaylightUI's: hide ours, leave the fields.
    local p = page
    if type(p) == "table" then
        for _, field in ipairs({ "codexToggle", "codexPicker", "codexFlyout" }) do
            local widget = p[field]
            if type(widget) == "table" and type(widget.Hide) == "function" then
                widget:Hide()
            end
        end
    end
    O.Clear()
    lastPage = type(page) == "table" and page or lastPage
    page, build, match = nil, nil, nil
    O.nextName = nil
end

function O.PageFilled(filled)
    if not enabled then
        return
    end
    local filledPage = type(filled) == "table" and filled or nil
    if filledPage ~= page then
        O.HideMenu()
    end
    page = filledPage
    lastPage = filledPage
    O.EnsureControls(page)
    O.Paint()
end

-- The Codex chip and the build button, made once per talent page.
function O.EnsureControls(p)
    if type(p) ~= "table" then
        return
    end
    if p.codexControls then
        for _, field in ipairs({ "codexPicker", "codexToggle" }) do
            local widget = p[field]
            if type(widget) == "table" and type(widget.Show) == "function" then
                widget:Show()
            end
        end
        return
    end
    local builds = type(p.builds) == "table" and p.builds or nil
    local search = type(p.search) == "table" and p.search or nil
    local picker = ns.API.Button(p, "Pick a build", 24)
    if builds then
        picker:SetPoint("RIGHT", builds, "LEFT", -8, 0)
    elseif search then
        picker:SetPoint("RIGHT", search, "LEFT", -96, 0)
    else
        picker:SetPoint("TOPRIGHT", p, "TOPRIGHT", -8, -36)
    end
    -- Hooked, not set: DressButton already wires OnEnter/OnLeave to its own
    -- hover paint, and SetScript would drop it.
    picker:HookScript("OnEnter", function(self)
        showTip(self, "Class Codex talent build", "Hover to list every class guide and build.", O.nextName)
        O.ShowMenu()
    end)
    picker:SetScript("OnClick", function()
        O.ShowMenu()
    end)
    picker:HookScript("OnLeave", function(self)
        hideTip(self)
        O.HideMenuSoon()
    end)
    p.codexPicker = picker

    local chip = ns.API.Chip(p, "Codex")
    if type(chip.FitWidth) == "function" then
        chip.FitWidth()
    end
    chip:SetPoint("RIGHT", picker, "LEFT", -6, 0)
    chip:SetScript("OnClick", function()
        O.Toggle()
    end)
    chip:HookScript("OnEnter", function(self)
        showTip(self, "Class Codex", "Turns the talent marks on or off.")
    end)
    chip:HookScript("OnLeave", hideTip)
    p.codexToggle = chip

    p.codexHideHooked = true
    p:HookScript("OnHide", function()
        O.HideMenu()
    end)
    p.codexControls = true
end

-- The chip is the window's own switch: it flips this session's marks first, so a
-- refused save still shows the change, then saves the setting that /dui shows.
function O.Toggle()
    if not (db and enabled) then
        return
    end
    local on = db.talent ~= true
    db.talent = on
    local me = ns.me
    if type(me) == "table" and type(me.Set) == "function" then
        me.Set(ns.MODULE_CLASSCODEX, "talent", on)
    end
    O.Paint()
end

-- One list with every class guide and every build in it, from one hover.
function O.ShowMenu()
    local p = page
    local class = D.Class()
    if not (type(p) == "table" and class) then
        return
    end
    local flyout = flyoutFor(p)
    local ink = colors()
    local rows, headerCount, chipCount = {}, 0, 0
    local y = -8
    flyout.rows = rows
    for _, spec in ipairs(D.Specs(class)) do
        headerCount = headerCount + 1
        local header = headerFor(flyout, headerCount)
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", flyout, "TOPLEFT", 8, y)
        header:SetText(spec.label)
        if type(header.SetTextColor) == "function" then
            header:SetTextColor(rgb(ink.LABEL))
        end
        header:Show()
        rows[#rows + 1] = { kind = "header", text = spec.label, widget = header }
        y = y - HEADER_H
        for _, entry in ipairs(D.Builds(class, spec.key)) do
            chipCount = chipCount + 1
            local chip = chipFor(flyout, chipCount)
            setChipText(chip, entry.label)
            chip.build = entry
            chip:ClearAllPoints()
            chip:SetPoint("TOPLEFT", flyout, "TOPLEFT", 8, y)
            chip:SetPoint("TOPRIGHT", flyout, "TOPRIGHT", -8, y)
            -- W.Chip's SetOn is a one-arg closure: a colon call marks every chip.
            chip.SetOn(db ~= nil and type(db.build) == "table" and db.build[class] == D.BuildKey(entry))
            chip:Show()
            y = y - (chip:GetHeight() or 0) - ROW_GAP
            rows[#rows + 1] = { kind = "build", build = entry, button = chip }
        end
    end
    for index = headerCount + 1, #flyout.headers do
        flyout.headers[index]:Hide()
    end
    for index = chipCount + 1, #flyout.chips do
        flyout.chips[index]:Hide()
    end
    flyout:SetSize(FLYOUT_W, 8 - y + ROW_GAP)
    if type(ns.API.Skin) == "function" then
        ns.API.Skin(flyout, { window = true })
    end
    flyout:ClearAllPoints()
    if type(p.codexPicker) == "table" then
        flyout:SetPoint("TOPRIGHT", p.codexPicker, "BOTTOMRIGHT", 0, -6)
    else
        flyout:SetPoint("TOPRIGHT", p, "TOPRIGHT", -8, -36)
    end
    flyout:Show()
end

function O.HideMenu()
    hideSerial = hideSerial + 1
    local p = page
    local flyout = type(p) == "table" and p.codexFlyout or nil
    if type(flyout) == "table" and type(flyout.Hide) == "function" then
        flyout:Hide()
    end
end

-- Leaving the button for the list must not close it: the close waits a moment
-- and is dropped as soon as either frame is under the mouse again.
function O.HideMenuSoon()
    hideSerial = hideSerial + 1
    local serial = hideSerial
    local timer = _G.C_Timer
    local after = type(timer) == "table" and timer.After or nil
    if type(after) ~= "function" then
        O.HideMenu()
        return
    end
    after(0.12, function()
        if hideSerial ~= serial then
            return
        end
        local p = page
        if underMouse(type(p) == "table" and p.codexPicker or nil) then
            return
        end
        if underMouse(type(p) == "table" and p.codexFlyout or nil) then
            return
        end
        O.HideMenu()
    end)
end

function O.CancelHideSoon()
    hideSerial = hideSerial + 1
end

function O.Pick(chosen)
    local class = D.Class()
    if not (class and db) or type(D.BuildKey(chosen)) ~= "string" then
        return
    end
    if type(db.build) ~= "table" then
        db.build = {}
    end
    db.build[class] = D.BuildKey(chosen)
    O.HideMenu()
    O.Paint()
end

-- Four edges inside the tile, made once per tile and only ever shown or hidden:
-- the page repaints on every point spent.
local function borders(tile)
    local edges = {}
    local function edge()
        local texture = tile:CreateTexture(nil, "OVERLAY", nil, 6)
        if type(texture.SetTexture) == "function" then
            texture:SetTexture("Interface\\Buttons\\WHITE8X8")
        end
        edges[#edges + 1] = texture
        return texture
    end
    local top = edge()
    top:SetPoint("TOPLEFT", tile, "TOPLEFT", 2, -2)
    top:SetPoint("TOPRIGHT", tile, "TOPRIGHT", -2, -2)
    local bottom = edge()
    bottom:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 2, 2)
    bottom:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -2, 2)
    local left = edge()
    left:SetPoint("TOPLEFT", tile, "TOPLEFT", 2, -2)
    left:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 2, 2)
    local right = edge()
    right:SetPoint("TOPRIGHT", tile, "TOPRIGHT", -2, -2)
    right:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -2, 2)
    tile.ccBorders = edges
    return edges
end

-- Edges only: DaylightUI draws its own rank badge in the tile's corner, so the
-- second number under the tile collided with it. nil hides the mark; strong
-- draws the 2-pixel edge of the next talent.
function O.Mark(tile, color, strong)
    if type(tile) ~= "table" then
        return
    end
    local edges = tile.ccBorders or borders(tile)
    local thickness = strong and 2 or 1
    local r, g, b = rgb(color)
    for i, edge in ipairs(edges) do
        if color then
            if type(edge.SetVertexColor) == "function" then
                edge:SetVertexColor(r, g, b, 1)
            end
            if i <= 2 then
                edge:SetHeight(thickness)
            else
                edge:SetWidth(thickness)
            end
            edge:Show()
        else
            edge:Hide()
        end
    end
end

-- The one mark that stands out: the accent edge, two pixels, and the word above
-- the tile.
function O.MarkNext(tile)
    if type(tile) ~= "table" then
        return
    end
    O.Mark(tile, accent(), true)
    local label = tile.ccNext
    if type(label) ~= "table" then
        label = ns.API.Text(tile, "tiny", "CENTER")
        label:SetPoint("BOTTOM", tile, "TOP", 0, 1)
        tile.ccNext = label
    end
    label:SetText("Next")
    if type(label.SetTextColor) == "function" then
        label:SetTextColor(ns.API.Accent())
    end
    label:Show()
end

function O.Clear()
    local p = page
    if type(p) == "table" and type(p.trees) == "table" then
        for _, box in ipairs(p.trees) do
            for _, tile in ipairs(type(box.tiles) == "table" and box.tiles or {}) do
                for _, edge in ipairs(tile.ccBorders or {}) do
                    edge:Hide()
                end
                if type(tile.ccNext) == "table" then
                    tile.ccNext:Hide()
                end
                tile.ccWant = nil
            end
        end
    end
end

local function tilesByNode(filled)
    local tiles = {}
    for _, box in ipairs(filled.trees or {}) do
        for nodeID, tile in pairs(type(box.byNode) == "table" and box.byNode or {}) do
            tiles[nodeID] = tile
        end
    end
    return tiles
end

local function rankOf(tiles, configID)
    return function(nodeID)
        local tile = tiles[nodeID]
        if tile and type(tile.node) == "table" and type(tile.node.rank) == "number" then
            return tile.node.rank
        end
        local getNode = _G.C_Traits and _G.C_Traits.GetNodeInfo
        if type(getNode) == "function" then
            local ok, info = pcall(getNode, configID, nodeID)
            if ok and type(info) == "table" and type(info.ranksPurchased) == "number" then
                return info.ranksPurchased
            end
        end
        return 0
    end
end

function O.Paint()
    O.Clear()
    local p = page
    if type(p) == "table" and p.codexControls and type(p.codexToggle) == "table" then
        p.codexToggle.SetOn(db ~= nil and db.talent == true)
    end
    local class = D.Class()
    local chosen = class and db and db.build and D.FindBuild(class, db.build[class]) or nil
    local talents = book and book.Talents
    local data = talents and talents.data
    local configID = data and data.configID
    build = chosen
    match = build and type(configID) == "number" and D.Match(build, configID) or nil
    if not chosen then
        build, match = D.BestBuild(class, configID)
    end
    local label = type(build) == "table" and type(build.label) == "string" and build.label or "Pick a build"
    setButtonText(type(p) == "table" and p.codexPicker or nil, label)
    if not (db and db.talent == true) then
        return
    end
    if not (p and type(p.trees) == "table" and type(configID) == "number" and build and match) then
        return
    end
    local ink = colors()
    local tiles = tilesByNode(p)
    local nextNode
    if not D.IsMaxLevel() then
        local slugToNode = {}
        for nodeID, entry in pairs(match) do
            if entry.slug then
                slugToNode[entry.slug] = nodeID
            end
        end
        nextNode = D.NextNode(build, slugToNode, rankOf(tiles, configID))
    end
    for nodeID, entry in pairs(match) do
        local tile = tiles[nodeID]
        if type(tile) == "table" and type(tile.node) == "table" then
            local have = type(tile.node.rank) == "number" and tile.node.rank or 0
            local want = entry.points or 0
            local isNext = nodeID == nextNode
            if isNext then
                O.MarkNext(tile)
            elseif have > want then
                O.Mark(tile, ink.BAD, false)
            elseif have < want then
                O.Mark(tile, ink.GOOD, false)
            end
            tile.ccWant = {
                points = want,
                maxRank = entry.maxRank,
                inBuild = true,
                next = isNext,
            }
        end
    end
    -- Points already spent somewhere the build does not use.
    for nodeID, tile in pairs(tiles) do
        if not match[nodeID] and type(tile.node) == "table" and (tile.node.rank or 0) > 0 then
            O.Mark(tile, ink.BAD, false)
            tile.ccWant = { inBuild = false }
        end
    end
    local nextTile = nextNode and tiles[nextNode]
    local name = type(nextTile) == "table" and type(nextTile.node) == "table" and nextTile.node.name or nil
    O.nextName = type(name) == "string" and name or nil
end

-- Runs after DaylightUI's own talent tooltip, which has already shown it.
function O.Tip(tile)
    if not enabled or type(tile) ~= "table" then
        return
    end
    local box = tile.box
    if type(box) == "table" and box.readOnly then
        return
    end
    local want = tile.ccWant
    if type(want) ~= "table" then
        return
    end
    local tip = _G.GameTooltip
    if type(tip) ~= "table" or type(tip.AddLine) ~= "function" then
        return
    end
    local ink = colors()
    if want.inBuild ~= false and type(want.points) == "number" then
        local have = type(tile.node) == "table" and tile.node.rank or 0
        local r, g, b = rgb(have > want.points and ink.BAD or ink.GOOD)
        tip:AddLine(string.format("Class Codex: %d/%d points", want.points, want.maxRank or want.points), r, g, b)
    end
    if want.next then
        local r, g, b = ns.API.Accent()
        tip:AddLine("Next talent in the guide", r, g, b)
    end
    if want.inBuild == false then
        local r, g, b = rgb(ink.BAD)
        tip:AddLine("Not in this build", r, g, b)
    end
    if type(tip.Show) == "function" then
        tip:Show()
    end
end
