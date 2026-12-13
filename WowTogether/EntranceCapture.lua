local addonName, ns = ...

-- Where an instance's door is, learned by walking through it.
--
-- The five dungeons that are new in Forever ship with no entrance position,
-- and a quest route cannot end "then go to the entrance" without one. No
-- outside source has them. But the player supplies it the first time they go
-- in: the last place they stood outdoors before the loading screen is the
-- door, to within a few steps.
--
-- So while the player is outdoors their position is noted every few seconds,
-- and on arriving inside a dungeon or raid the last noted position is saved
-- as that instance's entrance. It is kept for the account (ns.db), which
-- ns.DungeonEntrance already reads first. An instance that has a published
-- entrance keeps it: this only fills gaps, and a second visit does not move
-- an entrance that was recorded on the first.

local INTERVAL = 3
local lastOutdoors

local function inside()
    local inInstance, kind = ns.ReadPublic(IsInInstance)
    return inInstance == true and (kind == "party" or kind == "raid"), kind
end

local function instanceInfo()
    if type(GetInstanceInfo) ~= "function" then return nil end
    local okay, name, _, _, _, _, _, _, instanceID = pcall(GetInstanceInfo)
    if not okay or type(name) ~= "string" then return nil end
    return name, ns.GuideInteger(instanceID) and instanceID or nil
end

local function buildID()
    local _, build = ns.ReadPublic(GetBuildInfo)
    if type(build) ~= "string" and type(build) ~= "number" then return "unknown" end
    return tostring(build)
end

local function raidKey()
    local name = instanceInfo()
    if type(name) ~= "string" then return nil end
    local wanted = string.lower(string.gsub(name, "[^%w]", ""))
    for _, raid in ipairs(ns.instanceRaids or {}) do
        if string.lower(string.gsub(raid.name or "", "[^%w]", "")) == wanted then return raid.key end
    end
end

local function published(key)
    for _, group in ipairs(ns.DungeonGroups and ns.DungeonGroups() or {}) do
        if group.key == key then
            for _, point in ipairs(group.definition and group.definition.entrances or {}) do
                -- A door taken from Polestar is a stand-in: the one you walked through yourself replaces it.
                if ns.ValidTravelPoint(point) and point.source ~= "Polestar" then return true end
            end
            return false
        end
    end
    return false
end

local function note()
    if not inside() and ns.PlayerSpot then
        local spot = ns.PlayerSpot()
        if type(spot) == "table" and ns.ValidTravelPoint(spot) then lastOutdoors = {mapID = spot.mapID, x = spot.x, y = spot.y} end
    end
end

local function tick()
    note()
    ns.After("timer:EntranceCapture", INTERVAL, tick)
end

function ns.RecordInstanceEntrance()
    local isInside, kind = inside()
    if not isInside or not lastOutdoors or not ns.db then return false end
    local key = kind == "party" and ns.DungeonEntryKey and ns.DungeonEntryKey() or kind == "raid" and raidKey() or nil
    if type(key) ~= "string" then return false end
    ns.db.dungeonEntrances = type(ns.db.dungeonEntrances) == "table" and ns.db.dungeonEntrances or {}
    local build = buildID()
    ns.db.dungeonEntrancesByBuild = type(ns.db.dungeonEntrancesByBuild) == "table" and ns.db.dungeonEntrancesByBuild or {}
    local byBuild = ns.db.dungeonEntrancesByBuild[build]
    if type(byBuild) ~= "table" then byBuild = {}; ns.db.dungeonEntrancesByBuild[build] = byBuild end
    local saved = ns.db.dungeonEntrances[key]
    if ns.ValidTravelPoint(byBuild[key]) or published(key) then return false end
    if ns.ValidTravelPoint(saved) and (not saved.build or tostring(saved.build) == build) then return false end
    local _, instanceID = instanceInfo()
    local point = {mapID = lastOutdoors.mapID, x = lastOutdoors.x, y = lastOutdoors.y, observed = true,
        source = "Noted on walking in", build = build, instanceID = instanceID}
    byBuild[key] = point
    ns.db.dungeonEntrances[key] = point      -- Existing routes read this compatibility index.
    ns.activityRevision = (ns.activityRevision or 0) + 1
    if ns.Print then ns.Print("Entrance noted. Routes for this instance can now lead you to its door.") end
    return true, key
end

ns.On("PLAYER_ENTERING_WORLD", function()
    -- The instance's name is not always readable the instant the world loads.
    ns.After("timer:EntranceCapture", 1, function() ns.RecordInstanceEntrance() end)
end)
ns.On("PLAYER_LOGIN", function() ns.After("timer:EntranceCapture", INTERVAL, tick) end)

function ns.ExportDungeonEntranceResearchEvents()
    local result, seen = {}, {}
    local byBuild = ns.db and type(ns.db.dungeonEntrancesByBuild) == "table" and ns.db.dungeonEntrancesByBuild or {}
    for build, entries in pairs(byBuild) do
        for key, point in pairs(type(entries) == "table" and entries or {}) do
            if type(point) == "table" and point.observed and ns.ValidTravelPoint(point) then
                seen[tostring(build) .. ":" .. tostring(key)] = true
                result[#result + 1] = {event = "dungeon-entrance", build = tostring(build), dungeonKey = key,
                    instanceID = point.instanceID, mapID = point.mapID, x = point.x, y = point.y}
            end
        end
    end
    -- Older installs may have captured before the per-build store was added.
    for key, point in pairs(ns.db and type(ns.db.dungeonEntrances) == "table" and ns.db.dungeonEntrances or {}) do
        if type(point) == "table" and point.observed and ns.ValidTravelPoint(point) then
            local build = tostring(point.build or "unknown")
            local signature = build .. ":" .. tostring(key)
            if not seen[signature] then
                result[#result + 1] = {event = "dungeon-entrance", build = build, dungeonKey = key,
                    instanceID = point.instanceID, mapID = point.mapID, x = point.x, y = point.y}
            end
        end
    end
    table.sort(result, function(a, b)
        if a.build ~= b.build then return a.build < b.build end
        return a.dungeonKey < b.dungeonKey
    end)
    return result
end

function ns.EntranceCaptureDiagnostics(output)
    local count, builds = 0, ns.db and ns.db.dungeonEntrancesByBuild or {}
    for _, entries in pairs(type(builds) == "table" and builds or {}) do
        for _, point in pairs(type(entries) == "table" and entries or {}) do
            if type(point) == "table" and point.observed then count = count + 1 end
        end
    end
    output("Instance entrances: " .. count .. " learned by walking in; position noted every " .. INTERVAL .. " s outdoors.")
end

ns.NoteOutdoorSpot = note      -- for tests
