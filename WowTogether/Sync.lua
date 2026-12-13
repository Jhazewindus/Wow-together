local addonName, ns = ...

local PREFIX = "WowTogetherV1"
local queue, pumping, pending = {}, false, false
local revision = 0
local announced = false
local lastSnapshot, lastCompletion, lastRoster, lastOffers
local lastHelloHash
local lastActiveRevision
local retryCount, sendDelay = 0, 1
local byteBudget, byteTokens, tokenTime, lastSendTime = 600, 2000, nil, nil
local budgetRecoveryAt, logicalClock, lastSentLane, lastBackgroundTime = nil, 0, nil, nil
local roster = {}
local identities = {}
local labels = {}
local assemblies = {}
local repairs = {}
local pump, transportGeneration, prefixReady = nil, 0, false
local receiveRegistered = false
local MAX_PARTS = 64
ns.syncStats = {sendAttempts = 0, received = 0, accepted = 0, snapshots = 0, titles = 0, ignored = 0, throttled = 0, retries = 0, failures = 0, coalesced = 0, repairs = 0, trace = {}}

-- Transport/roster callbacks keep guide progress current, but only render the
-- dashboard when it is visible. A hidden guide browser still holds a full
-- catalogue and must not be rebuilt for every outgoing or incoming packet.

function ns.ResultText(value, enumName)
    if not ns.Public(value) then return "restricted" end
    local label = tostring(value)
    local values = Enum and Enum[enumName]
    if type(values) == "table" then
        for key, code in pairs(values) do
            if ns.Public(code) and code == value then return key .. " (" .. label .. ")" end
        end
    end
    return label
end

local function trace(message)
    local history = ns.syncStats.trace
    history[#history + 1] = message
    if #history > 12 then table.remove(history, 1) end
end

local function ignored(reason)
    ns.syncStats.ignored = ns.syncStats.ignored + 1
    trace("Ignored: " .. reason)
end
local function canonical(name, realm)
    if not ns.Public(name) or not ns.Public(realm) or type(name) ~= "string" then return nil end
    if not realm or realm == "" then realm = GetRealmName() end
    if not ns.Public(realm) or type(realm) ~= "string" then return nil end
    return name .. "-" .. string.gsub(realm, "%s", "")
end

function ns.MemberLabel(key)
    return labels[key] or key
end

function ns.UpdateRoster()
    roster = {}
    identities = {}
    labels = {}
    local function addUnit(unit)
        local first, second = UnitFullName(unit)
        local key = canonical(first, second)
        if not key then return nil end
        -- Keep both API values. On the reported Forever build the second value is
        -- a surname, while the message sender includes a separate transport realm.
        local fullCharacterName
        if second and second ~= "" then fullCharacterName = first .. " " .. second end
        identities[#identities + 1] = {unit = unit, key = key, characterName = fullCharacterName}
        labels[key] = fullCharacterName or key
        return key
    end
    ns.self = addUnit("player")
    local grouped = ns.ReadPublic(IsInGroup) == true and ns.ReadPublic(IsInRaid) ~= true
    if ns.PartyFeaturesEnabled() or ns.Option("partyMode") == "ask" and grouped then
        for index = 1, 4 do
            local key = addUnit("party" .. index)
            if key then roster[key] = true end
        end
    end
    for key in pairs(ns.members) do
        if not roster[key] then
            if ns.ResetPartyPlanPeer then ns.ResetPartyPlanPeer(key) end
            ns.members[key] = nil; assemblies[key] = nil; repairs[key] = nil
        end
    end
    for key in pairs(assemblies) do
        if not roster[key] then assemblies[key] = nil end
    end
    ns.partyNames = {}
    for key in pairs(roster) do ns.partyNames[#ns.partyNames + 1] = key end
    table.sort(ns.partyNames)
    if ns.PrunePartyRoutes then ns.PrunePartyRoutes() end
    local signature = (ns.self or "") .. "|" .. table.concat(ns.partyNames, "|")
    if lastRoster and lastRoster ~= signature then
        -- Old-party transfers must not be delivered into a newly formed party.
        transportGeneration = transportGeneration + 1
        pumping = false
        queue = {}
        retryCount = 0
        announced = false
        lastHelloHash = nil
        lastSnapshot, lastCompletion, lastOffers = nil, nil, nil
        if ns.ResetSyncStateTraffic then ns.ResetSyncStateTraffic() end
        if ns.ResetGuideTraffic then ns.ResetGuideTraffic() end
        if ns.ResetCatchupHistory then ns.ResetCatchupHistory() end
    end
    lastRoster = signature
    ns.Refresh(true)
end

local function resolveSender(sender)
    local characterName, realm = string.match(sender, "^(.+)%-(.+)$")
    local qualified = sender
    if characterName then
        -- Preserve spaces inside the character name; normalize only the realm.
        qualified = characterName .. "-" .. string.gsub(realm, "%s", "")
    else
        characterName = sender
        qualified = canonical(sender)
    end
    local function uniqueMatch(field, value)
        local match, count = nil, 0
        for _, identity in ipairs(identities) do
            if identity[field] and identity[field] == value then
                match = identity
                count = count + 1
            end
        end
        if count > 1 then return nil, "ambiguous party identity" end
        return match
    end
    -- Prefer full name/realm matches for clients that retain the traditional API.
    local match, reason = uniqueMatch("key", qualified)
    if reason then return nil, reason end
    if match then return match, "qualified name" end
    -- Forever surname fallback is an exact match of BOTH game-supplied name parts.
    -- Never use first-name-only matching or accept an unknown/ambiguous sender.
    match, reason = uniqueMatch("characterName", characterName)
    if reason then return nil, reason end
    if match then return match, "full character name" end
    return nil, "sender outside detected roster: " .. sender
end

local function normalParty()
    local raid, grouped = IsInRaid(), IsInGroup()
    return ns.Public(raid) and ns.Public(grouped) and not raid and grouped
end

local function inParty() return ns.PartyFeaturesEnabled() and normalParty() end

local function peerCapabilitiesKnown()
    if not ns.partyNames or #ns.partyNames == 0 then return false end
    for _, key in ipairs(ns.partyNames) do
        local member = ns.members[key]
        if not member or member.planSupport == nil then return false end
    end
    return true
end

local function sendPlanHello(onlyTarget)
    if not ns.QueueMessage then return end
    local hash = ns.SyncStateCatalogueHash and ns.SyncStateCatalogueHash() or "0"
    local revision = ns.SyncStateRevision and ns.SyncStateRevision() or 0
    local profile = ns.profile or {}
    local scope = ns.PartyPlanCurrentScope and ns.PartyPlanCurrentScope() or {}
    local scopeHash = ns.SyncStateScopeHash and ns.SyncStateScopeHash(scope) or "0"
    lastHelloHash = hash
    for _, target in ipairs(ns.partyNames or {}) do
        if not onlyTarget or target == onlyTarget then
            local peer = ns.SyncStatePeer and ns.SyncStatePeer(target)
            local acknowledged = peer and peer.receivedRev or 0
            -- Keep the 0.8.106 capability reply intact while adding the state
            -- revision fields understood by this protocol.
            ns.QueueMessage("2|H|" .. tostring(ns.VERSION or "0") .. "|1", "control")
            local message = table.concat({"2", "H", tostring(ns.VERSION or "0"), "1", hash, revision,
                acknowledged, profile.level or 0, profile.classID or 0, target, scopeHash}, "|")
            ns.QueueMessage(message, "control")
        end
    end
end

local function messagePriority(message)
    if string.match(message, "^1|[HVQ]|") or string.match(message, "^2|[HC]|") then return 1 end
    if string.match(message, "^1|[SPTGRZU]|") or string.match(message, "^2|S|") then return 2 end
    return 3
end

local function now()
    local value = ns.ReadPublic and ns.ReadPublic(GetTime)
    if type(value) == "number" then return value end
    return os.clock() + logicalClock
end

local function updateBudget()
    local current = now()
    if tokenTime then byteTokens = math.min(2000, byteTokens + math.max(0, current - tokenTime) * byteBudget) end
    tokenTime = current
    while budgetRecoveryAt and current >= budgetRecoveryAt and byteBudget < 600 do
        byteBudget = math.min(600, byteBudget * 1.25)
        budgetRecoveryAt = byteBudget >= 600 and nil or budgetRecoveryAt + 10
    end
end

local function enqueue(message, priority)
    local lanes = {control = 1, now = 2, background = 3}
    local lane = type(priority) == "number" and priority or lanes[priority]
    local entry = {message = message, priority = lane or messagePriority(message)}
    local index = #queue + 1
    while index > 1 and queue[index - 1].priority > entry.priority do
        queue[index] = queue[index - 1]
        index = index - 1
    end
    queue[index] = entry
end

function ns.RefreshSyncStatus()
    if not ns.ui or not ns.ui.status then return end
    local count = #queue
    if count > 0 then
        local background = 0
        for _, item in ipairs(queue) do if item.priority == 3 then background = background + 1 end end
        if queue[1].priority == 3 and background > 0 then
            ns.ui.status:SetText("Ready to plan (history syncing in background: " .. background .. " left)")
        else
            ns.ui.status:SetText(retryCount > 0 and "Delivery slowed; retrying" or ("Sending updates: " .. count .. " left"))
        end
    end
end

local function schedulePump(delay)
    local generation = transportGeneration
    if not ns.ReadPublic or not ns.ReadPublic(GetTime) then logicalClock = logicalClock + (delay or 0) end
    ns.After("timer:Sync", delay, function() if generation == transportGeneration then pump() end end)
end

pump = function()
    if #queue == 0 then pumping = false; ns.Refresh(true); return end
    if not inParty() then
        queue = {}
        retryCount = 0
        pumping = false
        lastSnapshot, lastCompletion, lastOffers = nil, nil, nil
        if ns.ResetSyncStateTraffic then ns.ResetSyncStateTraffic() end
        if ns.ResetGuideTraffic then ns.ResetGuideTraffic() end
        ns.Refresh(true)
        return
    end
    -- Use a byte token bucket and a four-message/second ceiling. Keep the head
    -- until accepted; dropping throttled snapshot parts loses the transfer.
    updateBudget()
    local entry, current = queue[1], now()
    if entry.priority == 3 and lastBackgroundTime and current - lastBackgroundTime < 2 then
        schedulePump(2 - (current - lastBackgroundTime)); return
    end
    local rateWait = lastSendTime and math.max(0, 0.25 - (current - lastSendTime)) or 0
    local byteWait = byteTokens >= #entry.message and 0 or (#entry.message - byteTokens) / byteBudget
    local wait = math.max(rateWait, byteWait)
    if wait > 0 then schedulePump(wait); return end
    local message = entry.message
    ns.syncStats.sendAttempts = ns.syncStats.sendAttempts + 1
    local result = C_ChatInfo.SendAddonMessage(PREFIX, message, "PARTY")
    ns.syncStats.lastSend = ns.ResultText(result, "SendAddonMessageResult")
    local values = Enum and Enum.SendAddonMessageResult
    local throttle = type(values) == "table" and values.AddonMessageThrottle
    local success = type(values) == "table" and values.Success
    local throttled = ns.Public(result) and ns.Public(throttle)
        and type(throttle) == "number" and result == throttle
    trace("Send " .. (string.sub(message, 1, 3) == "1|H" and "hello" or string.sub(message, 3, 3))
        .. ": " .. ns.syncStats.lastSend)
    if throttled then
        retryCount = retryCount + 1
        ns.syncStats.throttled = ns.syncStats.throttled + 1
        ns.syncStats.retries = ns.syncStats.retries + 1
        sendDelay = math.min(16, sendDelay * 2)
        byteBudget = math.max(75, byteBudget / 2)
        budgetRecoveryAt = now() + 30
        trace("Keep packet; retry in " .. sendDelay .. " seconds")
        ns.RefreshSyncStatus()
        schedulePump(sendDelay)
        return
    elseif ns.Public(result) and (result == true or result == nil
        or (ns.Public(success) and type(success) == "number" and result == success)) then
        table.remove(queue, 1)
        byteTokens = math.max(0, byteTokens - #message)
        lastSendTime = current
        if entry.priority == 3 then lastBackgroundTime = current end
        retryCount = 0
        sendDelay = 1
    else
        -- A failed snapshot invalidates its dependent title transfer as well.
        ns.syncStats.failures = ns.syncStats.failures + 1
        if throttled then ns.syncStats.throttled = ns.syncStats.throttled + 1 end
        trace("Transfer stopped after send failure; manual sync can retry")
        ns.status = "Delivery failed. Check Diagnostics, then retry Sync."
        queue = {}
        retryCount = 0
        pumping = false
        lastSnapshot, lastCompletion, lastOffers = nil, nil, nil
        if ns.ResetSyncStateTraffic then ns.ResetSyncStateTraffic() end
        if ns.ResetGuideTraffic then ns.ResetGuideTraffic() end
        ns.Refresh(true)
        return
    end
    local nextEntry = queue[1]
    if not nextEntry or nextEntry.priority ~= entry.priority then
        lastSentLane = entry.priority
        ns.Refresh(true)
    else
        ns.RefreshSyncStatus()
    end
    if not nextEntry then pumping = false; return end
    updateBudget()
    local currentTime = now()
    local nextWait = math.max(0.25 - (currentTime - (lastSendTime or currentTime)),
        byteTokens >= #nextEntry.message and 0 or (#nextEntry.message - byteTokens) / byteBudget)
    schedulePump(nextWait)
end

function ns.TransportState()
    return {queued = #queue, retrying = retryCount > 0, failures = ns.syncStats.failures,
        budget = math.floor(byteBudget), bytes = math.floor(byteTokens)}
end

function ns.ActiveSnapshotRevision() return lastActiveRevision end

function ns.QueueMessage(message, priority)
    if not ns.syncReady or not inParty() or type(message) ~= "string" or #message > 255 or #queue >= 256 then return false end
    enqueue(message, priority)
    if not pumping then pumping = true; schedulePump(0) end
    return true
end

function ns.QueueMessages(messages, priority)
    if not ns.syncReady or not inParty() or type(messages) ~= "table" or #messages == 0
        or #queue + #messages > 256 then return false end
    for _, message in ipairs(messages) do
        if type(message) ~= "string" or #message > 255 then return false end
    end
    for _, message in ipairs(messages) do enqueue(message, priority) end
    if not pumping then pumping = true; schedulePump(0) end
    return true
end

local function fingerprint(ids, titles)
    local keys, parts = {}, {}
    for id in pairs(ids) do keys[#keys + 1] = id end
    table.sort(keys)
    for _, id in ipairs(keys) do
        local title = titles and titles[id] or ""
        parts[#parts + 1] = id .. ":" .. #title .. ":" .. title
    end
    return table.concat(parts, ",")
end

local function send(kind, ids, sharedRevision)
    if not ns.syncReady or not inParty() then return end
    local sorted = {}
    for id in pairs(ids) do sorted[#sorted + 1] = id end
    table.sort(sorted)
    local total = math.max(1, math.ceil(#sorted / 18))
    if total > MAX_PARTS or #queue + total > 256 then
        ns.status = "Sync limit reached; try again after the current transfer."
        ns.Refresh(true)
        return
    end
    local transferRevision = sharedRevision
    if not transferRevision then revision = revision + 1; transferRevision = revision end
    for part = 1, total do
        local chunk = {}
        for i = (part - 1) * 18 + 1, math.min(part * 18, #sorted) do chunk[#chunk + 1] = tostring(sorted[i]) end
        enqueue("1|" .. kind .. "|" .. transferRevision .. "|" .. part .. "|" .. total .. "|" .. table.concat(chunk, ","))
    end
    if not pumping then pumping = true; ns.After("timer:Sync", 0, pump) end
    return transferRevision
end

function ns.SendActiveSnapshot(force)
    local signature = fingerprint(ns.active or {}, ns.localTitles)
    if not force and signature == lastSnapshot then
        ns.syncStats.coalesced = ns.syncStats.coalesced + 1
        return lastActiveRevision
    end
    local activeRevision = send("S", ns.active or {})
    if not activeRevision then return end
    lastActiveRevision = activeRevision
    lastSnapshot = signature
    local ids = {}
    for id in pairs(ns.localTitles or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    if #queue + #ids > 256 then
        ns.status = "Quest IDs sent; title queue limit reached. Retry after the current transfer."
        lastSnapshot = nil
        return
    end
    for _, id in ipairs(ids) do
        if not (ns.CatalogueQuest and ns.CatalogueQuest(id)) then
            enqueue("1|T|" .. activeRevision .. "|" .. id .. "|" .. ns.localTitles[id])
        end
    end
    if not pumping and #queue > 0 then pumping = true; ns.After("timer:Sync", 0, pump) end
end

function ns.SendCompletion(force, forceFallback)
    local useFallback = forceFallback == true
    local catalogue = ns.catalogue
    local catalogueQuests = type(catalogue) == "table" and rawget(catalogue, "quests")
    local catalogueReady = type(catalogueQuests) == "table" and not getmetatable(catalogue)
        or type(catalogueQuests) == "table" and ns.optionalDataState
            and ns.optionalDataState.WowTogether_QuestData == "loaded"
    if not catalogueReady or not next(catalogueQuests) then
        useFallback = true
    end
    for _, key in ipairs(ns.partyNames or {}) do
        local member = ns.members[key]
        if member and (member.planSupport == false
            or member.planSupport == true and (not member.stateHashFromPeer or member.catalogueMismatch)) then
            useFallback = true; break
        end
    end
    if not useFallback then return end
    local completed, checked = {}, {}
    local scope = {}
    local ordered = ns.PartyPlanCurrentScope and ns.PartyPlanCurrentScope() or {}
    for index = 1, math.min(#ordered, 512) do scope[ordered[index]] = true end
    if not next(scope) then
        for id in pairs(ns.partyRouteHistoryScope or {}) do scope[id] = true end
    end
    if not next(scope) and ns.CatalogueScopeIDs then
        local currentView = ns.CatalogueScopeIDs()
        local count = 0
        for id in pairs(currentView or {}) do
            if count >= 512 then break end
            scope[id], count = true, count + 1
        end
    end
    for id in pairs(scope) do
        local result = ns.Completed(id)
        if result ~= nil then checked[id] = true end
        if result == true then completed[id] = true end
    end
    if not next(scope) and not catalogueReady and ns.QuestIDs then
        for _, id in ipairs(ns.QuestIDs()) do
            local result = ns.Completed(id)
            if result ~= nil then checked[id] = true end
            if result == true then completed[id] = true end
        end
    end
    local signature = (lastActiveRevision or 0) .. "|" .. fingerprint(completed) .. "|" .. fingerprint(checked)
    if not force and signature == lastCompletion then
        ns.syncStats.coalesced = ns.syncStats.coalesced + 1
        return
    end
    local historyRevision = send("C", completed)
    -- Both halves use the same revision: absence from a completed list alone is
    -- never interpreted as proof that an ID was actually checked.
    if historyRevision and send("K", checked, historyRevision) then lastCompletion = signature end
end

function ns.SendOffers(force)
    if not ns.offerReady then return end
    local signature = (lastActiveRevision or 0) .. "|" .. fingerprint(ns.offered or {})
    if not force and signature == lastOffers then return end
    if send("O", ns.offered or {}) then lastOffers = signature end
end

function ns.SyncNow(force)
    if force and ns.ResetCatchupRequests then ns.ResetCatchupRequests() end
    if force == nil then force = true end
    if not ns.db then return end
    trace("Manual/event sync requested")
    ns.UpdateRoster()
    if not ns.ReadQuests() then ns.Refresh(not force); return end
    if ns.ReadGuide then ns.ReadGuide() end
    if not ns.PartyFeaturesEnabled() then ns.status = "Solo leveling mode. Party features are disabled."
    elseif not ns.syncReady then ns.status = "Party messaging unavailable. Run /wt probe."
    elseif not inParty() then announced = false; ns.status = "Local quest view ready. Join a party (raids unsupported)."
    else
        if force and #queue > 0 then
            ns.status = "Quest updates are already being sent."
            ns.Refresh(not force)
            return
        end
        ns.status = "Quest progress queued for your party."
        if not announced then
            announced = true
            enqueue("1|H", 1)
            sendPlanHello()
        elseif ns.SyncStateCatalogueHash and ns.SyncStateCatalogueHash()
            and ns.SyncStateCatalogueHash() ~= lastHelloHash then
            sendPlanHello()
        end
        if ns.SendPartyPlanDigest and peerCapabilitiesKnown() then ns.SendPartyPlanDigest(force) end
        ns.SendActiveSnapshot(force)
        if ns.SendProgress then ns.SendProgress(force, lastActiveRevision) end
        if ns.SyncStateSendCurrent then ns.SyncStateSendCurrent() end
        ns.SendCompletion(force)
        ns.SendOffers(force)
        if ns.SendGuideContext then ns.SendGuideContext(force) end
        if ns.SendRouteLocations then ns.SendRouteLocations(force, lastActiveRevision) end
        if ns.SendCatalogueContext then ns.SendCatalogueContext(force) end
    end
    ns.Refresh(not force)
end

function ns.ScheduleSync(localReady)
    if not localReady then ns.ScheduleGuideProgress() end
    -- Solo guide updates have their own short event batch; the slower timer is
    -- for party traffic only and must not hold back personal guide progression.
    if not ns.syncReady or not inParty() then return end
    if not ns.db or pending or not C_Timer or type(C_Timer.After) ~= "function" then return end
    pending = true
    ns.After("timer:Sync", 2, function() pending = false; ns.SyncNow(false) end)
end

local function replySnapshot(forceLegacy)
    if not ns.ReadQuests() then return end
    if ns.ReadGuide then ns.ReadGuide() end
    sendPlanHello()
    if ns.SendPartyPlanDigest and peerCapabilitiesKnown() then ns.SendPartyPlanDigest(true) end
    ns.SendActiveSnapshot(true)
    if ns.SendProgress then ns.SendProgress(true, lastActiveRevision) end
    if ns.SyncStateSendCurrent then ns.SyncStateSendCurrent() end
    ns.SendCompletion(true, forceLegacy)
    ns.SendOffers(true)
    if ns.SendGuideContext then ns.SendGuideContext(true) end
    if ns.SendRouteLocations then ns.SendRouteLocations(true, lastActiveRevision) end
    if ns.SendCatalogueContext then ns.SendCatalogueContext(true) end
end

local function repairPeer(sender)
    local member = ns.members[sender]
    if not member or (member.active and not member.syncPending) or repairs[sender] then return end
    local state = {attempts = 0}
    repairs[sender] = state
    local function request()
        if repairs[sender] ~= state or not roster[sender] or not inParty() then return end
        local current = ns.members[sender]
        if current and current.active and not current.syncPending then repairs[sender] = nil; return end
        if state.attempts >= 3 then return end
        state.attempts = state.attempts + 1
        if ns.QueueMessage("1|Q|" .. sender) then
            ns.syncStats.repairs = ns.syncStats.repairs + 1
            trace("Requested missing active snapshot from " .. ns.MemberLabel(sender))
        end
        ns.After("timer:Sync", 12, request)
    end
    ns.After("timer:Sync", 4, request)
end

function ns.Receive(prefix, message, channel, sender)
    local passiveHello = not ns.PartyFeaturesEnabled() and ns.Option("partyMode") == "ask" and normalParty()
    if not ns.PartyFeaturesEnabled() and not passiveHello then return end
    if not ns.Public(prefix) then return end
    if prefix ~= PREFIX then return end
    ns.syncStats.received = ns.syncStats.received + 1
    if not ns.Public(message) or not ns.Public(channel) or not ns.Public(sender) then
        ignored("restricted message, channel, or sender"); return
    end
    if channel ~= "PARTY" then ignored("channel " .. tostring(channel)); return end
    if type(message) ~= "string" or type(sender) ~= "string" or #message > 255 then
        ignored("invalid envelope"); return
    end
    if not (passiveHello or inParty()) then ignored("not in a normal party"); return end
    local identity, matchReason = resolveSender(sender)
    if not identity then ignored(matchReason); return end
    if identity.unit == "player" then ignored("self echo (" .. matchReason .. ")"); return end
    local transportSender = sender
    sender = identity.key
    if not roster[sender] then ignored("sender left roster"); return end
    trace("Receive from " .. transportSender .. "; matched " .. matchReason)
    if passiveHello then
        local peerVersion, peerSupport, peerHash, peerRevision, acknowledged, peerLevel, peerClass, target, peerScope =
            string.match(message, "^2|H|([^|]+)|([01])|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([^|]+)|(%d+)$")
        if not peerVersion then peerVersion, peerSupport = string.match(message, "^2|H|(%d+%.%d+%.%d+)|([01])$") end
        if message ~= "1|H" and not peerVersion then ignored("party mode disabled; ignored non-hello packet"); return end
        if target and target ~= ns.self then return end
        local member = ns.members[sender] or {}; ns.members[sender] = member
        member.version, member.planSupport = peerVersion, peerSupport == "1"
        if peerHash and ns.SyncStatePeerHello then
            ns.SyncStatePeerHello(sender, peerHash, tonumber(peerRevision), tonumber(acknowledged), tonumber(peerLevel), tonumber(peerClass), peerScope)
        end
        ns.syncStats.accepted = ns.syncStats.accepted + 1
        trace("Received peer hello while Ask mode is waiting for consent")
        ns.Refresh(true)
        return
    end
    local planVersion, planSupport, peerHash, peerRevision, acknowledged, peerLevel, peerClass, target, peerScope =
        string.match(message, "^2|H|([^|]+)|([01])|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([^|]+)|(%d+)$")
    if not planVersion then planVersion, planSupport = string.match(message, "^2|H|(%d+%.%d+%.%d+)|([01])$") end
    if planVersion then
        if target and target ~= ns.self then return end
        local member = ns.members[sender] or {}
        ns.members[sender] = member
        member.version, member.planSupport = planVersion, planSupport == "1"
        if peerHash and ns.SyncStatePeerHello then
            ns.SyncStatePeerHello(sender, peerHash, tonumber(peerRevision), tonumber(acknowledged), tonumber(peerLevel), tonumber(peerClass), peerScope)
            if ns.SyncStateSendPeer then ns.SyncStateSendPeer(sender) end
            if ns.SendPartyPlanDigest then ns.SendPartyPlanDigest(true) end
            if member.catalogueMismatch and ns.SendCompletion then ns.SendCompletion(true) end
        elseif ns.SendCompletion then
            ns.After("timer:Sync", 3, function()
                if ns.members[sender] == member and not member.stateHashFromPeer then
                    if member.planSupport == nil then member.planSupport = false end
                    if ns.SendCompletion then ns.SendCompletion(true) end
                    if ns.SendPartyPlanDigest then ns.SendPartyPlanDigest(true) end
                end
            end)
        end
        ns.syncStats.accepted = ns.syncStats.accepted + 1
        ns.Refresh(true)
        return
    end
    local moduleHandled, moduleAccepted, moduleReason = ns.FirstHook("syncReceive", message, sender)
    if moduleHandled then
        if moduleAccepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(moduleReason or "module handler rejected packet") end
        return
    end
    if ns.ReceiveSyncStateMessage then
        local handled, accepted, reason, completed = ns.ReceiveSyncStateMessage(message, sender)
        if handled then
            if accepted then
                ns.syncStats.accepted = ns.syncStats.accepted + 1
                if completed or string.sub(message, 1, 4) == "1|U|" then sendPlanHello(sender) end
                ns.Refresh(true)
            else ignored(reason or "invalid quest state packet") end
            return
        end
    end
    if ns.ReceivePartyPlanMessage then
        local handled, accepted, reason = ns.ReceivePartyPlanMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            return
        end
    end
    if message == "1|H" then
        ns.syncStats.accepted = ns.syncStats.accepted + 1
        trace("Accepted hello; await refreshed peer snapshot")
        assemblies[sender] = nil
        if ns.ResetPartyRoutePeer then ns.ResetPartyRoutePeer(sender) end
        if ns.ResetTrailSharing then ns.ResetTrailSharing() end
        if ns.ResetPartyPlanPeer then ns.ResetPartyPlanPeer(sender) end
        local member = ns.members[sender] or {}
        ns.members[sender] = member
        member.version, member.partyPlan = nil, nil
        member.partyPlanScope = nil
        member.syncPending, member.activeRevision = true, nil
        member.completionRevision, member.historyRevision, member.routeLocations = nil, nil, nil
        member.progress, member.progressTransfers = nil, nil
        member.offered, member.offerRevision = nil, nil
        repairs[sender] = nil
        replySnapshot()
        ns.After("timer:Sync", 3, function()
            if ns.members[sender] == member and not member.stateHashFromPeer then
                if member.planSupport == nil then member.planSupport = false end
                ns.SendCompletion(true)
                if ns.SendPartyPlanDigest then ns.SendPartyPlanDigest(true) end
            end
        end)
        repairPeer(sender)
        ns.Refresh(true)
        return
    end
    if string.sub(message, 1, 4) == "1|Q|" then
        local target = string.sub(message, 5)
        if target == ns.self then
            ns.syncStats.accepted = ns.syncStats.accepted + 1
            local member = ns.members[sender]
            local legacy = not member or not member.stateHashFromPeer or member.catalogueMismatch
            replySnapshot(legacy)
        end
        return
    end
    if ns.ReceiveCatchupHistory then
        local handled, accepted, reason = ns.ReceiveCatchupHistory(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            ns.Refresh(true); return
        end
    end
    if ns.ReceiveCatalogueMessage then
        local handled, accepted, reason = ns.ReceiveCatalogueMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            ns.Refresh(true)
            return
        end
    end
    if ns.ReceiveTrailMessage then
        local handled, accepted, reason = ns.ReceiveTrailMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            return
        end
    end
    if ns.ReceiveObjectiveMessage then
        local handled, accepted, reason = ns.ReceiveObjectiveMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            if accepted then ns.ScheduleRefresh(true) end
            return
        end
    end
    if ns.ReceivePartyRouteMessage then
        local handled, accepted, reason = ns.ReceivePartyRouteMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            ns.Refresh(true); return
        end
    end
    if ns.ReceiveRouteMessage then
        local handled, accepted, reason = ns.ReceiveRouteMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            ns.Refresh(true)
            return
        end
    end
    if ns.ReceiveProgressMessage then
        local handled, accepted, reason = ns.ReceiveProgressMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1 else ignored(reason) end
            ns.Refresh(true)
            return
        end
    end
    if ns.ReceiveGuideMessage then
        local handled, accepted, reason = ns.ReceiveGuideMessage(message, sender)
        if handled then
            if accepted then ns.syncStats.accepted = ns.syncStats.accepted + 1; ns.Refresh(true)
            else ignored(reason or "invalid guide metadata") end
            return
        end
    end
    local titleRev, titleID, title = string.match(message, "^1|T|(%d+)|(%d+)|(.*)$")
    if titleRev then
        if #titleRev > 10 or #titleID > 10 or #title > 180 then ignored("invalid title bounds"); return end
        titleRev, titleID = tonumber(titleRev), tonumber(titleID)
        title = ns.SafeTitle(title)
        if not title or titleID < 1 or titleID > 2147483647 then ignored("invalid quest title"); return end
        assemblies[sender] = assemblies[sender] or {}
        local transfer = assemblies[sender]
        local newest = transfer.S and transfer.S.rev or 0
        local member = ns.members[sender]
        if titleRev < newest or (member and member.activeRevision and titleRev < member.activeRevision) then
            ignored("older title revision"); return
        end
        if member and member.activeRevision == titleRev then
            if not member.active[titleID] then ignored("title not in peer active quests"); return end
            member.titles = member.titles or {}
            member.titles[titleID] = title
        else
            -- Hold out-of-order titles until the matching snapshot is complete.
            local pendingTitles = transfer.T
            if pendingTitles and titleRev < pendingTitles.rev then ignored("older pending titles"); return end
            if not pendingTitles or titleRev > pendingTitles.rev then
                pendingTitles = {rev = titleRev, ids = {}, count = 0}
                transfer.T = pendingTitles
            end
            if not pendingTitles.ids[titleID] then
                if pendingTitles.count >= MAX_PARTS * 18 then ignored("title staging limit"); return end
                pendingTitles.count = pendingTitles.count + 1
            end
            pendingTitles.ids[titleID] = title
        end
        ns.syncStats.accepted = ns.syncStats.accepted + 1
        ns.syncStats.titles = ns.syncStats.titles + 1
        ns.Refresh(true)
        return
    end
    local kind, rev, part, total, payload = string.match(message, "^1|([SCOK])|(%d+)|(%d+)|(%d+)|(.*)$")
    if not kind or #rev > 10 then ignored("invalid protocol/header"); return end
    rev, part, total = tonumber(rev), tonumber(part), tonumber(total)
    if total < 1 or total > MAX_PARTS or part < 1 or part > total then ignored("invalid part bounds"); return end
    local ids, count = {}, 0
    if payload ~= "" then
        if not string.match(payload, "^%d[%d,]*%d$") and not string.match(payload, "^%d+$") then ignored("invalid quest list"); return end
        if string.find(payload, ",,", 1, true) then ignored("empty quest ID"); return end
        for token in string.gmatch(payload, "[^,]+") do
            local id = tonumber(token)
            if not id or id < 1 or id > 2147483647 or #token > 10 then ignored("invalid quest ID"); return end
            count = count + 1
            if count > 18 then ignored("too many quest IDs"); return end
            ids[id] = true
        end
    end
    assemblies[sender] = assemblies[sender] or {}
    local bucket = assemblies[sender][kind]
    -- A new snapshot supersedes incomplete/older transfers of the same kind.
    if bucket and rev < bucket.rev then ignored("older revision"); return end
    if not bucket or rev > bucket.rev then
        bucket = {rev = rev, total = total, parts = {}, count = 0}
        assemblies[sender][kind] = bucket
    end
    if bucket.total ~= total or bucket.parts[part] then ignored("duplicate or inconsistent part"); return end
    ns.syncStats.accepted = ns.syncStats.accepted + 1
    bucket.parts[part] = ids
    bucket.count = bucket.count + 1
    if bucket.count ~= total then return end
    ns.syncStats.snapshots = ns.syncStats.snapshots + 1
    trace("Completed " .. kind .. " snapshot from " .. ns.MemberLabel(sender))
    local result = {}
    for _, chunk in pairs(bucket.parts) do for id in pairs(chunk) do result[id] = true end end
    ns.members[sender] = ns.members[sender] or {}
    if kind == "S" then
        local first = not ns.members[sender].active
        ns.members[sender].active = result
        ns.members[sender].activeRevision = rev
        local retainedTitles = {}
        for id, title in pairs(ns.members[sender].titles or {}) do
            if result[id] then retainedTitles[id] = title end
        end
        ns.members[sender].titles = retainedTitles
        local pendingTitles = assemblies[sender].T
        if pendingTitles and pendingTitles.rev == rev then
            for id, title in pairs(pendingTitles.ids) do
                if result[id] then ns.members[sender].titles[id] = title end
            end
        end
        if pendingTitles and pendingTitles.rev <= rev then assemblies[sender].T = nil end
        if first then ns.SendActiveSnapshot() end
        ns.members[sender].syncPending = nil
        repairs[sender] = nil
        ns.SendCompletion()
    elseif kind == "C" then
        ns.members[sender].completed = result
        ns.members[sender].completionRevision = rev
    elseif kind == "K" then
        ns.members[sender].historyChecked = result
        ns.members[sender].historyRevision = rev
    else
        ns.members[sender].offered = result
        ns.members[sender].offerRevision = rev
    end
    if kind == "C" or kind == "K" then repairPeer(sender) end
    ns.Refresh(true)
end

function ns.InitializeSync(reusePrefix)
    ns.syncReady = C_ChatInfo and type(C_ChatInfo.RegisterAddonMessagePrefix) == "function"
        and type(C_ChatInfo.SendAddonMessage) == "function"
        and C_Timer and type(C_Timer.After) == "function"
    if ns.syncReady then
        local registered, reused
        if reusePrefix and prefixReady then reused = true
        else
            registered = C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
            ns.syncStats.registration = ns.ResultText(registered, "RegisterAddonMessagePrefixResult")
        end
        -- Modern clients return an enum, older clients may return a boolean.
        -- Confirm actual registration when the query exists; never assume a numeric code.
        if type(C_ChatInfo.IsAddonMessagePrefixRegistered) == "function" then
            local confirmed = C_ChatInfo.IsAddonMessagePrefixRegistered(PREFIX)
            ns.syncReady = ns.Public(confirmed) and confirmed == true
            ns.syncStats.confirmation = ns.ResultText(confirmed, "RegisterAddonMessagePrefixResult")
        elseif not reused then
            local values = Enum and Enum.RegisterAddonMessagePrefixResult
            local success = type(values) == "table" and values.Success
            ns.syncReady = ns.Public(registered) and (registered == true
                or (ns.Public(success) and type(success) == "number" and registered == success))
            ns.syncStats.confirmation = "query unavailable; checked boolean/named Success result"
        end
        trace("Prefix registration: " .. ns.syncStats.registration .. "; ready: " .. tostring(ns.syncReady))
        prefixReady = ns.syncReady
    end
    if not receiveRegistered then ns.On("CHAT_MSG_ADDON", ns.Receive); receiveRegistered = true end
    if not ns.PartyFeaturesEnabled() then
        ns.status = "Solo leveling mode. Party features are disabled."
    end
    ns.UpdateRoster()
end

function ns.ApplyPartyMode()
    -- Old queued callbacks must never pump a new session after toggling back on.
    transportGeneration = transportGeneration + 1
    queue, pumping, retryCount, sendDelay, announced = {}, false, 0, 1, false
    lastHelloHash = nil
    assemblies, repairs, ns.members = {}, {}, {}
    if ns.ResetPartyPlanTraffic then ns.ResetPartyPlanTraffic() end
    lastSnapshot, lastCompletion, lastOffers, lastActiveRevision = nil, nil, nil, nil
    ns.ResetGuideTraffic(); ns.ResetCatchupHistory()
    if ns.ResetSyncStateTraffic then ns.ResetSyncStateTraffic() end
    ns.pendingPartyRouteStart, ns.pendingPartyRouteFollow, ns.pendingPartyRouteInvite, ns.waitingPartyRoute = nil, nil, nil, nil
    ns.partyFollowContext = nil
    if ns.partyRoutePrompt then ns.partyRoutePrompt:Hide() end
    if ns.activityPrompt and ns.activityPrompt.noticeKey and string.find(ns.activityPrompt.noticeKey, ":catchup:", 1, true) then ns.activityPrompt:Hide() end
    ns.partyRouteStatus = ns.PartyFeaturesEnabled() and "No party route has been started." or "Party routes disabled in solo leveling mode."
    ns.partyCatchupStatus = ns.PartyFeaturesEnabled() and "Join a synced party to compare zone progress." or "Party catch-up disabled in solo leveling mode."
    if ns.routeSelection then ns.routeSelection.focusKey = ns.self end
    ns.forceRouteReplan, ns.routeSignature = true, nil
    ns.guideAction = nil
    ns.InitializeSync(true)
    if not ns.PartyFeaturesEnabled() and ns.IsPartyView(ns.filter) then ns.SetFilter("guides") end
    ns.SyncNow(false)
end

function ns.SyncDiagnostics(output)
    local function safe(value)
        if not ns.Public(value) then return "restricted" end
        if value == nil then return "unknown" end
        return tostring(value)
    end
    output("")
    output("Sync runtime")
    if ns.PartyPlanDiagnostics then ns.PartyPlanDiagnostics(output) end
    local mode = ns.Option("partyMode")
    local playMode = ns.partyModeTemporary and "party (temporary, this group)"
        or mode == "always" and "party (always)"
        or mode == "never" and "solo (never ask)"
        or ns.partyModeDeclinedThisGroup and "solo (prompt declined for this group)"
        or ns.ReadPublic(IsInGroup) == true and ns.ReadPublic(IsInRaid) ~= true and "solo (prompt pending)"
        or "solo (not grouped)"
    output("Play mode: " .. playMode)
    output("Player name candidates: " .. safe(ns.self) .. " / " .. safe(ns.MemberLabel(ns.self)))
    output("Sender matching: qualified name, or unique exact first-name + surname in the current roster")
    output("Grouped: " .. safe(IsInGroup()) .. "; raid: " .. safe(IsInRaid()))
    output("Detected party peers: " .. tostring(#(ns.partyNames or {})))
    for _, name in ipairs(ns.partyNames or {}) do
        local member = ns.members[name]
        output("  " .. ns.MemberLabel(name) .. ": " .. (member and member.syncPending and "waiting for refreshed quest snapshot; last progress retained"
            or (member and member.active and "quest snapshot received" or "waiting for quest snapshot")))
    end
    local savedPeers, savedCount = ns.db and ns.db.peers or {}, 0
    for _ in pairs(savedPeers or {}) do savedCount = savedCount + 1 end
    output("Fast sync: " .. savedCount .. " peers known (" .. #queue .. " queued; " .. math.floor(byteBudget) .. " B/s budget)")
    if ns.syncStats.lastFullSendMessages then
        output("Last full state send: " .. ns.syncStats.lastFullSendMessages .. " messages at revision "
            .. tostring(ns.syncStats.lastFullSendRevision or "unknown"))
    end
    output("Quest giver offer API ready: " .. safe(ns.offerReady))
    output("Quest greeting list ready: " .. safe(ns.greetingReady) .. "; " .. (ns.greetingReadStatus or "not read this session"))
    local offered = 0
    for _ in pairs(ns.offered or {}) do offered = offered + 1 end
    output("Quest IDs currently reported by quest giver: " .. offered)
    if ns.PickupDiagnostics then ns.PickupDiagnostics(output) end
    local guideCount = 0
    if ns.GuideQuestIDs then for _ in pairs(ns.GuideQuestIDs()) do guideCount = guideCount + 1 end end
    output("Guide quest records known: " .. guideCount)
    output("Guide read status: " .. (ns.guideReadError or "no read failures recorded"))
    output("Offline catalogue: " .. (ns.catalogue and ns.catalogue.count or 0) .. " quests; captured " .. (ns.catalogue and ns.catalogue.captured or "unknown"))
    if ns.CatalogueFreshnessText then output(ns.CatalogueFreshnessText()) end
    output("Route location read status: " .. (ns.routeReadError or "no read failures recorded"))
    local localPoints = 0
    for _ in pairs(ns.routeLocations or {}) do localPoints = localPoints + 1 end
    output("Local quest destinations: " .. localPoints)
    local objectives = 0
    for _, progress in pairs(ns.localProgress or {}) do objectives = objectives + #progress.objectives end
    output("Local objective details: " .. objectives .. "; restricted fields: " .. (ns.restrictedObjectives or 0))
    output("Objective read status: " .. (ns.progressReadError or "no read failures recorded"))
    output("Peer objective snapshots received: " .. (ns.syncStats.objectives or 0))
    output("NPC hints: " .. ns.npcHintCount .. "; " .. ns.npcHintStatus)
    output("Local mob candidates rejected by public native quest flag: " .. (ns.npcNativeRejected or 0))
    output(ns.PartyFeaturesEnabled() and "Automatic sync: group / quest / objective / level / zone events; updates batched for 2 seconds."
        or "Local quest updates: quest / objective / level / zone events; no party messages.")
    output("Current quests first: " .. safe(ns.Option("currentQuestsFirst")) .. "; nearby pickups: " .. safe(ns.Option("nearbyPickups")))
    output("Auto-accept enabled: " .. safe(ns.Option("autoAccept")) .. "; last attempted dialog quest: " .. safe(ns.autoAcceptAttempt))
    output("Auto turn-in enabled: " .. safe(ns.Option("autoTurnIn")) .. "; " .. ns.turnInStatus)
    output("Map preview: " .. (ns.Option("fullRoute") and "full route" or ("current place + " .. ns.Option("routeAhead") .. " ahead")))
    output(ns.guideScanStatus)
    output("Guide scan: " .. (ns.guideScanning and "calculating" or "idle"))
    if ns.guideScanError then output("Guide scan error: " .. safe(ns.guideScanError)) end
    output("Profession guides: " .. ns.professionStatus .. " Personal recipe/material data is not sent to peers.")
    if ns.ProfessionPathDiagnostics then ns.ProfessionPathDiagnostics(output) end
    if ns.GatheringDiagnostics then ns.GatheringDiagnostics(output) end
    if ns.TravelButtonDiagnostics then ns.TravelButtonDiagnostics(output) end
    if ns.QuestShareDiagnostics then ns.QuestShareDiagnostics(output) end
    if ns.RouteEngineDiagnostics then ns.RouteEngineDiagnostics(output) end
    if ns.FullPriceScanDiagnostics then ns.FullPriceScanDiagnostics(output) end
    if ns.InstanceAccessDiagnostics then ns.InstanceAccessDiagnostics(output) end
    if ns.EntranceCaptureDiagnostics then ns.EntranceCaptureDiagnostics(output) end
    output("Quest data corrections from QuestieDB: " .. tostring(ns.questPrerequisitesCorrected or 0) .. " prerequisites, "
        .. tostring(ns.questStartsCorrected or 0) .. " pickup positions, " .. tostring(ns.questEndsCorrected or 0) .. " hand-in positions, "
        .. tostring(ns.questObjectivesCorrected or 0) .. " objective places; " .. tostring(ns.questsAdded or 0) .. " quests added.")
    if ns.QuestieBridgeDiagnostics then ns.QuestieBridgeDiagnostics(output) end
    if ns.AttuneBridgeDiagnostics then ns.AttuneBridgeDiagnostics(output) end
    if ns.InstanceFactsDiagnostics then ns.InstanceFactsDiagnostics(output) end
    if ns.NodePositionDiagnostics then output(ns.NodePositionDiagnostics()) end
    if ns.QuestTipDiagnostics then output(ns.QuestTipDiagnostics()) end
    if ns.NavDiagnostics then output(ns.NavDiagnostics()) end
    if ns.HudDiagnostics then ns.HudDiagnostics(output) end
    if ns.LevelingPathDiagnostics then ns.LevelingPathDiagnostics(output) end
    if ns.QuestCleanupDiagnostics then ns.QuestCleanupDiagnostics(output) end
    if ns.PerfReport then ns.PerfReport(output) end
    output("Craft batch tracking: spell-success event " .. (ns.professionCraftEventReady and "registered" or "unavailable")
        .. "; matching public craft casts observed: " .. ns.professionCraftsObserved .. ". Retest event delivery on this beta build.")
    local quotes, trainers = 0, 0
    for id in pairs(ns.marketQuotes or {}) do if ns.AuctionUnitPrice(id) then quotes = quotes + 1 end end
    for _ in pairs(ns.professionSaved and ns.professionSaved.trainers or {}) do trainers = trainers + 1 end
    output("Crafting market: " .. quotes .. " usable quotes; " .. (ns.auctionMarketRestored or 0) .. " restored; " .. trainers
        .. " saved trainer observations. Personal realm/faction/build cache; prices expire after 6 hours.")
    output("Auction scan: " .. (ns.auctionScanStatus or "not started")
        .. "; paced exact-item queries, up to 3 pages each. Purchases and crafting stay manual.")
    local scan = ns.AuctionScanState and ns.AuctionScanState() or ns.auctionScanSummary
    if scan then
        output("Auction queue: " .. safe(scan.done or scan.total) .. "/" .. safe(scan.total or scan.items and #scan.items)
            .. "; current item " .. safe(scan.waiting and scan.waiting.id) .. "; skipped " .. safe(scan.skipped))
        for _, failure in ipairs(scan.failures or {}) do
            output("  Auction item " .. safe(failure.itemID) .. ": " .. safe(failure.reason))
        end
    end
    if ns.auctionScanUIError then output("Auction panel refresh error: " .. safe(ns.auctionScanUIError)) end
    output("Auction quantity: " .. (ns.auctionQuantityStatus or "not requested"))
    local crafting = ns.routeSelection and ns.routeSelection.mode == "profession" and ns.routeSelection
    if crafting then
        local info, route = ns.professionData[crafting.professionID], ns.selectedRoute
        local recipe = route and route.recipe
        local live = recipe and info and info.known and info.known[recipe.id]
        output("Crafting skill: " .. safe(info and info.skill) .. " / " .. safe(info and info.maximum)
            .. "; milestone " .. safe(route and route.skillTarget) .. "; goal " .. safe(crafting.targetSkill)
            .. "; estimated crafts " .. safe(route and route.crafts) .. "; recipe " .. safe(recipe and recipe.id)
            .. "; learned " .. safe(live and live.learned) .. "; recipe refresh pending " .. safe(info and info.recipeRefreshPending))
        for index, material in ipairs(route and route.materials or {}) do
            if index > 8 then break end
            output("  Crafting material " .. safe(material.itemID) .. ": need " .. safe(material.need)
                .. "; owned " .. safe(material.have) .. "; missing " .. safe(material.missing))
        end
    end
    if ns.auctionGuideStatus then output("Auction search: " .. safe(ns.auctionGuideStatus)) end
    output("Map route: " .. ns.routeStats.status)
    local selection, route = ns.routeSelection, ns.selectedRoute
    if selection then
        output("Selected guide: " .. selection.key .. "; quests in scope: " .. #(selection.records or {}))
        if ns.GuideDifficultyOverride(selection) then output("Guide difficulty range: all quest levels by player choice; pickup requirements and skips retained.") end
        if route and route.fixed then
            output("Fixed zone guide: " .. route.totalSteps .. " total steps; " .. route.remainingSteps .. " remaining; "
                .. route.eligibleMappedQuests .. " eligible quests with mapped steps; " .. route.missing .. " missing-location steps.")
            local cache = selection.optimization and selection.optimization.geometryCache
            if cache then
                output("Route geometry cache: " .. cache.hits .. " cached of " .. cache.calls .. " checks; "
                    .. cache.misses .. " distance calculations; " .. cache.resets .. " bounded resets.")
            end
            local coverage = ns.GuideLocationCoverage and ns.GuideLocationCoverage(selection.records or {})
            if coverage and coverage.quests > 0 then
                local function part(label, value)
                    return label .. " " .. value .. "/" .. coverage.quests .. " ("
                        .. math.floor(value * 100 / coverage.quests + 0.5) .. "%)"
                end
                output("Guide data coverage: " .. part("pickups", coverage.pickups) .. "; "
                    .. part("objectives complete", coverage.completeObjectives) .. "; "
                    .. part("turn-ins", coverage.turnins) .. "; " .. part("verified prerequisites", coverage.details)
                    .. "; fully located quests " .. coverage.fullyLocated .. "/" .. coverage.quests .. ".")
            end
            output("Temporarily deferred pickups: " .. (route.deferredQuests or 0) .. ". Progress and NPC offers recheck them; manual skips remain separate.")
            local progress = route.completionProgress
            if progress then
                output("Guide completion: " .. progress.completed .. "/" .. progress.total .. " quests confirmed finished; "
                    .. progress.unfinished .. " unfinished; " .. progress.skipped .. " skipped quests; " .. progress.unknown .. " with unknown history.")
                output("Level/group-filtered unfinished steps: " .. (route.filteredSteps or 0))
            end
        else
            output("Current trip: " .. (route and route.tripQuests or "legacy") .. " quests; " .. (route and #route.stops or 0)
                .. " stops; pending records: " .. (route and route.missing or 0))
        end
        if selection.batchIDs then output("Trip quest IDs: " .. table.concat(selection.batchIDs, ",")) end
        local flow = selection.optimization and selection.optimization.flow
        local network = selection.optimization and selection.optimization.network
        local terrain = selection.optimization and selection.optimization.terrain
        local connections = selection.optimization and selection.optimization.connections
        if flow then
            output("Quest-flow comparison: " .. flow.candidates .. " alternatives; " .. flow.moves .. " accepted loop changes; all actions/endpoints retained.")
            local after = connections and connections.after or terrain and terrain.after or network and network.after or flow.after
            output("Quest-flow state: log peak " .. flow.before.peakLog .. " -> " .. after.peakLog
                .. "; XP shortfall " .. flow.before.levelDeficitXP .. " -> " .. after.levelDeficitXP
                .. " (quest rewards only; kills/exploration unmeasured).")
            output("Quest-flow travel: published ground/transports + estimated attachments; " .. after.uncertainTravelLegs
                .. " uncovered legs; " .. after.blockedTravelLegs .. " blocked estimates. Personal travel stays separate.")
            if network then output("Travel ordering: " .. network.candidates .. " alternatives; " .. network.moves
                .. " accepted changes; mapped changed legs; progression/reward/recovery guards retained.") end
            if terrain then output("Terrain ordering: " .. terrain.candidates .. " alternatives; " .. terrain.moves
                .. " accepted changes; mapped barriers priced after established quest flow.") end
            if connections then output("Connection ordering: " .. connections.candidates .. " alternatives; " .. connections.moves
                .. " accepted changes; corrected nearby connections; full quest-flow guards retained.") end
        end
    end
    output("Route generation: " .. (ns.routePlanning and "loading" or ns.routePlanningError or "idle"))
    if ns.routePlanningErrorDetail then output("Route generation error: " .. safe(ns.routePlanningErrorDetail)) end
    output("Route drawing surface: " .. (ns.routeStats.surface or "not drawn") .. "; " .. (ns.routeStats.geometry or "layout unavailable"))
    output("Current quests first: " .. safe(ns.Option("currentQuestsFirst")))
    output("Party route: " .. (ns.partyRouteStatus or "No route started."))
    output("Rendered route pins: " .. ns.routeStats.pins .. "; lines: " .. ns.routeStats.lines)
    output("Elite target spawn skulls: " .. (ns.routeStats.eliteSpawns or 0)
        .. "; enabled: " .. safe(ns.Option("eliteSpawnHints")))
    for _, person in ipairs(ns.PartyProfiles and ns.PartyProfiles() or {}) do
        local profile = person.profile
        output("Character context for " .. person.name .. ": " .. (profile and ("level " .. profile.level .. ", " .. profile.faction .. ", " .. profile.zone) or "waiting"))
        if profile then output("  UI map " .. profile.mapID .. "; class " .. (profile.classID or 0) .. "; race " .. (profile.raceID or 0)) end
    end
    output("Quest read ready: " .. safe(ns.questReady))
    output("Quest log entries: " .. safe(ns.questEntries))
    local active = 0
    for _ in pairs(ns.active or {}) do active = active + 1 end
    output("Local active quest IDs: " .. active)
    output("Skipped restricted quest entries: " .. safe(ns.restrictedQuests or 0))
    output("Prefix registration result: " .. (ns.syncStats.registration or "not attempted"))
    output("Prefix confirmation: " .. (ns.syncStats.confirmation or "unavailable"))
    output("Sync ready: " .. safe(ns.syncReady))
    output("Send attempts: " .. ns.syncStats.sendAttempts .. "; queued: " .. #queue)
    output("Throttled attempts: " .. ns.syncStats.throttled .. "; retries scheduled: " .. ns.syncStats.retries)
    output("Failed transfers: " .. ns.syncStats.failures .. "; unchanged updates suppressed: " .. ns.syncStats.coalesced)
    output("Missing-snapshot recovery requests: " .. ns.syncStats.repairs)
    output("Last send result: " .. (ns.syncStats.lastSend or "none"))
    output("Our prefix messages received (including self echoes): " .. ns.syncStats.received)
    output("Accepted packets: " .. ns.syncStats.accepted .. "; ignored: " .. ns.syncStats.ignored)
    output("Completed incoming snapshots: " .. ns.syncStats.snapshots)
    output("Accepted quest title packets: " .. ns.syncStats.titles)
    local resolved, total = 0, 0
    for id in pairs(ns.QuestIDs()) do
        total = total + 1
        if not string.find(ns.QuestTitle(id), "(title pending)", 1, true) then resolved = resolved + 1 end
    end
    output("Quest names resolved: " .. resolved .. "/" .. total)
    for _, name in ipairs(ns.partyNames or {}) do
        local member = ns.members[name]
        local checked = 0
        if member and member.historyRevision and member.historyRevision == member.completionRevision then
            for id in pairs(member.historyChecked or {}) do
                if ns.QuestIDs()[id] then checked = checked + 1 end
            end
        end
        output("History checks received for " .. ns.MemberLabel(name) .. ": " .. checked .. "/" .. total)
    end
    output("Status: " .. ns.status)
    output("")
    output("Recent sync activity (this session)")
    for _, message in ipairs(ns.syncStats.trace) do output(message) end
    output("")
    output(ns.PartyFeaturesEnabled() and "Run /wt sync on BOTH clients, let the queue drain (retries may take longer), then Refresh this report."
        or "Solo leveling mode: party sync is disabled. Refresh this report after quest progress changes.")
    output("Send attempts do not prove delivery. Self echoes do not prove peer delivery.")
end
