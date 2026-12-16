local _, ns = ...

-- Pure helpers for the minimap volume module: channels, modifier picking,
-- volume maths and CVar string rules. No frames and no CVar calls here.
local D = {}
ns.VolumeData = D

D.CHANNELS = {
    master = { cvar = "Sound_MasterVolume", enable = "Sound_EnableAllSound", label = "Master" },
    music = { cvar = "Sound_MusicVolume", enable = "Sound_EnableMusic", label = "Music" },
    sfx = { cvar = "Sound_SFXVolume", enable = "Sound_EnableSFX", label = "Effects" },
    ambience = { cvar = "Sound_AmbienceVolume", enable = "Sound_EnableAmbience", label = "Ambience" },
    dialog = { cvar = "Sound_DialogVolume", enable = "Sound_EnableDialog", label = "Dialog" },
}

D.CHANNEL_ORDER = { "master", "music", "sfx", "ambience", "dialog" }

function D.ModifierKey(value)
    if value == "shift" or value == "ctrl" or value == "alt" then
        return value
    end
    return "shift"
end

function D.ModifierDown(key)
    key = D.ModifierKey(key)
    local fn
    if key == "ctrl" then
        fn = IsControlKeyDown
    elseif key == "alt" then
        fn = IsAltKeyDown
    else
        fn = IsShiftKeyDown
    end
    if type(fn) ~= "function" then
        return false
    end
    local ok, down = pcall(fn)
    if not ok or down ~= true then
        return false
    end
    local check = ns.IsSecret
    if type(check) == "function" and check(down) == true then
        return false
    end
    return true
end

function D.ChannelKey(value)
    if type(value) == "string" and D.CHANNELS[value] ~= nil then
        return value
    end
    return "master"
end

function D.StepPercent(value)
    if value == "25" or value == 25 then
        return 25
    end
    if value == "10" or value == 10 then
        return 10
    end
    return 5
end

function D.ClampVolume(value)
    if type(value) ~= "number" then
        return 1
    end
    if value < 0 then
        return 0
    end
    if value > 1 then
        return 1
    end
    return value
end

function D.AdjustVolume(current, delta, stepPercent)
    local volume = D.ClampVolume(tonumber(current) or current)
    if delta == 0 then
        return volume
    end
    local step = D.StepPercent(stepPercent) / 100
    if delta > 0 then
        volume = volume + step
    else
        volume = volume - step
    end
    if volume < 0 then
        volume = 0
    elseif volume > 1 then
        volume = 1
    end
    return math.floor(volume * 100 + 0.5) / 100
end

function D.FormatVolume(value)
    return string.format("%.2f", D.ClampVolume(value))
end

function D.PercentText(value)
    return math.floor(D.ClampVolume(value) * 100 + 0.5) .. "%"
end

function D.MusicOn(raw)
    return raw ~= "0"
end

function D.ToggleMusicValue(raw)
    if raw == "0" then
        return "1"
    end
    return "0"
end
