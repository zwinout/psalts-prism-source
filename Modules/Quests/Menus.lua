local _, ns = ...

-- Right-click rows on a quest, in the tracker and in the journal: DaylightUI
-- builds both menus from the same plugin rows.
local D = ns.QuestsData
local Menus = {}
ns.QuestsMenus = Menus

local state = { chain = false, btw = false }

local function journal()
    local j = ns.JournalNS()
    return j and j.Journal or nil
end

local function openChain(q)
    local J = journal()
    if type(q) == "table" and J and type(J.OpenTo) == "function" and q.questID then
        J.OpenTo(q.questID)
    end
end

function Menus.Register(chainOn, btwOn)
    local me = ns.me
    if type(me) ~= "table" then
        return
    end
    chainOn, btwOn = chainOn == true, btwOn == true

    if chainOn ~= state.chain then
        if chainOn then
            me.AddQuestMenu("chain", {
                label = "Show quest chain",
                show = function(q)
                    return state.chain and ns.Quests.On() and type(q) == "table" and D.Step(q.questID) ~= nil
                end,
                onClick = openChain,
            })
        else
            me.RemoveQuestMenu("chain")
        end
        state.chain = chainOn
    end

    if btwOn ~= state.btw then
        if btwOn then
            me.AddQuestMenu("btw", {
                label = "Open in BtWQuests",
                show = function(q)
                    return state.btw
                        and ns.Quests.On()
                        and type(q) == "table"
                        and q.questID ~= nil
                        and D.BtWItem(q.questID) ~= nil
                end,
                onClick = function(q)
                    if not (type(q) == "table" and D.OpenBtW(q.questID)) then
                        ns.Print("BtWQuests has no chain for that quest.")
                    end
                end,
            })
        else
            me.RemoveQuestMenu("btw")
        end
        state.btw = btwOn
    end
end
