local addonName, ns = ...

-- The page an instance opens onto.
--
-- It answers three questions, in this order:
--   GETTING IN        what the door needs (an attunement or a key), which
--                     step of its chain the character is on, every step
--   ALSO DONE HERE    steps of another instance's chain that happen inside
--                     this one, so they are done in the same run
--   QUESTS FOR A RUN  the quests to bring, each with what still has to be
--                     done first when it sits at the end of a chain
--
-- It replaces the map, boss and loot viewer as what a card opens: other
-- addons do loot tables better, and none of them knows which chain step the
-- character is on. Nothing here reads the dungeon journal data.

local WIDTH, HEIGHT = 640, 600
local STEP_HEIGHT, QUEST_HEIGHT, HEAD_HEIGHT, REQUIRE_HEIGHT = 26, 48, 30, 62

local function colors() return ns.UIColors end

local function questState(id, query)
    if ns.active and ns.active[id] ~= nil then
        local ready = ns.readyToTurnIn[id] == true or ns.QuestProgressReady(ns.self, id)
        return ready and "ready" or "active"
    end
    if ns.CatalogueCompletion and ns.CatalogueCompletion(ns.self, id, query) == true then return "done" end
    return "open"
end

local function placeOf(id)
    local quest = ns.CatalogueQuest(id)
    local point = ns.NPCPickupPoint and ns.NPCPickupPoint(id) or quest and quest.starts and quest.starts[1]
    if not point then return nil end
    local giver = ns.SafeTitle(point.name)
    local zone = point.mapID and ns.MapName and ns.MapName(point.mapID) or nil
    if giver and zone then return giver .. ", " .. zone end
    return giver or zone
end

-- The page as a flat list of rows.
local function build(instance, query)
    local items, key = {}, instance.key
    local access = ns.InstanceAccess(key)
    local needs = {}
    for _, status in ipairs(access) do if status.state ~= "open" then needs[#needs + 1] = status end end
    if #access > 0 then
        items[#items + 1] = {kind = "head", text = "GETTING IN"}
        for _, status in ipairs(access) do
            items[#items + 1] = {kind = "require", status = status}
            for index, id in ipairs(status.chain or {}) do
                local done = status.state == "have" or (status.done and index <= status.done)
                local state = done and "done" or questState(id, query)
                items[#items + 1] = {kind = "step", id = id, index = index, state = state,
                    current = id == status.nextID and status.state ~= "have"}
            end
        end
    end
    local also = ns.InstanceAlsoHere(key)
    local shown = false
    for _, entry in ipairs(also) do
        if entry.owner ~= key then
            if not shown then items[#items + 1] = {kind = "head", text = "ALSO DONE IN HERE"}; shown = true end
            for _, id in ipairs(entry.steps) do
                items[#items + 1] = {kind = "step", id = id, state = questState(id, query), note = entry.title}
            end
        end
    end
    -- The lightweight route preview does not load Questie pickup points.
    -- Check each missing pickup once, including access and shared steps.
    local listed, checked = {}, {}
    local function fillStart(id)
        if ns.QuestieFillStart and not checked[id] then
            checked[id] = true
            ns.QuestieFillStart(id)
        end
    end
    for _, item in ipairs(items) do
        if item.kind == "step" then
            listed[item.id] = true
            if item.state == "open" then fillStart(item.id) end
        end
    end
    local quests = {}
    for _, id in ipairs(instance.ids or {}) do
        if not listed[id] and ns.DungeonQuestRelevant(id) == true then
            local state, lead = questState(id, query), {}
            local goal = state == "open" and not ns.GuideQuestSkipped(id)
                and not ns.CatalogueAlternativeTaken(id, ns.self, query)
            if goal then
                lead = ns.QuestLeadIn(id, nil, nil, query)
                fillStart(id)
                for _, parent in ipairs(lead) do if not ns.active[parent] then fillStart(parent) end end
            end
            local nextID, action, available, source
            if state ~= "done" then nextID, action, available, source = ns.QuestChainNext(id, lead, query) end
            -- The planner visits another dungeon for a prerequisite item
            -- only. An item for the run itself is collected inside.
            local canRoute = goal and available == true and (not source or nextID ~= id and source.key ~= key)
            quests[#quests + 1] = {kind = "quest", id = id, state = state, lead = lead,
                nextID = nextID, action = action, available = canRoute,
                party = ns.QuestiePartyLine and ns.QuestiePartyLine(id) or nil}
        end
    end
    local rank = {ready = 1, active = 2, open = 3, done = 4}
    table.sort(quests, function(a, b)
        if rank[a.state] ~= rank[b.state] then return rank[a.state] < rank[b.state] end
        if a.available ~= b.available then return a.available end
        if #a.lead ~= #b.lead then return #a.lead < #b.lead end      -- Ones you can pick up now before ones with a chain ahead.
        return a.id < b.id
    end)
    if #quests > 0 then
        items[#items + 1] = {kind = "head", text = "QUESTS FOR A RUN"}
        for _, quest in ipairs(quests) do items[#items + 1] = quest end
    elseif instance.group and ns.AttuneDungeonQuests then
        -- No quest list of our own for this dungeon: show the one Attune keeps, if it is installed.
        local fromAttune = ns.AttuneDungeonQuests(instance.group)
        if #fromAttune > 0 then
            items[#items + 1] = {kind = "head", text = "QUESTS, FROM ATTUNE"}
            for _, id in ipairs(fromAttune) do
                local row = ns.AttuneQuestRow(id)
                items[#items + 1] = {kind = "step", id = id, state = row.state, title = row.title, place = row.place,
                    borrowed = true, known = row.known}
            end
        end
    end
    local counts = {open = 0, active = 0, ready = 0, done = 0}
    for _, quest in ipairs(quests) do counts[quest.state] = counts[quest.state] + 1 end
    return items, counts, needs
end

local STATE_TEXT = {done = "Done", active = "In your log", ready = "Ready to hand in", open = ""}
local STATE_ICON = {done = "Interface\\RaidFrame\\ReadyCheck-Ready", ready = "Interface\\GossipFrame\\ActiveQuestIcon",
    active = "Interface\\GossipFrame\\ActiveQuestIcon", open = "Interface\\GossipFrame\\AvailableQuestIcon"}

local function makeRow(parent)
    local row = CreateFrame("Button", nil, parent, "BackdropTemplate")
    row.icon = row:CreateTexture(nil, "ARTWORK"); row.icon:SetSize(16, 16)
    row.title = ns.UILabel(row, nil, 12); row.title:SetWordWrap(false)
    row.right = ns.UILabel(row, nil, 11, colors().muted); row.right:SetJustifyH("RIGHT"); row.right:SetWordWrap(false)
    row.line = ns.UILabel(row, nil, 11, colors().muted); row.line:SetWordWrap(false)
    row.second = ns.UILabel(row, nil, 11, colors().muted); row.second:SetWordWrap(false)
    row.go = ns.UIButton(row, "Show", 78, function() end); row.go:SetHeight(22)
    return row
end

local function showQuest(id)
    if not ns.RouteInCombat() and type(ns.ShowQuestDetails) == "function" then ns.ShowQuestDetails(id) end
end

local function draw(frame)
    if ns.RouteInCombat() then frame.refreshPending = true; return end
    frame.refreshPending = nil
    local instance = frame.instance
    if not instance then return end
    local query = ns.NewQuestQuery()
    -- Recheck the level and the remaining goals when a quest changes while
    -- this page is open. Do not retain a stale refusal or lead-up caption.
    if instance.group then
        local guide, why = ns.DungeonGuide(instance.group, nil, query)
        instance.preview = guide and {ahead = guide.ahead == true, opensAt = guide.opensAt, quests = #guide.records}
            or {refused = why}
    end
    local items, counts, needs = build(instance, query)
    local width = (frame.content:GetWidth() or 580)
    frame.title:SetText(instance.name)
    frame.subtitle:SetText(instance.subtitle or "")
    local pending, hasAccessRoute = {}, false
    for _, status in ipairs(needs) do
        if status.state ~= "have" then
            pending[#pending + 1] = status.title
            if status.chain and #status.chain > 0 then hasAccessRoute = true end
        end
    end
    frame.summary:SetText((#pending > 0 and ("Still needed: " .. table.concat(pending, ", ") .. "  •  ") or (#needs > 0 and "You can get in  •  " or ""))
        .. (counts.open + counts.active + counts.ready + counts.done > 0
            and (counts.open .. " to collect  •  " .. (counts.active + counts.ready) .. " in your log  •  " .. counts.done .. " done") or "No quests listed"))
    local y, gold, text, muted = 0, colors().gold, colors().text, colors().muted
    -- Rows are kept per kind: a boxed row is never reused as a plain one.
    local used = {}
    for _, pool in pairs(frame.pools) do for _, row in ipairs(pool) do row:Hide() end end
    for index, item in ipairs(items) do
        local kind = (item.kind == "require" or item.kind == "quest") and "boxed" or "plain"
        local pool = frame.pools[kind]
        used[kind] = (used[kind] or 0) + 1
        local row = pool[used[kind]]
        if not row then
            row = makeRow(frame.content); pool[used[kind]] = row
            if kind == "boxed" then ns.UIPanel(row) end
        end
        frame.rows[index] = row
        row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, -y); row:SetWidth(width)
        row.icon:Hide(); row.right:SetText(""); row.line:SetText(""); row.second:SetText(""); row.go:Hide()
        row.title:ClearAllPoints(); row.right:ClearAllPoints(); row.line:ClearAllPoints(); row.second:ClearAllPoints(); row.icon:ClearAllPoints(); row.go:ClearAllPoints()
        row:SetScript("OnClick", nil)
        if item.kind == "head" then
            row:SetHeight(HEAD_HEIGHT)
            row.title:SetPoint("BOTTOMLEFT", 2, 6); row.title:SetWidth(width - 4)
            row.title:SetText(item.text); row.title:SetTextColor(unpack(gold))
            y = y + HEAD_HEIGHT
        elseif item.kind == "require" then
            local status, entry = item.status, item.status.entry
            row:SetHeight(REQUIRE_HEIGHT)
            row.title:SetPoint("TOPLEFT", 12, -9); row.title:SetWidth(width - 220)
            row.title:SetText(entry.title); row.title:SetTextColor(unpack(text))
            row.right:SetPoint("TOPRIGHT", -12, -10); row.right:SetWidth(190)
            local done = status.state == "have" or status.state == "open"
            row.right:SetText(status.state == "open" and "Nothing needed" or status.state == "have" and "You have it"
                or status.total and (status.done .. " of " .. status.total .. " steps") or "Not yet")
            row.right:SetTextColor(unpack(done and colors().success or gold))
            row.line:SetPoint("TOPLEFT", 12, -27); row.line:SetWidth(width - 24)
            local how = status.how or (status.state == "have" and ns.InstanceAccessHow and ns.InstanceAccessHow(entry))
            row.line:SetText(status.state == "open" and (entry.note or "")
                or ((entry.everyone and "Everyone in the group needs it" or "One member of the group needs it")
                    .. (entry.scope and (", for " .. entry.scope) or "") .. ". " .. (how or entry.drop or entry.note or "")))
            row.second:SetPoint("TOPLEFT", 12, -42); row.second:SetWidth(width - 24)
            row.second:SetText(entry.uncertain or "")
            row.second:SetTextColor(1, 0.6, 0.3)
            y = y + REQUIRE_HEIGHT + 4
        elseif item.kind == "step" then
            local quest = ns.CatalogueQuest(item.id)
            local accepted = item.state == "active" or item.state == "ready"
            local offset, right = accepted and 8 or 0, item.current and 96 or 12
            row:SetHeight(STEP_HEIGHT + 2 * offset)
            row.icon:Show(); row.icon:SetPoint("LEFT", 14, offset); row.icon:SetTexture(STATE_ICON[item.state])
            row.title:SetPoint("LEFT", 38, offset); row.title:SetWidth(width * 0.42)
            row.title:SetText((item.index and (item.index .. ". ") or "") .. (item.title or quest and quest.title or ("Quest " .. item.id)))
            row.title:SetTextColor(unpack(item.state == "done" and muted or (item.current and gold or text)))
            local state = item.current and (item.state == "open" and "Next" or STATE_TEXT[item.state]) or STATE_TEXT[item.state]
            row.right:SetPoint("RIGHT", -right, offset); row.right:SetWidth(width * 0.58 - right - 46)
            if accepted then
                row.line:SetPoint("BOTTOMLEFT", 38, 5)
                row.line:SetWidth(width - right - 38)
                local action = ns.QuestChainAction(item.id, query)
                row.line:SetText(action)
            elseif item.state == "open" then
                local place = item.place or placeOf(item.id) or (ns.QuestStartNote and ns.QuestStartNote(item.id))
                if place then state = (state ~= "" and state .. "  •  " or "") .. place end
            end
            row.right:SetText(item.state == "done" and "Done" or (item.note and (item.note .. "  •  ") or "") .. state)
            row.right:SetTextColor(unpack(item.state == "done" and colors().success or muted))
            if item.current then
                row.go:Show(); row.go:SetPoint("RIGHT", -8, 0); row.go.caption:SetText("Show")
                row.go:SetScript("OnClick", function() showQuest(item.id) end)
            end
            -- A quest borrowed from Attune that this addon has no record of cannot be opened here.
            if not item.borrowed or item.known then row:SetScript("OnClick", function() showQuest(item.id) end) end
            y = y + row:GetHeight()
        else
            local quest = ns.CatalogueQuest(item.id)
            row:SetHeight(QUEST_HEIGHT)
            row.icon:Show(); row.icon:SetPoint("TOPLEFT", 12, -8); row.icon:SetTexture(STATE_ICON[item.state])
            row.title:SetPoint("TOPLEFT", 36, -8); row.title:SetWidth(width - 220)
            row.title:SetText(quest.title); row.title:SetTextColor(unpack(item.state == "done" and muted or text))
            row.right:SetPoint("TOPRIGHT", -12, -9); row.right:SetWidth(170)
            row.right:SetText((STATE_TEXT[item.state] ~= "" and (STATE_TEXT[item.state] .. "  •  ") or "") .. "Lv " .. (quest.level or "?"))
            row.right:SetTextColor(unpack(item.state == "done" and colors().success or muted))
            row.line:SetPoint("TOPLEFT", 36, -27); row.line:SetWidth(width - 140)
            local leadCount = #item.lead
            local hasLead = item.state == "open" and leadCount > 0
            row.line:SetTextColor(unpack(hasLead and gold or muted))
            if hasLead then
                row.title:SetWidth(width - 240)
                row.line:SetText(leadCount .. (leadCount == 1 and " quest" or " quests") .. " first  •  " .. ns.QuestTitle(item.nextID))
                row.second:SetPoint("TOPLEFT", 36, -44)
                row.second:SetWidth(width - 140)
                row.second:SetTextColor(unpack(muted))
                row.second:SetText(item.action)
                row:SetHeight(QUEST_HEIGHT + 17)
            else
                row.line:SetText(item.state == "done" and "" or item.action)
            end
            -- Who else in the group has it, as Questie has heard from them.
            if item.party then
                local shown = row.line:GetText() or ""
                row.line:SetText((shown ~= "" and (shown .. "  •  ") or "") .. "Group: " .. item.party)
            end
            if item.state == "open" then
                local routeable = instance.group and item.available and not instance.preview.refused
                row.go:Show()
                row.go:SetPoint("BOTTOMRIGHT", -8, 6)
                row.go.caption:SetText(routeable and "Route" or "Details")
                row.go:SetScript("OnClick", function()
                    if ns.RouteInCombat() then return end
                    if not routeable then return showQuest(item.id) end
                    local started, why = ns.ShowDungeonQuests(instance.group, true, item.id)
                    if started then frame:Hide()
                    else
                        frame.hint:SetText(why or "Check the quest details for the next step.")
                        frame.hint:SetTextColor(1, 0.6, 0.3)
                    end
                end)
            end
            row:SetScript("OnClick", function() showQuest(item.id) end)
            y = y + row:GetHeight() + 4
        end
        row:Show()
    end
    for index = #items + 1, #frame.rows do frame.rows[index] = nil end
    frame.empty:SetShown(#items == 0)
    frame.content:SetHeight(math.max(80, y + 8))
    local group = instance.group
    frame.collect:SetShown(group ~= nil or hasAccessRoute)
    if group then
        frame.collect.caption:SetText("Start quest route")
        frame.collect:SetEnabled(instance.preview and not instance.preview.refused)
        frame.collect:SetScript("OnClick", function()
            if ns.RouteInCombat() then return end
            local started, why = ns.ShowDungeonQuests(group, true)
            if started == false then
                frame.instance.note = why            -- It could not start: the page says why.
                draw(frame)
            else
                frame:Hide()                         -- It started: out of the way of the guide and the map.
            end
        end)
    elseif hasAccessRoute then
        frame.collect.caption:SetText("Start attunement route")
        frame.collect:SetEnabled(type(ns.BuildInstanceAccessGuide) == "function")
        frame.collect:SetScript("OnClick", function()
            if ns.RouteInCombat() then return end
            local guide = ns.BuildInstanceAccessGuide(instance.key)
            if guide then ns.RequestStartRoute(guide) end
        end)
    end
    -- Under the button: what it will do for this character, or why it cannot.
    local preview, level = instance.preview, ns.profile and ns.profile.level
    local hint, warn
    if instance.note then
        hint, warn = instance.note, true
    elseif group and preview and preview.refused then
        hint, warn = preview.refused, true
    elseif group and preview and preview.ahead then
        hint = "You are level " .. tostring(level or "?") .. " and these quests open at " .. tostring(preview.opensAt or "?")
            .. ". The route starts the quests that lead up to them, which you can do now."
    elseif group then
        hint = "Leads you to every pickup and prerequisite, then to the entrance."
    elseif hasAccessRoute then
        hint = "Leads you through the remaining attunement quests and their prerequisites."
    else
        hint = "Press Show on the next step for quest details."
    end
    frame.hint:SetText(hint)
    frame.hint:SetTextColor(unpack(warn and {1, 0.6, 0.3} or colors().muted))
    if group then
        frame.collect.caption:SetText(preview and preview.ahead and "Start the lead-up" or "Start quest route")
        if preview and preview.refused then frame.collect:SetEnabled(false) end
    end
end

function ns.RefreshInstancePage()
    local frame = ns.instancePage
    if frame and frame:IsShown() then
        frame.instance.note = nil
        draw(frame)
    end
end

-- `instance`: a dungeon group from ns.DungeonGroups(), or a raid from ns.instanceRaids.
-- `note`: something to tell the player on the page, such as why a route could not start.
function ns.ShowInstancePage(instance, note)
    if type(instance) ~= "table" or ns.RouteInCombat() then return false end
    ns.ReadProfile(); ns.ReadQuests()
    if not ns.instancePage then
        local frame = CreateFrame("Frame", "WowTogetherInstancePage", UIParent, "BackdropTemplate")
        ns.instancePage = frame
        frame:SetSize(WIDTH, HEIGHT); frame:SetPoint("CENTER"); frame:SetFrameStrata("DIALOG"); frame:SetClampedToScreen(true)
        frame:SetToplevel(true); frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", function(self) if not ns.RouteInCombat() then self:StartMoving() end end)
        frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
        ns.UIPanel(frame, colors().background); ns.UIClose(frame)
        frame.title = ns.UILabel(frame, "GameFontNormalLarge", 20); frame.title:SetPoint("TOPLEFT", 22, -20)
        frame.subtitle = ns.UILabel(frame, nil, 11, colors().muted); frame.subtitle:SetPoint("TOPLEFT", 22, -48)
        frame.subtitle:SetWidth(WIDTH - 70); frame.subtitle:SetWordWrap(false)
        frame.summary = ns.UILabel(frame, nil, 12); frame.summary:SetPoint("TOPLEFT", 22, -70)
        frame.summary:SetWidth(WIDTH - 44); frame.summary:SetWordWrap(false)
        ns.UIDivider(frame, -94)
        frame.scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
        frame.scroll:SetPoint("TOPLEFT", 22, -100); frame.scroll:SetPoint("BOTTOMRIGHT", -38, 62)
        frame.content = CreateFrame("Frame", nil, frame.scroll); frame.content:SetSize(WIDTH - 60, 100); frame.scroll:SetScrollChild(frame.content)
        frame.rows, frame.pools = {}, {boxed = {}, plain = {}}
        frame.empty = ns.UILabel(frame.content, nil, 13, colors().muted); frame.empty:SetPoint("TOPLEFT", 14, -24)
        frame.empty:SetText("Nothing is known about this instance yet.")
        frame.collect = ns.UIButton(frame, "Start quest route", 156, function() end, true); frame.collect:SetPoint("BOTTOMLEFT", 22, 18)
        frame.hint = ns.UILabel(frame, nil, 11, colors().muted); frame.hint:SetPoint("BOTTOMLEFT", 190, 24)
        frame.hint:SetWidth(WIDTH - 220); frame.hint:SetWordWrap(true)
        -- The way in: where the door is, and a button that marks it on the game's map.
        frame.door = ns.UIButton(frame, "Entrance on map", 132, function() end)
        frame.door:SetHeight(22); frame.door:SetPoint("TOPRIGHT", -52, -44)
        frame.door:Hide()
        if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "WowTogetherInstancePage") end
    end
    local frame = ns.instancePage
    local group = instance.ids and instance or nil
    local summary = group and group.definition and group.definition.entrances and ns.DungeonOverviewSummary(group)
    frame.instance = {key = instance.key, name = instance.name, ids = instance.ids or {}, group = group,
        subtitle = summary and summary ~= "" and summary
            or ("Level " .. tostring(instance.level or "?") .. (instance.where and (" • " .. instance.where) or "") .. (instance.note and (". " .. instance.note) or ""))}
    frame.instance.note = type(note) == "string" and note or nil
    -- Where the door is: a dungeon's entrance, or a raid's.
    local door
    if group and type(ns.DungeonEntrance) == "function" then
        local okay, point = pcall(ns.DungeonEntrance, group)
        door = okay and point or nil
    elseif not group and ns.RaidEntrance then
        door = ns.RaidEntrance(instance)
    end
    frame.instance.door = ns.ValidTravelPoint(door) and door or nil
    if frame.instance.door and not group then
        frame.instance.subtitle = frame.instance.subtitle .. " Entrance: " .. (ns.PlaceText(frame.instance.door) or "known") .. "."
    end
    frame.door:SetShown(frame.instance.door ~= nil and ns.ShowEntranceOnMap ~= nil)
    frame.door:SetScript("OnClick", function()
        if ns.RouteInCombat() then return end
        if ns.ShowEntranceOnMap and ns.ShowEntranceOnMap(frame.instance.door) and ns.Print then
            ns.Print("Marked the entrance of " .. tostring(frame.instance.name) .. " on your map: " .. tostring(ns.PlaceText(frame.instance.door)) .. ".")
        end
    end)
    frame.scroll:SetVerticalScroll(0)
    draw(frame); frame:Show(); frame:Raise()
    return true
end

-- Coalesce quest events for the two views. A quest accepted while its
-- details are open should no longer show the earlier pickup or refusal.
local function refreshQuestViews()
    ns.instancePageQueued = nil
    ns.RefreshInstancePage()
    ns.RefreshQuestDetails()
end

for _, event in ipairs({"QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "QUEST_WATCH_UPDATE", "PLAYER_LEVEL_UP", "BAG_UPDATE_DELAYED"}) do
    ns.On(event, function()
        if not ns.instancePageQueued and (ns.instancePage and ns.instancePage:IsShown()
            or ns.questDetails and ns.questDetails:IsShown()) then
            ns.instancePageQueued = true
            ns.After("timer:InstancePage", 0.5, refreshQuestViews)
        end
    end)
end

ns.On("PLAYER_REGEN_ENABLED", function()
    if ns.instancePage and ns.instancePage.refreshPending then ns.RefreshInstancePage() end
    if ns.questDetails and ns.questDetails.refreshPending then ns.RefreshQuestDetails() end
end)
