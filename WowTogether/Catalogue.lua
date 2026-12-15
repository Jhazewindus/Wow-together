local addonName, ns = ...

local scopeCache, scopeSignature, scopeCatalogue

function ns.CatalogueQuest(id)
    return ns.catalogue and ns.catalogue.quests[id]
end

local xpIndexCatalogue, xpIndexQuests
local questFollowers, questIDsByLevel, questXPByLevel = {}, {}, {}
local emptyQuestIndex = {}

-- Prerequisites this addon's data lacks or has wrong (QuestPrerequisiteCorrections.lua)
-- are put right on the quest records themselves, once, as soon as the quest
-- data is in memory. Everything that asks what comes before a quest then
-- sees the corrected answer, with no change anywhere else.
local correctedCatalogue

-- A place from a generated list: map, x, y, name, creature, ID.
local function listedPlace(fix, objective)
    if type(fix) ~= "table" then return nil end
    local creature = fix[5] == true
    local point = {mapID = fix[1], x = fix[2], y = fix[3], name = fix[4], npc = creature or nil,
        entityID = type(fix[6]) == "number" and fix[6] > 0 and fix[6] or nil,
        entityType = creature and "npc" or "object", source = "QuestieDB"}
    if objective then
        point.action = creature and "kill" or "gather"
        point.objectiveKey = (creature and "npc:" or "object:") .. tostring(fix[6] or 0)
        point.legacyStepKey = "q:" .. tostring(fix[1]) .. ":" .. point.objectiveKey
        point.quantityUnknown, point.locationSource = true, "QuestieDB: where most of them are"
    end
    if ns.ValidTravelPoint and not ns.ValidTravelPoint(point) then return nil end
    return point
end

-- Quests the catalogue does not have at all (QuestAdditions.lua) become
-- records of their own, shaped like the catalogue's, before anything reads
-- the quest list.
local function addMissingQuests(quests)
    local added = 0
    -- Only into the real quest data. A cut-down list (a test's, or a partial load) is left as it is:
    -- these quests refer to others by ID and make no sense without the rest.
    -- The public proxy carries the captured catalogue size without loading it.
    -- Host fixtures and partial catalogues have no such marker and must not
    -- pay for an extra full-table count before building the real indexes.
    local catalogueCount = ns.catalogue and ns.catalogue.count
    if type(catalogueCount) ~= "number" or catalogueCount < 1000 then ns.questsAdded = 0; return end
    -- Quests that Polestar's dungeon pages have and the catalogue lacks join the same list.
    local facts = ns.instanceFacts or {}
    if type(facts.quests) == "table" then
        ns.questAdditions = ns.questAdditions or {}
        for id, add in pairs(facts.quests) do
            if ns.questAdditions[id] == nil then ns.questAdditions[id] = add end
        end
    end
    for id, add in pairs(ns.questAdditions or {}) do
        if quests[id] == nil and type(add) == "table" and type(add.title) == "string" then
            local all, any = {}, {}
            for _, previous in ipairs(type(add.all) == "table" and add.all or {}) do if previous ~= id then all[#all + 1] = previous end end
            for _, previous in ipairs(type(add.any) == "table" and add.any or {}) do if previous ~= id then any[#any + 1] = previous end end
            local start, finish, objective = listedPlace(add.start), listedPlace(add.finish), listedPlace(add.objective, true)
            quests[id] = {title = add.title, level = add.level or 0, minLevel = add.minLevel or 0, side = add.side or "Both",
                categoryPath = add.category or "uncategorized", areaID = add.area or 0,
                -- A quest with no zone of its own (a step of a class chain picked up in a city) is given no
                -- map either: with one it founded a "leveling zone" of a single quest, named after the city.
                mapID = (add.area or (add.category and add.category ~= "uncategorized")) and start and start.mapID or nil,
                classMask = add.classes, raceMask = add.races, previousQuest = all[1], prerequisiteAll = #all > 1 and all or nil,
                prerequisiteAny = #any > 0 and any or nil,
                starts = start and {start} or {}, ends = finish and {finish} or {}, objectives = objective and {objective} or {},
                prerequisitesRead = true, requirementSource = "QuestieDB", addedFromQuestieDB = true}
            added = added + 1
        end
    end
    ns.questsAdded = added
    -- Facts about dungeons from Polestar's journal (InstanceFacts.lua), each only where this
    -- addon's own data says nothing.
    local fixed = {sides = 0, verified = 0, links = 0, starts = 0, listed = 0, entrances = 0}
    for id, side in pairs(type(facts.sides) == "table" and facts.sides or {}) do
        local quest = quests[id]
        if type(quest) == "table" and quest.side ~= "Alliance" and quest.side ~= "Horde" and quest.side ~= "Both" and quest.side ~= "Neutral" then
            quest.side, quest.sideFromPolestar = side, true
            fixed.sides = fixed.sides + 1
        end
    end
    for _, id in ipairs(type(facts.verified) == "table" and facts.verified or {}) do
        local quest = quests[id]
        if type(quest) == "table" and quest.prerequisitesRead ~= true then
            quest.prerequisitesRead, quest.prerequisitesFromChain = true, true
            fixed.verified = fixed.verified + 1
        end
    end
    for id, earlier in pairs(type(facts.links) == "table" and facts.links or {}) do
        local quest = quests[id]
        if type(quest) == "table" and type(quest.previousQuest) ~= "number"
            and not (type(quest.prerequisiteAll) == "table" and #quest.prerequisiteAll > 0)
            and not (type(quest.prerequisiteAny) == "table" and #quest.prerequisiteAny > 0) then
            quest.previousQuest, quest.prerequisitesUnverified = earlier, false
            fixed.links = fixed.links + 1
        end
    end
    for id, where in pairs(type(facts.places) == "table" and facts.places or {}) do
        local quest = quests[id]
        if type(quest) == "table" and type(where) == "table" then
            for field, key in pairs({start = "starts", finish = "ends"}) do
                local has = false
                for _, point in ipairs(type(quest[key]) == "table" and quest[key] or {}) do
                    if ns.ValidTravelPoint and ns.ValidTravelPoint(point) then has = true; break end
                end
                local place = not has and listedPlace(where[field])
                if place then
                    quest[key] = {place}
                    fixed.places = (fixed.places or 0) + 1
                end
            end
        end
    end
    for id, start in pairs(type(facts.starts) == "table" and facts.starts or {}) do
        local quest = quests[id]
        if type(quest) == "table" and type(start) == "table" then
            quest.startKind = start[1]                          -- "inside" or "item"
            quest.startItemID = start[1] == "item" and start[2] or nil
            quest.startName = type(start[3]) == "string" and start[3] ~= "" and start[3] or nil
            fixed.starts = fixed.starts + 1
        end
    end
    local dungeons = ns.dungeonData and ns.dungeonData.dungeons
    for key, ids in pairs(type(facts.lists) == "table" and facts.lists or {}) do
        local info = type(dungeons) == "table" and dungeons[key]
        if type(info) == "table" then
            info.questIDs = type(info.questIDs) == "table" and info.questIDs or {}
            local have = {}
            for _, id in ipairs(info.questIDs) do have[id] = true end
            for _, id in ipairs(ids) do
                if not have[id] and quests[id] then info.questIDs[#info.questIDs + 1] = id; fixed.listed = fixed.listed + 1 end
            end
        end
    end
    for key, door in pairs(type(facts.entrances) == "table" and facts.entrances or {}) do
        local info = type(dungeons) == "table" and dungeons[key]
        if type(info) == "table" and type(door) == "table" then
            local has = false
            for _, point in ipairs(type(info.entrances) == "table" and info.entrances or {}) do
                if ns.ValidTravelPoint and ns.ValidTravelPoint(point) then has = true; break end
            end
            local point = {mapID = door[1], x = door[2], y = door[3], name = info.name, source = "Polestar"}
            if not has and (not ns.ValidTravelPoint or ns.ValidTravelPoint(point)) then
                info.entrances = {point}
                for _, other in ipairs(type(door.doors) == "table" and door.doors or {}) do
                    info.entrances[#info.entrances + 1] = {mapID = other[1], x = other[2], y = other[3], name = info.name, source = "Polestar"}
                end
                fixed.entrances = fixed.entrances + 1
            end
        end
    end
    ns.instanceFactsApplied = fixed
    -- The dungeons those belong to are told which game area they are.
    for key, areas in pairs(ns.dungeonAreaAdditions or {}) do
        local info = type(dungeons) == "table" and dungeons[key]
        if type(info) == "table" and (type(info.areaIDs) ~= "table" or #info.areaIDs == 0) then info.areaIDs = areas end
    end
end

local function applyPrerequisiteCorrections(quests)
    addMissingQuests(quests)
    local applied = 0
    local sources = {ns.questPrerequisiteCorrections or {},
        -- Then what Polestar's quest database adds for dungeon quests and access chains (InstanceFacts.lua).
        type(ns.instanceFacts) == "table" and type(ns.instanceFacts.prerequisites) == "table" and ns.instanceFacts.prerequisites or {}}
    for _, source in ipairs(sources) do
    for id, fix in pairs(source) do
        local quest = quests[id]
        if type(quest) == "table" and type(fix) == "table" then
            local all, any = {}, {}
            for _, previous in ipairs(type(fix.all) == "table" and fix.all or {}) do
                if type(previous) == "number" and previous ~= id then all[#all + 1] = previous end
            end
            for _, previous in ipairs(type(fix.any) == "table" and fix.any or {}) do
                if type(previous) == "number" and previous ~= id then any[#any + 1] = previous end
            end
            if #all > 0 or #any > 0 then
                -- previousQuest is a hard requirement, so it is one of the "all" or nothing.
                quest.previousQuest = all[1] or false
                quest.prerequisiteAll = #all > 1 and all or {}
                -- An empty "one of these" list would read as "one of nothing": false means there is none.
                -- (nil would let the record's packed original show through again.)
                quest.prerequisiteAny = #any > 0 and any or false
                quest.prerequisiteCandidates = false
                quest.prerequisitesCorrected = true
                applied = applied + 1
            end
        end
    end
    end
    ns.questPrerequisitesCorrected = applied
    -- And where a quest is picked up, for quests with no position of their own (QuestStartCorrections.lua).
    local placed = 0
    for id, fix in pairs(ns.questStartCorrections or {}) do
        local quest = quests[id]
        if type(quest) == "table" and type(fix) == "table" then
            local has = false
            for _, point in ipairs(type(quest.starts) == "table" and quest.starts or {}) do
                if ns.ValidTravelPoint and ns.ValidTravelPoint(point) then has = true; break end
            end
            local point = {mapID = fix[1], x = fix[2], y = fix[3], name = fix[4], npc = fix[5] == true or nil,
                entityID = type(fix[6]) == "number" and fix[6] > 0 and fix[6] or nil, source = "QuestieDB"}
            if not has and (not ns.ValidTravelPoint or ns.ValidTravelPoint(point)) then
                quest.starts, quest.startsCorrected = {point}, true
                placed = placed + 1
            end
        end
    end
    ns.questStartsCorrected = placed
    local handIns = 0
    for id, fix in pairs(ns.questEndCorrections or {}) do
        local quest = quests[id]
        if type(quest) == "table" and type(fix) == "table" then
            local has = false
            for _, point in ipairs(type(quest.ends) == "table" and quest.ends or {}) do
                if ns.ValidTravelPoint and ns.ValidTravelPoint(point) then has = true; break end
            end
            local point = {mapID = fix[1], x = fix[2], y = fix[3], name = fix[4], npc = fix[5] == true or nil,
                entityID = type(fix[6]) == "number" and fix[6] > 0 and fix[6] or nil,
                entityType = fix[5] == true and "npc" or "object", source = "QuestieDB"}
            if not has and (not ns.ValidTravelPoint or ns.ValidTravelPoint(point)) then
                quest.ends, quest.endsCorrected = {point}, true
                handIns = handIns + 1
            end
        end
    end
    ns.questEndsCorrected = handIns
    -- And a place to go for the objective, for quests that had none.
    local places = 0
    for id, fix in pairs(ns.questObjectiveCorrections or {}) do
        local quest = quests[id]
        if type(quest) == "table" and type(fix) == "table" then
            local has = type(quest.objectives) == "table" and #quest.objectives > 0
            local creature = fix[5] == true
            local point = {mapID = fix[1], x = fix[2], y = fix[3], name = fix[4], npc = creature or nil,
                entityID = type(fix[6]) == "number" and fix[6] > 0 and fix[6] or nil,
                entityType = creature and "npc" or "object", action = creature and "kill" or "gather",
                objectiveKey = (creature and "npc:" or "object:") .. tostring(fix[6] or 0),
                legacyStepKey = "q:" .. tostring(fix[1]) .. ":" .. (creature and "npc:" or "object:") .. tostring(fix[6] or 0),
                quantityUnknown = true, locationSource = "QuestieDB: where most of them are"}
            if not has and (not ns.ValidTravelPoint or ns.ValidTravelPoint(point)) then
                quest.objectives, quest.objectivesCorrected = {point}, true
                places = places + 1
            end
        end
    end
    ns.questObjectivesCorrected = places
    ns.catalogueLocationRevision = (ns.catalogueLocationRevision or 0) + 1
    xpIndexCatalogue = nil                              -- Anything indexed from the old links is built again.
end

function ns.CatalogueQuest(id)
    local catalogue = ns.catalogue
    local quests = catalogue and catalogue.quests       -- Reading this is what brings the quest data into memory.
    if quests and correctedCatalogue ~= ns.catalogue then
        correctedCatalogue = ns.catalogue
        applyPrerequisiteCorrections(ns.catalogue.quests)
    end
    return quests and quests[id]
end

local function addCatalogueFollower(followers, previous, id)
    if previous and previous ~= id then
        followers[previous] = followers[previous] or {}
        followers[previous][id] = true
    end
end

local function buildXPIndex()
    local catalogue = ns.catalogue
    local quests = catalogue and catalogue.quests
    if xpIndexCatalogue == catalogue and xpIndexQuests == quests then return end
    local followers, idsByLevel, xpByLevel = {}, {}, {}
    for id, quest in pairs(quests or {}) do
        addCatalogueFollower(followers, quest.previousQuest, id)
        for _, previous in ipairs(quest.prerequisiteAll or {}) do addCatalogueFollower(followers, previous, id) end
        for _, previous in ipairs(quest.prerequisiteAny or {}) do addCatalogueFollower(followers, previous, id) end
        for position, current in ipairs(quest.series or {}) do
            if quest.series[position + 1] then
                addCatalogueFollower(followers, current, quest.series[position + 1])
            end
        end

        local referenceLevel = ns.Public(quest.level) and type(quest.level) == "number" and quest.level
        local level = referenceLevel
            or ns.Public(quest.minLevel) and type(quest.minLevel) == "number" and quest.minLevel
        if level and level >= 1 and level <= 60 and level == math.floor(level) then
            idsByLevel[level] = idsByLevel[level] or {}
            idsByLevel[level][#idsByLevel[level] + 1] = id
            local xp = quest.xp
            if referenceLevel == level and ns.Public(xp) and type(xp) == "number"
                and xp >= 0 and xp <= 10000000 and xp == math.floor(xp) then
                local bucket = xpByLevel[level] or {sum = 0, count = 0}
                bucket.sum, bucket.count = bucket.sum + xp, bucket.count + 1
                xpByLevel[level] = bucket
            end
        end
    end
    xpIndexCatalogue, xpIndexQuests = catalogue, quests
    questFollowers, questIDsByLevel, questXPByLevel = followers, idsByLevel, xpByLevel
end

function ns.CatalogueFollowers(id)
    buildXPIndex()
    return questFollowers[id] or emptyQuestIndex
end

function ns.CatalogueXPReference(level)
    buildXPIndex()
    local bucket = questXPByLevel[level]
    return bucket and bucket.count > 0 and bucket.sum / bucket.count or nil
end

function ns.CatalogueQuestIDsAtLevel(level)
    buildXPIndex()
    return questIDsByLevel[level] or emptyQuestIndex
end

-- Explain a missing pickup with captured item-source facts when available.
-- These facts can identify what starts a quest, but do not imply a map point.
function ns.QuestStartGapReason(id)
    local quest = ns.CatalogueQuest(id)
    if not quest or quest.starts and #quest.starts > 0 then return end
    for _, item in ipairs(quest.providedItems or {}) do
        if item.entityType == "item" and item.entityID then
            local data = ns.questEntities and ns.questEntities.item and ns.questEntities.item[item.entityID]
            local source = data and data.sources and data.sources[1]
            local itemName = ns.SafeTitle(item.name or data and data.name)
            local sourceName = source and ns.SafeTitle(source.name)
            if itemName then
                if sourceName then
                    return "To start " .. quest.title .. ", obtain " .. itemName .. " from " .. sourceName
                        .. ". Its pickup location is not mapped yet."
                end
                return "To start " .. quest.title .. ", obtain " .. itemName
                    .. ". Its pickup location is not mapped yet."
            end
        end
    end
    return "The pickup location for " .. quest.title .. " is not mapped yet."
end

function ns.IsRetiredQuest(id)
    local quest = ns.CatalogueQuest(id)
    local title = quest and quest.title
    if not ns.Public(title) or type(title) ~= "string" then return false end
    title = string.lower(string.match(title, "^%s*(.-)%s*$"))
    return string.find(title, "^<unused>") ~= nil or string.find(title, "^%(unused%)") ~= nil
        or title == "unused" or string.find(title, "^zzold") ~= nil
        or string.find(title, "%(temp disabled%)") ~= nil
        or string.find(title, "<%s*nyi%s*>") ~= nil or string.find(title, "<%s*txt%s*>") ~= nil
end

function ns.IsLevelingExcludedQuest(id)
    if ns.IsRetiredQuest(id) then return true end
    local quest = ns.CatalogueQuest(id)
    -- Explicit zero-level/zero-XP catalogue entries include interactive props
    -- and test quests. They are searchable facts, not leveling work. Missing
    -- rewards and ordinary delivery quests must not be mistaken for these.
    if quest and ns.Public(quest.level) and ns.Public(quest.xp) and quest.level == 0 and quest.xp == 0 then return true end
    local reason = quest and quest.levelingExcluded
    return ns.Public(reason) and (reason == true or type(reason) == "string" and reason ~= "") or false
end

function ns.CatalogueCompletion(key, id, query)
    if key == ns.self then return ns.Completed(id, query) end
    local state = ns.SyncStateForQuest and ns.SyncStateForQuest(key, id)
    if state == 3 then return true end
    if state == 1 or state == 2 then return false end
    if state == 0 then return nil end
    local member = ns.members[key]
    if member and member.completed and member.completed[id] then return true end
    if member and member.historyRevision and member.historyRevision == member.completionRevision
        and member.activeRevision and member.completionRevision >= member.activeRevision and not member.syncPending
        and member.historyChecked and member.historyChecked[id] then return false end
end

local function talkOnly(quest)
    return quest and next(quest.objectives or {}) == nil and next(quest.requirements or {}) == nil
end
local function npcPoint(point)
    return point and point.entityType == "npc" and ns.GuideInteger(point.entityID) and point.entityID > 0 and point.entityID or nil
end

-- Breadcrumb targets: the quests a "Speak with X" / "Report to X" errand
-- exists to lead into. The server refuses such an errand once its
-- continuation is accepted or done (SatisfyQuestNextChain), so the guide must
-- not route to it either. Published `nextInChain` data wins; without it, a
-- class-category errand with no objectives is inferred to lead into the
-- same-class quests its end NPC starts, excluding round trips back to its
-- own start NPC, quests it is a recorded prerequisite of, and quests outside
-- a -5/+10 level band. Skipping an errand too eagerly costs a few XP; routing
-- to one the server no longer offers costs a trip to another city. Zone quests are never inferred: a
-- delivery to a hub NPC is not an errand.
local breadcrumbCache, breadcrumbSignature, startIndex = {}, nil, nil
local function indexCatalogue()
    local quests = ns.catalogue and ns.catalogue.quests
    if not quests then return end
    local signature = tostring(quests)
    if breadcrumbSignature == signature then return end
    breadcrumbSignature, breadcrumbCache, startIndex = signature, {}, {}
    -- Only class-category quests are indexed: inference is limited to them,
    -- and this keeps the one-time unpacking to a few hundred records.
    for id, quest in pairs(quests) do
        local path = quest.categoryPath
        if type(path) == "string" and string.find(path, "^classes/") then
            local starter = npcPoint(quest.starts and quest.starts[1])
            if starter then startIndex[starter] = startIndex[starter] or {}; table.insert(startIndex[starter], id) end
        end
    end
end

function ns.CatalogueBreadcrumbTargets(id)
    local quest = ns.CatalogueQuest(id)
    if not quest then return {} end
    indexCatalogue()
    if breadcrumbCache[id] then return breadcrumbCache[id] end
    local targets = {}
    local published = quest.nextInChain
    if type(published) == "number" then targets[1] = published
    elseif type(published) == "table" then for _, other in ipairs(published) do targets[#targets + 1] = other end end
    local path = quest.categoryPath
    local starter, finisher = npcPoint(quest.starts and quest.starts[1]), npcPoint(quest.ends and quest.ends[1])
    if #targets == 0 and type(path) == "string" and string.find(path, "^classes/") and talkOnly(quest)
        and starter and finisher and starter ~= finisher then
        local level = quest.level or quest.minLevel or 0
        for _, other in ipairs(startIndex and startIndex[finisher] or {}) do
            local candidate = ns.CatalogueQuest(other)
            local otherLevel = candidate and (candidate.level or candidate.minLevel or 0) or 0
            if other ~= id and candidate and candidate.categoryPath == path and not ns.IsRetiredQuest(other)
                and npcPoint(candidate.ends and candidate.ends[1]) ~= starter
                and otherLevel >= level - 5 and otherLevel <= level + 10 then
                local dependent = false
                for _, previous in ipairs(ns.CataloguePrerequisiteIDs(other)) do if previous == id then dependent = true end end
                if not dependent then targets[#targets + 1] = other end
            end
        end
        table.sort(targets)
    end
    breadcrumbCache[id] = targets
    return targets
end

-- Whether `id` comes after `earlier` in a chain: directly or through up to six quests between.
function ns.CatalogueQuestFollows(id, earlier, depth)
    depth = depth or 0
    if depth > 6 then return false end
    for _, previous in ipairs(ns.CataloguePrerequisiteIDs(id) or {}) do
        if previous == earlier or ns.CatalogueQuestFollows(previous, earlier, depth + 1) then return true end
    end
    return false
end

-- Only explicitly documented alternatives qualify. Matching titles alone must
-- never suppress separate chain quests, repeatables or accepted work. The
-- second result names the relation: "exclusive" or "breadcrumb".
local function alternativeTaken(id, key, query)
    local quest = ns.CatalogueQuest(id)
    if not quest then return end
    key = key or ns.self
    local member = key ~= ns.self and ns.members[key]
    local active = key == ns.self and ns.active or member and member.active
    if active and active[id] then return end
    if key ~= ns.self and (not member or member.syncPending or not member.activeRevision) then return end
    for _, other in ipairs(quest.exclusiveQuests or {}) do
        if active and active[other] or ns.CatalogueCompletion(key, other, query) == true then return other, "exclusive" end
    end
    -- Polestar's list of quests that close each other (QuestNotes.lua), for what the catalogue lacks.
    -- A quest this one follows cannot be what closes it, whatever a list says.
    for _, other in ipairs(ns.questClosedBy and ns.questClosedBy[id] or {}) do
        if (active and active[other] or ns.CatalogueCompletion(key, other, query) == true)
            and not ns.CatalogueQuestFollows(id, other) then return other, "closed" end
    end
    local targets = ns.CatalogueBreadcrumbTargets(id)
    if #targets == 0 or ns.CatalogueCompletion(key, id, query) == true then return end
    for _, other in ipairs(targets) do
        if active and active[other] or ns.CatalogueCompletion(key, other, query) == true then return other, "breadcrumb" end
    end
end

-- Keep the public contract compatible with callers that expect one value.
function ns.CatalogueAlternativeTaken(id, key, query)
    local alternative = alternativeTaken(id, key, query)
    return alternative
end

local classCategoryIDs = {warrior = 1, paladin = 2, hunter = 3, rogue = 4, priest = 5,
    ["death-knight"] = 6, shaman = 7, mage = 8, warlock = 9, monk = 10, druid = 11,
    ["demon-hunter"] = 12, evoker = 13}

function ns.CatalogueClassCategoryID(id)
    local quest = ns.CatalogueQuest(id)
    local path = quest and quest.categoryPath
    local slug = type(path) == "string" and string.match(path, "^classes/([%w%-]+)$")
    return slug and classCategoryIDs[slug]
end

function ns.CatalogueClassCategoryAllowed(id, profile)
    local categoryClass = ns.CatalogueClassCategoryID(id)
    if not categoryClass then return true end
    local classID = profile and profile.classID
    if not ns.GuideInteger(classID, 255) or classID <= 0 then return nil, "Waiting for class." end
    if classID == categoryClass then return true end
    local names = {[1] = "Warrior", [2] = "Paladin", [3] = "Hunter", [4] = "Rogue", [5] = "Priest",
        [6] = "Death Knight", [7] = "Shaman", [8] = "Mage", [9] = "Warlock", [10] = "Monk",
        [11] = "Druid", [12] = "Demon Hunter", [13] = "Evoker"}
    return false, "A " .. (names[categoryClass] or "class") .. " class requirement."
end

function ns.CatalogueIdentityAllowed(id, profile)
    local quest = ns.CatalogueQuest(id)
    if not quest then return true end
    if not profile then return nil, "Waiting for player details." end
    if quest.side == "Alliance" or quest.side == "Horde" then
        if not profile.faction or profile.faction == "Unknown" then return nil, "Waiting for faction." end
        if profile.faction ~= quest.side then return false, "A " .. quest.side .. " quest." end
    elseif quest.side ~= "Both" and quest.side ~= "Neutral" then
        return nil, "Faction availability has not been verified."
    end
    for _, requirement in ipairs({{"classMask", "classID", "class"}, {"raceMask", "raceID", "race"}}) do
        local mask = quest[requirement[1]]
        if requirement[1] == "raceMask" and quest.allowedRaceIDs and #quest.allowedRaceIDs > 0 then
            local value, allowed = profile.raceID, false
            if not value or value <= 0 then return nil, "Waiting for race." end
            for _, race in ipairs(quest.allowedRaceIDs) do if race == value then allowed = true; break end end
            if not allowed then return false, "This quest has a different race requirement." end
        elseif mask and mask > 0 then
            local value = profile[requirement[2]]
            if not value or value <= 0 or value > 32 or not bit or type(bit.band) ~= "function" or type(bit.lshift) ~= "function" then
                return nil, "This quest's " .. requirement[3] .. " restriction still needs checking."
            end
            if bit.band(mask, bit.lshift(1, value - 1)) == 0 then return false, "This quest has a different " .. requirement[3] .. " requirement." end
        end
    end
    return true
end

-- A prerequisite this character can never do is not a prerequisite for them.
-- Gahz'rilla (2770) is open to both factions but is recorded as following The
-- Brassbolts Brothers (2769), which only the Alliance can take: a Horde
-- character was told "Finish The Brassbolts Brothers first" for ever.
local function cannotEverDo(previous, key)
    local profile = (key == nil or key == ns.self) and ns.profile or ns.members and ns.members[key] and ns.members[key].profile
    return type(profile) == "table" and ns.CatalogueQuest(previous) ~= nil and ns.CatalogueIdentityAllowed(previous, profile) == false
end
ns.CataloguePrerequisiteImpossible = cannotEverDo

function ns.CataloguePrerequisitesAllowed(id, key, query)
    local quest = ns.CatalogueQuest(id)
    if not quest then return true end
    key = key or ns.self
    for _, previous in ipairs(quest.prerequisiteAll or {}) do
        local complete = cannotEverDo(previous, key) or ns.CatalogueCompletion(key, previous, query)
        if complete == nil then return nil, "Checking history for " .. ns.QuestTitle(previous) .. "." end
        if not complete then return false, "Finish " .. ns.QuestTitle(previous) .. " first." end
    end
    if quest.prerequisiteAny then
        local met, unknown, titles = false, false, {}
        local possible = 0
        for _, previous in ipairs(quest.prerequisiteAny) do
            local impossible = cannotEverDo(previous, key)
            if not impossible then possible = possible + 1 end
            local complete = not impossible and ns.CatalogueCompletion(key, previous, query)
            if impossible then complete = false end
            if complete == true then met = true end
            if complete == nil then unknown = true end
            if not impossible then titles[#titles + 1] = ns.QuestTitle(previous) end
        end
        if not met and possible > 0 then               -- If none of them can ever be done by this character, none is needed.
            local reason = (unknown and "Checking prerequisite history: " or "Finish a prerequisite first: ") .. table.concat(titles, " / ") .. "."
            if unknown then return nil, reason end
            return false, reason
        end
    end
    if quest.previousQuest and not cannotEverDo(quest.previousQuest, key) then
        local complete = ns.CatalogueCompletion(key or ns.self, quest.previousQuest, query)
        if complete == nil then return nil, "Checking history for " .. ns.QuestTitle(quest.previousQuest) .. "." end
        if not complete then return false, "Finish " .. ns.QuestTitle(quest.previousQuest) .. " first." end
    end
    return true
end

function ns.PickupOfferEvidence(key, id)
    if key == ns.self then
        local observed = ns.ObservedPickupAvailable and ns.ObservedPickupAvailable(id)
        if observed ~= nil then return observed end
        if ns.offered[id] == true then return true end
    else
        local member = ns.members[key]
        if member and not member.syncPending and member.activeRevision and member.offerRevision
            and member.offerRevision >= member.activeRevision and member.offered and member.offered[id] == true then return true end
        -- An empty peer list only describes their current NPC, not every giver.
    end
end

function ns.QuestGiverName(id)
    local quest, names, seen = ns.CatalogueQuest(id), {}, {}
    local observed = ns.NPCPickupPoint and ns.NPCPickupPoint(id)
    local function add(point)
        local name = point and ns.SafeTitle(point.name)
        if name and point.action ~= "start-item" and (point.npc or point.entityType == "npc") and not seen[name] then
            names[#names + 1], seen[name] = name, true
        end
    end
    add(observed)
    if #names == 0 then
        for _, point in ipairs(quest and quest.starts or {}) do add(point) end
        for _, point in ipairs(quest and quest.startRefs or {}) do add(point) end
    end
    if #names > 0 then return table.concat(names, " or ") end
end

-- The third result is a machine-readable reason for the confirmation UI.
-- Existing callers keep the two-result eligibility contract below.
function ns.CataloguePickupCheck(id, profile, key, query)
    key = key or ns.self
    local active = key == ns.self and ns.active or ns.members[key] and ns.members[key].active
    -- Pickup evidence only describes unaccepted quests; the active log proves
    -- this character has already passed the quest giver's offer check.
    if active and active[id] ~= nil then return true end
    local quest = ns.CatalogueQuest(id)
    if quest and (not profile or not profile.level or profile.level <= 0) then return nil, "Waiting for player level." end
    if quest and quest.minLevel and profile.level < quest.minLevel then return false, "Requires level " .. quest.minLevel .. ".", "minimum-level" end
    local identity, reason = ns.CatalogueIdentityAllowed(id, profile)
    if identity == false then return false, reason end
    local alternative, relation = alternativeTaken(id, key, query)
    if alternative and relation == "breadcrumb" then
        return false, "No longer offered: it only leads into " .. ns.QuestTitle(alternative) .. ", which is already underway or done.", "breadcrumb-superseded"
    elseif alternative and relation == "closed" then
        return false, "No longer offered: " .. ns.QuestTitle(alternative) .. ", which is already underway or done, closed it.", "closed-by-other"
    elseif alternative then return false, "Already following the alternative " .. ns.QuestTitle(alternative) .. "." end
    -- Neither shareability nor an opened turn-in dialog proves remote pickup.
    -- Actual beta offers can contradict an explicitly marked older-world
    -- fallback gate. Published beta and tester prerequisites remain strict.
    local prerequisites, prerequisiteReason = ns.CataloguePrerequisitesAllowed(id, key, query)
    local offered = ns.PickupOfferEvidence(key, id)
    if offered == true and quest and quest.prerequisiteSource
        and (string.find(quest.prerequisiteSource, "^Identity%-matched unchanged quest:")
            or quest.prerequisiteSource == "Published converted-baseline prerequisites") then return true end
    if prerequisites ~= true then return prerequisites, prerequisiteReason, prerequisites == false and "prerequisite" or nil end
    if offered == true then return true end
    if ns.LearnedPrerequisiteAllowed then
        local learned, learnedReason = ns.LearnedPrerequisiteAllowed(id, profile, key, query)
        if learned ~= true then return learned, learnedReason, learned == false and "prerequisite" or nil end
    end
    if offered == false then return false, "This quest giver did not offer this quest at your current progress. Recheck after progressing.", "missing-offer" end
    if quest and quest.pickupRequiresOffer then return false, "Confirm this quest at its NPC; its published eligibility is under review." end
    if identity ~= true then return identity, reason end
    if not quest then return true end
    if ns.catalogue.detailSource and quest.prerequisitesRead ~= true then
        return nil, "Pickup requirements are missing from the detailed data. Talk to the quest giver to check its offer."
    end
    if quest.prerequisitesUnverified then
        local giver = ns.QuestGiverName(id)
        return nil, "This quest has a branching prerequisite that still needs quest-giver confirmation. "
            .. (giver and ("Talk to " .. giver .. ".") or "The quest giver's name is not recorded."), "branching-prerequisite"
    end
    return true
end

function ns.CatalogueAllowed(id, profile, key, query)
    local allowed, reason = ns.CataloguePickupCheck(id, profile, key, query)
    if reason then return allowed, reason end
    return allowed
end

function ns.CataloguePrerequisiteIDs(id)
    local quest, ids, seen = ns.CatalogueQuest(id), {}, {}
    local function add(previous)
        if previous and not seen[previous] then ids[#ids + 1], seen[previous] = previous, true end
    end
    if quest then
        add(quest.previousQuest)
        for _, previous in ipairs(quest.prerequisiteAll or {}) do add(previous) end
        for _, previous in ipairs(quest.prerequisiteAny or quest.prerequisiteCandidates or {}) do add(previous) end
    end
    if ns.LearnedPrerequisiteIDs then
        for _, previous in ipairs(ns.LearnedPrerequisiteIDs(id)) do
            add(previous)
        end
    end
    return ids
end

function ns.CatalogueScopeIDs()
    local maps, ids = {}, {}
    if ns.profile and type(ns.profile.mapID) == "number" and ns.profile.mapID > 0 then maps[ns.profile.mapID] = true end
    for _, person in ipairs(ns.PartyProfiles and ns.PartyProfiles() or {}) do
        if person.profile and type(person.profile.mapID) == "number" and person.profile.mapID > 0 then maps[person.profile.mapID] = true end
        local member = ns.members[person.key]
        if member and type(member.catalogueMapID) == "number" and member.catalogueMapID > 0 then maps[member.catalogueMapID] = true end
    end
    if ns.libraryMapID then maps[ns.libraryMapID] = true end
    if ns.NearbyZoneMaps then
        for mapID in pairs(ns.NearbyZoneMaps(ns.profile and ns.profile.mapID or 0)) do maps[mapID] = true end
    end
    local keys = {}
    for mapID in pairs(maps) do keys[#keys + 1] = mapID end
    table.sort(keys)
    local signature = table.concat(keys, ",") .. ":" .. tostring(ns.char and ns.char.questLearning and ns.char.questLearning.revision or 0)
        .. ":" .. tostring(ns.Option("useLearnedQuests"))
    if signature == scopeSignature and scopeCatalogue == ns.catalogue then return scopeCache end
    local ordered = {}
    for id, quest in pairs(ns.catalogue and ns.catalogue.quests or {}) do
        if quest.mapID and maps[quest.mapID] then ordered[#ordered + 1] = id end
    end
    table.sort(ordered)
    local count = 0
    local function add(id)
        if not ids[id] and count < 512 then ids[id] = true; count = count + 1 end
    end
    for index, id in ipairs(ordered) do
        if index > 400 then break end
        add(id)
        local quest = ns.CatalogueQuest(id)
        for _, previous in ipairs(quest.series or {}) do add(previous) end
        for _, previous in ipairs(ns.CataloguePrerequisiteIDs(id)) do add(previous) end
    end
    scopeCache, scopeSignature, scopeCatalogue = ids, signature, ns.catalogue
    return ids
end

function ns.CatalogueRecord(id)
    local quest = ns.CatalogueQuest(id)
    if not quest then return end
    local start = quest.starts and quest.starts[1]
    return {id = id, title = quest.title, level = quest.level or 0,
        mapID = start and start.mapID or quest.mapID or 0,
        x = start and start.x or 0, y = start and start.y or 0,
        npc = start and start.npc and start.name or "", source = "d", lineID = 0, lineName = "",
        difficulty = ns.QuestDifficultyLabel and ns.QuestDifficultyLabel(id),
        seriesRoot = quest.seriesRoot, seriesName = quest.seriesName, seriesPosition = quest.seriesPosition}
end

function ns.CatalogueGuideRecords()
    local records = {}
    for id in pairs(ns.CatalogueScopeIDs()) do
        local quest = ns.CatalogueQuest(id)
        if quest and quest.starts and #quest.starts > 0 and (not ns.LevelingQuestEnabled or ns.LevelingQuestEnabled(id)) then records[id] = ns.CatalogueRecord(id) end
    end
    return records
end

function ns.CatalogueZone(quest)
    if type(quest.zone) == "string" and quest.zone ~= "" then return quest.zone end
    local category = quest.categoryPath and string.match(quest.categoryPath, "([^/]+)$")
    if not category then return "Other quests" end
    local name = string.gsub(category, "-", " ")
    name = string.gsub(name, "(%a)([%w']*)", function(first, rest) return string.upper(first) .. rest end)
    return name
end

ns.libraryLevel = "all"
ns.LIBRARY_PAGE_SIZE = 24
function ns.LibraryLevelRange()
    if ns.libraryLevel == "party" then
        local lowest
        for _, person in ipairs(ns.PartyProfiles()) do
            local level = person.profile and person.profile.level
            if level and level > 0 then lowest = math.min(lowest or level, level) end
        end
        if lowest then return math.max(1, lowest - 3), lowest + 3 end
        return 0, 0
    end
    if ns.libraryLevel == "51+" then return 51, 255 end
    local low, high = string.match(ns.libraryLevel, "^(%d+)%-(%d+)$")
    return tonumber(low), tonumber(high)
end

function ns.SetLibraryLevel(value)
    ns.libraryLevel, ns.libraryPage = value, 1
    ns.ui.scroll:SetVerticalScroll(0)
    ns.Refresh()
end

function ns.ApplyLibrarySearch()
    ns.librarySearchGeneration = (ns.librarySearchGeneration or 0) + 1
    ns.librarySearch = ns.librarySearchDraft or ""
    ns.libraryPage = 1
    ns.ui.scroll:SetVerticalScroll(0)
    ns.Refresh()
end

function ns.QueueLibrarySearch(value)
    ns.librarySearchDraft = string.sub(value, 1, 100)
    ns.librarySearchGeneration = (ns.librarySearchGeneration or 0) + 1
    local generation = ns.librarySearchGeneration
    if C_Timer and type(C_Timer.After) == "function" then
        ns.After("timer:Catalogue", 0.4, function()
            if generation == ns.librarySearchGeneration and ns.filter == "library" then ns.ApplyLibrarySearch() end
        end)
    end
end

local libraryIndex, indexedCatalogue
function ns.LibraryItems()
    if indexedCatalogue ~= ns.catalogue then
        libraryIndex, indexedCatalogue = {}, ns.catalogue
        for id, quest in pairs(ns.catalogue and ns.catalogue.quests or {}) do
            local zone = ns.CatalogueZone(quest)
            local class = ns.ClassQuestLabel(id) or ""
            libraryIndex[#libraryIndex + 1] = {id = id, quest = quest, zone = zone,
                zoneKey = quest.mapID and ("map:" .. quest.mapID) or ("zone:" .. zone),
                search = string.lower(quest.title .. " " .. zone .. " " .. class)}
        end
        table.sort(libraryIndex, function(a, b)
            if (a.quest.level or 0) ~= (b.quest.level or 0) then return (a.quest.level or 0) < (b.quest.level or 0) end
            return a.id < b.id
        end)
    end
    local query = string.lower(ns.librarySearch or "")
    local quests, zones = {}, {}
    local low, high = ns.LibraryLevelRange()
    local classOnly = ns.filter == "classquests"
    for _, item in ipairs(libraryIndex) do
        local quest, zone, zoneKey = item.quest, item.zone, item.zoneKey
        local level = quest.level
        local identity = ns.CatalogueIdentityAllowed(item.id, ns.profile)
        local classCategoryAllowed = not classOnly or ns.CatalogueClassCategoryAllowed(item.id, ns.profile) == true
        if (classOnly and ns.IsClassQuest(item.id) and identity == true and classCategoryAllowed
            or not classOnly and identity ~= false)
            and (not low or (level and level >= low and level <= high)) then
          if classOnly then item.availableNow = ns.CatalogueAllowed(item.id, ns.profile, ns.self) == true end
          if query ~= "" then
            if string.find(item.search, query, 1, true) then quests[#quests + 1] = item end
          elseif classOnly then quests[#quests + 1] = item
          elseif ns.libraryZone == zoneKey then quests[#quests + 1] = item
          elseif not ns.libraryZone then
            local group = zones[zoneKey]
            if not group then group = {zoneKey = zoneKey, zone = zone, mapID = quest.mapID, count = 0, mapped = 0}; zones[zoneKey] = group end
            group.count = group.count + 1
            if quest.starts then group.mapped = group.mapped + 1 end
          end
        end
    end
    if classOnly then
        table.sort(quests, function(a, b)
            if a.availableNow ~= b.availableNow then return a.availableNow end
            if (a.quest.level or 0) ~= (b.quest.level or 0) then return (a.quest.level or 0) < (b.quest.level or 0) end
            return a.id < b.id
        end)
    end
    if not classOnly and not ns.libraryZone and query == "" then
        local result = {}
        for _, zone in pairs(zones) do result[#result + 1] = zone end
        table.sort(result, function(a, b)
            local current = ns.profile and ns.profile.mapID
            if (a.mapID == current) ~= (b.mapID == current) then return a.mapID == current end
            if a.mapped ~= b.mapped then return a.mapped > b.mapped end
            return a.zone < b.zone
        end)
        return result
    end
    return quests
end

function ns.LibraryPageItems()
    local all, page = ns.LibraryItems(), ns.libraryPage or 1
    local pages = math.max(1, math.ceil(#all / ns.LIBRARY_PAGE_SIZE))
    ns.libraryPage = math.max(1, math.min(page, pages))
    local result = {}
    for index = (ns.libraryPage - 1) * ns.LIBRARY_PAGE_SIZE + 1, math.min(#all, ns.libraryPage * ns.LIBRARY_PAGE_SIZE) do result[#result + 1] = all[index] end
    return result, #all, pages
end

function ns.OpenLibraryZone(key, mapID)
    ns.libraryZone, ns.libraryMapID = key, mapID
    ns.librarySearch, ns.librarySearchDraft, ns.libraryPage = "", "", 1
    ns.librarySearchGeneration = (ns.librarySearchGeneration or 0) + 1
    if ns.ui.librarySearch then ns.ui.librarySearch:SetText("") end
    ns.SetFilter("library")
    ns.ScheduleSync()
end

local lastCatalogueMap
function ns.ResetCatalogueTraffic() lastCatalogueMap = nil end
function ns.SendCatalogueContext(force)
    local mapID = ns.libraryMapID or 0
    if (force or mapID ~= lastCatalogueMap) and ns.QueueMessage("1|Z|" .. mapID) then lastCatalogueMap = mapID end
end

function ns.ReceiveCatalogueMessage(message, sender)
    if string.sub(message, 1, 4) ~= "1|Z|" then return false end
    local mapID = tonumber(string.match(message, "^1|Z|(%d+)$"))
    if not ns.GuideInteger(mapID, 1000000) then return true, false, "invalid catalogue map" end
    local known = mapID == 0
    for _, quest in pairs(ns.catalogue and ns.catalogue.quests or {}) do if quest.mapID == mapID then known = true; break end end
    if not known then return true, false, "catalogue map not present" end
    ns.members[sender] = ns.members[sender] or {}
    ns.members[sender].catalogueMapID = mapID
    ns.ScheduleSync()
    return true, true
end

-- Reuse a single scrollable window, including when a long chain branches.
-- Following a link only inspects that quest. It never replaces a route.
local function createQuestDetails()
    local window = CreateFrame("Frame", "WowTogetherQuestDetails", UIParent, "BackdropTemplate")
    window:SetSize(570, 450)
    window:SetPoint("CENTER")
    window:SetClampedToScreen(true)
    window:SetFrameStrata("DIALOG")
    window:SetToplevel(true)
    window:EnableMouse(true)
    ns.UIPanel(window, ns.UIColors.background)
    ns.UIClose(window)
    window.title = ns.UILabel(window, "GameFontNormalLarge", 17)
    window.title:SetPoint("TOPLEFT", 20, -20)
    window.title:SetWidth(405)
    window.title:SetWordWrap(false)
    window.back = ns.UIButton(window, "Back", 78, function()
        if ns.RouteInCombat() then return end
        local id = table.remove(window.history)
        if id then ns.ShowQuestDetails(id, true) end
    end)
    window.back:SetPoint("TOPRIGHT", -52, -15)
    ns.UIDivider(window, -52)
    window.scroll = CreateFrame("ScrollFrame", nil, window, "UIPanelScrollFrameTemplate")
    window.scroll:SetPoint("TOPLEFT", 20, -65)
    window.scroll:SetPoint("BOTTOMRIGHT", -40, 20)
    window.content = CreateFrame("Frame", nil, window.scroll)
    window.content:SetSize(505, 365)
    window.scroll:SetScrollChild(window.content)
    window.links = {}
    window.nextStep = ns.UILabel(window.content, nil, 13, ns.UIColors.gold)
    window.nextStep:SetPoint("TOPLEFT")
    window.nextStep:SetWidth(500)
    window.nextStep:SetWordWrap(true)
    window.body = window.content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    window.body:SetWidth(500)
    window.body:SetJustifyH("LEFT")
    window.body:SetJustifyV("TOP")
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "WowTogetherQuestDetails") end
    return window
end

local function chainLinks(window, id, query)
    local info = {}
    local lead = ns.QuestLeadIn(id, nil, info, query)
    if ns.QuestieFillStart and not ns.active[id] and ns.Completed(id, query) ~= true then
        ns.QuestieFillStart(id)
        for _, parent in ipairs(lead) do if not ns.active[parent] then ns.QuestieFillStart(parent) end end
    end
    local nextID, action = ns.QuestChainNext(id, lead, query)
    local heading = nextID ~= id and ns.QuestTitle(nextID) .. "  •  " or ""
    window.nextStep:SetText(heading .. action)
    local used, y = 0, window.nextStep:GetStringHeight() + 14
    local function link(target, prefix)
        used = used + 1
        local row = window.links[used]
        if not row then
            row = ns.UIButton(window.content, "", 500, function()
                if ns.RouteInCombat() then return end
                window.history[#window.history + 1] = window.questID
                ns.ShowQuestDetails(row.target, true)
            end)
            row:SetHeight(26)
            row.caption:ClearAllPoints()
            row.caption:SetPoint("LEFT", 10, 0)
            row.caption:SetWidth(480)
            row.caption:SetWordWrap(false)
            row.caption:SetJustifyH("LEFT")
            window.links[used] = row
        end
        local quest = ns.CatalogueQuest(target)
        local level = quest and quest.level
        local state = ns.active[target] and ((ns.readyToTurnIn[target] or ns.QuestProgressReady(ns.self, target))
            and "Turn in" or "In your log") or level and ("Lv " .. level)
        row.target = target
        ns.UIButtonTone(row, target == nextID)
        row.caption:SetText(prefix .. ns.QuestTitle(target) .. (state and "  •  " .. state or ""))
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:Show()
        y = y + 29
    end
    for index, previous in ipairs(lead) do
        local prefix = previous == nextID and "Next" or "Before"
        if info[previous] then prefix = prefix .. " (one of " .. info[previous] .. ")" end
        link(previous, prefix .. "  " .. index .. "/" .. #lead .. "   ")
    end
    for _, child in ipairs(ns.QuestChainFollowers(id, query)) do link(child, "Follow-up   ") end
    for i = used + 1, #window.links do window.links[i]:Hide() end
    window.body:ClearAllPoints()
    window.body:SetPoint("TOPLEFT", 0, -y)
    return y, info.truncated
end

local function drawQuestDetails(window, id)
    local quest = ns.CatalogueQuest(id)
    window.questID = id
    window.back:SetShown(#window.history > 0)
    window.title:SetText(ns.QuestTitle(id))
    local query, lines = ns.NewQuestQuery(), {}
    local y, truncated = chainLinks(window, id, query)
    if truncated then lines[#lines + 1] = "Open a previous quest to see more of the chain." end
    if quest then
        local tip
        if ns.active[id] then
            if not ns.readyToTurnIn[id] then tip = ns.QuestObjectiveNote(id) end
        elseif ns.Completed(id, query) ~= true then
            tip = ns.QuestClosingWarning(id)
        end
        if tip then lines[#lines + 1] = tip end
        lines[#lines + 1] = ns.CatalogueZone(quest) .. " • Quest level " .. (quest.level or "unknown")
        lines[#lines + 1] = "Minimum level " .. (quest.minLevel or "unknown") .. " • " .. (quest.side or "Faction unknown")
        if ns.ClassQuestLabel(id) then lines[#lines + 1] = ns.ClassQuestLabel(id) end
        if ns.IsRepeatableQuest(id) then lines[#lines + 1] = "Repeatable quest. Automatic leveling guides leave this out." end
        if quest.xp then lines[#lines + 1] = quest.xp .. " base quest XP. The actual reward varies by player level." end
        local low, high = ns.PreferredQuestLevels()
        if low then
            local _, reason = ns.LevelingValue(id, query)
            lines[#lines + 1] = "Preferred quest levels " .. low .. "–" .. high .. "."
            if reason then lines[#lines + 1] = reason end
        end
        for _, item in ipairs(quest.requiredItems or {}) do
            local known = not item.quantityUnknown and ns.GuideInteger(item.quantity) and item.quantity > 0
            local name = ns.SafeTitle(item.name) or (item.itemID and "item " .. item.itemID) or "the required item"
            lines[#lines + 1] = "Bring " .. (known and item.quantity .. " × " or "") .. name
                .. (known and "" or " • Check the quantity in your quest log.")
                .. (item.buyable and " • Check vendor stock." or "")
        end
        if quest.ends and quest.ends[1] and quest.ends[1].name then lines[#lines + 1] = "Return to " .. quest.ends[1].name end
        if quest.objectiveAlternatives then lines[#lines + 1] = "The guide chooses one of several locations per objective." end
        if quest.objectiveLocationsIncomplete then lines[#lines + 1] = "Some objective locations are missing. Check the quest tracker for markers." end
        if quest.prerequisiteSource then lines[#lines + 1] = quest.prerequisiteSource end
        if not ns.active[id] and not (quest.starts and quest.starts[1]) and not ns.NPCPickupPoint(id)
            and not ns.QuestStartNote(id) and not ns.QuestItemDungeon(id) then
            lines[#lines + 1] = "The source has no quest-giver coordinates for this quest. A map marker or an NPC encounter can add a destination."
        end
    else
        lines[#lines + 1] = "This quest is missing from the catalogue. Check the quest log for details."
    end
    window.body:SetText(table.concat(lines, "\n\n"))
    window.content:SetHeight(math.max(365, y + window.body:GetStringHeight() + 12))
end

function ns.RefreshQuestDetails()
    local window = ns.questDetails
    if not window or not window:IsShown() then return end
    if ns.RouteInCombat() then window.refreshPending = true; return end
    window.refreshPending = nil
    -- Refresh in place. Do not steal focus or reset the scroll position.
    drawQuestDetails(window, window.questID)
end

function ns.ShowQuestDetails(id, navigating)
    if ns.RouteInCombat() then return false end
    local window = ns.questDetails or createQuestDetails()
    ns.questDetails = window
    if not navigating or not window.history then window.history = {} end
    drawQuestDetails(window, id)
    window.scroll:SetVerticalScroll(0)
    window:Show()
    window:Raise()
    return true
end
