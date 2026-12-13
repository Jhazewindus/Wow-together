local addonName, ns = ...

-- A bridge to Questie, for players who run it alongside this addon.
--
-- It only reads. Nothing is sent in Questie's name, nothing of Questie's is
-- changed, and nothing here is needed: without Questie every function below
-- answers "nothing known" and the addon works as it did.
--
-- Three things are read, each through the most public door there is:
--
--   1. POSITIONS, from QuestieDB. Questie no longer carries its own data; a
--      separate addon, QuestieDB, provides it as the global LibQuestieDB
--      behind a numbered contract (Questie 12.16 asks for contract 5 and
--      refuses to start without it). That is a real public interface and it
--      is the only one used for data: LibQuestieDB.Quest.Get(id,
--      "startedBy"), LibQuestieDB.Npc.Get(id, "spawns") and the like. It is
--      used to fill in where a quest is picked up when this addon's own data
--      has no position for it.
--
--   2. A PARTY MEMBER'S PROGRESS, from Questie. In a group, Questie users
--      send each other their quest progress. QuestieComms:GetQuest(questId)
--      hands out a copy of what has been received. This is Questie's own
--      module, not a promised interface, so it is called under pcall and its
--      absence or a change of shape simply reads as "no party progress".
--
--   3. A NUDGE WHEN A QUEST CHANGES, from Questie.API, which is the small
--      interface Questie does promise to keep.
--
-- What is deliberately not done: sending Questie-format messages so that
-- players without Questie appear on Questie users' maps. Questie checks a
-- version on every message and tells the RECEIVING player to update when it
-- does not match, so a mistake here would show up as errors on other
-- people's screens. A player who wants to be seen by Questie users can run
-- Questie, which then does the sending correctly itself.
--
-- Written against Questie 12.16.0. Not run against a live Questie.

local CONTRACT = 5
local bridge = {filled = 0, asked = 0, entrances = 0}
ns.questieBridge = bridge

local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local okay, a, b = pcall(fn, ...)
    if okay then return a, b end
end

-- The data provider, if it is installed and still speaks the contract this was written against.
local providerChecked, providerLib
local function provider()
    if providerChecked then return providerLib end
    local lib = rawget(_G, "LibQuestieDB")
    if type(lib) ~= "table" then return nil end              -- Not loaded (yet): ask again next time.
    providerChecked = true
    if type(lib.Quest) ~= "table" or type(lib.Quest.Get) ~= "function"
        or type(lib.Npc) ~= "table" or type(lib.Npc.Get) ~= "function" then return nil end
    if type(lib.RequireContract) == "function" and call(lib.RequireContract, CONTRACT) ~= true then
        bridge.refused = "QuestieDB no longer supports contract " .. CONTRACT
        return nil
    end
    providerLib = lib
    return lib
end

-- One of Questie's own modules, or nil.
local function questieModule(name)
    local loader = rawget(_G, "QuestieLoader")
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local module = call(loader.ImportModule, loader, name)
    return type(module) == "table" and module or nil
end

-- Questie numbers zones by area, this addon by map. Questie's own table is
-- asked first; failing that the area's name is matched against the zone maps
-- this addon knows.
local mapByArea, mapByName = {}, nil
local function mapForArea(areaID)
    if type(areaID) ~= "number" then return nil end
    local known = mapByArea[areaID]
    if known ~= nil then return known or nil end
    local mapID
    local zones = questieModule("ZoneDB")
    if zones and type(zones.GetUiMapIdByAreaId) == "function" then
        local found = call(zones.GetUiMapIdByAreaId, zones, areaID)
        if ns.GuideInteger(found, 1000000) and found > 0 then mapID = found end
    end
    if not mapID and C_Map and type(C_Map.GetAreaInfo) == "function" and ns.KnownZoneMaps and ns.MapName then
        local name = ns.ReadPublic(C_Map.GetAreaInfo, areaID)
        if type(name) == "string" and name ~= "" then
            if not mapByName then
                mapByName = {}
                for id in pairs(ns.KnownZoneMaps()) do
                    local zone = ns.MapName(id)
                    if type(zone) == "string" then mapByName[string.lower(zone)] = id end
                end
            end
            mapID = mapByName[string.lower(name)]
        end
    end
    mapByArea[areaID] = mapID or false
    return mapID
end

-- Every usable position of one creature or object, as this addon's points.
local function spawnPoints(kind, id, into)
    local lib = provider()
    local source = lib and lib[kind]
    if type(source) ~= "table" or type(source.Get) ~= "function" then return end
    local spawns = call(source.Get, id, "spawns")
    if type(spawns) ~= "table" then return end
    local name = call(source.Get, id, "name")
    name = type(name) == "string" and ns.SafeTitle(name) or nil
    for areaID, list in pairs(spawns) do
        local mapID = mapForArea(areaID)
        if mapID and type(list) == "table" then
            for _, spawn in ipairs(list) do
                local x, y = type(spawn) == "table" and spawn[1], type(spawn) == "table" and spawn[2]
                -- Questie stores 0 to 100 and uses -1 for "inside an instance".
                if type(x) == "number" and type(y) == "number" and x >= 0 and y >= 0 and x <= 100 and y <= 100 then
                    local point = {mapID = mapID, x = x / 100, y = y / 100, name = name, npc = kind == "Npc" or nil,
                        entityID = id, source = "QuestieDB"}
                    if ns.ValidTravelPoint(point) then into[#into + 1] = point end
                end
            end
        end
    end
end

-- Where a quest is picked up, according to QuestieDB. Of several places the
-- one on the player's current map wins, then the lowest map and position, so
-- that the answer does not change from one call to the next.
local pickupCache = {}
function ns.QuestiePickupPoint(questID)
    if not ns.GuideInteger(questID) then return nil end
    local cached = pickupCache[questID]
    if cached ~= nil then return cached or nil end
    local lib = provider()
    if not lib then return nil end                              -- Not cached: the provider may load later.
    bridge.asked = bridge.asked + 1
    local startedBy = call(lib.Quest.Get, questID, "startedBy")
    local points = {}
    if type(startedBy) == "table" then
        for _, id in ipairs(type(startedBy[1]) == "table" and startedBy[1] or {}) do spawnPoints("Npc", id, points) end
        for _, id in ipairs(type(startedBy[2]) == "table" and startedBy[2] or {}) do spawnPoints("Object", id, points) end
    end
    local here = ns.profile and ns.profile.mapID
    table.sort(points, function(a, b)
        local nearA, nearB = a.mapID == here, b.mapID == here
        if nearA ~= nearB then return nearA end
        if a.mapID ~= b.mapID then return a.mapID < b.mapID end
        if a.x ~= b.x then return a.x < b.x end
        return a.y < b.y
    end)
    pickupCache[questID] = points[1] or false
    return points[1]
end

-- How a quest starts when it has no giver standing somewhere: from an item,
-- and what drops that item. Checked against the real QuestieDB 1.1.7:
-- Krol'dok Moulding (94973) is startedBy = {nil, nil, {267137}}, an item
-- that Item.Get(267137, "npcDrops") says one creature drops. "Pickup
-- location not known" was the wrong thing to say about it.
local noteCache = {}
function ns.QuestieStartNote(questID)
    if not ns.GuideInteger(questID) then return nil end
    local cached = noteCache[questID]
    if cached ~= nil then return cached or nil end
    local lib = provider()
    if not lib or type(lib.Item) ~= "table" or type(lib.Item.Get) ~= "function" then return nil end
    local startedBy = call(lib.Quest.Get, questID, "startedBy")
    local items = type(startedBy) == "table" and type(startedBy[3]) == "table" and startedBy[3] or {}
    local note
    for _, itemID in ipairs(items) do
        local item = call(lib.Item.Get, itemID, "name")
        item = type(item) == "string" and ns.SafeTitle(item) or "an item"
        local droppers = call(lib.Item.Get, itemID, "npcDrops")
        local from
        for _, npcID in ipairs(type(droppers) == "table" and droppers or {}) do
            local name = call(lib.Npc.Get, npcID, "name")
            if type(name) == "string" and ns.SafeTitle(name) then from = ns.SafeTitle(name); break end
        end
        local count = type(droppers) == "table" and #droppers or 0
        note = "Starts from an item you loot: " .. item
            .. (from and (", dropped by " .. from .. (count > 1 and (" and " .. (count - 1) .. " other" .. (count > 2 and "s" or "")) or "")) or "")
        break
    end
    -- Or from someone, or something, inside an instance: QuestieDB marks those
    -- positions -1, -1. Of the 74 Horde dungeon quests this addon had no pickup
    -- position for, 42 are this.
    if not note then
        for index, kind in ipairs({"Npc", "Object"}) do
            local source = lib[kind]
            for _, id in ipairs(type(startedBy) == "table" and type(startedBy[index]) == "table" and startedBy[index] or {}) do
                local spawns = type(source) == "table" and call(source.Get, id, "spawns")
                local inside = false
                for _, list in pairs(type(spawns) == "table" and spawns or {}) do
                    for _, spawn in ipairs(type(list) == "table" and list or {}) do
                        if type(spawn) == "table" and spawn[1] == -1 then inside = true end
                    end
                end
                if inside then
                    local name = call(source.Get, id, "name")
                    name = type(name) == "string" and ns.SafeTitle(name) or nil
                    note = "Starts inside the instance" .. (name and (", from " .. name) or "")
                    break
                end
            end
            if note then break end
        end
    end
    noteCache[questID] = note or false
    return note
end

-- Where a quest is handed in, according to QuestieDB: the same reading as for the pickup.
local turnInCache = {}
function ns.QuestieTurnInPoint(questID)
    if not ns.GuideInteger(questID) then return nil end
    local cached = turnInCache[questID]
    if cached ~= nil then return cached or nil end
    local lib = provider()
    if not lib then return nil end
    local finishedBy = call(lib.Quest.Get, questID, "finishedBy")
    local points = {}
    if type(finishedBy) == "table" then
        for _, id in ipairs(type(finishedBy[1]) == "table" and finishedBy[1] or {}) do spawnPoints("Npc", id, points) end
        for _, id in ipairs(type(finishedBy[2]) == "table" and finishedBy[2] or {}) do spawnPoints("Object", id, points) end
    end
    local here = ns.profile and ns.profile.mapID
    table.sort(points, function(a, b)
        local nearA, nearB = a.mapID == here, b.mapID == here
        if nearA ~= nearB then return nearA end
        if a.mapID ~= b.mapID then return a.mapID < b.mapID end
        if a.x ~= b.x then return a.x < b.x end
        return a.y < b.y
    end)
    turnInCache[questID] = points[1] or false
    return points[1]
end

-- Where a quest's objective is, according to QuestieDB: the creature or object
-- it names (or the creature that drops the item it wants), at the spot where
-- most of them are. One point stands for the area; it is somewhere to go,
-- not a map of every spawn.
local objectiveCache = {}
function ns.QuestieObjectivePoint(questID)
    if not ns.GuideInteger(questID) then return nil end
    local cached = objectiveCache[questID]
    if cached ~= nil then return cached or nil end
    local lib = provider()
    if not lib then return nil end
    local objectives = call(lib.Quest.Get, questID, "objectives")
    local best
    local function consider(kind, id)
        local points = {}
        spawnPoints(kind, id, points)
        if #points == 0 then return end
        -- The map holding most of them, then the spawn with the most neighbours on it.
        local perMap, mapID, most = {}, nil, 0
        for _, point in ipairs(points) do
            perMap[point.mapID] = (perMap[point.mapID] or 0) + 1
            if perMap[point.mapID] > most or perMap[point.mapID] == most and point.mapID < mapID then mapID, most = point.mapID, perMap[point.mapID] end
        end
        local centre, neighbours = nil, -1
        for _, point in ipairs(points) do
            if point.mapID == mapID then
                local near = 0
                for _, other in ipairs(points) do
                    if other.mapID == mapID then
                        local dx, dy = point.x - other.x, point.y - other.y
                        if dx * dx + dy * dy <= 0.05 * 0.05 then near = near + 1 end
                    end
                end
                if near > neighbours or near == neighbours and (point.x < centre.x or point.x == centre.x and point.y < centre.y) then
                    centre, neighbours = point, near
                end
            end
        end
        if centre and (not best or most > best.count) then
            best = {mapID = centre.mapID, x = centre.x, y = centre.y, name = centre.name, npc = centre.npc,
                entityID = id, source = "QuestieDB", count = most}
        end
    end
    if type(objectives) == "table" then
        for _, entry in ipairs(type(objectives[1]) == "table" and objectives[1] or {}) do
            if type(entry) == "table" and type(entry[1]) == "number" then consider("Npc", entry[1]) end
        end
        for _, entry in ipairs(type(objectives[2]) == "table" and objectives[2] or {}) do
            if type(entry) == "table" and type(entry[1]) == "number" then consider("Object", entry[1]) end
        end
        -- An item to collect: where the first creature that drops it lives.
        if not best and type(lib.Item) == "table" then
            for _, entry in ipairs(type(objectives[3]) == "table" and objectives[3] or {}) do
                local droppers = type(entry) == "table" and call(lib.Item.Get, entry[1], "npcDrops")
                for index, npcID in ipairs(type(droppers) == "table" and droppers or {}) do
                    if index <= 6 then consider("Npc", npcID) end
                end
            end
        end
    end
    objectiveCache[questID] = best or false
    return best
end

-- Gives a quest a pickup position from QuestieDB when this addon's data has
-- none. The quest record is changed in memory only, and marked.
function ns.QuestieFillStart(questID, quest)
    quest = quest or ns.CatalogueQuest and ns.CatalogueQuest(questID)
    if type(quest) ~= "table" or quest.startsFromQuestie then return false end
    for _, point in ipairs(type(quest.starts) == "table" and quest.starts or {}) do
        if ns.ValidTravelPoint(point) then return false end      -- It has one already.
    end
    local point = ns.QuestiePickupPoint(questID)
    if not point then return false end
    quest.starts, quest.startsFromQuestie = {point}, true
    bridge.filled = bridge.filled + 1
    return true
end

function ns.QuestieFillStarts(ids)
    local filled = 0
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
        if ns.QuestieFillStart(id) then filled = filled + 1 end
    end
    return filled
end

-- A dungeon's entrance, from Questie's zone table, for a dungeon this addon has none for.
function ns.QuestieDungeonEntrance(group)
    local zones = questieModule("ZoneDB")
    if not zones or type(zones.GetDungeonLocation) ~= "function" or type(group) ~= "table" then return nil end
    for _, areaID in ipairs(group.definition and type(group.definition.areaIDs) == "table" and group.definition.areaIDs or {}) do
        local places = call(zones.GetDungeonLocation, zones, areaID)
        for _, place in ipairs(type(places) == "table" and places or {}) do
            local mapID = type(place) == "table" and mapForArea(place[1])
            local x, y = type(place) == "table" and place[2], type(place) == "table" and place[3]
            if mapID and type(x) == "number" and type(y) == "number" and x >= 0 and y >= 0 then
                local point = {mapID = mapID, x = x / 100, y = y / 100, name = group.name, source = "Questie"}
                if ns.ValidTravelPoint(point) then return point end
            end
        end
    end
end

-- Who in the group has a quest, and how far along they are, as Questie has
-- heard it from them: {{name = "Eli", done = 3, needed = 8, finished = false}, ...}.
function ns.QuestiePartyProgress(questID)
    local comms = questieModule("QuestieComms")
    if not comms or type(comms.GetQuest) ~= "function" then return {} end
    local players = call(comms.GetQuest, comms, questID)
    local out = {}
    for name, objectives in pairs(type(players) == "table" and players or {}) do
        if type(name) == "string" and type(objectives) == "table" then
            local done, needed, finished, any = 0, 0, true, false
            for _, objective in pairs(objectives) do
                if type(objective) == "table" then
                    local fulfilled, required = tonumber(objective.fulfilled), tonumber(objective.required)
                    if fulfilled and required and required > 0 then
                        any = true
                        done, needed = done + math.min(fulfilled, required), needed + required
                        if fulfilled < required then finished = false end
                    elseif objective.finished == false then
                        finished = false
                    end
                end
            end
            local short = ns.SafeTitle(string.match(name, "^[^%-]+") or name)
            if short then out[#out + 1] = {name = short, done = done, needed = needed, counted = any, finished = finished} end
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- "Eli 3/8, Mara done", or nil.
function ns.QuestiePartyLine(questID)
    local parts = {}
    for _, member in ipairs(ns.QuestiePartyProgress(questID)) do
        parts[#parts + 1] = member.name .. " " .. (member.finished and "done" or (member.counted and (member.done .. "/" .. member.needed) or "has it"))
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

-- A quest's name, from QuestieDB, or nil.
function ns.QuestieQuestName(questID)
    local lib = provider()
    if not lib or not ns.GuideInteger(questID) then return nil end
    local name = call(lib.Quest.Get, questID, "name")
    return type(name) == "string" and ns.SafeTitle(name) or nil
end

-- A creature's name, from QuestieDB, or nil.
function ns.QuestieNpcName(npcID)
    local lib = provider()
    if not lib or not ns.GuideInteger(npcID) then return nil end
    local name = call(lib.Npc.Get, npcID, "name")
    return type(name) == "string" and ns.SafeTitle(name) or nil
end

function ns.QuestieBridgeStatus()
    local questie = rawget(_G, "Questie")
    return {questie = type(questie) == "table", data = provider() ~= nil,
        ready = type(questie) == "table" and type(questie.API) == "table" and questie.API.isReady == true,
        party = questieModule("QuestieComms") ~= nil, filled = bridge.filled, asked = bridge.asked, refused = bridge.refused}
end

function ns.QuestieBridgeDiagnostics(output)
    local status = ns.QuestieBridgeStatus()
    if not status.questie and not status.data then output("Questie bridge: Questie is not installed; nothing is read from it."); return end
    output("Questie bridge: Questie " .. (status.questie and (status.ready and "ready" or "loaded") or "absent")
        .. "; QuestieDB " .. (status.data and ("contract " .. CONTRACT) or (status.refused or "not available"))
        .. "; " .. status.filled .. " pickup position(s) filled from it of " .. status.asked .. " looked up"
        .. "; party progress " .. (status.party and "readable" or "not readable") .. ".")
end

-- A dungeon with no entrance of its own may have one in Questie's zone table.
local function wrapEntrance()
    if bridge.wrapped or type(ns.DungeonEntrance) ~= "function" then return end
    bridge.wrapped = true
    local own = ns.DungeonEntrance
    ns.DungeonEntrance = function(group)
        local point = own(group)
        if point then return point end
        local okay, fromQuestie = pcall(ns.QuestieDungeonEntrance, group)
        return okay and fromQuestie or nil
    end
end

-- Questie says when a quest changes: a second, reliable reason to look again.
local function listen()
    local questie = rawget(_G, "Questie")
    local api = type(questie) == "table" and questie.API
    if bridge.listening or type(api) ~= "table" or type(api.RegisterForQuestUpdates) ~= "function" then return end
    bridge.listening = true
    pcall(api.RegisterForQuestUpdates, function()
        if ns.RefreshInstancePage then pcall(ns.RefreshInstancePage) end
        if ns.ScheduleRefresh then pcall(ns.ScheduleRefresh, true) end
    end)
end

ns.On("PLAYER_LOGIN", function()
    wrapEntrance()
    listen()
    -- Questie finishes starting some seconds after login.
    ns.After("timer:QuestieBridge", 10, function() listen(); providerChecked = providerChecked and providerLib ~= nil end)
end)
