local addonName, ns = ...

-- A bridge to Attune, for players who run it alongside this addon.
--
-- Attune (by Antoine Desmarets) keeps a hand-maintained list of what it takes
-- to get into Forever's raids and locked dungeons, including keys that exist
-- only in Forever. This addon's own list (InstanceAccess.lua) is shorter.
--
-- Attune's data is its author's and carries no licence to copy, so none of
-- it is in this addon. When Attune is installed, its tables are read where
-- they sit (the global Attune_Data) and the keys and attunements this addon
-- does not know are added to the Instances view for that session, marked as
-- coming from Attune. Without Attune nothing is added and nothing changes.
--
-- What is taken from each Attune entry is deliberately little: the quests in
-- order, the level, and the item that is the key. Attune's own window shows
-- the whole tree, with the kills and clicks in between, and that is where
-- the player is sent for the detail.
--
-- Written against Attune 16001-46 for Forever, and tested against its real
-- data file. Not run in the game.

-- Attune's entries, by its own entry ID, and the instance each belongs to here.
-- `have`: this addon already describes that one itself.
local ENTRIES = {
    ["20"] = {raid = "molten-core"},
    ["50"] = {raid = "blackwing-lair"},
    ["60"] = {raid = "naxxramas"},
    ["30"] = {raid = "onyxias-lair", have = true},
    ["40"] = {raid = "onyxias-lair", have = true},
    ["125"] = {dungeon = "scarlet-monastery"},
    ["154"] = {dungeon = "city-of-dalaran"},
    ["155"] = {dungeon = "city-of-dalaran"},
    ["159"] = {dungeon = "city-of-dalaran"},
    ["120"] = {dungeon = "blackrock-depths", have = true},
    ["140"] = {dungeon = "scholomance", have = true},
    ["150"] = {dungeon = "scholomance", have = true},
}

local bridge = {added = 0}
ns.attuneBridge = bridge

local function attuneData()
    local data = rawget(_G, "Attune_Data")
    if type(data) ~= "table" or type(data.attunes) ~= "table" or type(data.steps) ~= "table" then return nil end
    return data
end

-- The steps of one Attune entry, in its own order.
local function stepsOf(data, id)
    local list = {}
    for _, step in ipairs(data.steps) do
        if type(step) == "table" and step.ID_ATTUNE == id then list[#list + 1] = step end
    end
    return list
end

-- What this addon needs from an entry: {quests = {...}, level, itemID, firstKill, reputation}.
function ns.AttuneReadEntry(id)
    local data = attuneData()
    if not data then return nil end
    local steps = stepsOf(data, id)
    if #steps == 0 then return nil end
    local read, seen = {quests = {}}, {}
    local lastReal
    for _, step in ipairs(steps) do
        local kind, number = step.TYPE, tonumber(step.ID_WOWHEAD)
        if kind == "Level" then
            if number and not read.level then read.level = number end
        elseif kind == "Quest" or kind == "Pick Up" or kind == "Turn In" then
            if number and number > 0 and not seen[number] then seen[number] = true; read.quests[#read.quests + 1] = number end
        elseif kind == "Kill" then
            if number and not read.firstKill then read.firstKill = number end
        elseif kind == "Rep" then
            read.reputation = true
        end
        if kind ~= "End" and kind ~= "Spacer" then lastReal = step end
    end
    -- The key is the item the entry ends on. An item in the middle is something handed in.
    if lastReal and lastReal.TYPE == "Item" then read.itemID = tonumber(lastReal.ID_WOWHEAD) end
    return read
end

local function playerFaction()
    local value = ns.profile and ns.profile.faction
    if value ~= "Horde" and value ~= "Alliance" then value = ns.ReadPublic(UnitFactionGroup, "player") end
    return (value == "Horde" or value == "Alliance") and value or nil
end

local function title(value)
    return type(value) == "string" and ns.SafeTitle(value) or nil
end

-- Adds what Attune knows and this addon does not. Safe to call again: it does its work once
-- per session, once the character's faction is known.
function ns.AttuneSync()
    if bridge.done then return bridge.added end
    local data = attuneData()
    if not data then return 0 end
    local faction = playerFaction()
    if not faction then return 0 end
    bridge.done = true
    ns.instanceAccess = ns.instanceAccess or {}
    ns.instanceRaids = ns.instanceRaids or {}
    for _, attune in ipairs(data.attunes) do
        local target = type(attune) == "table" and ENTRIES[attune.ID]
        if target and not target.have and (attune.FACTION == "Both" or attune.FACTION == faction) then
            local okay, read = pcall(ns.AttuneReadEntry, attune.ID)
            local name = title(attune.NAME)
            if okay and read and name then
                local key = target.raid or target.dungeon
                local entry = {title = name, kind = target.raid and "Attunement" or "Key", everyone = target.raid ~= nil,
                    itemID = read.itemID, minLevel = read.level, from = "Attune",
                    note = "From Attune, which you have installed. Open Attune for every step."}
                if read.reputation then
                    entry.drop = "Needs reputation as well as a quest. Open Attune for the steps."
                elseif #read.quests > 0 then
                    entry.chains = {[faction] = read.quests}
                else
                    local from = read.firstKill and ns.QuestieNpcName and ns.QuestieNpcName(read.firstKill)
                    entry.drop = from and ("Starts with " .. from .. ", inside. Open Attune for the steps.")
                        or "Got inside an instance, not from a quest. Open Attune for the steps."
                end
                local list = ns.instanceAccess[key]
                if type(list) ~= "table" then list = {}; ns.instanceAccess[key] = list end
                local known = false
                -- What Polestar's list already describes for this instance is not added a second time under Attune's name.
                for _, existing in ipairs(list) do if existing.title == entry.title or existing.source == "Polestar" then known = true end end
                if not known then list[#list + 1] = entry; bridge.added = bridge.added + 1 end
                if target.raid then
                    local listed = false
                    for _, raid in ipairs(ns.instanceRaids) do if raid.key == key then listed = true end end
                    if not listed then
                        ns.instanceRaids[#ns.instanceRaids + 1] = {key = key, name = name, level = read.level or 60,
                            note = "Attunement steps from Attune.", from = "Attune"}
                    end
                end
            end
        end
    end
    if bridge.added > 0 then ns.activityRevision = (ns.activityRevision or 0) + 1 end
    return bridge.added
end

-- The quests Attune lists for a dungeon, for this character's faction.
--
-- Used only where this addon has no quest list of its own for the dungeon:
-- of Forever's five new dungeons, three (Alcaz Prison, Blackmaw Hold, The
-- Shaper's Terrace) have none here, and Attune lists 13, 10 and 3. Matched
-- by name, ignoring "The", case and punctuation.
local function plain(name)
    local text = string.lower(tostring(name or ""))
    text = string.gsub(text, "[^%a]", "")
    return (string.gsub(text, "^the", ""))
end

function ns.AttuneDungeonQuests(group)
    local data = attuneData()
    local faction = playerFaction()
    if not data or not faction or type(group) ~= "table" then return {} end
    local wanted = plain(group.name)
    if wanted == "" then return {} end
    for _, attune in ipairs(data.attunes) do
        if type(attune) == "table" and not ENTRIES[attune.ID] and (attune.FACTION == "Both" or attune.FACTION == faction)
            and plain(attune.NAME) == wanted then
            local okay, read = pcall(ns.AttuneReadEntry, attune.ID)
            return okay and read and read.quests or {}
        end
    end
    return {}
end

-- One of those quests as a row for the instance page: what it is called and
-- where it starts come from QuestieDB when that is installed, and whether it
-- is done comes from the game.
function ns.AttuneQuestRow(questID)
    local quest = ns.CatalogueQuest and ns.CatalogueQuest(questID)
    local name = quest and quest.title or ns.QuestieQuestName and ns.QuestieQuestName(questID) or nil
    local state = "open"
    if ns.active and ns.active[questID] ~= nil then state = ns.readyToTurnIn and ns.readyToTurnIn[questID] == true and "ready" or "active"
    elseif ns.Completed and ns.Completed(questID) == true then state = "done"
    elseif C_QuestLog and type(C_QuestLog.IsQuestFlaggedCompleted) == "function"
        and ns.ReadPublic(C_QuestLog.IsQuestFlaggedCompleted, questID) == true then state = "done" end
    local place
    local point = ns.QuestiePickupPoint and ns.QuestiePickupPoint(questID)
    if point then
        local zone = point.mapID and ns.MapName and ns.MapName(point.mapID) or nil
        place = point.name and zone and (point.name .. ", " .. zone) or point.name or zone
    else
        place = ns.QuestieStartNote and ns.QuestieStartNote(questID) or nil
    end
    return {id = questID, title = name or ("Quest " .. questID), state = state, place = place, known = quest ~= nil}
end

function ns.AttuneBridgeDiagnostics(output)
    if not attuneData() then output("Attune bridge: Attune is not installed; nothing is read from it."); return end
    output("Attune bridge: Attune installed; " .. (bridge.done and (bridge.added .. " key(s) and attunement(s) added to Instances for this session")
        or "not read yet (waiting for the character's faction)") .. ".")
end

ns.On("PLAYER_LOGIN", function()
    ns.AttuneSync()
    ns.After("timer:AttuneBridge", 5, function() ns.AttuneSync() end)      -- Attune may load after this addon.
end)
