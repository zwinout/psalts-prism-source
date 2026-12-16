local ADDON, ns = ...

local DUI = ns.DUI
if not DUI then
    return
end

DUI:RegisterModule(ns.MODULE_OVERLAPS, {
    plugin = ADDON,
    label = "Overlaps",
    pageOrder = 500,
    defaults = { picks = {} },
    options = {
        pages = {
            {
                id = "main",
                label = "Overlaps",
                desc = "Other addons doing the same job. Nothing changes until you pick a side.",
                groups = {
                    {
                        label = "Other addons",
                        items = {
                            {
                                type = "text",
                                label = "Overlaps are listed in a window, with a choice for each.",
                            },
                            {
                                type = "button",
                                label = "Check for overlaps",
                                search = "overlaps overlap conflict questchain btwquests addons",
                                func = function()
                                    ns.Overlaps.Show()
                                end,
                            },
                            {
                                type = "text",
                                label = "A row appears only while the feature is on and the other addon is loaded. "
                                    .. "Your pick is saved in your DaylightUI profile; the window changes nothing "
                                    .. "before you pick.",
                            },
                        },
                    },
                },
            },
        },
    },
})
