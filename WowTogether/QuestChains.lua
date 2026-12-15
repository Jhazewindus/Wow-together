local addonName, ns = ...

-- A personal view of the remaining chain. The details window, instance
-- preview and dungeon guide must pick the same branch. A candidate from an
-- unverified source is never promoted to a prerequisite here.
local function chooseBranch(ids, query)
    for _, id in ipairs(ids) do
        if not ns.CataloguePrerequisiteImpossible(id) and ns.Completed(id, query) == true then return end
    end
    local best, bestRank, bestDistance, bestLevel
    local origin = ns.profile and ns.PlayerPoint(ns.profile.mapID)
    for _, id in ipairs(ids) do
        local quest, active = ns.CatalogueQuest(id), ns.active[id]
        if quest and not ns.GuideQuestSkipped(id) and (active or
            not ns.IsRetiredQuest(id) and ns.CatalogueIdentityAllowed(id, ns.profile) == true
            and ns.CatalogueClassCategoryAllowed(id, ns.profile) ~= false
            and not ns.CatalogueAlternativeTaken(id, ns.self, query)
            and ns.PickupOfferEvidence(ns.self, id) ~= false) then
            local point = ns.NPCPickupPoint(id) or quest.starts and quest.starts[1]
            local mapped = ns.ValidTravelPoint(point)
            local rank = active and (ns.readyToTurnIn[id] and 0 or 1)
                or (quest.minLevel or 0) > (ns.profile.level or 0) and 5
                or (mapped and ns.CatalogueAllowed(id, ns.profile, ns.self, query) == true and 2 or mapped and 3 or 4)
            local distance = origin and mapped and ns.TravelPointDistance(origin, point) or math.huge
            local level = quest.level or 0
            if not best or rank < bestRank or rank == bestRank and
                (distance < bestDistance or distance == bestDistance and
                    (level < bestLevel or level == bestLevel and id < best)) then
                best, bestRank, bestDistance, bestLevel = id, rank, distance, level
            end
        end
    end
    return best
end

function ns.QuestChainParents(id, query)
    local quest, parents, seen = ns.CatalogueQuest(id), {}, {}
    if not quest or ns.active[id] or ns.Completed(id, query) == true
        or ns.PickupOfferEvidence(ns.self, id) == true and ns.CatalogueAllowed(id, ns.profile, ns.self, query) == true then
        return parents
    end
    local function add(previous)
        if ns.GuideInteger(previous) and previous > 0 and previous ~= id and not seen[previous]
            and not ns.CataloguePrerequisiteImpossible(previous)
            and (ns.active[previous] or ns.Completed(previous, query) ~= true) then
            parents[#parents + 1], seen[previous] = previous, true
        end
    end
    add(quest.previousQuest)
    for _, previous in ipairs(quest.prerequisiteAll or {}) do add(previous) end
    for _, previous in ipairs(ns.LearnedPrerequisiteIDs(id)) do add(previous) end
    if quest.prerequisiteAny and #quest.prerequisiteAny > 0 then
        -- A hand-in already required by this very quest also satisfies
        -- its one-of group. Don't send the player for a second variant.
        for _, previous in ipairs(quest.prerequisiteAny) do
            if seen[previous] then return parents end
        end
        local chosen = chooseBranch(quest.prerequisiteAny, query)
        if chosen then
            add(chosen)
            if #quest.prerequisiteAny > 1 then return parents, chosen, #quest.prerequisiteAny end
        end
    end
    return parents
end

-- Postorder keeps every required hand-in before its child, including a
-- second branch when the first is finished. Shared steps appear only once.
function ns.QuestLeadIn(id, limit, info, query)
    query = query or ns.NewQuestQuery()
    local list, seen = {}, {}
    limit = limit or 64
    local function visit(current, depth)
        if seen[current] then return end
        if depth > 24 or #list >= limit then
            if info then info.truncated = true end
            return
        end
        seen[current] = true
        local parents, chosen, count = ns.QuestChainParents(current, query)
        if chosen and info then info[chosen] = count end
        for _, parent in ipairs(parents) do visit(parent, depth + 1) end
        if current ~= id and #list < limit then list[#list + 1] = current end
    end
    visit(id, 0)
    return list
end

local function place(point)
    if not point then return end
    local name, zone = ns.SafeTitle(point.name), point.mapID and ns.MapName(point.mapID)
    if name and zone then return name .. ", " .. zone end
    return name or zone
end

-- A prerequisite can be in progress even while its child has no offer.
-- Use the current objective or return destination in place of its giver.
function ns.QuestChainAction(id, query)
    local quest = ns.CatalogueQuest(id)
    if not quest then return "Check the quest log for this step.", false end
    if ns.GuideQuestSkipped(id) then return "Skipped. Restore it in guide settings to continue.", false end
    if ns.active[id] then
        if ns.readyToTurnIn[id] or ns.QuestProgressReady(ns.self, id) then
            local stop = ns.RouteStop(ns.CatalogueRecord(id), ns.self)
            local finish = quest.ends and quest.ends[1]
            local destination = stop and stop.kind == "t" and place({
                name = ns.SafeTitle(stop.targetName) or ns.SafeTitle(stop.npcName)
                    or finish and stop.mapID == finish.mapID and finish.name,
                mapID = stop.mapID}) or place(finish)
            return destination and "Turn in to " .. destination or "Check your quest log for the hand-in.", true
        end
        local progress = ns.ProgressForMember(ns.self, id)
        for _, objective in ipairs(progress and progress.objectives or {}) do
            local text = ns.SafeTitle(objective.text)
            if text and not ns.ObjectiveFinished(objective) then return text, true end
        end
        return "Finish the objectives in your quest log.", true
    end
    if ns.Completed(id, query) then return "Done", false end
    local allowed, reason, code = ns.CataloguePickupCheck(id, ns.profile, ns.self, query)
    if code == "minimum-level" then return "Reach level " .. quest.minLevel .. " to start.", false end
    if allowed ~= true then return reason or "Check with the quest giver.", false end
    local start = ns.NPCPickupPoint(id) or quest.starts and quest.starts[1]
    if ns.ValidTravelPoint(start) then
        local where = place(start)
        if start.action == "start-item" then
            return ns.GuideStepAction(ns.PublishedGuideStop(ns.CatalogueRecord(id), start, "a")), true
        end
        if start.entityType == "object" then return "Interact with " .. (where or "the quest object"), true end
        return where and "Pick up from " .. where or "Go to the quest marker.", true
    end
    local group, item = ns.QuestItemDungeon(id)
    if group then
        if (ns.ItemOwned(item.itemID) or 0) > 0 then return "Use " .. item.item .. " in your bags.", false end
        local routeable = ns.DungeonEntryKey() ~= group.key and ns.ValidTravelPoint(ns.DungeonEntrance(group))
        return "Loot " .. item.item .. " from " .. item.source .. " in " .. group.name, routeable, group
    end
    return ns.QuestStartNote(id) or ns.QuestStartGapReason(id) or "Check with the quest giver.", false
end

-- Pick the first actionable branch. A level gate on one branch does not
-- prevent doing a different required branch today.
function ns.QuestChainNext(id, lead, query)
    local active
    for _, previous in ipairs(lead) do
        if ns.active[previous] and not ns.GuideQuestSkipped(previous) then
            active = active or previous
            if ns.readyToTurnIn[previous] or ns.QuestProgressReady(ns.self, previous) then
                active = previous
                break
            end
        end
    end
    if active then return active, ns.QuestChainAction(active, query) end
    local first
    for _, previous in ipairs(lead) do
        local action, available, dungeon = ns.QuestChainAction(previous, query)
        if available then return previous, action, true, dungeon end
        first = first or action
    end
    if lead[1] then return lead[1], first, false end
    return id, ns.QuestChainAction(id, query)
end

-- A series entry can point to related work without proving that this
-- hand-in unlocks it. Only list known, relevant follow-ups.
function ns.QuestChainFollowers(id, query)
    local ids, seen = {}, {}
    local function add(child)
        if child ~= id and not seen[child] and ns.CatalogueQuest(child) and not ns.IsRetiredQuest(child)
            and (ns.active[child] or ns.Completed(child, query) ~= true
                and ns.CatalogueIdentityAllowed(child, ns.profile) == true
                and ns.CatalogueClassCategoryAllowed(child, ns.profile) ~= false
                and not ns.CatalogueAlternativeTaken(child, ns.self, query)) then
            ids[#ids + 1], seen[child] = child, true
        end
    end
    for child in pairs(ns.CatalogueFollowers(id)) do add(child) end
    for _, child in ipairs(ns.LearnedFollowers(id, ns.self)) do add(child) end
    table.sort(ids)
    return ids
end
