local _, ns = ...

-- ClassCodex's own panel, docked to DaylightUI's character window, and its
-- Compendium in DaylightUI's window shell. Only ClassCodex's public dock API
-- and our own frames are touched, plus hooksecurefunc hooks on its
-- addon-compartment and slash-command entry points for the Compendium skin;
-- the skin applied to the panel and Compendium remains until /reload.
local S = {}
ns.ClassCodexSidebar = S

-- The stock tab column's gap under the frame, as ClassCodex measured it
-- (UI/CharacterTab.lua:21): the book tab sits that far below our window.
local TAB_GAP = 30

-- Our tab in DaylightUI's character-window header row.
local TAB_ID = "psaltsprismclasscodex"
local TAB_LABEL = "Class Codex"

-- ButtonFrameTemplate art that DaylightUI's shell replaces. Its containers stay:
-- ClassCodex anchors its title, minimize button and side tabs on them.
local TEMPLATE_ART = { "NineSlice", "Bg", "TitleBg", "TopTileStreaks", "InsetBg", "Border" }

local db, enabled = nil, false
local proxy, proxyTo, window, hookedWindow = nil, nil, nil, nil
local tab, tabSaved = nil, nil
local header, headerWindow, headerTable, headerPick = nil, nil, nil, nil
local savedHeader = nil
local panelSkinned, secureHooked = false, false
local panelHooked = nil

local function characterNS()
    local character = ns.ModuleNS("Character")
    return type(character) == "table" and character or nil
end

local function characterWindow()
    local character = characterNS()
    local w = character and character.window
    return type(w) == "table" and w or nil
end

-- True while ClassCodex's panel is open and docked to our window, not floating
-- to UIParent. Mirrors ClassCodex's own IsDockedPanelOpen().
local function panelOpen()
    local panel = _G.ClassCodexPanel
    if
        type(panel) ~= "table"
        or type(panel.IsShown) ~= "function"
        or type(panel.GetParent) ~= "function"
        or window == nil
    then
        return false
    end
    return panel:IsShown() == true and panel:GetParent() == window
end

-- True while DaylightUI's character window is the one on screen. With the game's
-- window in charge, ClassCodex's stock hosts are already right.
function S.Active()
    local cc = _G.ClassCodex
    if type(cc) ~= "table" or type(cc.RegisterDockHost) ~= "function" then
        return false
    end
    local character = ns.ModuleNS("Character")
    if type(character) ~= "table" then
        return false
    end
    local follow = character.Follow
    if type(follow) == "table" and follow.given == true then
        return false
    end
    return characterWindow() ~= nil
end

function S.Enable(database)
    db = database
    enabled = true
end

function S.Disable()
    enabled, db = false, nil
    S.Restore()
end

-- Marks the header tab from the docked panel's own state, not from DaylightUI's
-- selected page: the tab stays lit while the panel is open on any page.
function S.PaintTab()
    if header and type(headerPick) == "function" then
        headerPick(panelOpen(), false)
    end
end

-- The same toggle ClassCodex's own book tab runs: its custom mouse-up handler
-- reaches opts.toggle() (ns.ToggleDockedPanel). The floating button is the fallback.
function S.Toggle()
    local frame = _G.ClassCodexCharacterTab
    local handler = type(frame) == "table" and frame.customMouseUpHandler
    if type(handler) == "function" then
        pcall(handler, frame, "LeftButton", true)
    else
        local btn = _G.ClassCodexWidgetButton
        local click = type(btn) == "table" and type(btn.GetScript) == "function" and btn:GetScript("OnClick")
        if type(click) == "function" then
            pcall(click, btn, "LeftButton")
        end
    end
    S.PaintTab()
end

local function hideArt(frame)
    if type(frame.GetRegions) == "function" then
        for _, region in ipairs(frame:GetRegions() or {}) do
            if type(region) == "table" and region.GetObjectType and region:GetObjectType() == "Texture" then
                region:Hide()
            end
        end
    end
    for _, name in ipairs(TEMPLATE_ART) do
        local art = frame[name]
        if type(art) == "table" and type(art.Hide) == "function" then
            art:Hide()
        end
    end
end

-- API.Text's "head" size, read back from a probe so the title follows the player's text
-- scale. 15 is API.Text's "head" size when the probe is unavailable.
local function headSize(frame, api)
    local create = type(api) == "table" and api.Text or nil
    if type(create) ~= "function" then
        return nil
    end
    local ok, probe = pcall(create, frame, "head")
    if not ok or type(probe) ~= "table" then
        return nil
    end
    local get = probe.GetFont
    local size = nil
    if type(get) == "function" then
        local read, _, height = pcall(get, probe)
        if read then
            size = height
        end
    end
    if type(probe.Hide) == "function" then
        pcall(probe.Hide, probe)
    end
    return type(size) == "number" and size or nil
end

local function titleFont(frame)
    local container = frame.TitleContainer
    local text = type(container) == "table" and container.TitleText
    if type(text) ~= "table" or type(text.SetFont) ~= "function" then
        return
    end
    local font = ns.API.Font()
    if type(font) == "string" then
        text:SetFont(font, headSize(frame, ns.API) or 15)
    end
    local colors = ns.API.Colors()
    local title = type(colors) == "table" and colors.TITLE
    if title and type(text.SetTextColor) == "function" then
        text:SetTextColor(title[1], title[2], title[3])
    end
end

local function skin(frame)
    if type(frame) ~= "table" or type(ns.API.Skin) ~= "function" then
        return
    end
    ns.API.Skin(frame, { window = true })
end

function S.SkinPanel()
    local panel = _G.ClassCodexPanel
    if type(panel) ~= "table" or panelSkinned then
        return
    end
    hideArt(panel)
    skin(panel)
    titleFont(panel)
    -- ClassCodex sets the panel's height on every update; the shell is laid out
    -- again after each resize, as DaylightUI's own windows do.
    if type(panel.HookScript) == "function" then
        panel:HookScript("OnSizeChanged", function()
            if enabled and db and db.sidebar and S.Active() then
                skin(panel)
            end
        end)
    end
    panelSkinned = true
end

function S.SkinCompendium()
    if not (enabled and db and db.compendium) then
        return
    end
    local frame = _G.ClassCodexCompendium
    if type(frame) ~= "table" or frame._psaltsPrismSkinned then
        return
    end
    hideArt(frame)
    local hidePortrait = _G.ButtonFrameTemplate_HidePortrait
    if type(hidePortrait) == "function" then
        pcall(hidePortrait, frame)
    end
    local container = frame.TitleContainer
    local title = type(container) == "table" and container.TitleText
    if title and type(title.SetPoint) == "function" then
        title:ClearAllPoints()
        title:SetPoint("LEFT", frame, "TOPLEFT", 11, -13)
    end
    -- ClassCodex left 62 pixels of portrait room; without the portrait the title
    -- and the banner start at the frame's own inset.
    local subheader = frame.subheaderFrame
    if type(subheader) == "table" and type(subheader.SetPoint) == "function" then
        subheader:ClearAllPoints()
        subheader:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -26)
        subheader:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -26)
    end
    skin(frame)
    titleFont(frame)
    frame._psaltsPrismSkinned = true
end

function S.CompendiumOpened()
    local timer = _G.C_Timer
    if type(timer) == "table" and type(timer.After) == "function" then
        timer.After(0, S.SkinCompendium)
    end
end

-- The compendium opens from the addon compartment and from its slash command.
-- Both hooks stay for the session; their callback returns at once while the
-- setting is off.
function S.HookCompendium()
    if secureHooked then
        return
    end
    local hook = _G.hooksecurefunc
    if type(hook) ~= "function" then
        return
    end
    local hooked = pcall(hook, "ClassCodex_OnAddonCompartmentClick", S.CompendiumOpened)
    local slash = _G.SlashCmdList
    if type(slash) == "table" and type(slash.CLASSCODEX) == "function" then
        hooked = pcall(hook, slash, "CLASSCODEX", S.CompendiumOpened) or hooked
    end
    secureHooked = hooked == true
end

-- The dock host ClassCodex asks its position from. It has to be shown for as
-- long as DaylightUI's window is: that is what makes the book tab's own toggle
-- dock the panel against our window.
function S.EnsureProxy(w)
    if proxy then
        if proxy:GetParent() ~= w then
            proxy:SetParent(w)
        end
    else
        proxy = CreateFrame("Frame", nil, w)
        proxy:SetSize(1, 1)
        proxy:SetPoint("TOPLEFT", w, "TOPRIGHT", 0, 0)
        proxy:Hide()
    end
    if proxyTo ~= w then
        -- Priority 100 beats ClassCodex's own hosts (PaperDollFrame 10, the
        -- character frame 0); parent = w keeps the panel a child of ours.
        local register = _G.ClassCodex and _G.ClassCodex.RegisterDockHost
        if type(register) == "function" then
            pcall(register, proxy, { priority = 100, parent = w, xOffset = -5, yOffset = 0 })
        end
        proxyTo = w
    end
    return proxy
end

-- DaylightUI's character-window header tab pieces, or nil when that API is
-- not there: the bottom-right book tab is then the fallback.
local function headerParts(character, w)
    local Wn = character and character.Window
    if type(Wn) ~= "table" or type(Wn.pages) ~= "table" then
        return nil
    end
    if type(Wn.Register) ~= "function" or type(Wn.LayoutTabs) ~= "function" or type(Wn.PaintTabs) ~= "function" then
        return nil
    end
    if type(w.tabs) ~= "table" or type(ns.API.Tab) ~= "function" then
        return nil
    end
    return Wn
end

local function removeHeaderTab()
    local b, win, Wn, base = header, headerWindow, headerTable, headerPick
    headerPick, header, headerWindow, headerTable = nil, nil, nil, nil
    if b then
        if win and type(win.tabs) == "table" then
            for index = #win.tabs, 1, -1 do
                if win.tabs[index] == b then
                    table.remove(win.tabs, index)
                end
            end
        end
        -- Detached, the tab goes back to DaylightUI's own Pick closure so a
        -- stray repaint cannot call our wrapper.
        if type(base) == "function" then
            pcall(function()
                b.Pick = base
            end)
        end
        if type(b.Hide) == "function" then
            pcall(b.Hide, b)
        end
        savedHeader = { frame = b, base = base, window = win }
    end
    if Wn then
        if type(Wn.Register) == "function" then
            pcall(Wn.Register, TAB_ID, nil)
        end
        if type(Wn.LayoutTabs) == "function" then
            pcall(Wn.LayoutTabs)
        end
        if type(Wn.PaintTabs) == "function" then
            pcall(Wn.PaintTabs)
        end
    end
end

local function attachHeader(character, w, Wn)
    if header then
        if headerWindow == w then
            return true
        end
        removeHeaderTab()
    end
    local opts = nil
    local colors = character.Colors
    local tabColor = type(colors) == "table" and colors.Tab
    if type(tabColor) == "function" then
        opts = {
            paintLine = function(t)
                tabColor(t, 1)
            end,
        }
    end
    local b, base = nil, nil
    if type(savedHeader) == "table" and savedHeader.window == w and type(savedHeader.frame) == "table" then
        b, base = savedHeader.frame, savedHeader.base
        savedHeader = nil
    end
    if not b then
        local ok, created = pcall(ns.API.Tab, w, TAB_LABEL, opts)
        if not ok or type(created) ~= "table" then
            return false
        end
        b = created
        b.id = TAB_ID
        if type(b.SetScript) == "function" then
            pcall(b.SetScript, b, "OnClick", function()
                S.Toggle()
            end)
        end
        base = b.Pick
    end
    if type(base) ~= "function" then
        if type(b.Hide) == "function" then
            pcall(b.Hide, b)
        end
        savedHeader = { frame = b, base = base, window = w }
        return false
    end
    headerPick = base
    -- DaylightUI's PaintTabs passes the selected page's id; our tab reads the
    -- docked panel's open state instead so it stays lit across page switches.
    b.Pick = function()
        base(panelOpen(), false)
    end
    header, headerWindow, headerTable = b, w, Wn
    local installed = pcall(function()
        Wn.Register(TAB_ID, {
            Available = function()
                return true
            end,
        })
        w.tabs[#w.tabs + 1] = b
        Wn.LayoutTabs()
        Wn.PaintTabs()
    end)
    if not installed then
        removeHeaderTab()
        return false
    end
    return true
end

local function restoreTab()
    if tab and tabSaved then
        if tabSaved.parent then
            tab:SetParent(tabSaved.parent)
        end
        tab:ClearAllPoints()
        for _, point in ipairs(tabSaved.points) do
            tab:SetPoint(unpack(point))
        end
        if type(tabSaved.level) == "number" then
            tab:SetFrameLevel(tabSaved.level)
        end
    end
    tab, tabSaved = nil, nil
end

-- The book tab, moved to our window's bottom-right. Its shown state is left
-- alone: with the floating button in charge, ClassCodex keeps the tab hidden
-- and anchors the button on the active host by itself.
local function attachMovedBookTab(w)
    local frame = _G.ClassCodexCharacterTab
    if type(frame) ~= "table" or type(frame.SetParent) ~= "function" then
        return
    end
    if tab ~= frame then
        restoreTab()
    elseif frame:GetParent() == w then
        return
    end
    local points = {}
    local count = type(frame.GetNumPoints) == "function" and frame:GetNumPoints() or 0
    for i = 1, count do
        local point = { frame:GetPoint(i) }
        if point[1] then
            points[#points + 1] = point
        end
    end
    tabSaved = { parent = frame:GetParent(), points = points, level = frame:GetFrameLevel() }
    frame:SetParent(w)
    frame:ClearAllPoints()
    frame:SetPoint("BOTTOMLEFT", w, "BOTTOMRIGHT", 0, TAB_GAP)
    frame:SetFrameLevel(w:GetFrameLevel() + 2)
    tab = frame
end

-- Hides ClassCodex's own book tab while our header tab stands in for it.
-- ClassCodex's CharacterTab.Sync calls tab:Show() when our proxy fires OnShow,
-- so the tab is hidden again whenever it shows while the header tab exists.
local function hideBookTab()
    local frame = _G.ClassCodexCharacterTab
    if type(frame) ~= "table" or type(frame.Hide) ~= "function" then
        return
    end
    if tab ~= frame or tabSaved ~= nil then
        restoreTab()
    end
    tab = frame
    if not frame._psaltsPrismHiddenByUs then
        frame._psaltsPrismHiddenByUs = true
        if type(frame.HookScript) == "function" then
            pcall(frame.HookScript, frame, "OnShow", function(self)
                if header ~= nil and tab == self then
                    self:Hide()
                end
            end)
        end
    end
    frame:Hide()
end

function S.AttachTab(w)
    local character = characterNS()
    local Wn = character and headerParts(character, w)
    if Wn and attachHeader(character, w, Wn) then
        hideBookTab()
        return
    end
    removeHeaderTab()
    attachMovedBookTab(w)
end

-- Everything back to ClassCodex's own hosts. Also on disable, on the setting
-- going off, and when the game's character window is the one in use.
function S.Restore()
    if proxyTo then
        local unregister = _G.ClassCodex and _G.ClassCodex.UnregisterDockHost
        if type(unregister) == "function" and proxy then
            pcall(unregister, proxy)
        end
        proxyTo = nil
        if proxy then
            proxy:Hide()
        end
    end
    removeHeaderTab()
    restoreTab()
    local panel = _G.ClassCodexPanel
    if window and type(panel) == "table" and type(panel.GetParent) == "function" then
        if panel:GetParent() == window then
            panel:Hide()
        end
    end
end

-- Keeps the header tab's mark in step with the docked panel opening and
-- closing from its own controls (the panel's X, /cc).
local function hookPanel()
    local panel = _G.ClassCodexPanel
    if type(panel) ~= "table" or type(panel.HookScript) ~= "function" or panelHooked == panel then
        return
    end
    local ok = pcall(function()
        panel:HookScript("OnShow", function()
            S.PaintTab()
        end)
        panel:HookScript("OnHide", function()
            S.PaintTab()
        end)
    end)
    if ok then
        panelHooked = panel
    end
end

function S.Apply()
    if not (enabled and db and db.sidebar) or not S.Active() then
        S.Restore()
        return
    end
    window = characterWindow()
    if not window then
        S.Restore()
        return
    end
    local host = S.EnsureProxy(window)
    if window:IsShown() then
        host:Show()
    else
        host:Hide()
    end
    S.AttachTab(window)
    hookPanel()
    S.PaintTab()
    S.SkinPanel()
    if hookedWindow ~= window then
        hookedWindow = window
        window:HookScript("OnShow", function()
            S.Apply()
        end)
        window:HookScript("OnHide", function()
            if proxy then
                proxy:Hide()
            end
        end)
    end
end
