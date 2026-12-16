local _, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

local API = ns.API
local D = ns.VolumeData

-- Minimap volume: hold the chosen modifier and scroll over the minimap to
-- change the selected channel; hold it and middle-click to toggle game music.
-- Plain scrolling falls through to the minimap's own wheel script.
local V = {}
ns.Volume = V

local db = nil
local active = false
local minimap = nil
local guard = nil
local readout = nil
local readoutSeq = 0
local minimapOriginalMouseUp = nil

local function getCVar(name)
    local cvar = _G.C_CVar
    local get = type(cvar) == "table" and cvar.GetCVar or nil
    if type(get) ~= "function" then
        return nil
    end
    local ok, value = pcall(get, name)
    if not ok or type(value) ~= "string" then
        return nil
    end
    return value
end

local function setCVar(name, value)
    local cvar = _G.C_CVar
    local set = type(cvar) == "table" and cvar.SetCVar or nil
    if type(set) ~= "function" then
        return false
    end
    local ok, result = pcall(set, name, value)
    if not ok then
        return false
    end
    return result ~= false
end

local function readVolume(cvarName)
    return D.ClampVolume(tonumber(getCVar(cvarName)))
end

local function ensureReadout()
    if readout ~= nil then
        return readout
    end
    local frame = CreateFrame("Frame", nil, UIParent)
    frame:SetSize(180, 42)
    frame:SetFrameStrata("MEDIUM")
    API.Skin(frame, { window = true })
    frame.label = API.Text(frame, "small", "LEFT")
    frame.value = API.Text(frame, "body", "RIGHT")
    frame.bar = API.ProgressBar(frame, 6)
    frame.bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 10)
    frame.bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 10)
    frame.bar:Hide()
    frame:Hide()
    readout = frame
    return frame
end

local function paintInk(fontString, role)
    local colorsFn = API.Colors
    if type(colorsFn) ~= "function" then
        return
    end
    local ok, palette = pcall(colorsFn)
    if not ok or type(palette) ~= "table" then
        return
    end
    local color = palette[role]
    if type(color) == "table" then
        fontString:SetTextColor(color[1], color[2], color[3])
    end
end

local function paintReadout(frame, valueRole)
    paintInk(frame.label, "LABEL")
    paintInk(frame.value, valueRole or "VALUE")
    local accentFn = API.BarAccent
    if type(accentFn) == "function" then
        pcall(accentFn, frame.bar, 1)
    end
end

local function clearReadout()
    readoutSeq = readoutSeq + 1
    if readout ~= nil then
        readout:Hide()
        if readout.bar ~= nil then
            readout.bar:Hide()
        end
    end
end

local function scheduleHide()
    readoutSeq = readoutSeq + 1
    local seq = readoutSeq
    local timer = _G.C_Timer
    if type(timer) ~= "table" or type(timer.After) ~= "function" then
        return
    end
    timer.After(1.5, function()
        if seq == readoutSeq and readout ~= nil then
            readout:Hide()
        end
    end)
end

local function showFrame(frame, valueRole)
    frame:ClearAllPoints()
    if minimap ~= nil then
        frame:SetPoint("CENTER", minimap, "CENTER", 0, 0)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    paintReadout(frame, valueRole)
    frame:Show()
    scheduleHide()
end

local function showVolume(key, volume)
    if db == nil or db.showReadout ~= true then
        return
    end
    local frame = ensureReadout()
    local channel = D.CHANNELS[key] or D.CHANNELS.master
    local suffix = ""
    local valueRole = "VALUE"
    if getCVar("Sound_EnableAllSound") == "0" then
        suffix = " (all sound off)"
        valueRole = "OFF"
    elseif getCVar(channel.enable) == "0" then
        suffix = " (off)"
        valueRole = "OFF"
    end
    frame.label:SetText(channel.label)
    frame.value:SetText(D.PercentText(volume) .. suffix)
    frame.label:ClearAllPoints()
    frame.label:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -8)
    frame.value:ClearAllPoints()
    frame.value:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -8)
    frame.bar:Show()
    frame.bar:SetValue(volume)
    showFrame(frame, valueRole)
end

local function showMusic(on)
    if db == nil or db.showReadout ~= true then
        return
    end
    local frame = ensureReadout()
    local allOff = getCVar("Sound_EnableAllSound") == "0"
    local value = on and "on" or "off"
    if allOff then
        value = value .. " (all sound off)"
    end
    frame.label:SetText("Music")
    frame.value:SetText(value)
    frame.label:ClearAllPoints()
    frame.label:SetPoint("LEFT", frame, "LEFT", 12, 0)
    frame.value:ClearAllPoints()
    frame.value:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
    frame.bar:Hide()
    showFrame(frame, on and not allOff and "VALUE" or "OFF")
end

local function onWheel(_, delta)
    if not active or db == nil or db.on ~= true then
        return
    end
    if type(delta) ~= "number" or delta == 0 then
        return
    end
    if not D.ModifierDown(db.modifier) then
        if minimap ~= nil then
            local script = minimap:GetScript("OnMouseWheel")
            if type(script) == "function" then
                pcall(script, minimap, delta)
            end
        end
        return
    end
    local key = D.ChannelKey(db.channel)
    local channel = D.CHANNELS[key]
    local previous = readVolume(channel.cvar)
    local nextValue = D.AdjustVolume(previous, delta > 0 and 1 or -1, db.step)
    local shown = previous
    if setCVar(channel.cvar, D.FormatVolume(nextValue)) then
        local after = tonumber(getCVar(channel.cvar))
        if after ~= nil then
            shown = D.ClampVolume(after)
        else
            shown = D.ClampVolume(nextValue)
        end
    end
    showVolume(key, shown)
end

local function toggleMusic()
    local previous = getCVar("Sound_EnableMusic")
    local want = D.ToggleMusicValue(previous)
    local raw = previous
    if setCVar("Sound_EnableMusic", want) then
        local after = getCVar("Sound_EnableMusic")
        if type(after) == "string" then
            raw = after
        else
            raw = want
        end
    end
    showMusic(D.MusicOn(raw))
end

local function onMinimapMouseUp(self, button)
    if
        active
        and db ~= nil
        and db.on == true
        and db.musicToggle == true
        and button == "MiddleButton"
        and D.ModifierDown(db.modifier)
    then
        toggleMusic()
        return
    end
    if type(minimapOriginalMouseUp) == "function" then
        pcall(minimapOriginalMouseUp, self, button)
    end
end

local function installMouseUp()
    if minimap == nil or minimap:GetScript("OnMouseUp") == onMinimapMouseUp then
        return
    end
    minimapOriginalMouseUp = minimap:GetScript("OnMouseUp")
    minimap:SetScript("OnMouseUp", onMinimapMouseUp)
end

local function restoreMouseUp()
    if minimap ~= nil and minimap:GetScript("OnMouseUp") == onMinimapMouseUp then
        minimap:SetScript("OnMouseUp", minimapOriginalMouseUp)
    end
    minimapOriginalMouseUp = nil
end

local function attachMinimap()
    if minimap ~= nil then
        return true
    end
    local getFrame = API.GetFrame
    if type(getFrame) ~= "function" then
        return false
    end
    local ok, frame = pcall(getFrame, "minimap")
    if not ok or frame == nil then
        return false
    end
    minimap = frame
    guard = CreateFrame("Frame", nil, minimap)
    guard:SetAllPoints(minimap)
    guard:SetFrameLevel(minimap:GetFrameLevel() + 10)
    guard:EnableMouse(false)
    guard:EnableMouseWheel(true)
    guard:SetScript("OnMouseWheel", onWheel)
    return true
end

local function apply()
    local want = db ~= nil and db.on == true
    active = want
    if want then
        if attachMinimap() and guard ~= nil then
            guard:EnableMouseWheel(true)
        end
        installMouseUp()
    else
        clearReadout()
        if guard ~= nil then
            guard:EnableMouseWheel(false)
        end
        restoreMouseUp()
    end
    if db == nil or db.showReadout ~= true then
        clearReadout()
    end
end

function V.Enable(mod)
    db = type(mod) == "table" and mod.db or nil
    V.SettingChanged()
end

function V.SettingChanged()
    apply()
end

function V.Guard()
    return guard
end

function V.Readout()
    return readout
end

local me = ns.me
if type(me) == "table" and type(me.On) == "function" then
    me.On("Login", function()
        if active then
            V.SettingChanged()
        end
    end)
    me.On("FrameMade", function(kind)
        if active and (kind == "infopanel" or kind == "minimap") then
            V.SettingChanged()
        end
    end)
end

ns.VolumeOptions = {
    pages = {
        {
            id = "main",
            label = "Minimap volume",
            desc = "Modifier + scroll over the minimap changes volume; modifier + middle-click toggles music. "
                .. "Plain scrolling still zooms. Off until you turn it on.",
            groups = {
                {
                    label = "Minimap volume",
                    items = {
                        {
                            type = "toggle",
                            key = "on",
                            label = "Enable minimap volume",
                            search = "minimap volume sound audio music scroll wheel master speaker",
                        },
                        {
                            type = "dropdown",
                            key = "modifier",
                            label = "Modifier key",
                            values = { shift = "Shift", ctrl = "Ctrl", alt = "Alt" },
                            order = { "shift", "ctrl", "alt" },
                            search = "modifier shift ctrl alt key",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "dropdown",
                            key = "channel",
                            label = "Wheel changes",
                            values = {
                                master = "Master",
                                music = "Music",
                                sfx = "Effects",
                                ambience = "Ambience",
                                dialog = "Dialog",
                            },
                            order = { "master", "music", "sfx", "ambience", "dialog" },
                            search = "channel volume master music effects sfx ambience dialog",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "dropdown",
                            key = "step",
                            label = "Wheel step",
                            values = { ["5"] = "5%", ["10"] = "10%", ["25"] = "25%" },
                            order = { "5", "10", "25" },
                            search = "step amount percent wheel",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "musicToggle",
                            label = "Modifier + middle-click toggles music",
                            search = "music toggle mute middle click sound",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "toggle",
                            key = "showReadout",
                            label = "Show volume readout",
                            search = "readout display overlay feedback bar",
                            disabled = function(get)
                                return not get("on")
                            end,
                        },
                        {
                            type = "text",
                            label = "Hold the selected modifier and scroll over the minimap to change the chosen "
                                .. "volume. Scrolling without it still zooms the map. Hold the modifier and "
                                .. "middle-click the minimap to switch game music on or off. Changes write the "
                                .. "game's own sound settings.",
                        },
                    },
                },
            },
        },
    },
}

DUI:RegisterModule(ns.MODULE_VOLUME, {
    plugin = ns.ADDON,
    label = "Minimap volume",
    pageOrder = 450,
    defaults = {
        on = false,
        modifier = "shift",
        channel = "master",
        step = "5",
        musicToggle = true,
        showReadout = true,
    },
    options = ns.VolumeOptions,
    OnEnable = function(mod)
        V.Enable(mod)
    end,
    OnSettingChanged = function()
        V.SettingChanged()
    end,
})
