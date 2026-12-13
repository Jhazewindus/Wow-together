local addonName, ns = ...

-- The parts of InstanceFacts.lua that are not quest data: the raids, and how a quest starts.
-- (The quest and dungeon facts are applied in Catalogue.lua, when the quest data loads.)

-- Raids this addon did not list, and the door of each one it did.
local function mergeRaids()
    local facts = ns.instanceFacts or {}
    ns.instanceRaids = ns.instanceRaids or {}
    local byKey = {}
    for _, raid in ipairs(ns.instanceRaids) do byKey[raid.key] = raid end
    for _, fact in ipairs(type(facts.raids) == "table" and facts.raids or {}) do
        local raid = byKey[fact.key]
        if not raid then
            raid = {key = fact.key, name = fact.name, level = fact.level or 60}
            ns.instanceRaids[#ns.instanceRaids + 1] = raid
            byKey[fact.key] = raid
        end
        raid.players = raid.players or (fact.players and fact.players > 0 and fact.players or nil)
        raid.where = raid.where or (fact.zone ~= "" and fact.zone or nil)
        if raid.from == "Attune" then raid.from, raid.note = nil, nil end          -- Now known without Attune.
        if not raid.note and raid.players then raid.note = raid.players .. " players." end
        if type(fact.entrance) == "table" and not raid.entrance then
            raid.entrance = {mapID = fact.entrance[1], x = fact.entrance[2], y = fact.entrance[3], name = raid.name, source = "Polestar"}
            raid.doors = {}
            for _, door in ipairs(type(fact.entrance.doors) == "table" and fact.entrance.doors or {}) do
                raid.doors[#raid.doors + 1] = {mapID = door[1], x = door[2], y = door[3], name = raid.name, source = "Polestar"}
            end
        end
    end
end
mergeRaids()
ns.MergeInstanceRaids = mergeRaids

-- Attunements, keys and items from Polestar. One this addon already describes by hand (the same
-- item) keeps its own wording and takes Polestar's quest order, which knows what Forever added
-- (Blood and Thunder before the Horde's Drakefire chain). The rest are added whole.
local function mergeAccess()
    local facts = ns.instanceFacts or {}
    ns.instanceAccess = ns.instanceAccess or {}
    local added, updated = 0, 0
    for key, entries in pairs(type(facts.access) == "table" and facts.access or {}) do
        local list = ns.instanceAccess[key]
        if type(list) ~= "table" then list = {}; ns.instanceAccess[key] = list end
        for _, fact in ipairs(entries) do
            local own
            for _, existing in ipairs(list) do
                if existing.source ~= "Polestar" and (existing.itemID and existing.itemID == fact.itemID) then own = existing end
            end
            if own then
                for side, chain in pairs(fact.chains or {}) do
                    own.chains = own.chains or {}
                    own.chains[side] = chain
                end
                own.how = own.how or fact.how
                updated = updated + 1
            else
                local known = false
                for _, existing in ipairs(list) do if existing.id == fact.id then known = true end end
                if not known then
                    -- "No attunement" placeholders give way to a real requirement.
                    for index = #list, 1, -1 do if list[index].open then table.remove(list, index) end end
                    list[#list + 1] = {id = fact.id, title = fact.title, kind = fact.kind, everyone = fact.everyone, itemID = fact.itemID,
                        minLevel = fact.level, side = fact.side, any = fact.any, keep = fact.keep, chains = fact.chains, how = fact.how,
                        note = fact.note ~= "" and fact.note or nil, source = "Polestar"}
                    added = added + 1
                end
            end
        end
    end
    ns.instanceAccessMerged = {added = added, updated = updated}
end
mergeAccess()

-- Where a key or item comes from when no quest gives it, as one sentence.
function ns.InstanceAccessHow(entry)
    if type(entry) ~= "table" or type(entry.how) ~= "table" then return entry and entry.drop or nil end
    local parts = {}
    for _, how in ipairs(entry.how) do
        local text = how[1]
        if how[2] and how[3] and how[4] then
            local place = ns.PlaceText({mapID = how[2], x = how[3], y = how[4]})
            if place then text = text .. " (" .. place .. ")" end
        end
        parts[#parts + 1] = text
    end
    return #parts > 0 and (table.concat(parts, ". ") .. ".") or entry.drop
end

-- A raid's door for this character: the nearest of its doors on the map they are on, else the main one.
function ns.RaidEntrance(raid)
    if type(raid) ~= "table" or not ns.ValidTravelPoint(raid.entrance) then return nil end
    local here = ns.profile and ns.profile.mapID
    for _, door in ipairs(raid.doors or {}) do
        if door.mapID == here and ns.ValidTravelPoint(door) then return door end
    end
    return raid.entrance
end

-- "Dustwallow Marsh 52.6, 76.8"
function ns.PlaceText(point)
    if not ns.ValidTravelPoint(point) then return nil end
    local zone = ns.MapName and ns.MapName(point.mapID) or nil
    return (zone and (zone .. " ") or "") .. string.format("%.1f, %.1f", point.x * 100, point.y * 100)
end

-- How a quest starts when there is no giver to walk to: inside the instance, or from an item.
-- This addon's own facts first; Questie's, when it is installed, for the rest.
function ns.QuestStartNote(questID)
    local quest = ns.CatalogueQuest and ns.CatalogueQuest(questID)
    if quest and quest.startKind == "item" then
        return "Starts from an item you loot" .. (quest.startName and (": " .. quest.startName) or "")
    elseif quest and quest.startKind == "inside" then
        return "Starts inside the instance" .. (quest.startName and (", from " .. quest.startName) or "")
    end
    return ns.QuestieStartNote and ns.QuestieStartNote(questID) or nil
end

-- Marks a raid's or dungeon's door on the game's own map and opens the map there.
function ns.ShowEntranceOnMap(point)
    if not ns.ValidTravelPoint(point) then return false end
    if ns.RouteInCombat and ns.RouteInCombat() then return false end
    if C_Map and type(C_Map.SetUserWaypoint) == "function" and UiMapPoint and type(UiMapPoint.CreateFromCoordinates) == "function" then
        local okay, mapPoint = pcall(UiMapPoint.CreateFromCoordinates, point.mapID, point.x, point.y)
        if okay and mapPoint then
            pcall(C_Map.SetUserWaypoint, mapPoint)
            if C_SuperTrack and type(C_SuperTrack.SetSuperTrackedUserWaypoint) == "function" then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
        end
    end
    if type(OpenWorldMap) == "function" then pcall(OpenWorldMap, point.mapID) end
    return true
end

function ns.InstanceFactsDiagnostics(output)
    local applied, facts = ns.instanceFactsApplied, ns.instanceFacts or {}
    local raids = 0
    for _, raid in ipairs(ns.instanceRaids or {}) do if raid.entrance then raids = raids + 1 end end
    if not applied then output("Instance facts: not applied yet (the quest data has not been read)."); return end
    output("Instance facts from Polestar: " .. applied.entrances .. " dungeon entrance(s), " .. raids .. " raid door(s), "
        .. applied.listed .. " quest(s) added to dungeon lists, " .. applied.sides .. " faction(s) filled in, "
        .. applied.verified .. " chain quest(s) cleared to be offered, " .. applied.starts .. " start note(s).")
end
