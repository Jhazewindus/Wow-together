local addonName, ns = ...

local ROW_HEIGHT, VIEW_HEIGHT = 44, 396

-- The fixed plan includes future and completed steps. Its travel benefit
-- doesn't say whether the character can actually take the quest today.
local function questState(id, query)
    if not ns.active[id] and ns.Completed(id, query) == true then return {label = "Done", color = "green"} end
    if ns.GuideQuestSkipped(id) then return {label = "Skipped"} end
    if ns.active[id] then
        return {active = true, ready = ns.readyToTurnIn[id] == true or ns.QuestProgressReady(ns.self, id)}
    end
    local allowed, reason, code = ns.CataloguePickupCheck(id, ns.profile, ns.self, query)
    if allowed == true then return {} end
    local label = "Unavailable"
    if allowed == nil then label = "Unconfirmed"
    elseif code == "minimum-level" then label = "Level " .. ns.CatalogueQuest(id).minLevel
    elseif code == "prerequisite" then label = "Needs quest"
    elseif code == "missing-offer" then label = "Not offered"
    elseif code == "closed-by-other" or code == "breadcrumb-superseded" then label = "Closed" end
    return {label = label, reason = reason}
end

local function stepState(stop, state, presentation)
    if state.label then return state.label, state.color or "muted" end
    if not state.active then return presentation.status, presentation.statusColor end
    if stop.kind == "a" then return "In log", "green" end
    if stop.kind == "t" then
        if state.ready then return "Turn in", "gold" end
        return "Finish objectives", "muted"
    end
    if state.ready or presentation.status == "Done" then return "Done", "green" end
    return "In progress", "text"
end

local function layout(frame)
    if ns.RouteInCombat() then return end
    local width, height = frame:GetWidth() - 76, math.max(100, frame:GetHeight() - 164)
    frame.viewHeight = height
    frame.title:SetWidth(frame:GetWidth() - 210); frame.summary:SetWidth(frame:GetWidth() - 50)
    frame.scroll:SetSize(width, height); frame.content:SetWidth(width); frame.slider:SetHeight(height - 32)
    frame.empty:SetSize(width - 40, math.max(80, height - 40))
    for _, row in ipairs(frame.rows) do row:SetWidth(width); row.title:SetWidth(width - 210) end
end

local function create()
    if ns.guideQuestList then return ns.guideQuestList end
    local frame = CreateFrame("Frame", "WowTogetherGuideQuestList", UIParent, "BackdropTemplate")
    ns.guideQuestList = frame
    frame:SetSize(740, 560); frame:SetPoint("CENTER"); frame:SetClampedToScreen(true)
    frame:SetFrameStrata("DIALOG"); ns.UIPanel(frame, ns.UIColors.background)
    frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) if not ns.RouteInCombat() then self:StartMoving() end end)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame.title = ns.UILabel(frame, "GameFontNormalLarge", 18); frame.title:SetPoint("TOPLEFT", 22, -18); frame.title:SetSize(660, 24); frame.title:SetWordWrap(false)
    frame.summary = ns.UILabel(frame, nil, 11, ns.UIColors.muted); frame.summary:SetPoint("TOPLEFT", 22, -51); frame.summary:SetSize(690, 42)
    frame.efficiency = ns.UIButton(frame, "Complete zone", 126, function()
        if not frame.guide or not ns.SetGuideEfficiencyMode then return end
        local guide = frame.guide
        ns.SetGuideEfficiencyMode(guide, ns.GuideEfficiencyMode(guide) == "efficient" and "complete" or "efficient")
        ns.ShowGuideQuestList(guide)
    end)
    frame.efficiency:SetPoint("TOPRIGHT", -54, -16)
    ns.UIClose(frame); ns.UIDivider(frame, -99)
    frame.scroll = CreateFrame("ScrollFrame", nil, frame); frame.scroll:SetPoint("TOPLEFT", 22, -110); frame.scroll:SetSize(664, VIEW_HEIGHT)
    frame.content = CreateFrame("Frame", nil, frame.scroll); frame.content:SetSize(664, VIEW_HEIGHT); frame.scroll:SetScrollChild(frame.content)
    frame.slider = CreateFrame("Slider", nil, frame, "UIPanelScrollBarTemplate")
    frame.slider:SetPoint("TOPLEFT", frame.scroll, "TOPRIGHT", 14, -16); frame.slider:SetSize(16, VIEW_HEIGHT - 32)
    frame.slider:SetValueStep(ROW_HEIGHT); frame.slider:SetScript("OnValueChanged", function(_, value)
        if frame.rendering or not ns.Public(value) or type(value) ~= "number" or value ~= value then return end
        frame.offset = math.max(0, math.min(frame.maximum or 0, value)); ns.RenderGuideQuestList()
    end)
    frame.scroll:EnableMouseWheel(true)
    frame.scroll:SetScript("OnMouseWheel", function(_, delta)
        if not ns.Public(delta) or type(delta) ~= "number" then return end
        frame.offset = math.max(0, math.min(frame.maximum or 0, (frame.offset or 0) - delta * ROW_HEIGHT * 2))
        ns.RenderGuideQuestList()
    end)
    frame.empty = ns.UILabel(frame.scroll, nil, 12, ns.UIColors.muted)
    frame.empty:SetPoint("TOPLEFT", 20, -20); frame.empty:SetWordWrap(true); frame.empty:SetJustifyV("TOP"); frame.empty:Hide()
    frame.start = ns.UIButton(frame, "Start route", 136, function()
        if not frame:IsShown() or not frame.startGuide then return end
        local guide = frame.startGuide
        frame:Hide(); ns.RequestStartRoute(guide)
    end, true)
    frame.start:SetPoint("BOTTOMRIGHT", -22, 18); frame.start:SetEnabled(false)
    frame.more = ns.UIDropdown(frame, {{"buy", "Quest supplies"}, {"catchup", "Catch up party"}}, 160, function(value)
        if not frame.guide then return end
        if value == "buy" then ns.ShowShoppingList(ns.QuestShoppingList(frame.guide.records), "Your quest buy list")
        elseif value == "catchup" then ns.ShowPartyCatchup(frame.guide, true) end
    end)
    frame.more:SetPoint("BOTTOMLEFT", 22, 18); frame.more.caption:SetText("More"); frame.more:Hide()
    frame.note = ns.UILabel(frame, nil, 10); frame.note:SetPoint("BOTTOMLEFT", 22, 19)
    frame.note:Hide()
    frame.rows, frame.generation, frame.offset = {}, 0, 0
    frame:SetScript("OnHide", function()
        frame.generation = frame.generation + 1
        frame.resumePlan, frame.refreshPending = nil, nil
    end)
    ns.EnableWindowResize(frame, {key = "guide-quests", minWidth = 560, minHeight = 380, maxWidth = 1200, maxHeight = 1000,
        layout = layout, onFinish = ns.RenderGuideQuestList})
    frame.grip:SetScript("OnMouseDown", function(_, key)
        if not ns.RouteInCombat() then ns.BeginWindowSizing(frame, key) end
    end)
    frame:Hide()
    return frame
end

local function setPlan(frame, guide, plan)
    frame.sourcePlan, frame.plan = plan, {}
    for _, stop in ipairs(plan) do
        if not ns.IsLevelingExcludedQuest(stop.id) then frame.plan[#frame.plan + 1] = stop end
    end
    frame.xpGuide, frame.startGuide = guide, guide
    frame.start:SetEnabled(true)
    local supplies = #ns.QuestShoppingList(guide.records) > 0
    local catchup = guide.mode == "zone" and not guide.catchup and ns.PartyFeaturesEnabled()
        and #(ns.partyNames or {}) > 0 and ns.ReadPublic(IsInRaid) ~= true
    frame.more:SetVisibleEntries(function(value) return value == "buy" and supplies or value == "catchup" and catchup end)
    frame.more:SetShown(supplies or catchup)
end

function ns.RenderGuideQuestList()
    local frame = ns.guideQuestList
    if not frame or not frame:IsShown() or frame.rendering then return end
    if ns.RouteInCombat() then frame.refreshPending = true; return end
    frame.refreshPending = nil
    frame.rendering = true
    for _, row in ipairs(frame.rows) do row:Hide() end
    local plan, quests, query = {}, {}, ns.NewQuestQuery()
    local policyGuide = ns.routeSelection and ns.routeSelection.key == frame.guide.key and ns.routeSelection or frame.guide
    -- A level-up can extend the running section. Keep the current scroll
    -- position, expanded groups and step order while showing the new work.
    if frame.sourcePlan and policyGuide == ns.routeSelection and policyGuide.mode == "zone" then
        local updated = policyGuide.fixedPlan
        -- Adaptive guides have an ordered plan only in this preview. The
        -- running route still decides its own order as the player progresses.
        if not updated and policyGuide.records ~= frame.guide.records and #policyGuide.records > #frame.guide.records then
            local extended = true
            for index, record in ipairs(frame.guide.records) do
                if policyGuide.records[index] ~= record then extended = false; break end
            end
            if extended then updated = ns.ExtendFixedGuidePlan(frame.sourcePlan, policyGuide.records, #frame.guide.records + 1) end
        end
        if updated and updated ~= frame.sourcePlan then
            frame.guide = policyGuide
            setPlan(frame, policyGuide, updated)
        end
    end
    query.guide = policyGuide
    if ns.PrepareGuidePolicy then ns.PrepareGuidePolicy(policyGuide, query) end
    local efficientZone = frame.guide.mode == "zone" and ns.GuideEfficiencyMode(frame.guide) == "efficient"
        and not ns.GuideDifficultyOverride(policyGuide)
    for _, stop in ipairs(frame.plan or {}) do
        if ns.ClassQuestEnabled(stop.id) and (not efficientZone or ns.LevelingValue(stop.id, query) ~= false) then
            plan[#plan + 1], quests[stop.id] = stop, true
        end
    end
    frame.visiblePlan = plan
    frame.reasonRoute = {stops = plan}
    local also = {}
    if frame.guide.mode == "zone" and ns.GuideEfficiencyMode(frame.guide) == "efficient"
        and not ns.GuideDifficultyOverride(policyGuide) then
        for _, record in ipairs(frame.guide.records or {}) do
            if not quests[record.id] and ns.ClassQuestEnabled(record.id) then
                local _, valueReason = ns.LevelingValue(record.id, query)
                local chain = ns.ChainValue and ns.ChainValue(record.id, query)
                local zoneExit = chain and ns.GuideZoneFinishing and ns.GuideZoneFinishing(frame.guide, nil, nil, query) and not chain.committed
                local lowValueReason = type(valueReason) == "string" and string.find(valueReason, "^in%-log%-low%-value:") ~= nil
                local inLogLowValue = zoneExit and ns.active[record.id] ~= nil and (lowValueReason or chain.inLogLowValue == true)
                if chain and (not chain.included or zoneExit) then
                    local quest = ns.CatalogueQuest(record.id)
                    also[#also + 1] = {id = record.id, kind = "a", mapID = quest and quest.mapID or frame.guide.mapID,
                        x = quest and quest.starts and quest.starts[1] and quest.starts[1].x,
                        y = quest and quest.starts and quest.starts[1] and quest.starts[1].y,
                        title = ns.QuestTitle(record.id),
                        reasonCode = inLogLowValue and "in-log-low-value" or zoneExit and "zone-finishing" or "chain-value",
                        inLogLowValue = inLogLowValue and #plan == 0 or false,
                        label = inLogLowValue and ((ns.QuestTitle(record.id) or record.title) .. " is worth ~"
                            .. tostring(math.floor((chain.xp or 0) + 0.5)) .. " XP for a ~"
                            .. tostring(math.floor((chain.minutes or 0) + 0.5)) .. " min trip.")
                            or zoneExit and ("Finish current work first. " .. chain.reason) or chain.reason,
                        optional = true}
                end
            end
        end
    end
    table.sort(also, function(a, b) return a.id < b.id end)
    local displayPlan = {}
    for _, stop in ipairs(plan) do displayPlan[#displayPlan + 1] = stop end
    if #also > 0 then
        displayPlan[#displayPlan + 1] = {sectionHeader = true, title = "Also in this zone (" .. #also .. ")"}
        if frame.showAlsoInZone then for _, stop in ipairs(also) do displayPlan[#displayPlan + 1] = stop end end
    end
    frame.displayPlan = displayPlan
    if frame.plan then
        local count = 0; for _ in pairs(quests) do count = count + 1 end
        local mode = ns.GuideEfficiencyMode and ns.GuideEfficiencyMode(frame.guide) or "efficient"
        frame.efficiency:SetShown(frame.guide.mode == "zone" or frame.guide.mode == "bundle")
        frame.efficiency.caption:SetText(mode == "complete" and "Efficient" or "Complete zone")
        frame.summary:SetText(frame.guide.mode == "travel" and "Travel guide"
            or (count .. " quests • " .. #plan .. " steps • " .. (mode == "complete" and "Complete the zone" or "Efficient")
                .. "\n" .. ns.GuideXPText(frame.xpGuide or frame.guide, query)))
    end
    frame.empty:SetShown(frame.plan ~= nil and #displayPlan == 0)
    frame.empty:SetText(frame.guide.mode == "travel"
        and ("Travel to " .. frame.guide.zone .. " using your known flight paths and transport connections.")
        or "No quests to show with your current settings.")
    local viewHeight = frame.viewHeight or VIEW_HEIGHT
    frame.maximum = math.max(0, #displayPlan * ROW_HEIGHT - viewHeight)
    frame.offset = math.min(frame.offset or 0, frame.maximum)
    frame.content:SetHeight(math.max(viewHeight, #displayPlan * ROW_HEIGHT))
    frame.scroll:SetVerticalScroll(frame.offset); frame.slider:SetMinMaxValues(0, frame.maximum); frame.slider:SetValue(frame.offset)
    frame.slider:SetShown(frame.maximum > 0)
    local first = math.floor(frame.offset / ROW_HEIGHT) + 1
    local states = {}
    for index = first, math.min(#displayPlan, first + math.ceil(viewHeight / ROW_HEIGHT)) do
        local stop, slot = displayPlan[index], index - first + 1
        local row = frame.rows[slot]
        if not row then
            row = CreateFrame("Frame", nil, frame.content)
            row:SetSize(664, ROW_HEIGHT)
            ns.UIDivider(row, -ROW_HEIGHT + 1)
            row.number = ns.UILabel(row, nil, 10, ns.UIColors.muted); row.number:Hide()
            row.icon = row:CreateTexture(nil, "ARTWORK"); row.icon:SetSize(18, 18); row.icon:SetPoint("TOPLEFT", 6, -6)
            row.title = ns.UILabel(row, "GameFontNormal", 12); row.title:SetPoint("TOPLEFT", 30, -7); row.title:SetSize(470, 16); row.title:SetWordWrap(false)
            row.state = ns.UILabel(row, nil, 10, ns.UIColors.muted); row.state:SetPoint("TOPRIGHT", -6, -9)
            row.state:SetSize(150, 14); row.state:SetJustifyH("RIGHT"); row.state:SetWordWrap(false)
            row.abandon = ns.UIButton(row, "Abandon", 62, function()
                if row.stop and row.stop.inLogLowValue then ns.AbandonLowValueQuest(row.stop.id) end
            end)
            row.abandon:SetHeight(17); row.abandon:SetPoint("BOTTOMRIGHT", -72, 3); row.abandon:Hide()
            row.keep = ns.UIButton(row, "Keep", 58, function()
                if row.stop and row.stop.inLogLowValue then ns.KeepLowValueQuest(row.stop.id) end
            end)
            row.keep:SetHeight(17); row.keep:SetPoint("BOTTOMRIGHT", -6, 3); row.keep:Hide()
            row:EnableMouse(true)
            row:SetScript("OnEnter", function(self)
                if not GameTooltip or not self.stop then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if self.sectionHeader then
                    GameTooltip:AddLine(self.stop.title, 1, 0.82, 0.3, true)
                    GameTooltip:AddLine("Click to show or hide lower-value quests in this zone.", 1, 1, 1, true)
                    GameTooltip:Show(); return
                end
                local presentation = ns.GuideStepPresentation(self.stop, nil, frame.guide, frame.reasonRoute)
                GameTooltip:AddLine(presentation.title, 1, 0.82, 0.3, true)
                local progress = self.questState
                if progress.reason then GameTooltip:AddLine(progress.reason, 1, 0.82, 0.3, true) end
                if self.stop.reasonCode == "chain-value" or self.stop.reasonCode == "zone-finishing"
                    or self.stop.reasonCode == "in-log-low-value" then
                    GameTooltip:AddLine(self.stop.label, 1, 1, 1, true)
                end
                -- Keep tips and warnings but omit instructions for blocked or finished steps.
                if progress.label or progress.active and (self.stop.kind == "a" or self.status == "Done"
                    or self.stop.kind == "t" and not progress.ready) then
                    presentation = {status = self.status, tip = presentation.tip, details = presentation.details,
                        location = presentation.location}
                end
                for _, line in ipairs(ns.GuidePresentationTooltipLines(presentation, true)) do
                    GameTooltip:AddLine(line, 1, 1, 1, true)
                end
                if not ns.RouteInCombat() then GameTooltip:AddLine("Click for quest details.", 0.7, 0.8, 1, true) end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
            row:SetScript("OnMouseUp", function(self, button)
                if (button and button ~= "LeftButton") or ns.RouteInCombat() then return end
                if self.sectionHeader then
                    frame.showAlsoInZone = not frame.showAlsoInZone
                    ns.RenderGuideQuestList()
                elseif self.stop and self.stop.id then
                    if GameTooltip then GameTooltip:Hide() end
                    ns.ShowQuestDetails(self.stop.id)
                end
            end)
            frame.rows[slot] = row
        end
        row.sectionHeader = stop.sectionHeader == true
        if row.sectionHeader then
            row.questState, row.status = nil, nil
            row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
            row.abandon:Hide(); row.keep:Hide()
            row.icon:Hide(); row.number:Hide(); row.title:SetText(stop.title); row.title:SetTextColor(unpack(ns.UIColors.gold))
            row.state:SetText(frame.showAlsoInZone and "Hide" or "Show")
            row.state:SetTextColor(unpack(ns.UIColors.muted)); row.stop, row.step = stop, index; row:Show()
        else
        local presentation = ns.GuideStepPresentation(stop, nil, frame.guide, frame.reasonRoute)
        local active = ns.navigation and ns.navigation.state and ns.navigation.state.stop
        local current = active and active.id == stop.id and active.kind == stop.kind
            or ns.selectedRoute and ns.selectedRoute.stops and ns.selectedRoute.stops[1]
                and ns.selectedRoute.stops[1].id == stop.id and ns.selectedRoute.stops[1].kind == stop.kind
        row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
        row.icon:Show(); row.number:Show()
        row.icon:SetTexture(presentation.icon); row.icon:SetAlpha(presentation.status == "Optional, on the way" and 0.6 or 1)
        row.number:SetText(stop.guideStep or index)
        row.title:SetText(stop.title); row.title:SetTextColor(unpack(current and ns.UIColors.text or ns.UIColors.muted))
        row.title:SetWidth(stop.inLogLowValue and 310 or 470)
        states[stop.id] = states[stop.id] or questState(stop.id, query)
        row.questState = states[stop.id]
        if row.questState.label ~= "Done" and #ns.FilterGuideStages({stop}) == 0 then
            row.questState = {label = "Skipped"}
        end
        local shortStatus, color = stepState(stop, row.questState, presentation)
        row.status = shortStatus
        local quest = ns.CatalogueQuest(stop.id)
        local level = quest and (quest.minLevel or quest.level)
        if shortStatus == "Later" or string.match(shortStatus or "", "^Later") then shortStatus = "Later" .. (level and (" " .. level) or "")
        elseif shortStatus == "Optional, on the way" then shortStatus = "" end
        row.state:SetText(shortStatus)
        local stateColor = color == "green" and ns.UIColors.success
            or color == "gold" and ns.UIColors.gold
            or current and ns.UIColors.text or ns.UIColors.muted
        row.state:SetTextColor(unpack(stateColor))
        row.stop, row.step = stop, stop.guideStep or index; row:Show()
        row.abandon:SetShown(stop.inLogLowValue == true)
        row.keep:SetShown(stop.inLogLowValue == true)
        end
    end
    layout(frame); frame.rendering = nil
end

ns.On("PLAYER_REGEN_ENABLED", function()
    local frame = ns.guideQuestList
    if not frame or not frame:IsShown() then return end
    if frame.resumePlan then
        local resume = frame.resumePlan
        frame.resumePlan = nil
        resume()
    elseif frame.refreshPending then ns.RenderGuideQuestList() end
end)

function ns.ShowGuideQuestList(guide)
    if not guide or not (guide.fullGuide or guide.mode == "travel") then return end
    if ns.RouteInCombat() then ns.Print("Leave combat to open the quest list."); return end
    local frame = create()
    frame.generation = frame.generation + 1
    local generation = frame.generation
    local current = ns.routeSelection
    if current and current.key == guide.key then guide = current end
    frame.plan, frame.visiblePlan, frame.xpGuide, frame.offset, frame.guide, frame.startGuide = nil, nil, nil, 0, guide, guide
    frame.showAlsoInZone, frame.sourcePlan, frame.resumePlan = false, nil, nil
    frame.start:SetEnabled(true); frame.more:Hide()
    frame.title:SetText(guide.title or (guide.zone .. " leveling guide"))
    frame.efficiency:SetShown(guide.mode == "zone" or guide.mode == "bundle")
    frame.efficiency.caption:SetText(ns.GuideEfficiencyMode(guide) == "complete" and "Efficient" or "Complete zone")
    frame:SetFrameLevel((ns.window and ns.window:GetFrameLevel() or 0) + 30)
    frame.summary:SetText("Preparing the ordered quest list… You can start the route now.")
    frame:Show(); ns.RenderGuideQuestList()
    if guide.mode == "travel" then
        frame.plan, frame.startGuide = {}, guide
        frame.start:SetEnabled(true); ns.RenderGuideQuestList(); return
    end
    local existing = guide.fixedPlan
    local copy = {}; for key, value in pairs(guide) do copy[key] = value end
    local job = not existing and coroutine.create(function() return ns.GenerateFixedGuide(copy, true) end)
    local function advance()
        if frame.generation ~= generation or not frame:IsShown() then return end
        if ns.RouteInCombat() then frame.resumePlan = advance; return end
        local okay, plan = true, existing
        if job then okay, plan = coroutine.resume(job) end
        if not okay then frame.summary:SetText("Couldn't load the quest list. Start route is still available."); return end
        if job and coroutine.status(job) ~= "dead" then ns.After("timer:GuideQuestList", 0.01, advance); return end
        setPlan(frame, current == guide and guide or copy, plan)
        ns.RenderGuideQuestList()
    end
    if existing then advance()
    elseif C_Timer and type(C_Timer.After) == "function" then ns.After("timer:GuideQuestList", 0.01, advance)
    else frame.summary:SetText("Quest list unavailable.") end
end
