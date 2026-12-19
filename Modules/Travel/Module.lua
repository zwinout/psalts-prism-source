local _, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local API = ns.API
local me = ns.me
local D = ns.TravelData

-- The travel and layers pane: a fold-out hub beside DaylightUI's info panel
-- (or the minimap) for Layer Anarchy, LayerSwap, LLPN, Liminal Passage,
-- Magetunnel and Liminal Link.
local T = {}
ns.Travel = T

local PANE_W, PANE_H = 210, 306
local TAB_W, TAB_H = 14, 34
local TUCK = 2
local ROW_TOP, ROW_H = 56, 40
local ACTIVITY_ROW_H = 52
local LAYER_STATUS_SEP = " \194\183 "
local TICK_SECONDS = 0.25
local DOCK_GAP = 1
local SLIDE_TIME = 0.2
local TAB_SIDES = { left = true, right = true, top = true, bottom = true }
local TAB_INWARD = { left = math.pi / 2, right = -math.pi / 2, top = math.pi, bottom = 0 }

local EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "ZONE_CHANGED_NEW_AREA",
    "PLAYER_UPDATE_RESTING",
    "BAG_UPDATE_DELAYED",
    "ADDON_LOADED",
    "PLAYER_REGEN_ENABLED",
    "PLAYER_LOGIN",
}

local DOCKS = { "infopanel", "minimap" }

local db = nil
local active = false

local root, body, tab
local restText, scrollText, emptyText
local rows = nil
local rowsByKey = nil
local paneHeight = PANE_H
local paneScale = 1
local eventFrame = nil
local escape = nil
local ticker = nil

local animator = nil
local slideP = nil
local slideStart = 0
local slideGoal = 1
local slideElapsed = 0
local slideAnimating = false

local dockNow = nil

local ensureBuilt, apply, stop, openRow, openRowMenu, runAction, setOpen, Refresh

function T.Pane()
    return root
end

function T.Tab()
    return tab
end

function T.Header()
    return restText, scrollText
end

function T.Row(index)
    return rows and rows[index] or nil
end

function T.Active()
    return active
end

function T.IsOpen()
    return db ~= nil and db.open == true
end

local ROW_BOTTOM_PAD = 10
local EMPTY_H = 34

local function unlocked()
    local isUnlocked = API.IsUnlocked
    return type(isUnlocked) == "function" and isUnlocked() == true
end

local function duiScale()
    if type(API.GetSetting) == "function" then
        local ok, value = pcall(API.GetSetting, "general", "scale")
        if ok and type(value) == "number" and value == value and value > 0 and value < math.huge then
            if value < 0.1 then
                return 0.1
            elseif value > 5 then
                return 5
            end
            return value
        end
    end
    return 1
end

local function applyPaneScale(scale)
    if type(scale) ~= "number" or scale ~= scale or scale <= 0 then
        scale = 1
    end
    paneScale = scale
    if root then
        root:SetScale(scale)
    end
    if tab then
        tab:SetSize(TAB_W * scale, TAB_H * scale)
        if tab.icon then
            tab.icon:SetSize(12 * scale, 12 * scale)
        end
        if type(API.Skin) == "function" then
            API.Skin(tab, { borderPx = 1 })
        end
    end
end

local function frameRatio(frame)
    if not frame then
        return 1
    end
    local ok, scale = pcall(frame.GetEffectiveScale, frame)
    local baseOk, base = pcall(UIParent.GetEffectiveScale, UIParent)
    if ok and baseOk and type(scale) == "number" and type(base) == "number" and scale > 0 and base > 0 then
        return scale / base
    end
    return 1
end

local function tabSide()
    local side = db and db.tabSide or "left"
    if type(side) ~= "string" or not TAB_SIDES[side] then
        return "left"
    end
    return side
end

local function tabPos()
    local pos = db and db.tabPos or 0
    if type(pos) ~= "number" or pos ~= pos then
        return 0
    end
    if pos < 0 then
        return 0
    elseif pos > 1 then
        return 1
    end
    return pos
end

local function rotateTab(open)
    if not tab or not tab.icon then
        return
    end
    local angle
    if open then
        angle = math.pi / 2
    else
        angle = TAB_INWARD[tabSide()] + math.pi
        if angle > math.pi then
            angle = angle - 2 * math.pi
        elseif angle < -math.pi then
            angle = angle + 2 * math.pi
        end
    end
    tab.icon:SetRotation(angle)
end

local function placeTab()
    if not tab or not dockNow or (tab.dragging == true) then
        return
    end
    local side, pos = tabSide(), tabPos()
    local dockRatio = frameRatio(dockNow)
    local dockW = (dockNow:GetWidth() or 0) * dockRatio
    local dockH = (dockNow:GetHeight() or 0) * dockRatio
    local tabW, tabH = TAB_W * paneScale, TAB_H * paneScale
    local tuck = TUCK * paneScale
    tab:ClearAllPoints()
    if T.IsOpen() or slideAnimating then
        local foldedY = (side == "left" or side == "right") and pos * math.max(0, dockH - tabH) or 0
        local paneH = paneHeight * paneScale
        local y = math.min(foldedY, math.max(0, paneH - tabH))
        tab:SetPoint("TOPRIGHT", root, "TOPLEFT", tuck + DOCK_GAP, -y)
    elseif side == "right" then
        tab:SetPoint("TOPLEFT", dockNow, "TOPRIGHT", -tuck, -pos * math.max(0, dockH - tabH))
    elseif side == "top" then
        local travel = math.max(0, dockW - tabW)
        local x = -dockW / 2 + tabW / 2 + pos * travel
        tab:SetPoint("BOTTOM", dockNow, "TOP", x, -tuck)
    elseif side == "bottom" then
        local travel = math.max(0, dockW - tabW)
        local x = -dockW / 2 + tabW / 2 + pos * travel
        tab:SetPoint("TOP", dockNow, "BOTTOM", x, tuck)
    else
        tab:SetPoint("TOPRIGHT", dockNow, "TOPLEFT", tuck, -pos * math.max(0, dockH - tabH))
    end
    rotateTab(T.IsOpen())
end

local function saveButtonSpot(side, pos)
    if not active or not db or not TAB_SIDES[side] then
        return false
    end
    if type(me) ~= "table" or type(me.Set) ~= "function" then
        return false
    end
    if type(pos) ~= "number" or pos ~= pos then
        pos = 0
    end
    if pos < 0 then
        pos = 0
    elseif pos > 1 then
        pos = 1
    end
    local okSide, sideResult = pcall(me.Set, ns.MODULE_TRAVEL, "tabSide", side)
    if not okSide or sideResult == nil or sideResult == false then
        return false
    end
    db.tabSide = side
    local okPos, posResult = pcall(me.Set, ns.MODULE_TRAVEL, "tabPos", pos)
    if not okPos or posResult == nil or posResult == false then
        placeTab()
        return false
    end
    db.tabPos = pos
    placeTab()
    return true
end

local function snapButtonToDock()
    if not tab or not dockNow or not active or not db then
        return
    end
    local centerX, centerY = tab:GetCenter()
    local ratio = frameRatio(dockNow)
    local side, pos = D.SnapButton(
        centerX,
        centerY,
        TAB_W * paneScale,
        TAB_H * paneScale,
        (dockNow:GetLeft() or 0) * ratio,
        (dockNow:GetRight() or 0) * ratio,
        (dockNow:GetBottom() or 0) * ratio,
        (dockNow:GetTop() or 0) * ratio
    )
    if type(side) == "string" then
        saveButtonSpot(side, pos)
    end
end

local function setEscapeShown(on)
    if not escape then
        return
    end
    if on then
        escape:Show()
        return
    end
    if not escape:IsShown() then
        return
    end
    escape.quiet = true
    escape:Hide()
    escape.quiet = nil
end

-- Built once, the first time the module is on. The root is the clip/slide
-- frame; the body is right-anchored inside it, so shrinking the root clips the
-- pane from its left edge as it slides into the dock. The tab is a top-level
-- frame anchored to the dock's edge, so it sticks to the minimap or info panel.
function ensureBuilt()
    if root then
        return
    end
    root = CreateFrame("Frame", nil, UIParent)
    root:SetFrameStrata("MEDIUM")
    root:SetClampedToScreen(true)
    root:SetSize(0.01, PANE_H)
    root:Hide()

    body = CreateFrame("Frame", nil, root)
    body:SetSize(PANE_W, PANE_H)
    body:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, 0)
    body:EnableMouse(true)
    API.Skin(body, { window = true })

    local title = API.Text(body, "head", "LEFT")
    title:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -8)
    title:SetText("Travel & layers")

    local rule = API.Rule(body)
    rule:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -30)
    rule:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -30)

    restText = API.Text(body, "small", "LEFT")
    restText:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -36)

    scrollText = API.Text(body, "small", "RIGHT")
    scrollText:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -36)

    rows = {}
    rowsByKey = {}
    for index, spec in ipairs(D.ROWS) do
        local row = CreateFrame("Button", nil, body)
        rows[index] = row
        rowsByKey[spec.key] = row
        row:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -(ROW_TOP + (index - 1) * ROW_H))
        row:SetSize(PANE_W, ROW_H)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row.key, row.folder, row.label = spec.key, spec.addon, spec.label
        row.owner = row
        row.nameText = spec.label
        row.statusText = ""
        row.activityText = ""
        row.height = ROW_H
        row.loaded = false
        row.canOpen = false
        row.hasMenu = false
        row.actionKind = nil
        row.actionKind2 = nil
        row.hosting = nil
        row.hosting2 = nil

        local light = row:CreateTexture(nil, "BACKGROUND")
        light:SetColorTexture(1, 1, 1, 0.06)
        light:SetPoint("TOPLEFT", row, "TOPLEFT", 4, 0)
        light:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -4, 0)
        API.Light(light, false, true)
        row.light = light

        row.name = API.Text(row, "small", "LEFT")
        row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -4)
        row.name:SetWidth(PANE_W - 84)
        row.name:SetText(spec.label)

        row.status = API.Text(row, "tiny", "LEFT")
        row.status:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -21)
        row.status:SetWidth(PANE_W - 84)

        row.activity = API.Text(row, "tiny", "LEFT")
        row.activity:SetPoint("TOPLEFT", row, "TOPLEFT", 10, -33)
        row.activity:SetWidth(PANE_W - 20)
        row.activity:Hide()

        local openLink = API.Link(row, 11)
        openLink:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -3)
        openLink.SetLabel("Open")
        openLink.ownerRow = row
        openLink:SetScript("OnClick", function(self)
            openRow(self.ownerRow)
        end)
        row.openLink = openLink

        local actionLink = API.Link(row, 11)
        actionLink:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -20)
        actionLink.ownerRow = row
        actionLink:SetScript("OnClick", function(self)
            runAction(self.ownerRow, 1)
        end)
        actionLink:Hide()
        row.actionLink = actionLink

        local actionLink2 = API.Link(row, 11)
        actionLink2:SetPoint("RIGHT", actionLink, "LEFT", -4, 0)
        actionLink2.ownerRow = row
        actionLink2:SetScript("OnClick", function(self)
            runAction(self.ownerRow, 2)
        end)
        actionLink2:Hide()
        row.actionLink2 = actionLink2

        row:SetScript("OnClick", function(self, button)
            if button == "RightButton" then
                openRowMenu(self)
            else
                openRow(self)
            end
        end)
        row:SetScript("OnEnter", function(self)
            API.Light(self.light, true, true)
            if type(GameTooltip) == "table" then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(self.nameText)
                if self.loaded ~= true then
                    GameTooltip:AddLine("Not loaded.")
                else
                    local status = self.statusText
                    if type(status) == "string" and status ~= "" then
                        GameTooltip:AddLine(status)
                    end
                    local activity = self.activityText
                    if type(activity) == "string" and activity ~= "" then
                        GameTooltip:AddLine(activity)
                    end
                    if self.canOpen == true then
                        GameTooltip:AddLine("Click to open or close.")
                    end
                    if self.hasMenu == true then
                        GameTooltip:AddLine("Right-click for actions.")
                    end
                end
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function(self)
            API.Light(self.light, false, true)
            if
                type(GameTooltip) == "table"
                and type(GameTooltip.IsOwned) == "function"
                and GameTooltip:IsOwned(self)
            then
                GameTooltip:Hide()
            end
        end)
    end

    emptyText = API.Text(body, "small", "LEFT")
    emptyText:SetPoint("TOPLEFT", body, "TOPLEFT", 10, -(ROW_TOP + 4))
    emptyText:SetText("No travel addons loaded.")
    emptyText:Hide()

    tab = CreateFrame("Button", nil, UIParent)
    tab:SetSize(TAB_W, TAB_H)
    tab:SetFrameStrata("MEDIUM")
    tab:SetMovable(true)
    API.Skin(tab, { borderPx = 1 })
    tab:RegisterForClicks("LeftButtonUp")
    tab:RegisterForDrag("LeftButton")
    local file = type(API.Media) == "function" and API.Media("ui-chevron.png") or nil
    if type(file) == "string" then
        local texture = tab:CreateTexture(nil, "ARTWORK")
        texture:SetSize(12, 12)
        texture:SetPoint("CENTER", tab, "CENTER", 0, 0)
        texture:SetTexture(file)
        tab.icon = texture
    end
    tab:SetScript("OnClick", function()
        if unlocked() then
            return
        end
        setOpen(not T.IsOpen())
    end)
    tab:SetScript("OnDragStart", function()
        if not unlocked() or not active or not db or not dockNow then
            return
        end
        tab.dragging = true
        tab:StartMoving()
    end)
    tab:SetScript("OnDragStop", function()
        if tab.dragging ~= true then
            return
        end
        tab:StopMovingOrSizing()
        tab.dragging = nil
        snapButtonToDock()
    end)
    tab:SetScript("OnEnter", function()
        if tab.icon and type(API.Accent) == "function" then
            local r, g, b = API.Accent()
            if type(r) == "number" then
                tab.icon:SetVertexColor(r, g, b)
            end
        end
        if type(GameTooltip) == "table" then
            GameTooltip:SetOwner(tab, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Travel & layers")
            if unlocked() then
                GameTooltip:AddLine("Drag along the dock edge to move this button.")
            else
                GameTooltip:AddLine(T.IsOpen() and "Click to hide" or "Click to show")
            end
            GameTooltip:Show()
        end
    end)
    tab:SetScript("OnLeave", function(self)
        if tab.icon then
            local colors = API.Colors() or {}
            local label = colors.LABEL or { 1, 1, 1 }
            tab.icon:SetVertexColor(label[1], label[2], label[3])
        end
        if type(GameTooltip) == "table" and type(GameTooltip.IsOwned) == "function" and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)

    escape = CreateFrame("Frame", "PsaltsPrismTravelEscape", UIParent)
    escape:SetSize(1, 1)
    escape:EnableMouse(false)
    escape:Hide()
    escape:SetScript("OnHide", function(self)
        if self.quiet or self:IsShown() then
            return
        end
        if active and db and db.open == true then
            if not setOpen(false) then
                setEscapeShown(true)
            end
        end
    end)
    if type(UISpecialFrames) == "table" then
        UISpecialFrames[#UISpecialFrames + 1] = "PsaltsPrismTravelEscape"
    end
end

local function resolveDock()
    if type(API.GetFrame) ~= "function" then
        return nil
    end
    for _, name in ipairs(DOCKS) do
        local ok, candidate = pcall(API.GetFrame, name)
        if ok and type(candidate) == "table" and type(candidate.IsShown) == "function" then
            local shownOk, shown = pcall(candidate.IsShown, candidate)
            if shownOk and shown == true then
                return candidate
            end
        end
    end
    return nil
end

local function anchorTo(dock)
    root:ClearAllPoints()
    root:SetPoint("TOPRIGHT", dock, "TOPLEFT", -DOCK_GAP / paneScale, 0)
    dockNow = dock
end

local function applySlide(progress)
    if not root or not body then
        return
    end
    root:SetWidth(math.max(0.01, progress * PANE_W))
    root:SetClipsChildren(progress < 1)
    body:SetAlpha(progress)
    body:SetShown(progress > 0)
end

local function stopAnimator()
    slideAnimating = false
    if animator then
        animator:SetScript("OnUpdate", nil)
        animator:Hide()
    end
end

local function stepSlide(self, elapsed)
    if not active or not db then
        stopAnimator()
        return
    end
    slideElapsed = slideElapsed + (type(elapsed) == "number" and elapsed or 0)
    local t = slideElapsed / SLIDE_TIME
    if t >= 1 then
        slideP = slideGoal
        applySlide(slideGoal)
        if self then
            self:SetScript("OnUpdate", nil)
            self:Hide()
        end
        slideAnimating = false
        placeTab()
        return
    end
    if t < 0 then
        t = 0
    end
    local eased = t * t * (3 - 2 * t)
    slideP = slideStart + (slideGoal - slideStart) * eased
    applySlide(slideP)
end

-- Fold or unfold the pane on a goal (1 open, 0 folded). A goal change turns
-- the tab's chevron so open points toward the dock and folded points away.
local function slideTo(open, animate)
    if not root or not body then
        return
    end
    local goal = open and 1 or 0
    rotateTab(open)
    local snap = animate ~= true or API.MotionOn() == false or slideP == nil
    if snap then
        stopAnimator()
        slideP = goal
        slideStart = goal
        slideGoal = goal
        applySlide(goal)
        return
    end
    if slideAnimating and slideGoal == goal then
        return
    end
    if not slideAnimating and slideP == goal then
        slideGoal = goal
        return
    end
    slideStart = slideP
    slideGoal = goal
    slideElapsed = 0
    slideAnimating = true
    if not animator then
        animator = CreateFrame("Frame", nil, UIParent)
        animator:Hide()
    end
    animator:Show()
    animator:SetScript("OnUpdate", stepSlide)
end

local function plainNumber(value)
    return type(value) == "number" and not ns.IsSecret(value)
end

local function plainString(value)
    return type(value) == "string" and not ns.IsSecret(value)
end

local function hasSlash(key)
    local list = _G.SlashCmdList
    return type(list) == "table" and type(list[key]) == "function"
end

local function slash(key, text)
    local list = _G.SlashCmdList
    local fn = type(list) == "table" and list[key] or nil
    if type(fn) ~= "function" then
        return false
    end
    local ok = pcall(fn, text or "")
    return ok
end

local HOST_ACTION = { llpnHost = true, magetunnelHost = true, liminalLinkHost = true }
local HOST_ACTION2 = { layerHost = true, layerSwapHost = true }

local function swapActionSlot(row)
    if row.actionKind == "layerSwap" or row.actionKind == "layerSwapSwap" then
        return 1
    end
    return nil
end

local function hostActionSlot(row)
    if HOST_ACTION[row.actionKind] then
        return 1, row.hosting == true
    end
    if HOST_ACTION2[row.actionKind2] then
        return 2, row.hosting2 == true
    end
    return nil
end

local function hasRulesetAction(row)
    return row.key == "magetunnel" and hasSlash("LIMINAL")
end

local function hasOptionsAction(row)
    return row.key == "liminalLink" and hasSlash("LIMINALLINK")
end

local function rowHasMenu(row)
    return row.canOpen == true
        or swapActionSlot(row) ~= nil
        or hostActionSlot(row) ~= nil
        or hasRulesetAction(row)
        or hasOptionsAction(row)
end

-- C_AddOns.IsAddOnLoaded returns loadedOrLoading, loaded. Read the second value
-- when the client supplies it, else the first; absent API falls back to whether
-- the addon's shared table is present.
local function addonLoaded(folder, present)
    local addons = _G.C_AddOns
    local isLoaded = type(addons) == "table" and addons.IsAddOnLoaded or nil
    if type(isLoaded) ~= "function" then
        return present == true
    end
    local ok, first, second = pcall(isLoaded, folder)
    if not ok then
        return present == true
    end
    if type(second) == "boolean" then
        return second == true
    end
    if type(first) == "boolean" then
        return first == true
    end
    return false
end

local function addonPresent(key)
    if key == "layerAnarchy" then
        return type(_G.LayerAnarchyDB) == "table"
    elseif key == "llpn" then
        return type(_G.LLPN) == "table"
    elseif key == "liminalPassage" then
        return type(_G.LiminalPassage) == "table" or type(_G.LiminalPassageDB) == "table"
    elseif key == "magetunnel" then
        return type(_G.LiminalDB) == "table" or type(_G.LiminalGlobal) == "table"
    elseif key == "liminalLink" then
        return type(_G.LiminalLinkDB) == "table" or type(_G.LiminalLinkCharDB) == "table"
    elseif key == "layerSwap" then
        return type(_G.LayerSwapDB) == "table"
    end
    return false
end

local function playerInfo()
    local classOk, _, token = pcall(UnitClass, "player")
    local isMage = classOk and plainString(token) and token == "MAGE"
    local scrolls = nil
    if isMage then
        local items = _G.C_Item
        local getCount = type(items) == "table" and items.GetItemCount or nil
        if type(getCount) == "function" then
            local ok, count = pcall(getCount, D.SCROLL_ID, false, false)
            if ok and plainNumber(count) then
                scrolls = count
            end
        end
    end
    local resting = nil
    local restingOk, value = pcall(IsResting)
    if restingOk and type(value) == "boolean" and not ns.IsSecret(value) then
        resting = value
    end
    return isMage, scrolls, resting
end

local function zoneID()
    local map = _G.C_Map
    local getBest = type(map) == "table" and map.GetBestMapForUnit or nil
    if type(getBest) ~= "function" then
        return nil
    end
    local ok, id = pcall(getBest, "player")
    if not ok or not plainNumber(id) or id <= 0 then
        return nil
    end
    local getInfo = map.GetMapInfo
    local enum = _G.Enum
    local zoneType = type(enum) == "table" and type(enum.UIMapType) == "table" and enum.UIMapType.Zone or nil
    if type(getInfo) ~= "function" or not plainNumber(zoneType) then
        return id
    end
    local got, zone = pcall(D.ClimbToZone, getInfo, zoneType, id)
    if got and plainNumber(zone) then
        return zone
    end
    return nil
end

local function frameShown(frame)
    if type(frame) ~= "table" then
        return false
    end
    local isShown = frame.IsShown
    if type(isShown) ~= "function" then
        return false
    end
    local ok, shown = pcall(isShown, frame)
    return ok and shown == true
end

-- GetRegions and GetChildren return every object as a separate value in the
-- client; tests and stubs may hand back one table. Accept both shapes.
local function returnedObjects(results)
    local objects = {}
    local second = results[2]
    if #results == 2 and type(second) == "table" and type(second.GetObjectType) ~= "function" then
        for _, object in ipairs(second) do
            objects[#objects + 1] = object
        end
    else
        for index = 2, #results do
            objects[#objects + 1] = results[index]
        end
    end
    return objects
end

local function fontEntries(frame)
    local getRegions = type(frame) == "table" and frame.GetRegions or nil
    if type(getRegions) ~= "function" then
        return nil
    end
    local results = { pcall(getRegions, frame) }
    if results[1] ~= true then
        return nil
    end
    local entries = {}
    for _, region in ipairs(returnedObjects(results)) do
        if type(region) == "table" then
            local getType = region.GetObjectType
            if type(getType) == "function" then
                local typeOk, objectType = pcall(getType, region)
                if not typeOk then
                    return nil
                end
                if objectType == "FontString" then
                    local getText = region.GetText
                    if type(getText) == "function" then
                        local textOk, text = pcall(getText, region)
                        if not textOk then
                            return nil
                        end
                        if type(text) == "string" and not ns.IsSecret(text) then
                            entries[#entries + 1] = { region = region, text = text }
                        end
                    end
                end
            end
        end
    end
    return entries
end

local function fontTexts(frame)
    local entries = fontEntries(frame)
    if not entries then
        return nil
    end
    local texts = {}
    for index, entry in ipairs(entries) do
        texts[index] = entry.text
    end
    return texts
end

local function regionBottom(region)
    if type(region) ~= "table" then
        return nil
    end
    local getBottom = region.GetBottom
    if type(getBottom) ~= "function" then
        return nil
    end
    local ok, bottom = pcall(getBottom, region)
    if ok and plainNumber(bottom) then
        return bottom
    end
    return nil
end

local function layerActivity()
    local box = _G.LayerAnarchyBox
    if type(box) ~= "table" then
        return nil
    end
    if frameShown(box) then
        local entries = fontEntries(box)
        if not entries or #entries > 2 then
            return nil
        end
        local live = {}
        for _, entry in ipairs(entries) do
            if entry.text ~= "" then
                live[#live + 1] = entry
            end
        end
        if #live == 0 then
            return nil
        end
        if #live == 1 then
            return live[1].text
        end
        local firstBottom = regionBottom(live[1].region)
        local secondBottom = regionBottom(live[2].region)
        if firstBottom == nil or secondBottom == nil or firstBottom == secondBottom then
            return nil
        end
        if firstBottom < secondBottom then
            return live[1].text
        end
        return live[2].text
    end
    local getParent = box.GetParent
    if type(getParent) ~= "function" then
        return nil
    end
    local parentOk, parent = pcall(getParent, box)
    if not parentOk or type(parent) ~= "table" then
        return nil
    end
    local getChildren = parent.GetChildren
    if type(getChildren) ~= "function" then
        return nil
    end
    local childResults = { pcall(getChildren, parent) }
    if childResults[1] ~= true then
        return nil
    end
    local matched = nil
    for _, child in ipairs(returnedObjects(childResults)) do
        if type(child) == "table" and child ~= box and frameShown(child) then
            local getType = child.GetObjectType
            if type(getType) == "function" then
                local typeOk, objectType = pcall(getType, child)
                if not typeOk then
                    return nil
                end
                if objectType == "Button" then
                    local texts = fontTexts(child)
                    if not texts then
                        return nil
                    end
                    local hits = 0
                    local status = nil
                    for _, text in ipairs(texts) do
                        if type(text) == "string" and string.sub(text, 1, #LAYER_STATUS_SEP) == LAYER_STATUS_SEP then
                            hits = hits + 1
                            status = string.sub(text, #LAYER_STATUS_SEP + 1)
                        end
                    end
                    if hits == 1 then
                        if matched ~= nil then
                            return nil
                        end
                        matched = status
                    end
                end
            end
        end
    end
    if matched == nil or matched == "" then
        return nil
    end
    return matched
end

local function realmName()
    local ok, value = pcall(GetRealmName)
    if ok and plainString(value) then
        return value
    end
    return "?"
end

local TONE_KEYS = {
    good = "GOOD",
    warn = "WARN",
    value = "VALUE",
    off = "OFF",
}

local function toneColor(colors, tone)
    local key = TONE_KEYS[tone]
    local color = key and colors[key] or nil
    if type(color) ~= "table" then
        color = colors.LABEL
    end
    if type(color) ~= "table" then
        return 1, 1, 1
    end
    return color[1] or 1, color[2] or 1, color[3] or 1
end

local function paint(text, tone, colors)
    local r, g, b = toneColor(colors, tone)
    text:SetTextColor(r, g, b)
end

local function sortRows()
    if not rows or not rowsByKey then
        return
    end
    local keys = D.OrderKeys(db and db.rowOrder or nil)
    for index, key in ipairs(keys) do
        local row = rowsByKey[key]
        if row then
            rows[index] = row
        end
    end
end

function Refresh()
    if not active or not db or not rows then
        return
    end
    sortRows()
    placeTab()
    local now = nil
    local timeOk, value = pcall(GetTime)
    if timeOk and plainNumber(value) then
        now = value
    end
    local isMage, scrolls, resting = playerInfo()
    local zone = zoneID()
    local realm = realmName()
    local colors = API.Colors() or {}

    if resting == true then
        restText:SetText("Resting")
        paint(restText, "good", colors)
    elseif resting == false then
        restText:SetText("Not resting")
        paint(restText, "label", colors)
    else
        restText:SetText("Rest state unknown")
        paint(restText, "off", colors)
    end
    if isMage and plainNumber(scrolls) then
        scrollText:SetText(tostring(scrolls) .. (scrolls == 1 and " scroll" or " scrolls"))
        paint(scrollText, scrolls == 0 and "warn" or "value", colors)
        scrollText:Show()
    else
        scrollText:Hide()
    end

    local shownRows = 0
    local y = ROW_TOP
    for _, row in ipairs(rows) do
        local loaded = addonLoaded(row.folder, addonPresent(row.key))
        row.loaded = loaded
        row.canOpen = false
        row.hasMenu = false
        row.actionKind = nil
        row.actionKind2 = nil
        row.hosting = nil
        row.hosting2 = nil
        row.nameText = row.label
        row.statusText = ""
        row.activityText = ""
        row.activity:SetText("")
        row.activity:Hide()
        row.height = ROW_H
        row.name:SetText(row.label)
        row.openLink:Hide()
        row.actionLink:Hide()
        row.actionLink2:Hide()

        if not loaded then
            row:Hide()
        else
            shownRows = shownRows + 1
            local statusText, tone = nil, nil
            local activity = nil
            local fallbackText, fallbackTone = nil, nil
            local openAction = false
            local actionKind, actionLabel, hosting = nil, nil, nil
            local actionKind2, actionLabel2, hosting2 = nil, nil, nil
            if row.key == "layerAnarchy" then
                local layerDb = _G.LayerAnarchyDB
                openAction = type(_G.LayerAnarchy_Toggle) == "function" or hasSlash("LAYERANARCHY")
                if type(_G.LayerAnarchy_Swap) == "function" or hasSlash("LAYERANARCHY") then
                    actionKind, actionLabel = "layerSwap", "Swap"
                end
                if type(layerDb) == "table" and hasSlash("LAYERANARCHY") then
                    hosting2 = D.LayerHosting(layerDb)
                    actionKind2 = "layerHost"
                    actionLabel2 = hosting2 and "Stop" or "Host"
                end
                statusText = D.LayerStatus(layerDb, realm, zone)
                if statusText ~= nil then
                    tone = "label"
                end
                activity = layerActivity()
                fallbackText, fallbackTone = "No layer data", "off"
            elseif row.key == "llpn" then
                local llpn = _G.LLPN
                local llpnTable = type(llpn) == "table"
                openAction = (llpnTable and type(llpn.Toggle) == "function") or hasSlash("LLPN")
                statusText, tone, hosting = D.LLPNState(llpn, now)
                fallbackText, fallbackTone = "Open panel", "label"
                if llpnTable and type(llpn.IsHosting) == "function" and type(llpn.SetHosting) == "function" then
                    actionKind = "llpnHost"
                    actionLabel = hosting == true and "Stop" or "Host"
                end
            elseif row.key == "liminalPassage" then
                openAction = hasSlash("LIMINALPASSAGE")
                statusText, tone = D.LiminalPassageStatus(isMage, scrolls)
                fallbackText, fallbackTone = "Open panel", "label"
            elseif row.key == "magetunnel" then
                local liminalDb = _G.LiminalDB
                openAction = type(_G.Liminal_Toggle) == "function" or hasSlash("LIMINAL")
                statusText, tone = D.MagetunnelStatus(liminalDb, _G.LiminalGlobal, resting)
                fallbackText, fallbackTone = "Open panel", "label"
                if type(liminalDb) == "table" and hasSlash("LIMINAL") then
                    hosting = liminalDb.open == true
                    actionKind = "magetunnelHost"
                    actionLabel = hosting and "Stop" or "Host"
                end
            elseif row.key == "liminalLink" then
                local charDb = _G.LiminalLinkCharDB
                openAction = type(_G.LiminalLink_ToggleWindow) == "function" or hasSlash("LIMINALLINK")
                statusText, tone, hosting = D.LiminalLinkStatus(charDb)
                fallbackText, fallbackTone = "Open panel", "label"
                if type(charDb) == "table" and hasSlash("LIMINALLINK") then
                    actionKind = "liminalLinkHost"
                    actionLabel = hosting == true and "Stop" or "Host"
                end
            elseif row.key == "layerSwap" then
                local swapDb = _G.LayerSwapDB
                openAction = type(_G.LayerSwap_PanelKey) == "function" or hasSlash("LAYERSWAP")
                local swapFn = type(_G.LayerSwap_SwapKey) == "function"
                if swapFn or hasSlash("LAYERSWAP") then
                    actionKind, actionLabel = "layerSwapSwap", "Swap"
                end
                statusText, tone = D.LayerSwapStatus(swapDb)
                fallbackText, fallbackTone = "Open panel", "label"
                if type(swapDb) == "table" and hasSlash("LAYERSWAP") then
                    hosting2 = D.LayerSwapHosting(swapDb)
                    actionKind2 = "layerSwapHost"
                    actionLabel2 = hosting2 == true and "Stop" or "Host"
                end
            end
            local usableStatus = statusText ~= nil
            local hasAction = actionKind ~= nil
            local hasAction2 = actionKind2 ~= nil
            if not openAction and not usableStatus and not hasAction and not hasAction2 then
                row.nameText = row.label
                row.statusText = "Unavailable"
                row.status:SetText(row.statusText)
                paint(row.name, "off", colors)
                paint(row.status, "off", colors)
                row:SetAlpha(1)
            else
                if not usableStatus then
                    statusText, tone = fallbackText, fallbackTone
                end
                row:SetAlpha(1)
                row.statusText = statusText
                row.status:SetText(statusText)
                paint(row.name, "value", colors)
                paint(row.status, tone, colors)
                if activity ~= nil then
                    row.activityText = activity
                    row.activity:SetText(activity)
                    paint(row.activity, "value", colors)
                    row.activity:Show()
                    row.height = ACTIVITY_ROW_H
                end
                if openAction then
                    row.canOpen = true
                    row.openLink:Show()
                end
                if hasAction then
                    row.actionKind = actionKind
                    row.hosting = hosting
                    row.actionLink.SetLabel(actionLabel)
                    row.actionLink:Show()
                end
                if hasAction2 then
                    row.actionKind2 = actionKind2
                    row.hosting2 = hosting2
                    row.actionLink2.SetLabel(actionLabel2)
                    row.actionLink2:Show()
                end
                row.hasMenu = rowHasMenu(row)
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
            row:SetSize(PANE_W, row.height)
            row:Show()
            y = y + row.height
        end
    end

    local height
    if shownRows == 0 then
        height = ROW_TOP + EMPTY_H
    else
        height = y + ROW_BOTTOM_PAD
    end
    if emptyText then
        emptyText:SetShown(shownRows == 0)
        if shownRows == 0 then
            paint(emptyText, "off", colors)
        end
    end
    if paneHeight ~= height and body and root then
        paneHeight = height
        body:SetSize(PANE_W, height)
        root:SetHeight(height)
        if type(API.Skin) == "function" then
            API.Skin(body, { window = true })
        end
    end
    placeTab()
end

function openRow(row)
    if type(row) ~= "table" or row.canOpen ~= true or not active or not db then
        return
    end
    if row.key == "layerAnarchy" then
        if type(_G.LayerAnarchy_Toggle) == "function" then
            pcall(_G.LayerAnarchy_Toggle)
        else
            slash("LAYERANARCHY", "")
        end
    elseif row.key == "llpn" then
        local llpn = _G.LLPN
        if type(llpn) == "table" and type(llpn.Toggle) == "function" then
            pcall(llpn.Toggle)
        else
            slash("LLPN", "")
        end
    elseif row.key == "liminalPassage" then
        slash("LIMINALPASSAGE", "")
    elseif row.key == "magetunnel" then
        if type(_G.Liminal_Toggle) == "function" then
            pcall(_G.Liminal_Toggle)
        else
            slash("LIMINAL", "")
        end
    elseif row.key == "liminalLink" then
        if type(_G.LiminalLink_ToggleWindow) == "function" then
            pcall(_G.LiminalLink_ToggleWindow)
        else
            slash("LIMINALLINK", "")
        end
    elseif row.key == "layerSwap" then
        if type(_G.LayerSwap_PanelKey) == "function" then
            pcall(_G.LayerSwap_PanelKey)
        else
            slash("LAYERSWAP", "")
        end
    end
end

function runAction(row, slot)
    if type(row) ~= "table" or not active or not db then
        return
    end
    local kind = slot == 2 and row.actionKind2 or row.actionKind
    local hosting = slot == 2 and row.hosting2 or row.hosting
    if kind == "layerSwap" then
        if type(_G.LayerAnarchy_Swap) == "function" then
            pcall(_G.LayerAnarchy_Swap)
        else
            slash("LAYERANARCHY", "swap")
        end
    elseif kind == "layerHost" then
        if hasSlash("LAYERANARCHY") then
            slash("LAYERANARCHY", hosting == true and "host off" or "host on")
            Refresh()
        end
    elseif kind == "llpnHost" then
        local llpn = _G.LLPN
        if type(llpn) == "table" and type(llpn.SetHosting) == "function" then
            pcall(llpn.SetHosting, hosting ~= true)
            Refresh()
        end
    elseif kind == "magetunnelHost" then
        if hasSlash("LIMINAL") then
            slash("LIMINAL", hosting and "stop" or "host")
            Refresh()
        end
    elseif kind == "liminalLinkHost" then
        if hasSlash("LIMINALLINK") then
            slash("LIMINALLINK", "host")
            Refresh()
        end
    elseif kind == "layerSwapSwap" then
        if type(_G.LayerSwap_SwapKey) == "function" then
            pcall(_G.LayerSwap_SwapKey)
        else
            slash("LAYERSWAP", "swap")
        end
    elseif kind == "layerSwapHost" then
        if hasSlash("LAYERSWAP") then
            slash("LAYERSWAP", hosting == true and "off" or "on")
            Refresh()
        end
    end
end

function openRowMenu(row)
    if type(row) ~= "table" or not active or not db or row.loaded ~= true then
        return
    end
    if type(API.Menu) ~= "function" then
        return
    end
    Refresh()
    local keys, values = {}, {}
    if row.canOpen == true then
        keys[#keys + 1] = "open"
        values.open = "Open"
    end
    local swapSlot = swapActionSlot(row)
    if swapSlot ~= nil then
        keys[#keys + 1] = "swap"
        values.swap = "Swap layer"
    end
    local hostSlot, hosting = hostActionSlot(row)
    if hostSlot ~= nil then
        keys[#keys + 1] = "host"
        values.host = hosting and "Stop hosting" or "Start hosting"
    end
    if hasRulesetAction(row) then
        keys[#keys + 1] = "ruleset"
        values.ruleset = "Choose ruleset"
    end
    if hasOptionsAction(row) then
        keys[#keys + 1] = "options"
        values.options = "Open options"
    end
    if #keys == 0 then
        return
    end
    API.Menu(row, keys, values, nil, function(key)
        if key == "open" then
            openRow(row)
        elseif key == "swap" then
            runAction(row, swapSlot)
            Refresh()
        elseif key == "host" then
            runAction(row, hostSlot)
        elseif key == "ruleset" then
            slash("LIMINAL", "ruleset")
        elseif key == "options" then
            slash("LIMINALLINK", "options")
        end
    end, nil, { atCursor = true })
end

local function stopTicker()
    if not ticker then
        return
    end
    local current = ticker
    ticker = nil
    if type(current.Cancel) == "function" then
        pcall(current.Cancel, current)
    end
end

local function tick()
    if not active or not db or db.open ~= true then
        return
    end
    Refresh()
end

local function startTicker()
    if ticker then
        return
    end
    local timer = C_Timer
    local newTicker = type(timer) == "table" and timer.NewTicker or nil
    if type(newTicker) ~= "function" then
        return
    end
    local ok, started = pcall(newTicker, TICK_SECONDS, tick)
    if ok and type(started) == "table" then
        ticker = started
    end
end

local eventsOn = false

local function onEvent(_, event)
    if not active or not db then
        return
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_ENABLED" then
        T.Relayout()
    else
        Refresh()
    end
end

local function startEvents()
    if eventsOn then
        return
    end
    if not eventFrame then
        eventFrame = CreateFrame("Frame", nil, UIParent)
        eventFrame:SetScript("OnEvent", onEvent)
    end
    eventsOn = true
    for _, event in ipairs(EVENTS) do
        eventFrame:RegisterEvent(event)
    end
end

local function stopEvents()
    eventsOn = false
    if not eventFrame then
        return
    end
    for _, event in ipairs(EVENTS) do
        eventFrame:UnregisterEvent(event)
    end
end

function stop()
    active = false
    setEscapeShown(false)
    stopTicker()
    stopEvents()
    stopAnimator()
    slideP = nil
    slideStart = 0
    slideGoal = 1
    slideElapsed = 0
    dockNow = nil
    if root then
        root:Hide()
    end
    if tab then
        tab:Hide()
    end
end

function apply(animate)
    active = db ~= nil and db.on == true
    if not active then
        stop()
        return
    end
    ensureBuilt()
    applyPaneScale(duiScale())
    startEvents()
    local dock = resolveDock()
    if not dock then
        setEscapeShown(false)
        stopTicker()
        stopAnimator()
        if tab then
            tab:Hide()
        end
        if root then
            root:Hide()
        end
        dockNow = nil
        return
    end
    anchorTo(dock)
    if root then
        root:Show()
    end
    if tab then
        tab:Show()
    end
    local wantOpen = db.open == true
    slideTo(wantOpen, animate)
    placeTab()
    setEscapeShown(wantOpen)
    if wantOpen then
        startTicker()
    else
        stopTicker()
    end
    Refresh()
end

function setOpen(want)
    if not active or not db then
        return false
    end
    if type(me) ~= "table" or type(me.Set) ~= "function" then
        return false
    end
    want = want == true
    local ok, result = pcall(me.Set, ns.MODULE_TRAVEL, "open", want)
    if not ok or result == nil or result == false then
        return false
    end
    db.open = want
    apply(true)
    return true
end

function T.Enable(mod)
    db = type(mod) == "table" and mod.db or nil
    apply(false)
end

function T.SettingChanged()
    apply(true)
end

function T.Relayout()
    if not active or not db then
        return
    end
    apply(false)
    if body and type(API.Skin) == "function" then
        API.Skin(body, { window = true })
    end
end

function T.ResetButton()
    if not active or not db then
        return false
    end
    return saveButtonSpot("left", 0)
end

local ORDER_LINE_H = 26

local function orderValueFor(row)
    if row and type(row.orderValue) == "string" then
        return row.orderValue
    end
    if db and type(db.rowOrder) == "string" then
        return db.rowOrder
    end
    return D.DEFAULT_ORDER
end

local function saveRowOrder(value)
    local ok, result = pcall(me.Set, ns.MODULE_TRAVEL, "rowOrder", value)
    if not ok or result == nil or result == false then
        return false
    end
    if db then
        db.rowOrder = value
    end
    sortRows()
    if active then
        Refresh()
    end
    return true
end

local function rowLabel(key)
    for _, spec in ipairs(D.ROWS) do
        if spec.key == key then
            return spec.label
        end
    end
    return key
end

local function paintOrderRow(row)
    local keys = D.OrderKeys(orderValueFor(row))
    row.orderValue = table.concat(keys, ",")
    for index, line in ipairs(row.orderLines or {}) do
        local key = keys[index]
        if key then
            line.key = key
            line.frame.key = key
            line.name:SetText(rowLabel(key))
            line.frame:Show()
            line.up:SetShown(index > 1)
            line.down:SetShown(index < #keys)
        else
            line.key = nil
            line.frame.key = nil
            line.frame:Hide()
            line.up:Hide()
            line.down:Hide()
        end
    end
end

local function moveOrderSlot(row, slot, delta)
    local current = orderValueFor(row)
    local keys = D.OrderKeys(current)
    local key = keys[slot]
    if not key then
        return
    end
    local moved = D.MoveKey(current, key, delta)
    if moved == table.concat(keys, ",") then
        return
    end
    if saveRowOrder(moved) then
        row.orderValue = moved
        paintOrderRow(row)
    end
end

local function orderDragSlot(row)
    local getCursor = _G.GetCursorPosition
    if type(getCursor) ~= "function" or type(row.GetTop) ~= "function" then
        return nil
    end
    local ok, _, y = pcall(getCursor)
    if not ok or type(y) ~= "number" then
        return nil
    end
    local top = row:GetTop()
    if type(top) ~= "number" then
        return nil
    end
    local scale = 1
    if type(UIParent) == "table" and type(UIParent.GetEffectiveScale) == "function" then
        local scaleOk, value = pcall(UIParent.GetEffectiveScale, UIParent)
        if scaleOk and type(value) == "number" and value > 0 then
            scale = value
        end
    end
    local offset = top - y / scale
    local slot = math.floor(offset / ORDER_LINE_H) + 1
    if slot < 1 then
        return 1
    elseif slot > #D.ROWS then
        return #D.ROWS
    end
    return slot
end

local function moveOrderTo(row, key, slot)
    local current = orderValueFor(row)
    local keys = D.OrderKeys(current)
    local moved = D.MoveTo(current, key, slot)
    if moved == table.concat(keys, ",") then
        return
    end
    if saveRowOrder(moved) then
        row.orderValue = moved
        paintOrderRow(row)
    end
end

local function buildOrderRow(row)
    row.orderLines = {}
    for index = 1, #D.ROWS do
        local y = -((index - 1) * ORDER_LINE_H + 2)
        local line = CreateFrame("Button", nil, row)
        line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, y)
        line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, y)
        line:SetHeight(ORDER_LINE_H - 2)
        line:RegisterForDrag("LeftButton")
        line:EnableMouse(true)
        local bg = line:CreateTexture(nil, "BACKGROUND")
        bg:SetColorTexture(1, 1, 1, 0.05)
        bg:SetAllPoints(line)
        bg:Hide()
        line.bg = bg

        local name = API.Text(line, "small", "LEFT")
        name:SetPoint("LEFT", line, "LEFT", 16, 0)
        name:SetWidth(180)
        name:SetWordWrap(false)
        line.name = name

        local down = API.IconButton(line, "ui-chevron.png", "Move down", function(self)
            moveOrderSlot(row, self.slot, 1)
        end, 20, "Move this addon down.")
        down:SetPoint("RIGHT", line, "RIGHT", -14, 0)
        down.slot = index
        if down.icon and type(down.icon.SetRotation) == "function" then
            down.icon:SetRotation(0)
        end

        local up = API.IconButton(line, "ui-chevron.png", "Move up", function(self)
            moveOrderSlot(row, self.slot, -1)
        end, 20, "Move this addon up.")
        up:SetPoint("RIGHT", down, "LEFT", -2, 0)
        up.slot = index
        if up.icon and type(up.icon.SetRotation) == "function" then
            up.icon:SetRotation(math.pi)
        end

        line:SetScript("OnEnter", function(self)
            self.bg:Show()
            if type(GameTooltip) == "table" and self.key then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(self.name:GetText())
                GameTooltip:AddLine("Drag to reorder, or use the arrows.")
                GameTooltip:Show()
            end
        end)
        line:SetScript("OnLeave", function(self)
            self.bg:Hide()
            if
                type(GameTooltip) == "table"
                and type(GameTooltip.IsOwned) == "function"
                and GameTooltip:IsOwned(self)
            then
                GameTooltip:Hide()
            end
        end)
        line:SetScript("OnDragStart", function(self)
            row.dragKey = self.key
            self:SetAlpha(0.55)
        end)
        line:SetScript("OnDragStop", function(self)
            local key = row.dragKey
            row.dragKey = nil
            self:SetAlpha(1)
            if not key then
                return
            end
            local slot = orderDragSlot(row)
            if slot then
                moveOrderTo(row, key, slot)
            end
        end)

        row.orderLines[index] = { name = name, up = up, down = down, frame = line }
    end
    paintOrderRow(row)
end

local function updateOrderRow(row)
    row.orderValue = nil
    paintOrderRow(row)
end

local function orderRowHeight()
    return ORDER_LINE_H * #D.ROWS + 6
end

me.On("SettingChanged", function(scope, path)
    if not T.Active() then
        return
    end
    if scope == "InfoPanel" or (scope == "general" and (path == "scale" or path == "fontScale")) then
        T.Relayout()
    end
end)

me.On("StyleChanged", function()
    if T.Active() then
        T.Relayout()
    end
end)

me.On("FramePlaced", function(key)
    if (key == "infopanel" or key == "minimap") and T.Active() then
        T.Relayout()
    end
end)

ns.TravelOptions = {
    pages = {
        {
            id = "main",
            label = "Travel & layers",
            desc = "A fold-out pane beside DaylightUI's minimap for Layer Anarchy, LayerSwap, LLPN, Liminal "
                .. "Passage, Magetunnel and Liminal Link. Off until you turn it on.",
            groups = {
                {
                    label = "Travel and layer pane",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Show the travel pane",
                            desc = "Adds a fold-out pane left of DaylightUI's info panel, or left of the minimap "
                                .. "when the info panel is off. Press Escape to fold it while open.",
                            search = "travel layers pane minimap info panel layer anarchy layerswap llpn liminal "
                                .. "passage magetunnel liminal link mage",
                        },
                        {
                            type = "toggle",
                            key = "open",
                            label = "Pane open",
                            desc = "The pane's open or folded state is saved with your DaylightUI profile.",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "dropdown",
                            key = "tabSide",
                            label = "Pane button side",
                            values = {
                                left = "Left of the dock",
                                right = "Right of the dock",
                                top = "Above the dock",
                                bottom = "Below the dock",
                            },
                            order = { "left", "right", "top", "bottom" },
                            desc = "Which side of the minimap or info panel the folded pane button sticks to. "
                                .. "While the pane is open the button rides its left edge instead. In "
                                .. "/dui unlock you can also drag it along the dock edge.",
                            search = "button tab side position move unlock dock minimap info panel",
                        },
                        {
                            type = "button",
                            label = "Reset pane button position",
                            func = function()
                                T.ResetButton()
                            end,
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "text",
                            label = "The folded pane button stays attached to DaylightUI's minimap or info "
                                .. "panel; while the pane is open it follows the pane's left edge. Drag it along "
                                .. "the dock edge in /dui unlock to choose where it sits when folded, or pick a "
                                .. "side above.",
                        },
                        {
                            type = "text",
                            label = "Rows: Layer Anarchy, LayerSwap, LLPN, Liminal Passage, Magetunnel and "
                                .. "Liminal Link. Reorder them under Pane row order. Only addons that are loaded "
                                .. "get a row, and the pane sizes itself to fit them; with none loaded it shows a "
                                .. "short note. Click a row to open or close that addon's window; right-click a row "
                                .. "for its action menu. Rows show the status each addon exposes. While Layer "
                                .. "Anarchy's box or minimized bar is visible, its row also shows its live activity "
                                .. "line beneath the layer (hosting, inviting, guest joined or moved, outcome, "
                                .. "searching, asking, invite, joining, group, moved); when its window is hidden or "
                                .. "its layout is unavailable, the row shows only the layer and actions. Layer "
                                .. "Anarchy and LayerSwap add Swap and a Host/Stop toggle; LLPN, Magetunnel and "
                                .. "Liminal Link also toggle hosting. Magetunnel's menu opens its ruleset picker; "
                                .. "Liminal Link's menu opens its options.",
                        },
                        {
                            type = "text",
                            label = "Live status otherwise reads each addon's shared table or saved data when "
                                .. "present. Layer Anarchy's activity line is mirrored from its own visible box or "
                                .. "minimized bar through public frame APIs without hooks or writes. If a future "
                                .. "addon version changes that data or layout, its row falls back to Open panel, "
                                .. "Unavailable or the layer-only status; the pane never writes to another addon's "
                                .. "saved variables. The pane and button follow the game's UI scale and DaylightUI's "
                                .. "Daylight UI scale; text also follows DaylightUI's text scale.",
                        },
                    },
                },
                {
                    label = "Pane row order",
                    items = {
                        {
                            type = "custom",
                            label = "Reorder travel rows",
                            fits = true,
                            search = "row order reorder drag arrows layer mage travel addons layer anarchy layerswap "
                                .. "llpn liminal passage magetunnel liminal link",
                            build = buildOrderRow,
                            update = updateOrderRow,
                            height = orderRowHeight,
                        },
                        {
                            type = "text",
                            label = "Loaded addons show in the pane from top to bottom in this order. Drag a row or "
                                .. "use the arrows to reorder. Layer addons start first, then the mage travel addons. "
                                .. "Only loaded addons get a row.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_TRAVEL, {
    plugin = ns.ADDON,
    label = "Travel & layers",
    pageOrder = 900,
    defaults = { on = false, open = true, tabSide = "left", tabPos = 0, rowOrder = D.DEFAULT_ORDER },
    options = ns.TravelOptions,
    OnEnable = function(mod)
        T.Enable(mod)
    end,
    OnSettingChanged = function()
        T.SettingChanged()
    end,
})
