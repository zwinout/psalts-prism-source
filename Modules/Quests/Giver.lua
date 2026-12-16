local _, ns = ...

-- The Quest chain icon in DaylightUI's NPC window. A quest that is only being
-- offered is not in the log, so the journal cannot open it: on the offer page
-- the icon opens the same chain pane beside the talk window instead. It is
-- there only while that page's quest has a chain, so its absence says "no
-- chain", exactly as the journal's right-click row does.
local D = ns.QuestsData
local Pane = ns.QuestsPane

local Giver = {}
ns.QuestsGiver = Giver

local ICON, GLYPH, KEY = "ui-micro-quests.png", "Interface\\AddOns\\PsaltsPrism\\Media\\link.png", "questchain"

local wraps, iconHolds, setRows = {}, {}, {}
local attached = nil
local printed = false

Giver.on = false

-- Printed once: the NPC window is optional and every other feature goes on.
local function say(text)
    if printed then
        return
    end
    printed = true
    ns.Print(text)
end

-- A chain worth showing: two steps or more, on a quest we may key by.
local function chain(id)
    if type(id) ~= "number" or ns.IsSecret(id) then
        return nil
    end
    local _, total = D.Step(id)
    if type(total) == "number" and total >= 2 then
        return true
    end
    return nil
end

-- The offer page's quest and the frame showing it, or nil for any other page.
local function offered(w)
    if type(w) ~= "table" then
        return nil
    end
    local host, state = w.open, w.state
    if type(host) ~= "table" or type(state) ~= "table" or state.mode ~= "detail" then
        return nil
    end
    local data = state.data
    local id = type(data) == "table" and data.questID or nil
    if not chain(id) then
        return nil
    end
    return id, host
end

-- The window's icon row, and our button in it when it has one.
local function rowOf(host)
    if type(host) ~= "table" then
        return nil
    end
    local row = host.headerIcons
    if type(row) ~= "table" or type(row.icons) ~= "table" then
        return nil
    end
    return row, row.icons[KEY]
end

-- Re-lays a window's header row: that is what hides a no-longer-wanted icon and
-- hands its room back to the title.
local function layout(host)
    local row = rowOf(host)
    if row and type(row.Layout) == "function" then
        row:Layout()
    end
end

-- Whether the pane hangs off this NPC window. Both of its talk frames count: a
-- look switch shows the page in the other one and closes this one under the pane
-- (Npc/Window.lua:643), so the pane has to move rather than stay on a dead frame.
local function ours(host)
    if type(host) ~= "table" or type(attached) ~= "table" then
        return false
    end
    return host == attached.frame or host == attached.scene
end

-- DaylightUI asks this before giving the icon room; false hides it and closes
-- the gap, which is what "this quest has no chain" looks like.
function Giver.Wanted(f)
    if not Giver.on or type(attached) ~= "table" then
        return false
    end
    if attached.open ~= f then
        return false
    end
    return offered(attached) ~= nil
end

function Giver.Tip()
    local id, host = offered(attached)
    if id and Pane.IsShown() and Pane.selectedID == id and Pane.Host() == host then
        return "Hide quest chain", "Click to hide the chain beside this window."
    end
    return "Quest chain", "Show this quest's chain before you accept it."
end

function Giver.Click(f)
    local id, host = offered(attached)
    if not id or host ~= f then
        return
    end
    if Pane.IsShown() and Pane.selectedID == id and Pane.Host() == host then
        Pane.Hide()
    else
        Pane.Show(id, host)
    end
end

-- The pane's own onChange: the icon is lit while it shows this page's chain.
-- Both frames: the plain window and the immersive scene's.
local function light(host, on)
    local _, button = rowOf(host)
    if button and type(button.SetLit) == "function" then
        pcall(button.SetLit, on)
    end
end

function Giver.Changed()
    local id, host = offered(attached)
    local lit = id ~= nil and Pane.IsShown() and Pane.selectedID == id and Pane.Host() == host
    if type(attached) ~= "table" then
        return
    end
    light(attached.frame, lit)
    light(attached.scene, lit)
end

-- One icon per window, in the shared header row. The row inserts new icons
-- leftmost, so adding ours after DaylightUI's swap icon puts it just left of it.
local function addIcon(f)
    if type(f) ~= "table" then
        return
    end
    local _, button = rowOf(f)
    if not button then
        local Win = type(ns.DUI) == "table" and ns.DUI.Win or nil
        local header = type(Win) == "table" and Win.HeaderIcon or nil
        if type(header) ~= "function" then
            return
        end
        -- Both closures carry the frame: DaylightUI calls them with the icon,
        -- and the icon belongs to this window whatever else the row holds.
        local function click()
            Giver.Click(f)
        end
        local function wanted()
            return Giver.Wanted(f)
        end
        button = header(f, ICON, Giver.Tip, click, KEY, { wanted = wanted })
        if type(button) ~= "table" then
            return
        end
    end
    -- Our own glyph, on DaylightUI versions that let a plugin dress an icon
    -- row; an older one keeps DaylightUI's quest icon.
    local me = ns.me
    local name = type(f.GetName) == "function" and f:GetName() or nil
    if type(name) ~= "string" or name == "" or setRows[name] then
        return
    end
    if type(me) ~= "table" or type(me.SetIcon) ~= "function" then
        return
    end
    setRows[name] = true
    local hold = me.SetIcon(name, KEY, { icon = GLYPH })
    if hold ~= nil then
        iconHolds[#iconHolds + 1] = hold
    end
end

-- The window's frames exist from its first build on; run again after every one
-- so a rebuilt window gets its icon back.
function Giver.Build()
    if type(attached) ~= "table" then
        return
    end
    addIcon(attached.frame)
    addIcon(attached.scene)
    layout(attached.frame)
    layout(attached.scene)
    Giver.Changed()
end

-- A new page: an open pane follows it while it stays an offer, and goes when the
-- page stops being one (progress, reward, gossip list).
function Giver.Page()
    if type(attached) ~= "table" then
        return
    end
    local host = attached.open
    if type(host) == "table" then
        if ours(Pane.Host()) then
            local id = offered(attached)
            if id then
                Pane.Show(id, host)
            else
                Pane.Hide()
            end
        end
        layout(host)
    end
    Giver.Changed()
end

function Giver.Detach()
    Giver.on = false
    local me, API = ns.me, ns.API
    for i = #wraps, 1, -1 do
        if type(me) == "table" and type(me.Unhook) == "function" then
            pcall(me.Unhook, wraps[i])
        end
        wraps[i] = nil
    end
    for i = #iconHolds, 1, -1 do
        local hold = iconHolds[i]
        if type(API) == "table" and type(API.Off) == "function" then
            pcall(API.Off, hold)
        end
        iconHolds[i] = nil
    end
    setRows = {}
    if Pane.onChange == Giver.Changed then
        Pane.onChange = nil
    end
    local old = attached
    attached = nil
    -- The icon's wanted() is false now: laying the row out hides it and gives
    -- the title its room back.
    if type(old) == "table" then
        layout(old.frame)
        layout(old.scene)
    end
end

-- Hooks on DaylightUI's NPC window. False when it or its hooks are absent: the
-- icon stays off and every other quest feature keeps working.
function Giver.Attach()
    local DUI = ns.DUI
    local Npc = type(DUI) == "table" and DUI.Npc or nil
    local w = type(Npc) == "table" and Npc.Window or nil
    local Win = type(DUI) == "table" and DUI.Win or nil
    local header = type(Win) == "table" and Win.HeaderIcon or nil
    if type(w) ~= "table" or type(header) ~= "function" then
        say("DaylightUI's NPC window is not available; the quest chain button stays off.")
        Giver.Detach()
        return false
    end
    if attached == w and #wraps > 0 then
        layout(w.frame)
        layout(w.scene)
        Giver.Changed()
        return true
    end
    Giver.Detach()
    local me = ns.me
    if type(me) ~= "table" or type(me.Wrap) ~= "function" then
        say("DaylightUI's NPC window is not available; the quest chain button stays off.")
        return false
    end
    local wanted, made = 0, 0
    local function wrap(name, fn)
        wanted = wanted + 1
        local handle = me.Wrap(w, name, fn)
        if type(handle) == "table" then
            made = made + 1
            wraps[#wraps + 1] = handle
        end
    end

    wrap("Build", function(original, ...)
        local f = original(...)
        Giver.Build()
        return f
    end)

    wrap("Show", function(original, ...)
        local out = original(...)
        Giver.Page()
        return out
    end)

    -- The pane goes with the window, whichever of its two talk frames holds it.
    wrap("Close", function(original, ...)
        local out = original(...)
        if ours(Pane.Host()) then
            Pane.Hide()
        end
        return out
    end)

    if made < wanted then
        ns.Print("DaylightUI's NPC window would not take our hooks; the quest chain button stays off.")
        Giver.Detach()
        return false
    end
    attached = w
    Giver.on = true
    Pane.onChange = Giver.Changed
    Giver.Build()
    return true
end

function Giver.SetEnabled(on)
    if on == true then
        return Giver.Attach()
    end
    Giver.Detach()
    return false
end
