local addonName, ns = ...

ns.guideLevel, ns.guideSearch, ns.guidePage = "party", "", 1
local indexed, indexRevision, entries, resolved, resolvedMap

local function normalize(value)
    return string.lower(string.gsub(value or "", "[^%w]", ""))
end

function ns.ResolveCatalogueMaps()
    -- Profile reads happen during addon startup. Do not turn an optional data
    -- pack into an eager load merely to resolve map aliases before a guide is
    -- requested. EnsureOptionalData retries this after quest data is loaded.
    local catalogue = ns.catalogue
    if type(catalogue) ~= "table" or type(rawget(catalogue, "quests")) ~= "table" then return end
    local current = ns.profile and ns.profile.mapID or 0
    if resolved == catalogue and resolvedMap == current then return end
    resolved, resolvedMap = catalogue, current
    local names, ambiguous = {}, {}
    local function remember(name, id)
        local key = normalize(name)
        if key == "" then return end
        if names[key] and names[key] ~= id then ambiguous[key] = true end
        names[key] = id
    end
    for id in pairs(ns.KnownZoneMaps()) do
        local info = C_Map and ns.ReadPublic(C_Map.GetMapInfo, id)
        if type(info) == "table" then
            local name = ns.SafeTitle(info.name)
            if name then remember(name, id) end
        end
    end
    local fields = {a = "starts", q = "objectives", t = "ends"}
    local changed = false
    for _, quest in pairs(catalogue.quests) do
        local zoneKey = normalize(quest.zone and quest.zone ~= "" and quest.zone or ns.CatalogueZone(quest))
        if (quest.mapID or 0) == 0 and names[zoneKey] and not ambiguous[zoneKey] then
            quest.mapID, changed = names[zoneKey], true
        end
        local unresolved = 0
        for _, location in ipairs(quest.unmappedLocations or {}) do
            local key, field = normalize(location.sourceZone), fields[location.kind]
            local id = not ambiguous[key] and names[key]
            if field and id and not location.resolved then
                local point = {}; for k, value in pairs(location) do point[k] = value end
                point.mapID, point.sourceZone, point.sourceAreaID, point.kind, point.resolved = id, nil, nil, nil, nil
                quest[field] = quest[field] or {}; quest[field][#quest[field] + 1] = point
                location.resolved, changed = true, true
            elseif not location.resolved then unresolved = unresolved + 1 end
        end
        if quest.unmappedLocations and unresolved == 0 and quest.otherLocationsIncomplete == false then
            quest.objectiveLocationsIncomplete = nil
        end
    end
    if changed then ns.catalogueLocationRevision = (ns.catalogueLocationRevision or 0) + 1 end
end

function ns.GuideLevelRange(value, query)
    value = value or ns.guideLevel
    if value == "all" then return 1, 255 end
    if value == "party" then
        local level = ns.PartyLevelFloor(query) or 1
        local low = math.floor((math.max(1, level) - 1) / 10) * 10 + 1
        return low, low + 9
    end
    if value == "51+" then return 51, 255 end
    local low, high = string.match(value, "^(%d+)%-(%d+)$")
    return tonumber(low) or 1, tonumber(high) or 10
end

function ns.SetGuideLevel(value)
    ns.guideLevel, ns.guidePage = value, 1
    ns.ui.scroll:SetVerticalScroll(0); ns.Refresh()
end

function ns.ApplyGuideSearch()
    ns.guideSearchGeneration = (ns.guideSearchGeneration or 0) + 1
    ns.guideSearch, ns.guidePage = ns.guideSearchDraft or "", 1
    ns.ui.scroll:SetVerticalScroll(0); ns.Refresh()
end

function ns.QueueGuideSearch(value)
    ns.guideSearchDraft = string.sub(value, 1, 100)
    ns.guideSearchGeneration = (ns.guideSearchGeneration or 0) + 1
    local generation = ns.guideSearchGeneration
    if C_Timer and type(C_Timer.After) == "function" then
        ns.After("timer:LevelingGuides", 0.4, function()
            if generation == ns.guideSearchGeneration and ns.filter == "guides" then ns.ApplyGuideSearch() end
        end)
    end
end

local function geographic(quest)
    local category = quest.categoryPath or ""
    return string.find(category, "^kalimdor/") or string.find(category, "^eastern%-kingdoms/")
        or (category == "" or category == "uncategorized") and ((quest.mapID or 0) > 0 or (quest.areaID or 0) > 0)
end

local function recordEnabled(id)
    return not ns.IsLevelingExcludedQuest(id) and not ns.IsProfessionQuest(id) and not ns.IsDungeonQuest(id) and not ns.IsRepeatableQuest(id)
        and ns.CatalogueIdentityAllowed(id, ns.profile) ~= false
end

local function classLineRecordEnabled(id)
    return not ns.IsRetiredQuest(id) and not ns.IsRepeatableQuest(id)
        and ns.CatalogueClassCategoryAllowed(id, ns.profile) ~= false
        and ns.CatalogueIdentityAllowed(id, ns.profile) ~= false
end

local function browseEnabled(id)
    return recordEnabled(id) and ns.ClassQuestEnabled(id)
end

local function rebuildIndex()
    if indexed == ns.catalogue and indexRevision == ns.catalogueLocationRevision then return end
    indexed, indexRevision, entries = ns.catalogue, ns.catalogueLocationRevision, {}
    local canonical, ambiguous = {}, {}
    for _, quest in pairs(ns.catalogue and ns.catalogue.quests or {}) do
        local path = quest.categoryPath
        if geographic(quest) and path and path ~= "" and path ~= "uncategorized" and (quest.mapID or 0) > 0 then
            if canonical[quest.mapID] and canonical[quest.mapID] ~= path then ambiguous[quest.mapID] = true end
            canonical[quest.mapID] = path
        end
    end
    local function add(key, kind, title, zone, mapID, id)
        local entry = entries[key]
        if not entry then
            entry = {key = key, mode = kind, title = title, zone = zone, mapID = mapID or 0, ids = {}, seen = {}}
            entries[key] = entry
        end
        if entry.mapID == 0 and (mapID or 0) > 0 then entry.mapID = mapID end
        if not entry.seen[id] then entry.ids[#entry.ids + 1], entry.seen[id] = id, true end
    end
    for id, quest in pairs(ns.catalogue and ns.catalogue.quests or {}) do
        if geographic(quest) and ((quest.areaID or 0) > 0 or (quest.mapID or 0) > 0 or quest.zone and quest.zone ~= "") then
            local zone = ns.CatalogueZone(quest)
            local path = quest.categoryPath ~= "uncategorized" and quest.categoryPath
                or not ambiguous[quest.mapID] and canonical[quest.mapID]
            if quest.categoryPath == "uncategorized" and zone == "Uncategorized" and (quest.mapID or 0) > 0 then zone = ns.MapName(quest.mapID) end
            local key = path and path ~= "" and path
                or ((quest.mapID or 0) > 0 and ("map:" .. quest.mapID) or "zone:" .. normalize(zone))
            add("level-zone:" .. key, "zone", zone .. " leveling guide", zone, quest.mapID, id)
            if quest.seriesRoot then
                local root = ns.CatalogueQuest(quest.seriesRoot)
                local title = quest.seriesName or root and root.title or quest.title
                local chainZone, chainMap = root and ns.CatalogueZone(root) or zone, root and root.mapID or quest.mapID
                add("level-chain:" .. quest.seriesRoot, "chain", title, chainZone, chainMap, id)
                for _, nextID in ipairs(quest.series or {}) do
                    if ns.CatalogueQuest(nextID) then add("level-chain:" .. quest.seriesRoot, "chain", title, chainZone, chainMap, nextID) end
                end
            end
        end
    end
    -- A class category is not a separate leveling zone. Join its primary
    -- published pickup to an existing, unambiguous zone; never guess a zone
    -- from the class name or substitute an alternative starter for the compiler.
    local byMap, ambiguousMap = {}, {}
    for _, entry in pairs(entries) do
        if entry.mode == "zone" and entry.mapID > 0 then
            if byMap[entry.mapID] and byMap[entry.mapID] ~= entry then ambiguousMap[entry.mapID] = true end
            byMap[entry.mapID] = entry
        end
    end
    for id, quest in pairs(ns.catalogue and ns.catalogue.quests or {}) do
        if ns.IsClassQuest(id) and not geographic(quest) then
            local point = quest.starts and quest.starts[1]
            local mapID = point and point.mapID
            local entry = mapID and not ambiguousMap[mapID] and byMap[mapID]
            if entry then add(entry.key, "zone", entry.title, entry.zone, entry.mapID, id) end
        end
    end
    for _, entry in pairs(entries) do table.sort(entry.ids) end
end

-- An any-of prerequisite group ("finish one of these 40 books") is one step,
-- not forty. Once any member is done, none is needed; otherwise the guide
-- picks the eligible member nearest the player (an accepted one first), with
-- level and ID as tie-breaks, and records the choice so the step can say
-- which quest it unlocks and how many alternatives exist.
local function alternativeEligible(id)
    local quest = ns.CatalogueQuest(id)
    local profile = ns.profile
    return quest and not ns.IsRetiredQuest(id) and not ns.IsRepeatableQuest(id)
        and not ns.GuideQuestSkipped(id)
        and ns.CatalogueIdentityAllowed(id, profile) == true
        and ns.CatalogueClassCategoryAllowed(id, profile) ~= false
        and ns.PickupOfferEvidence(ns.self, id) ~= false
        and not (quest.minLevel and profile and profile.level and quest.minLevel > profile.level)
end

local function chooseAlternative(group)
    local best, score
    local origin = ns.profile and ns.GuideInteger(ns.profile.mapID) and ns.profile.mapID > 0 and ns.PlayerPoint(ns.profile.mapID)
    for _, previous in ipairs(group) do
        if ns.Completed(previous) == true then return nil, true end
    end
    for _, previous in ipairs(group) do
        if alternativeEligible(previous) then
            local quest = ns.CatalogueQuest(previous)
            local point = ns.NPCPickupPoint and ns.NPCPickupPoint(previous) or quest.starts and quest.starts[1]
            local distance = origin and point and ns.ValidTravelPoint(point) and ns.TravelPointDistance(origin, point)
            local value = ns.active and ns.active[previous] and -1 or distance or 200000
            local rank = value * 1000 + (quest.level or 0)
            if not score or rank < score or rank == score and previous < best then best, score = previous, rank end
        end
    end
    return best, false
end

local function addPrerequisites(records, seen, id, depth, includeClassActivities, dependencies)
    local recordLimit = includeClassActivities and 1024 or 512
    if depth > 24 or #records >= recordLimit then return end
    local quest = ns.CatalogueQuest(id)
    if not quest then return end
    local parents, added = {}, {}
    local function add(previous)
        if ns.GuideInteger(previous) and previous > 0 and previous ~= id and not added[previous] then
            parents[#parents + 1], added[previous] = previous, true
        end
    end
    if dependencies then
        add(quest.previousQuest)
        for _, previous in ipairs(quest.prerequisiteAll or {}) do add(previous) end
        if ns.LearnedPrerequisiteIDs then for _, previous in ipairs(ns.LearnedPrerequisiteIDs(id)) do add(previous) end end
        local group = quest.prerequisiteAny or quest.prerequisiteCandidates
        if type(group) == "table" and #group > 0 then
            local chosen, met = chooseAlternative(group)
            if chosen and not met then
                add(chosen)
                dependencies.chosen[id] = dependencies.chosen[id] or {}
                table.insert(dependencies.chosen[id], chosen)
                dependencies.alternatives[chosen] = #group
            end
        end
    else
        -- Keep ordinary leveling-guide expansion unchanged; one-of branch
        -- selection is scoped to dedicated class quest guides.
        for _, previous in ipairs(ns.CataloguePrerequisiteIDs(id)) do add(previous) end
    end
    for _, previous in ipairs(parents) do
        local allowed = includeClassActivities and classLineRecordEnabled(previous) or recordEnabled(previous)
        if not seen[previous] and ns.CatalogueQuest(previous) and allowed then
            seen[previous] = true
            addPrerequisites(records, seen, previous, depth + 1, includeClassActivities, dependencies)
            records[#records + 1] = ns.CatalogueRecord(previous)
        end
    end
end

local function addChain(records, seen, id, ceiling, includeClassActivities, dependencies)
    local quest = ns.CatalogueQuest(id)
    local allowed = includeClassActivities and classLineRecordEnabled(id) or recordEnabled(id)
    local recordLimit = includeClassActivities and 1024 or 512
    if #records >= recordLimit or seen[id] or not quest or not allowed then return end
    -- Nearby continuations can finish a chain across a bracket boundary. Do
    -- not pull the rest of the zone's higher-level content into this section.
    if ceiling and ((quest.level or 0) > ceiling or (quest.minLevel or 0) > ceiling) then return end
    seen[id] = true
    addPrerequisites(records, seen, id, 0, includeClassActivities, dependencies)
    records[#records + 1] = ns.CatalogueRecord(id)
    local after = false
    for _, nextID in ipairs(quest.series or {}) do
        if after then addChain(records, seen, nextID, ceiling, includeClassActivities, dependencies) end
        if nextID == id then after = true end
    end
end

local classNames = {[1] = "Warrior", [2] = "Paladin", [3] = "Hunter", [4] = "Rogue", [5] = "Priest",
    [6] = "Death Knight", [7] = "Shaman", [8] = "Mage", [9] = "Warlock", [10] = "Monk",
    [11] = "Druid", [12] = "Demon Hunter", [13] = "Evoker"}

local function classSeriesPrevious(id)
    local quest = ns.CatalogueQuest(id)
    for index, seriesID in ipairs(quest and quest.series or {}) do
        if seriesID == id and index > 1 then return quest.series[index - 1] end
    end
end
ns.ClassQuestSeriesPrevious = classSeriesPrevious

local function classQuestRoots(profile)
    local ids = {}
    for id, quest in pairs(ns.catalogue and ns.catalogue.quests or {}) do
        if ns.IsClassQuest(id) and not ns.IsRetiredQuest(id) and not ns.IsRepeatableQuest(id)
            and ns.CatalogueClassCategoryAllowed(id, profile) == true
            and ns.CatalogueIdentityAllowed(id, profile) == true then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids, function(a, b)
        local qa, qb = ns.CatalogueQuest(a), ns.CatalogueQuest(b)
        local la, lb = qa and (qa.minLevel or qa.level) or 0, qb and (qb.minLevel or qb.level) or 0
        if la ~= lb then return la < lb end
        return a < b
    end)
    return ids
end

function ns.BuildClassQuestsGuide()
    local profile = ns.profile
    if not profile or not ns.GuideInteger(profile.classID, 255) or profile.classID <= 0 then return end
    local roots = classQuestRoots(profile)
    if #roots == 0 then return end

    local records, seen, dependencies = {}, {}, {chosen = {}, alternatives = {}}
    for _, id in ipairs(roots) do addChain(records, seen, id, nil, true, dependencies) end
    if #records == 0 then return end

    local availableNow, nextLevel, low, high, mapID = 0, nil, 255, 1, 0
    for _, record in ipairs(records) do
        local item = ns.CatalogueQuest(record.id)
        local level = item and (item.minLevel or item.level) or 0
        if level > 0 then low, high = math.min(low, level), math.max(high, level) end
        if mapID == 0 then
            local point = item and item.starts and item.starts[1]
            mapID = point and point.mapID or record.mapID or 0
        end
        if ns.Completed(record.id) ~= true and not ns.GuideQuestSkipped(record.id) then
            local previous = classSeriesPrevious(record.id)
            local seriesReady = not previous or ns.Completed(previous) == true
            local prerequisites = ns.CataloguePrerequisitesAllowed(record.id, ns.self)
            local allowed = ns.CatalogueAllowed(record.id, profile, ns.self)
            if seriesReady and prerequisites == true then
                if allowed == true then
                    availableNow = availableNow + 1
                elseif item and item.minLevel and (profile.level or 0) < item.minLevel
                    and (not nextLevel or item.minLevel < nextLevel) then
                    nextLevel = item.minLevel
                end
            end
        end
    end
    if low == 255 then low = 1 end
    local guideClass = classNames[profile.classID] or "Class"
    local query = ns.NewQuestQuery()
    local guide = {key = "class-quests:" .. profile.classID, title = guideClass .. " class quest guide",
        zone = guideClass .. " class quests", mode = "chain", kind = "Class quest guide", records = records,
        target = records[1], mapID = mapID, homeMapID = mapID, focusKey = ns.self,
        rangeLow = 1, rangeHigh = 60, mainLevelLow = low, mainLevelHigh = math.max(low, high),
        level = ns.PartyLevelFloor(query), fullGuide = true, classLineGuide = true, personal = true,
        classQuestCount = #roots, classQuestStepCount = #records, availableNow = availableNow, nextLevel = nextLevel,
        fixedRoute = false, profilesReady = true, hasPoint = false,
        collectionDependencies = dependencies.chosen, collectionAlternatives = dependencies.alternatives,
        reason = #roots .. " class quests across your known questlines. The route follows prerequisites and series steps."}
    guide.coverage = ns.GuideLocationCoverage(records)
    guide.knownStops, guide.hasPoint = guide.coverage.pickups, guide.coverage.pickups > 0
    return guide
end

local function entryRecords(entry)
    local records, seen = {}, {}
    for _, id in ipairs(entry.ids) do addChain(records, seen, id) end
    return records
end

local function localWork(quest, mapID)
    local mapped = false
    for _, point in ipairs(quest.objectives or {}) do
        if (point.mapID or 0) > 0 then
            mapped = true
            if point.mapID == mapID then return true end
        end
    end
    -- Unknown geography cannot establish a remote objective. Use the published
    -- zone category until detailed locations exist; known remote-only work does
    -- not qualify its pickup zone as a leveling area.
    return not mapped
end

local function sectionIdentity(key)
    local base, low, high = string.match(key or "", "^(.-):levels:(%d+)%-(%d+)$")
    if not base then return key end
    low, high = tonumber(low), tonumber(high)
    if low < 1 or low > 251 or (low - 1) % 10 ~= 0 or high ~= math.min(low + 9, 255) then return end
    return base, low, high
end

local function sectionSeeds(entry, low, high)
    local ids = {}
    for _, id in ipairs(entry.ids) do
        local quest = ns.CatalogueQuest(id)
        if recordEnabled(id) and (quest.level or 0) >= low and (quest.level or 0) <= high
            and localWork(quest, entry.mapID) then ids[#ids + 1] = id end
    end
    return ids
end

-- A zone guide is offered in ten-level parts, and a part is made of the
-- quests whose LEVEL falls in it. But a quest's level is how hard it is, not
-- when it can be taken. Riverglades can be started at 36 and its quests are
-- labelled 36 to 45, so the "31 to 40" part held half the zone and called
-- itself complete in the middle of a chain.
--
-- So a part also takes every quest of the zone above its range that the
-- character may take at their present level, with what leads up to it. As
-- the character levels, more of the zone qualifies, and the part being
-- followed grows in place (ns.RefreshZoneGuideForLevel). The rules that
-- hold back quests too far above the character still decide what is offered
-- now; this only decides what belongs to the guide.
local function reachSeeds(entry, low, high, previousLevel)
    local level = ns.profile and ns.profile.level
    local ids = {}
    if not ns.GuideInteger(level, 255) or level < 1 then return ids end
    -- Older sections in the browser stay as they were. A player still
    -- following one across a bracket can keep its newly unlocked quests.
    if level < low or level > high and not previousLevel then return ids end
    for _, id in ipairs(entry.ids) do
        local quest = ns.CatalogueQuest(id)
        -- Ten levels above the character is the limit: a quest further off than that with a low
        -- required level is an oddity in the data, not part of what the zone offers now.
        if recordEnabled(id) and (quest.level or 0) > high and (quest.level or 0) <= level + 10
            and ns.GuideInteger(quest.minLevel, 255)
            and quest.minLevel <= level and localWork(quest, entry.mapID)
            and (level <= high or quest.minLevel > previousLevel or quest.level > previousLevel + 10) then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids, function(a, b)
        local first, second = ns.CatalogueQuest(a), ns.CatalogueQuest(b)
        if (first.level or 0) ~= (second.level or 0) then return (first.level or 0) < (second.level or 0) end
        return a < b
    end)
    return ids
end

local function addReachable(records, seen, entry, low, high, previousLevel)
    -- Each comes with what leads up to it, but does not drag in the rest of its series: whatever
    -- of that the character may take is a seed in its own right.
    for _, id in ipairs(reachSeeds(entry, low, high, previousLevel)) do
        addChain(records, seen, id, ns.CatalogueQuest(id).level or high)
    end
end

local function sectionRecords(entry, low, high)
    local records, seen = {}, {}
    for _, id in ipairs(sectionSeeds(entry, low, high)) do addChain(records, seen, id, high + 3) end
    addReachable(records, seen, entry, low, high)
    return records
end

-- Retain optional class instructions in both section and legacy zone scopes.
-- The checkbox filters presentation/progress, not the saved fixed order.
function ns.LevelingGuideRecords(key)
    rebuildIndex()
    local base, low, high = sectionIdentity(key)
    local entry = base and entries[base]
    if not entry then return end
    return low and sectionRecords(entry, low, high) or entryRecords(entry)
end

-- Build one character-specific class line from its selected step. The quest
-- database's previous/prerequisite links provide earlier work; series links
-- extend the route through later steps. Class, faction, race and repeatable
-- checks remain in force, while class questlines may legitimately enter
-- dungeons and raids that ordinary leveling guides omit.
function ns.BuildClassQuestGuide(id)
    local quest = ns.CatalogueQuest(id)
    if not quest or not ns.IsClassQuest(id) or not ns.ClassQuestEnabled(id)
        or ns.CatalogueClassCategoryAllowed(id, ns.profile) ~= true
        or ns.CatalogueIdentityAllowed(id, ns.profile) ~= true then return end
    local records, seen, dependencies = {}, {}, {chosen = {}, alternatives = {}}
    addChain(records, seen, id, nil, true, dependencies)
    if #records == 0 then return end
    local rootID = quest.seriesRoot or id
    local root = ns.CatalogueQuest(rootID)
    local classLabel = ns.ClassQuestLabel(id) or "Class quest"
    local className = string.match(classLabel, "^Class quest:%s*(.+)$") or "Class"
    local lineName = quest.seriesName or root and root.title or quest.title
    local low, high, mapID = 255, 1, 0
    for _, record in ipairs(records) do
        local item = ns.CatalogueQuest(record.id)
        local level = item and (item.minLevel or item.level) or 0
        if level > 0 then low, high = math.min(low, level), math.max(high, level) end
        if mapID == 0 then
            local point = item and item.starts and item.starts[1]
            mapID = point and point.mapID or record.mapID or 0
        end
    end
    if low == 255 then low = 1 end
    local query = ns.NewQuestQuery()
    local guide = {key = "class-questline:" .. rootID, title = className .. " questline • " .. lineName,
        zone = className .. " class quests", mode = "chain", kind = "Class questline", records = records,
        collectionDependencies = dependencies.chosen, collectionAlternatives = dependencies.alternatives,
        target = records[1], mapID = mapID, homeMapID = mapID, focusKey = ns.self,
        rangeLow = 1, rangeHigh = 60, mainLevelLow = low, mainLevelHigh = math.max(low, high),
        level = ns.PartyLevelFloor(query), fullGuide = true, classQuestScope = true, personal = true,
        fixedRoute = false, profilesReady = true, hasPoint = false,
        reason = #records .. " linked class quest steps; the route follows known prerequisites and series order.",
        destination = "Follow the class questline in order."}
    guide.coverage = ns.GuideLocationCoverage(records)
    guide.knownStops, guide.hasPoint = guide.coverage.pickups, guide.coverage.pickups > 0
    return guide
end

-- Turn an instance's published access quest IDs into a personal route. The
-- access list supplies the branch roots; the catalogue supplies prerequisite
-- steps, alternatives, and any later steps in the same series.
function ns.BuildInstanceAccessQuestGuide(key, title, chainIDs)
    if type(key) ~= "string" or key == "" or type(title) ~= "string"
        or type(chainIDs) ~= "table" or #chainIDs == 0 then return end
    local records, seen, dependencies = {}, {}, {chosen = {}, alternatives = {}}
    for _, id in ipairs(chainIDs) do
        if ns.GuideInteger(id) and id > 0 then
            addChain(records, seen, id, nil, true, dependencies)
        end
    end
    if #records == 0 then return end
    local low, high, mapID = 255, 1, 0
    for _, record in ipairs(records) do
        local quest = ns.CatalogueQuest(record.id)
        local level = quest and (quest.minLevel or quest.level) or 0
        if level > 0 then low, high = math.min(low, level), math.max(high, level) end
        if mapID == 0 then
            local point = quest and quest.starts and quest.starts[1]
            mapID = point and point.mapID or record.mapID or 0
        end
    end
    if low == 255 then low = 1 end
    local query = ns.NewQuestQuery()
    local guide = {key = "instance-access:" .. key, title = title, zone = "Instance access quests",
        mode = "chain", kind = "Attunement questline", records = records, target = records[1],
        collectionDependencies = dependencies.chosen, collectionAlternatives = dependencies.alternatives,
        mapID = mapID, homeMapID = mapID, focusKey = ns.self,
        rangeLow = 1, rangeHigh = 255, mainLevelLow = low, mainLevelHigh = math.max(low, high),
        level = ns.PartyLevelFloor(query), fullGuide = true, personal = true,
        fixedRoute = false, profilesReady = true, hasPoint = false,
        reason = #records .. " linked attunement and prerequisite quests; follow their known order.",
        destination = "Follow the attunement questline."}
    guide.coverage = ns.GuideLocationCoverage(records)
    guide.knownStops, guide.hasPoint = guide.coverage.pickups, guide.coverage.pickups > 0
    return guide
end

local function coreRange(entry)
    local levels = {}
    for _, id in ipairs(entry.ids) do
        local quest = ns.CatalogueQuest(id)
        if browseEnabled(id) and (quest.level or 0) > 0 and localWork(quest, entry.mapID) then levels[#levels + 1] = quest.level end
    end
    table.sort(levels)
    if #levels == 0 then return end
    -- Large catalogues can contain a handful of high-level handoffs. The middle
    -- 80% describes the main quest band; small/new-zone catalogues keep all data.
    local trim = #levels >= 10 and math.floor(#levels * 0.1) or 0
    return levels[1 + trim], levels[#levels - trim]
end

-- The quests a zone holds for this character, for the leveling path: every
-- zone entry with its quests that count for leveling there, sorted by level.
-- Static for a catalogue and character; completion is checked by the caller.
function ns.LevelingZoneInventory(pause)
    ns.ResolveCatalogueMaps(); rebuildIndex()
    local zones = {}
    for _, entry in pairs(entries or {}) do
        if entry.mode == "zone" then
            local quests = {}
            for _, id in ipairs(entry.ids) do
                local quest = ns.CatalogueQuest(id)
                if quest and browseEnabled(id) and (quest.level or 0) > 0 and localWork(quest, entry.mapID)
                    and ns.Public(quest.xp) and type(quest.xp) == "number" and quest.xp > 0 then
                    quests[#quests + 1] = {id = id, level = quest.level, xp = quest.xp}
                end
                -- `pause` is the caller's own pacing: it decides by the clock when to hand the frame back.
                if pause then pause() end
            end
            if #quests > 0 then
                table.sort(quests, function(a, b) if a.level ~= b.level then return a.level < b.level end return a.id < b.id end)
                zones[#zones + 1] = {key = entry.key, zone = entry.zone, title = entry.title, mapID = entry.mapID, quests = quests}
            end
        end
    end
    table.sort(zones, function(a, b) return a.key < b.key end)
    return zones
end

-- A zone entry as the guide object the zone-exit logic expects.
function ns.LevelingZoneGuide(key, low, high)
    ns.ResolveCatalogueMaps(); rebuildIndex()
    for _, entry in pairs(entries or {}) do
        if entry.key == key and entry.mode == "zone" then
            return {key = entry.key, title = entry.title, zone = entry.zone, mode = "zone", mapID = entry.mapID,
                rangeLow = low, rangeHigh = high, records = entryRecords(entry)}
        end
    end
end

-- Finding the next zone reads every zone's quests. The answer only depends
-- on the catalogue and the guide asked about, so it is worked out once: with
-- the XP model on this used to run twice on every refresh (about 50 ms).
local nextZoneMemo, nextZoneMemoFor = {}, nil
local nextZoneBaseline
function ns.NextZoneBaselineGuide(currentGuide, afterCurrentBand)
    local profile = ns.profile or {}
    local scope = tostring(ns.catalogue) .. "|" .. tostring(ns.catalogueLocationRevision or 0) .. "|" .. tostring(profile.faction)
        .. "|" .. tostring(profile.classID) .. "|" .. tostring(ns.Option("classQuests"))
    if nextZoneMemoFor ~= scope then nextZoneMemo, nextZoneMemoFor = {}, scope end
    local key = (currentGuide and (tostring(currentGuide.key) .. ":" .. tostring(currentGuide.rangeLow) .. ":" .. tostring(currentGuide.rangeHigh))
        or ("level:" .. tostring(profile.level))) .. ":" .. tostring(afterCurrentBand == true)
    local cached = nextZoneMemo[key]
    if cached == nil then
        cached = nextZoneBaseline(currentGuide, afterCurrentBand) or false
        nextZoneMemo[key] = cached
    end
    return cached or nil
end

function nextZoneBaseline(currentGuide, afterCurrentBand)
    ns.ResolveCatalogueMaps(); rebuildIndex()
    local nextEntry, nextLow, nextHigh
    local currentLow = currentGuide and (afterCurrentBand and currentGuide.rangeHigh or currentGuide.rangeLow)
        or (ns.profile and ns.profile.level or 1)
    for _, entry in pairs(entries or {}) do
        if entry.mode == "zone" and entry.key ~= (currentGuide and currentGuide.key) then
            local low, high = coreRange(entry)
            if low and low > currentLow and (not nextLow or low < nextLow
                or low == nextLow and ns.ZonePreference(entry.mapID) < ns.ZonePreference(nextEntry.mapID)) then
                nextEntry, nextLow, nextHigh = entry, low, high
            end
        end
    end
    if not nextEntry then return end
    return {key = nextEntry.key, title = nextEntry.title, zone = nextEntry.zone, mode = "zone",
        mapID = nextEntry.mapID, rangeLow = nextLow, rangeHigh = nextHigh, records = entryRecords(nextEntry)}
end

-- Look up live quests against the zone's membership, even if they are
-- outside the selected ten-level band. Accepting a quest already proves
-- its pickup, so there is no need to add its earlier steps.
local function addLogQuests(records, seen, entry)
    local ids = {}
    for id in pairs(ns.active or {}) do
        if entry.seen[id] and not seen[id] and recordEnabled(id) then ids[#ids + 1] = id end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local record = ns.CatalogueRecord(id)
        if record then records[#records + 1], seen[id] = record, true end
    end
end

local function buildChoice(entry, low, high, query, section)
    query = query or ns.NewQuestQuery()
    local relevant, search = 0, {entry.title, entry.zone}
    local minimum, maximum, located = 255, 0, 0
    local seeds = section and sectionSeeds(entry, low, high) or entry.ids
    for _, id in ipairs(seeds) do
        local quest = ns.CatalogueQuest(id)
        if browseEnabled(id) then
            local level = quest.level or 0
            if level > 0 then minimum, maximum = math.min(minimum, level), math.max(maximum, level) end
            search[#search + 1] = quest.title
            for _, point in ipairs(quest.starts or {}) do search[#search + 1] = point.name or "" end
            if level >= low and level <= high then
                relevant = relevant + 1
            end
            if quest.starts and #quest.starts > 0 then located = located + 1 end
        end
    end
    -- A single observed/isolated quest is not a leveling guide. Completed
    -- earlier stages still count as evidence that a real multi-quest plan exists.
    if relevant == 0 then return end
    local records, enabled = section and sectionRecords(entry, low, high) or entryRecords(entry), {}
    -- A zone guide is cut into ten-level parts, and a zone's story does not
    -- stop at a round number: Riverglades runs from level 36 to 45, so its
    -- "31 to 40" part ended in the middle of a chain and called itself
    -- complete while the player's log still held quests of the same zone,
    -- one of them ready to hand in. Whatever part is being followed, the
    -- quests of this zone that are already in the log belong to it.
    if section and ns.active then
        local have = {}
        for _, record in ipairs(records) do have[record.id] = true end
        addLogQuests(records, have, entry)
    end
    for _, record in ipairs(records) do
        if ns.ClassQuestEnabled(record.id) then enabled[#enabled + 1] = record end
    end
    if #enabled < 2 then return end
    local focus = ns.GuideFocus(enabled, query)
    local pending, completed = 0, 0
    for _, record in ipairs(enabled) do
        if ns.PartyQuestFinished(record.id, query) then completed = completed + 1 else pending = pending + 1 end
    end
    local level, _, name = ns.PartyLevelFloor(query)
    local mapID = entry.mapID
    if mapID == 0 then
        for _, id in ipairs(entry.ids) do
            local record = ns.CatalogueRecord(id)
            if record.mapID > 0 then mapID = record.mapID; break end
        end
    end
    local guide = {key = entry.key, mode = entry.mode, title = entry.title, zone = entry.zone,
        kind = entry.mode == "zone" and "Zone guide" or "Questline", records = records, target = records[1],
        mapID = mapID, homeMapID = mapID, focusKey = focus, profilesReady = true, level = level, minLevel = minimum, maxLevel = maximum,
        rangeLow = low, rangeHigh = high, relevant = relevant, completed = completed, pending = pending,
        knownStops = located, hasPoint = located > 0, fullGuide = true, classQuestScope = true, enabledCount = #enabled,
        search = string.lower(table.concat(search, " ")),
        priority = ns.ZonePreference(mapID) + (entry.mode == "zone" and 30 or 0) + (located > 0 and 10 or 0)}
    if section then
        guide.zoneGuideKey, guide.sectionLow, guide.sectionHigh = entry.key, low, high
        guide.reachLevel = ns.profile and ns.profile.level
        guide.key = entry.key .. ":levels:" .. low .. "-" .. high
        guide.title = entry.title .. " • Levels " .. low .. "–" .. high
        -- Dependency outliers must not inflate the section's displayed band.
        guide.mainLevelLow, guide.mainLevelHigh = minimum, maximum
    else guide.mainLevelLow, guide.mainLevelHigh = coreRange(entry) end
    guide.fixedRoute = ns.Option("fixedZoneGuides")
    guide.coverage = ns.GuideLocationCoverage(enabled)
    guide.knownStops, guide.hasPoint = guide.coverage.pickups, guide.coverage.pickups > 0
    guide.reason = relevant .. " quest(s) in levels " .. low .. "–" .. high .. "; " .. #enabled .. " in this guide. "
        .. (guide.fixedRoute and "Fixed order; progress advances steps without replanning."
            or ("Optimize pickups, nearby objectives and returns for " .. (name or "your character") .. "."))
    if located < #enabled then guide.reason = guide.reason .. " Some NPC/objective locations remain unknown." end
    guide.destination = "Generate the route to its first useful, unlocked step."
    return guide
end

local function levelPath(id, level, seen, depth, query)
    if depth > 24 or seen[id] then return false end
    -- A single browser render checks overlapping zone and questline guides
    -- against the same quest graph. Cache each result only for this fresh
    -- query context, so repeated guide cards do not walk and copy the same
    -- prerequisite chains dozens of times.
    query.levelPathCache = query.levelPathCache or {}
    local paths = query.levelPathCache[level]
    if not paths then paths = {}; query.levelPathCache[level] = paths end
    local cached = paths[id]
    if cached ~= nil then return cached end
    local quest = ns.CatalogueQuest(id)
    if not quest then paths[id] = true; return true end -- Missing requirements remain an NPC check.
    if quest.minLevel and quest.minLevel > level then paths[id] = false; return false end
    if (quest.level or 0) > level + 3 then paths[id] = false; return false end
    if ns.CatalogueIdentityAllowed(id, ns.profile) == false then paths[id] = false; return false end
    seen[id] = true
    local function finish(value)
        seen[id] = nil
        paths[id] = value
        return value
    end
    if quest.previousQuest and not ns.PartyQuestFinished(quest.previousQuest, query)
        and not levelPath(quest.previousQuest, level, seen, depth + 1, query) then return finish(false) end
    for _, previous in ipairs(quest.prerequisiteAll or {}) do
        if not ns.PartyQuestFinished(previous, query) and not levelPath(previous, level, seen, depth + 1, query) then return finish(false) end
    end
    if quest.prerequisiteAny then
        for _, previous in ipairs(quest.prerequisiteAny) do
            if ns.PartyQuestFinished(previous, query) or levelPath(previous, level, seen, depth + 1, query) then return finish(true) end
        end
        return finish(false)
    end
    return finish(true)
end

local function guideAreaMatches(guide)
    if ns.IsCapitalMap(guide.homeMapID) then return false end
    -- Keep useful entry quests just below the main band: the same three-level
    -- difficulty allowance used below still permits a zone transition.
    if guide.mainLevelHigh and (guide.mainLevelHigh + 3 < (guide.rangeLow or 1) or guide.mainLevelLow > (guide.rangeHigh or 255) + 3) then return false end
    return true
end

local function guideRecordMatches(guide, record)
    local quest = ns.CatalogueQuest(record.id)
    local knownLevel = quest and ((quest.level or 0) > 0 or (quest.minLevel or 0) > 0)
    local inBracket = quest and (quest.level or 0) >= (guide.rangeLow or 1) and (quest.level or 0) <= (guide.rangeHigh or 255)
    return ns.ClassQuestEnabled(record.id) and inBracket and knownLevel and localWork(quest, guide.homeMapID)
        and record.mapID == guide.homeMapID and ns.CatalogueIdentityAllowed(record.id, ns.profile) == true
end

function ns.GuideBracketMatches(guide)
    if not guideAreaMatches(guide) then return false end
    for _, record in ipairs(guide.records or {}) do
        if guideRecordMatches(guide, record) then return true end
    end
    return false
end

function ns.GuideLevelSuitable(guide, query, unfinishedOnly)
    query = query or ns.NewQuestQuery()
    local level = ns.PartyLevelFloor(query)
    if not level or not guideAreaMatches(guide) then return false end
    for _, record in ipairs(guide.records or {}) do
        if guideRecordMatches(guide, record)
            and (not unfinishedOnly or not ns.PartyQuestFinished(record.id, query) and not ns.GuideQuestSkipped(record.id))
            and ns.LevelingValue(record.id, query) == true and levelPath(record.id, level, {}, 0, query) then return true end
    end
    return false
end

function ns.LevelingGuideChoices(ignoreSearch, queryContext, levelFilter)
    ns.ResolveCatalogueMaps(); rebuildIndex()
    queryContext = queryContext or ns.NewQuestQuery()
    levelFilter = levelFilter or ns.guideLevel
    local choices, low, high = {}, ns.GuideLevelRange(levelFilter, queryContext)
    local query = ignoreSearch and "" or string.lower(ns.guideSearch or "")
    for _, entry in pairs(entries) do
        if entry.mode == "zone" then
            local bands = {}
            for _, id in ipairs(entry.ids) do
                local quest = ns.CatalogueQuest(id)
                local level = quest.level or 0
                if level > 0 and level >= low and level <= high then bands[math.floor((level - 1) / 10) * 10 + 1] = true end
            end
            for first in pairs(bands) do
                local choice = buildChoice(entry, first, math.min(first + 9, 255), queryContext, true)
                if choice and ns.GuideBracketMatches(choice)
                    and (query == "" or string.find(choice.search, query, 1, true)) then choices[#choices + 1] = choice end
            end
        end
    end
    local level = ns.PartyLevelFloor(queryContext)
    local visible = {}
    for _, choice in ipairs(choices) do
        choice.levelReady = ns.GuideLevelSuitable(choice, queryContext)
        if levelFilter ~= "party" or choice.levelReady then
            choice.upcoming = false
            if not choice.levelReady and level then
                for _, record in ipairs(choice.records) do
                    local quest = ns.CatalogueQuest(record.id)
                    if guideRecordMatches(choice, record) and ((quest.level or 0) > level + 3 or (quest.minLevel or 0) > level) then
                        choice.upcoming = true; break
                    end
                end
            end
            visible[#visible + 1] = choice
        end
    end
    choices = visible
    table.sort(choices, function(a, b)
        if a.levelReady ~= b.levelReady then return a.levelReady end
        if a.priority ~= b.priority then return a.priority > b.priority end
        if a.zone ~= b.zone then return a.zone < b.zone end
        if a.sectionLow ~= b.sectionLow then return a.sectionLow < b.sectionLow end
        return a.key < b.key
    end)
    return choices
end

-- Evaluate future difficulty only on Start, not on each browser/arrow refresh.
-- The hypothetical level belongs to this private query; it grants no pickup,
-- completion or routing credit to the actual character or party.
function ns.GuideEarlyStartAdvice(guide, query)
    if not guide or not guide.fullGuide or not ns.GuideBracketMatches(guide) then return end
    query = query or ns.NewQuestQuery()
    local level, key, name = ns.PartyLevelFloor(query)
    if not level or ns.GuideLevelSuitable(guide, query) then return end
    local future = ns.NewQuestQuery()
    local nextLevel
    for candidate = level + 1, 60 do
        future.floor, future.values = {candidate, key, name}, {}
        if ns.GuideLevelSuitable(guide, future) then nextLevel = candidate; break end
    end
    if not nextLevel then return end
    local recommendation
    for _, choice in ipairs(ns.LevelingGuideChoices(true, query, "party")) do
        if choice.key ~= guide.key and ns.GuideLevelSuitable(choice, query, true) then recommendation = choice; break end
    end
    return {level = level, recommendedLevel = nextLevel, name = name or "You", recommendation = recommendation}
end

function ns.RebuildLevelingGuide(guide)
    -- Scanning updates progress, never the saved scope. In particular, legacy
    -- full-zone guides stay full-zone and browser changes cannot rescope them.
    local fresh, enabled, query = {}, {}, ns.NewQuestQuery()
    for key, value in pairs(guide) do fresh[key] = value end
    for _, record in ipairs(guide.records or {}) do
        if ns.ClassQuestEnabled(record.id) then enabled[#enabled + 1] = record end
    end
    fresh.focusKey = ns.GuideFocus(enabled, query)
    fresh.level = ns.PartyLevelFloor(query)
    return fresh
end

function ns.InvitedLevelingGuide(invite)
    rebuildIndex()
    if invite.guideKey then
        local base, low, high = sectionIdentity(invite.guideKey)
        local entry = base and entries[base]
        if not entry or entry.mode ~= invite.mode then return end
        if low and (low ~= invite.rangeLow or high ~= invite.rangeHigh) then return end
        local guide = buildChoice(entry, invite.rangeLow, invite.rangeHigh, nil, low ~= nil)
        if guide then guide.sharedBy, guide.fixedRoute = invite.sender, invite.fixedRoute == true; return guide end
    end
    for _, entry in pairs(entries) do
        if entry.mode == invite.mode and entry.seen[invite.target] then
            local low, high = ns.GuideLevelRange("party")
            local guide = buildChoice(entry, low, high, nil, true)
            if guide then guide.sharedBy = invite.sender; return guide end
        end
    end
end

function ns.ZoneGuideForMap(mapID, allLevels, query)
    ns.ResolveCatalogueMaps(); rebuildIndex()
    local low, high = ns.GuideLevelRange("party", query)
    if allLevels then low, high = 1, 255 end
    for _, entry in pairs(entries) do
        if entry.mode == "zone" and (entry.mapID == mapID or entry.mapID == 0) then
            local choice = buildChoice(entry, low, high, query, not allLevels)
            if choice and choice.homeMapID == mapID then return choice end
        end
    end
end

local function levelReadyNeighbour(guide, route, current)
    -- A level milestone is a suggestion, never permission to replace useful
    -- current work, an NPC confirmation, or a missing-location step.
    if not route or #route.stops > 0 or route.pendingStop
        or not (route.complete or (route.filteredSteps or 0) > 0) then return end
    local query, best, score = ns.NewQuestQuery(), nil, nil
    local level = ns.PartyLevelFloor(query)
    if not level then return end
    for _, person in ipairs(query.profiles) do if not person.synced then return end end
    local maps = ns.NearbyZoneMaps(current)
    if guide.sectionLow then maps[current] = true end
    for mapID in pairs(maps) do
        if (mapID == current and guide.sectionLow or mapID ~= current and mapID ~= (guide.homeMapID or guide.mapID))
            and not ns.IsCapitalMap(mapID) then
            local candidate = ns.ZoneGuideForMap(mapID, false, query)
            if candidate and candidate.key ~= guide.key and ns.GuideLevelSuitable(candidate, query, true) then
                for _, record in ipairs(candidate.records) do
                    if ns.ClassQuestEnabled(record.id) and not ns.GuideQuestSkipped(record.id)
                        and ns.LevelingValue(record.id, query) == true and not ns.PartyQuestFinished(record.id, query)
                        and ns.FocusCanStartRecord(record, candidate.focusKey)
                        and ns.CatalogueAllowed(record.id, ns.profile, ns.self, query) == true then
                        local quest = ns.CatalogueQuest(record.id)
                        local point = quest and quest.starts and quest.starts[1]
                        if point and point.mapID == mapID and ns.DiscoveryZoneAllowed(mapID, point) then
                            local value = math.abs((record.level or level) - level)
                            if not score or value < score or value == score and candidate.key < best.key then
                                best, score = candidate, value
                            end
                        end
                    end
                end
            end
        end
    end
    if best then
        best.transition = true
        best.noticeKey = "level-ready:" .. guide.key .. ":" .. best.key .. ":" .. best.rangeLow
        best.reason = "At level " .. level .. ", " .. best.zone .. " has useful quests in your leveling range. "
            .. "Your current guide has no suitable work ready now. Start this section, or keep your guide."
    end
    return best
end

function ns.LevelingZoneTransition()
    local guide, route = ns.routeSelection, ns.selectedRoute
    if not guide or not guide.fullGuide then return end
    local home, current = guide.homeMapID or guide.mapID, ns.profile and ns.profile.mapID or 0
    local levelReady = levelReadyNeighbour(guide, route, current)
    if levelReady then return levelReady end
    local nextMap = route and route.stops[1] and route.stops[1].mapID
    if current ~= home and nextMap == home then return end
    local destination = nextMap and nextMap ~= home and nextMap or current ~= home and current
    if not destination or not ns.NearbyZoneMaps(current)[destination] then return end
    if current ~= home and not ns.NearbyZoneMaps(home)[current] and nextMap ~= destination then return end
    local nextGuide = ns.ZoneGuideForMap(destination)
    if not nextGuide or nextGuide.key == guide.key then return end
    local ready = false
    for _, person in ipairs(ns.PartyProfiles()) do if not person.synced then return end end
    for _, record in ipairs(nextGuide.records) do
        if ns.LevelingValue(record.id) == true and ns.FocusCanStartRecord(record, nextGuide.focusKey)
            and not ns.PartyQuestFinished(record.id) then
            local stages = ns.PartyRouteStages(record, nextGuide.focusKey)
            if stages[1] and stages[1].mapID == destination then ready = true; break end
        end
    end
    if not ready then return end
    nextGuide.transition = true
    nextGuide.noticeKey = "transition:" .. guide.key .. ":" .. nextGuide.key .. ":" .. nextGuide.rangeLow
    nextGuide.reason = "Your guide continues toward " .. nextGuide.zone .. ". Your level and known quest progress fit its next section. Keep this guide, or start that zone's plan."
    return nextGuide
end


-- A quest can enter the log after the guide starts. Check only a new,
-- complete log snapshot or a level change, and only the selected zone.
-- Rebuilding every zone in the browser and activating the result would
-- discard the old steps, navigation history and XP checkpoint.
local function extendZoneGuide()
    local guide = ns.routeSelection
    if not guide or guide.mode ~= "zone" or not guide.zoneGuideKey
        or not ns.GuideInteger(guide.sectionLow, 255) or not ns.GuideInteger(guide.sectionHigh, 255)
        or guide.sharedBy or guide.catchup or not ns.questReady or ns.guideScanning or ns.routePlanning
        or ns.preparedLevelingRoute then return false end
    local level = ns.profile and ns.profile.level
    if not ns.GuideInteger(level, 255) or level == 0 then return false end
    local previousLevel = ns.GuideInteger(guide.reachLevel, 255) and guide.reachLevel
    local levelUp = previousLevel and level > previousLevel
    -- ReadQuests replaces the snapshot on any objective update. No guide
    -- work is needed if the log has not gained a quest since the last pass.
    if not levelUp and guide.zoneLogSnapshot then
        if guide.zoneLogSnapshot == ns.active then return false end
        local gained
        for id in pairs(ns.active) do
            if not guide.zoneLogSnapshot[id] then gained = true; break end
        end
        if not gained then guide.zoneLogSnapshot = ns.active; return false end
    end
    -- Neither marker advances during combat. The ordinary post-combat
    -- progress refresh picks up both changes without a repeating timer.
    if ns.RouteInCombat() then return false end
    -- A resumed guide can precede the first opening of the guide browser.
    rebuildIndex()
    local entry = entries and entries[guide.zoneGuideKey]
    if not entry then return false end
    local records, seen = {}, {}
    for index, record in ipairs(guide.records) do records[index], seen[record.id] = record, true end
    addLogQuests(records, seen, entry)
    local logged = #records
    if levelUp or not previousLevel and level <= guide.sectionHigh then
        addReachable(records, seen, entry, guide.sectionLow, guide.sectionHigh, previousLevel)
    end
    guide.reachLevel, guide.zoneLogSnapshot = level, ns.active
    local added = #records - #guide.records
    if added == 0 or #records > 512 then return false end

    -- The persistence cache keys on the descriptor and plan. Replace those
    -- without starting a new session or touching the currently followed step.
    local fresh = {}
    for key, value in pairs(guide) do fresh[key] = value end
    fresh.records = records
    local enabled = {}
    for _, record in ipairs(records) do
        if ns.ClassQuestEnabled(record.id) then enabled[#enabled + 1] = record end
    end
    fresh.enabledCount, fresh.coverage = #enabled, ns.GuideLocationCoverage(enabled)
    fresh.knownStops, fresh.hasPoint = fresh.coverage.pickups, fresh.coverage.pickups > 0
    if guide.fixedPlan then
        fresh.fixedPlan = ns.ExtendFixedGuidePlan(guide.fixedPlan, records, #guide.records + 1)
        if #fresh.fixedPlan > 4096 then return false end
    end
    ns.routeSelection, ns.routeSignature = fresh, nil
    ns.RouteHistoryScope(records)
    local unlocked = #records - logged
    if unlocked > 0 then
        ns.Print("Added " .. unlocked .. " quest" .. (unlocked == 1 and "" or "s")
            .. " to your " .. entry.zone .. " guide. Check which steps you can now take.")
    end
    return true, added
end

ns.hooks.routeBeforeUpdate[#ns.hooks.routeBeforeUpdate + 1] = extendZoneGuide

function ns.RefreshZoneGuideForLevel()
    local changed, added = extendZoneGuide()
    if not changed then return false end
    ns.Refresh(true)
    return true, added
end

ns.On("PLAYER_LEVEL_UP", function()
    -- The new level is not always readable the instant the event fires.
    local guide = ns.routeSelection
    if not guide or guide.mode ~= "zone" or not guide.sectionLow
        or not C_Timer or type(C_Timer.After) ~= "function" then return end
    ns.After("timer:LevelingGuides", 2, function()
        if not ns.routeSelection or ns.routeSelection.key ~= guide.key then return end
        ns.ReadProfile()
        ns.RefreshZoneGuideForLevel()
    end)
end)
