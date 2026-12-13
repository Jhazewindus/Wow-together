local addonName, ns = ...

-- Reads QuestNotes.lua (from Polestar, GPL-3.0-only; see that file): the note that goes with a
-- quest's objective, and the warning when picking a quest up closes another one for good.
-- The text is split the first time a tip is asked for, and only for the character's faction.

local parsed, parsedFor
local closes                                                          -- [quest] = the quests it closes

local function notes()
    local faction = ns.profile and ns.profile.faction
    if parsed and parsedFor == faction then return parsed end
    parsed, parsedFor = {}, faction
    local data = type(ns.questNotes) == "table" and ns.questNotes or {}
    -- The faction's own notes are read last and win over the shared ones.
    for _, side in ipairs({"Both", faction}) do
        local block = type(side) == "string" and data[side]
        if type(block) == "string" then
            for id, phase, key, text in string.gmatch(block, "(%d+)|(%a)|([^|\n]*)|([^\n]+)") do
                id = tonumber(id)
                parsed[id] = parsed[id] or {}
                parsed[id][phase .. "|" .. key] = text
            end
        end
    end
    return parsed
end

-- What Polestar's authors wrote about this objective, or nil.
function ns.QuestObjectiveNote(questID, objectiveKey, itemID)
    local entry = type(questID) == "number" and notes()[questID]
    if not entry then return nil end
    local found = objectiveKey and entry["q|" .. objectiveKey] or itemID and entry["q|item:" .. itemID] or entry["q|"]
    if found then return found end
    -- One note in all for the quest: it is about the quest, whichever objective is up.
    local only, count = nil, 0
    for _, text in pairs(entry) do only, count = text, count + 1 end
    return count == 1 and only or nil
end

local function closedIndex()
    if closes then return closes end
    closes = {}
    for closed, closers in pairs(type(ns.questClosedBy) == "table" and ns.questClosedBy or {}) do
        for _, closer in ipairs(closers) do
            closes[closer] = closes[closer] or {}
            table.insert(closes[closer], closed)
        end
    end
    for _, list in pairs(closes) do table.sort(list) end
    return closes
end

local function npc(point)
    return type(point) == "table" and point.entityType == "npc" and point.entityID or nil
end

-- The quests this character would lose by picking this one up: not done, not in the log, theirs to
-- take at this level, and not simply an errand that ends at the very NPC offering this quest.
function ns.QuestsClosedByTaking(questID)
    local result = {}
    local quest = ns.CatalogueQuest and ns.CatalogueQuest(questID)
    local profile = ns.profile
    if not quest or not profile or not profile.level or (ns.active and ns.active[questID]) then return result end
    local giver = npc(quest.starts and quest.starts[1])
    for _, other in ipairs(closedIndex()[questID] or {}) do
        local lost = ns.CatalogueQuest(other)
        if lost and not (ns.active and ns.active[other]) and ns.Completed(other) ~= true
            and (not ns.IsRetiredQuest or not ns.IsRetiredQuest(other))
            and ns.CatalogueIdentityAllowed(other, profile) == true
            and (not lost.minLevel or lost.minLevel <= profile.level)
            and not ns.CatalogueQuestFollows(other, questID)                        -- It follows this one: not lost.
            and lost.title ~= quest.title                                          -- Another version of this same quest.
            and not (giver and npc(lost.ends and lost.ends[1]) == giver) then
            result[#result + 1] = other
        end
    end
    return result
end

function ns.QuestClosingWarning(questID)
    local lost = ns.QuestsClosedByTaking(questID)
    if #lost == 0 then return nil end
    local title = ns.QuestTitle and ns.QuestTitle(lost[1]) or ("quest " .. lost[1])
    return "Picking this up closes " .. title .. (#lost > 1 and (" and " .. (#lost - 1) .. " more") or "")
        .. " for good. Do that first if you want it."
end

-- The one extra line worth showing on a guide step, or nil.
function ns.QuestTip(stop)
    if type(stop) ~= "table" or type(stop.id) ~= "number" then return nil end
    if stop.kind == "a" then return ns.QuestClosingWarning(stop.id) end
    if stop.kind == "q" then return ns.QuestObjectiveNote(stop.id, stop.objectiveKey, stop.itemID) end
    return nil
end

function ns.QuestTipDiagnostics()
    local quests, lines = 0, 0
    for _, entry in pairs(notes()) do
        quests = quests + 1
        for _ in pairs(entry) do lines = lines + 1 end
    end
    local closable = 0
    for _ in pairs(type(ns.questClosedBy) == "table" and ns.questClosedBy or {}) do closable = closable + 1 end
    return string.format("Quest tips: %d notes for %d quests (%s); %d quests that another quest closes",
        lines, quests, tostring(parsedFor or "faction not known yet"), closable)
end
