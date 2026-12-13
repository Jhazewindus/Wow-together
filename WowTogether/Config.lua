local addonName, ns = ...

local defaults = {autoAccept = false, npcHints = true, nameplateHints = true, classQuests = true,
    dungeonPrompts = true, zonePrompts = true, trackerOpacity = 0.08,
    trackerHeight = 350, circuitRadius = 0.16, circuitLimit = 6, mapLegend = true, routeArrow = true, walkingPaths = true,
    currentQuestsFirst = true, nearbyPickups = true, fullRoute = false, routeAhead = 2, autoTurnIn = false,
    scanSkipped = false, distanceUnits = "yards", trackerAuto = true, autoSelectQuests = false,
    suggestFlights = true, autoFly = false, nearbyFlights = true, corpseArrow = true, npcMarker = "star", recordQuestData = true,
    useLearnedQuests = true, exportCharacterNames = false, fixedZoneGuides = true,
    standaloneArrow = true, standaloneArrowScale = 1, minimapRoute = true, pathingEngine = "auto", travelNetwork = true, learnRoads = true, shareRoads = true, shareObservations = true, learnObjectives = true, useHearthstone = true, soloMode = false, questGiverStars = true, patrolHints = true, eliteSpawnHints = true, hearthstoneTips = true,
    guideOpaque = true, guidePeek = true, highlightGuideQuest = true, classTraining = true,
    guideGlance = false, uiNext = false,
    inventoryServices = true, restockSupplies = true, supplyTarget = 20, groupFinderRoles = true,
    unitNumbers = false, xpModel = false, debugReasons = false, partyMode = "ask", deathSound = true,
    -- Skilling path (ProfessionPath.lua).
    professionPathMode = "balanced", professionVendorResale = true, professionVendorRecipes = false, professionPerk = false,
    gatheringTips = true, travelButton = true, autoShareQuests = "ask", levelingPathStrip = true, finishNearlyDone = "85", questCleanup = "ask", levelingPath = true, soloEliteQuests = false, questLevelsAbove = "2"}

function ns.Option(key)
    local handled, value = ns.FirstHook("optionGet", key)
    if handled then return value end
    local stored = ns.db and ns.db.config and ns.db.config[key]
    if key == "shareObservations" and stored == nil and ns.db and ns.db.config then stored = ns.db.config.shareRoads end
    if stored == nil then return defaults[key] end
    return stored
end

function ns.PartyFeaturesEnabled()
    local mode = ns.Option("partyMode")
    if mode == "never" then return false end
    if mode == "always" then return true end
    return ns.partyModeTemporary == true
end

local sections = {
    {"leveling", "Leveling", {
        {"fixedZoneGuides", "Keep the zone guide order fixed", "Follow the guide's planned order. Turn this off to plan around your current quests and location."},
        {"nearbyPickups", "Add useful nearby quests", "Add eligible quests when their giver is close to your planned pickup route."},
        {"classQuests", "Include class quests", "Show quests that are only available to your class."},
        {"classTraining", "Suggest class training", "Add a nearby trainer stop at even levels when it fits the route."},
        {"zonePrompts", "Suggest the next zone", "Offer a suitable neighbouring zone when your level and progress are a good fit."},
        {"scanSkipped", "Recheck skipped quests on scan", "A successful scan clears skips for this guide so eligible quests can return."},
        {"circuitRadius", "Nearby quest detours", "Limit extra walking when adding a nearby pickup.", {{0.10, "Shortest"}, {0.16, "Small"}, {0.22, "Wider"}}}},
        "Set how zone guides choose quests and suggest your next area."},
    {"dungeons", "Dungeon quests", {
        {"dungeonPrompts", "Suggest dungeon quests", "Offer dungeon quests when you reach their pickup level. Earlier chain quests may still be needed."}},
        "Choose when dungeon quests appear in your route."},
    {"quests", "Quest log and dialogs", {
        {"highlightGuideQuest", "Highlight the current guide quest", "Select it in the game quest log and show Blizzard's map highlights when supported."},
        {"autoSelectQuests", "Open guide quests at NPCs", "Open a suitable guide quest or ready turn-in when you talk to its NPC."},
        {"autoAccept", "Auto-accept guide quests", "Accept only an opened quest that belongs to your active guide."},
        {"autoTurnIn", "Auto-turn in quests with no reward choice", "Turn in when the dialog opens if there is no reward to choose."}},
        "Choose how the addon uses the quest log and handles NPC dialogs."},
    {"navigation", "Arrow and display", {
        {"uiNext", "Use the new Hub beta", "Try the Play, Group and Browse layout. Turn it off to return to the current Hub."},
        {"routeArrow", "Show the guide window", "Show the current step, direction and guide controls."},
        {"walkingPaths", "Follow walking paths (needs Polestar)", "With the Polestar addon installed, the arrow follows its real walking paths round cliffs and through gates. Loads Polestar's maps: tens of MB of memory."},
        {"guideOpaque", "Solid guide background", "Use a solid background for easier reading; turn off for a translucent panel."},
        {"guideGlance", "Glance mode", "Show one short line for the current step; click the step counter to switch."},
        {"guidePeek", "Preview the next guide step", "Show one muted next-step preview below the current instruction."},
        {"standaloneArrow", "Show the floating direction arrow", "Show a large, separately movable arrow above the guide card."},
        {"standaloneArrowScale", "Direction arrow size", "Set the floating arrow size from 75% to 150%.", {{0.75, "75%"}, {1, "100%"}, {1.25, "125%"}, {1.5, "150%"}}},
        {"minimapRoute", "Draw the route on the minimap", "Show the current travel line and next stops on the minimap, clipped to its edge."},
        {"pathingEngine", "Path routing", "Use AzerothGPS for road-aware routing when its companion API is installed. Wow Together keeps choosing guide objectives; AzerothGPS replaces its current trip with the active guide leg. If unavailable or the target has no map position, Wow Together uses its own pathing.", {{"auto", "AzerothGPS when available"}, {"native", "Wow Together"}, {"azerothgps", "AzerothGPS only"}}},
        {"distanceUnits", "Distance units", "Choose the unit shown below the arrow.", {{"yards", "Yards"}, {"metres", "Metres"}}},
        {"mapLegend", "Show map route details", "Show a short route explanation below the world map."},
        {"unitNumbers", "Always show health and resource numbers", "Keep numbers visible on Blizzard's unit bars. Turn off to restore your previous setting."}},
        "Choose what you see while following a guide step."},
    {"travel", "Travel and tips", {
        {"travelNetwork", "Use mapped travel routes", "Route through known terrain points, zone links, city gates and transports."},
        {"learnRoads", "Learn roads as you walk", "Record the ground you walk so routes follow real paths around hills, rivers and walls in every zone."},
        {"shareObservations", "Share observations with your party", "Share walked ground and observed quest locations with party members."},
        {"useHearthstone", "Use Hearthstone and teleports", "Route through your Hearthstone or class teleports when that is quicker than walking or flying."},
        {"travelButton", "Clickable Hearthstone and teleports", "Show a button on the guide window when the next step is your Hearthstone or a teleport. It is used only when you click it."},
        {"suggestFlights", "Suggest faster flight paths", "Suggest a flight you have unlocked when it should save time."},
        {"nearbyFlights", "Suggest nearby flight masters", "Point out a friendly unlearned flight master near you or your route."},
        {"autoFly", "Select suggested flights automatically", "Select the route's flight when its flight-master map is open, outside combat."},
        {"hearthstoneTips", "Suggest useful inns", "Suggest setting your hearthstone when a nearby inn could help later."},
        {"corpseArrow", "Guide me to my corpse", "Temporarily point to your corpse while you are a ghost, then resume the guide."}},
        "Choose which travel options and nearby tips the guide uses."},
    {"markers", "Quest markers", {
        {"npcHints", "Mark quest NPCs and items", "Mark useful NPCs beside their names and quest items in tooltips."},
        {"nameplateHints", "Show markers beside nameplates", "Show or hide quest markers beside unit names. Markers are hidden in combat."},
        {"questGiverStars", "Star guide quest givers", "Show a gold star over an eligible quest giver in your selected guide."},
        {"patrolHints", "Show quest giver patrols", "Show known wandering paths on the map."},
        {"eliteSpawnHints", "Show elite spawn points", "Show known spawn points while the matching elite quest step is active."},
        {"npcMarker", "Enemy marker style", "Choose the marker beside quest enemies.", {{"star", "Star"}, {"cross", "Cross"}, {"skull", "Skull"}, {"quest", "Quest !"}}}},
        "Choose which quest targets are marked in the world."},
    {"party", "Party and group finder", {
        {"autoShareQuests", "Share quests with my party", "Offer your shareable quests to the party. Asking first shows one question per zone or dungeon; the other choices share without asking. Works with anyone, addon or not; never in raids.", {{"ask", "Ask me for each zone or dungeon"}, {"area", "This zone or dungeon, without asking"}, {"all", "Every quest, without asking"}, {"off", "Off"}}},
        {"partyMode", "Party mode", "Ask when you join a party, always enable party guides, or never use party features.", {{"ask", "Ask me"}, {"always", "Always"}, {"never", "Never"}}},
        {"groupFinderRoles", "Add filters to Looking For Group", "Filter Blizzard's player list by role and class."},
        {"trackerAuto", "Show party progress when grouped", "Show in a party; hide when solo or in a raid. You can close it for this session."},
        {"trackerOpacity", "Party panel background", "Choose how dark the progress panel appears.", {{0, "Clear"}, {0.08, "Light"}, {0.25, "Medium"}, {0.5, "Dark"}}},
        {"trackerHeight", "Party panel height", "Choose how many members appear before scrolling.", {{220, "Compact"}, {350, "Standard"}, {500, "Tall"}}}},
        "Set up group finder filters and party progress."},
    {"services", "Bags and supplies", {
        {"inventoryServices", "Suggest vendor stops", "Suggest a nearby vendor when bags are nearly full or gear is badly damaged."},
        {"restockSupplies", "Suggest food and drink", "Suggest basic food or mana drink when your supply is low. Buying stays manual."},
        {"supplyTarget", "Food and drink amount", "How many of each to carry after a restock.", {{10, "10 each"}, {20, "20 each"}, {40, "40 each"}}}},
        "Optional stops for bags, repairs, food and drink."},
    {"professions", "Professions", {
        {"professionPathMode", "Skilling path prefers", "Cheapest spends the least gold even when it means more crafts. Fastest picks fewer, quicker crafts. Balanced counts one second of crafting as one silver.", {{"gold", "Cheapest"}, {"balanced", "Balanced"}, {"speed", "Fastest"}}},
        {"professionVendorResale", "Count what vendors pay for crafts", "Subtract the vendor price of what you craft from each step's cost. Turn it off if you keep or give away what you make."},
        {"professionVendorRecipes", "Use recipes sold by vendors", "Let the path use recipes you would first have to buy from a vendor. Stretches that no trainer recipe covers use them either way, and say so."},
        {"professionPerk", "I have the Working Overtime perk", "The Legacy perk gives a 10% better chance of a skill point. Tick it so craft counts and costs allow for it."},
        {"gatheringTips", "Gathering tips when entering a zone", "One chat line, once per zone, when veins, herbs or beasts there still give your Mining, Herbalism or Skinning skill."},
    }, "How crafting paths are chosen. Nothing is bought, trained or crafted for you."},
    {"data", "Quest data and saved progress", {
        {"finishNearlyDone", "Finish quests you have nearly done", "Before a zone is left, quests in your log that are this far along are finished and turned in, even when their experience is low for your level. Finished quests are always turned in first.", {{"85", "From 85% done"}, {"70", "From 70% done"}, {"off", "Off"}}},
        {"questCleanup", "Clean quests no longer worth doing from my log", "After a level-up, quests in your log that pay almost nothing at your level, lead to nothing worthwhile and are not finished or nearly finished can be abandoned. Abandoning cannot be undone.", {{"ask", "Ask me, with the list"}, {"auto", "Abandon them without asking"}, {"off", "Off"}}},
        {"levelingPathStrip", "Show the leveling path under the guide window", "One line under the guide window, also in Glance: the level this zone takes you to, the zone after it and your XP per hour. Click it for the whole path."},
        {"questLevelsAbove", "Quests above my level", "Quests further above your level than this wait until you have the levels, even when they are already in your log or lead to a later quest. Finished and nearly finished quests are not held back.", {{"2", "Up to 2 levels above"}, {"3", "Up to 3 levels above"}, {"any", "Any level"}}},
        {"soloEliteQuests", "Include elite quests when I play alone", "Elite and raid quests are set aside while you are not in a group, so the guide does not send you to them. Tick this to have them planned anyway."},
        {"levelingPath", "Leveling path", "Work out which zones to quest in next and the level each should leave you at. Shown on the main window and under the guide window; Follow path chains the zone guides."},
        {"xpModel", "Experimental: let quest XP decide which quests to skip", "Lets the guide drop quests it judges not worth their experience. Its judgement is not reliable yet: it can leave a guide with no steps. Off unless you want to try it."},
        {"debugReasons", "Guide reason codes (advanced)", "Include internal policy reason codes in guide tooltips."},
        {"recordQuestData", "Record quest offers and progress", "Save up to 300 local observations for guide research. Exports are manual."},
        {"learnObjectives", "Learn objective areas as you play", "Record your own location when an objective counter advances. These observations stay local unless party sharing is enabled."},
        {"useLearnedQuests", "Use observed quest prerequisites", "Use confirmed unlock patterns for your faction and client build."},
        {"exportCharacterNames", "Name characters in guide findings", "Include character names in guide findings. Quest research exports never include them."}},
        "Manage local quest research and saved guide skips."},
    {"fun", "Fun", {
        {"deathSound", "Play a sound when you die", "Play a short sound locally when your character dies."}},
        "Optional local sound effects."}
}

function ns.InitializeConfig()
    if type(ns.db.config) ~= "table" then ns.db.config = {} end
    if ns.db.config.partyMode == nil then
        ns.db.config.partyMode = ns.db.config.soloMode == true and "never" or "ask"
    end
    if ns.db.config.shareObservations == nil then ns.db.config.shareObservations = ns.db.config.shareRoads ~= false end
    -- Adopt the requested star default once; later explicit choices survive.
    -- The XP model is off by default again. A test build switched it on for
    -- everyone after measuring only its speed; in play it then filed quests
    -- worth doing as "low value" and left the guide with no steps (a quest
    -- in the log worth ~15,800 XP for a ~28 minute trip was skipped). Installs
    -- that were moved to "on" are moved back, once. The leveling path does
    -- not need it and has its own setting.
    -- Quest sharing asks first. An install that carries the earlier "share
    -- without asking" default moves to asking, once.
    if not ns.db.config.shareAskDefault then
        if ns.db.config.autoShareQuests == "area" then ns.db.config.autoShareQuests = "ask" end
        ns.db.config.shareAskDefault = true
    end
    if not ns.db.config.xpModelOffAgain then
        ns.db.config.xpModel = false
        ns.db.config.xpModelOffAgain = true
    end
    if not ns.db.config.starMarkerDefault then
        if ns.db.config.npcMarker == "cross" then ns.db.config.npcMarker = "star" end
        ns.db.config.starMarkerDefault = true
    end
    ns.db.config.betaPickupCheck = nil -- Retired: this API measures sharing, not pickup eligibility.
    ns.db.config.professionBatch = nil -- Craft quantities now belong to the guide.
    for key, value in pairs(defaults) do
        local configured = ns.db.config[key]
        if type(configured) ~= type(value) or (type(configured) == "number"
            and (configured ~= configured or configured == math.huge or configured == -math.huge)) then ns.db.config[key] = value end
    end
    if ns.db.config.partyMode ~= "ask" and ns.db.config.partyMode ~= "always" and ns.db.config.partyMode ~= "never" then
        ns.db.config.partyMode = "ask"
    end
    ns.db.config.trackerOpacity = math.max(0, math.min(0.8, ns.db.config.trackerOpacity))
    ns.db.config.trackerHeight = math.max(180, math.min(600, ns.db.config.trackerHeight))
    ns.db.config.circuitRadius = math.max(0.08, math.min(0.24, ns.db.config.circuitRadius))
    ns.db.config.circuitLimit = math.max(2, math.min(6, math.floor(ns.db.config.circuitLimit)))
    ns.db.config.routeAhead = math.max(0, math.min(2, math.floor(ns.db.config.routeAhead)))
    if ns.db.config.standaloneArrowScale ~= 0.75 and ns.db.config.standaloneArrowScale ~= 1
        and ns.db.config.standaloneArrowScale ~= 1.25 and ns.db.config.standaloneArrowScale ~= 1.5 then
        ns.db.config.standaloneArrowScale = 1
    end
    if ns.db.config.distanceUnits ~= "yards" and ns.db.config.distanceUnits ~= "metres" then ns.db.config.distanceUnits = "yards" end
    if ns.db.config.pathingEngine ~= "auto" and ns.db.config.pathingEngine ~= "native" and ns.db.config.pathingEngine ~= "azerothgps" then ns.db.config.pathingEngine = "auto" end
    if ns.db.config.npcMarker ~= "star" and ns.db.config.npcMarker ~= "cross" and ns.db.config.npcMarker ~= "skull" and ns.db.config.npcMarker ~= "quest" then ns.db.config.npcMarker = "star" end
    if ns.db.config.supplyTarget ~= 10 and ns.db.config.supplyTarget ~= 20 and ns.db.config.supplyTarget ~= 40 then ns.db.config.supplyTarget = 20 end
end

function ns.SetOption(key, value)
    local handled, result = ns.FirstHook("optionSet", key, value)
    if handled then return result end
    if defaults[key] == nil or type(value) ~= type(defaults[key]) then return end
    local changed = ns.Option(key) ~= value
    if key == "recordQuestData" and ns.Option(key) ~= value then ns.ResearchCaptureBoundary() end
    local pathOption = key == "professionPathMode" or key == "professionVendorResale"
        or key == "professionVendorRecipes" or key == "professionPerk"
    ns.db.config[key] = value
    ns.InitializeConfig()
    if key == "unitNumbers" then
        if ns.ApplyUnitNumbers then ns.ApplyUnitNumbers() end
        if ns.RenderSettings then ns.RenderSettings() end
        return
    end
    if key == "guideOpaque" then
        ns.UpdateNavigationBackground()
        if ns.RenderSettings then ns.RenderSettings() end
        return
    end
    -- A changed preference changes the path: recalculate what is on screen.
    if pathOption and ns.ProfessionPathOptionsChanged then ns.ProfessionPathOptionsChanged() end
    if key == "uiNext" and ns.UpdateHubMode then ns.UpdateHubMode() end
    if key == "soloMode" and changed then
        ns.db.config.partyMode = value and "never" or "always"
        ns.partyModeTemporary = nil
        if ns.ApplyPartyMode then ns.ApplyPartyMode() end
    end
    if key == "partyMode" and changed then
        ns.partyModeTemporary = nil
        if ns.ApplyPartyMode then ns.ApplyPartyMode() end
        if ns.HandlePartyModeRoster then ns.HandlePartyModeRoster() end
    end
    if key == "inventoryServices" and not value then ns.ClearInventoryService() end
    if key == "inventoryServices" and value or key == "restockSupplies" or key == "supplyTarget" then ns.QueueServiceInventory() end
    ns.flightPlanCache = nil
    ns.ResetTravelPath()
    if key == "nearbyPickups" or key == "useLearnedQuests" then ns.forceRouteReplan, ns.routeSignature = true, nil end
    if key == "classQuests" and changed then
        ns.navigationPreview, ns.routeSignature, ns.forceRouteReplan = nil, nil, true
        -- Apply immediately even if the main window is hidden or being resized.
        ns.UpdateSelectedRoute(nil, ns.NewQuestQuery())
    end
    if ns.RenderSettings then ns.RenderSettings() end
    if ns.UpdateNPCHints then ns.UpdateNPCHints() end
    if ns.DrawRoute then ns.DrawRoute() end
    ns.Refresh()
end

function ns.AutoAcceptOpenedQuest(id)
    if not ns.Option("autoAccept") or type(AcceptQuest) ~= "function" or ns.RouteInCombat()
        or not ns.GuideInteger(id) or id <= 0 or ns.active[id] or ns.autoAcceptAttempt == id then return end
    if not ns.CanAutoAcceptGuideQuest(id) then return end
    if type(CanAcceptQuest) == "function" then
        local allowed = CanAcceptQuest()
        if not ns.Public(allowed) or allowed ~= true then return end
    end
    ns.autoAcceptAttempt = id
    -- Opt-in, one eligible opened pickup in the selected guide only.
    AcceptQuest()
    ns.ScheduleSync()
end

function ns.CreateSettings()
    local frame = CreateFrame("Frame", "WowTogetherSettings", UIParent, "BackdropTemplate")
    ns.settings = frame
    frame:SetSize(620, 550); frame:SetPoint("CENTER"); frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true); ns.UIPanel(frame, ns.UIColors.background)
    frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving); frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    local title = ns.UILabel(frame, "GameFontNormalLarge", 20)
    title:SetPoint("TOPLEFT", 22, -18); title:SetText("Settings")
    ns.UIClose(frame); ns.UIDivider(frame, -89)
    frame.checks, frame.dropdowns, frame.pages, frame.values = {}, {}, {}, {}
    local choices = {}
    for _, section in ipairs(sections) do
        choices[#choices + 1] = {section[1], section[2]}
        local page = CreateFrame("Frame", nil, frame)
        page:SetPoint("TOPLEFT", 22, -104); page:SetSize(576, 374); frame.pages[section[1]] = page
        page.heading = ns.UILabel(page, "GameFontNormal", 13)
        page.heading:SetPoint("TOPLEFT", 32, -2); page.heading:SetSize(540, 18); page.heading:SetWordWrap(false)
        page.heading:SetText(section[2])
        page.description = ns.UILabel(page, nil, 10)
        page.description:SetPoint("TOPLEFT", 32, -22); page.description:SetSize(540, 28); page.description:SetWordWrap(true)
        page.description:SetJustifyV("TOP"); page.description:SetText(section[4]); page.description:SetTextColor(unpack(ns.UIColors.muted))
        local cursor = 54
        for _, entry in ipairs(section[3]) do
            local key = entry[1]
            local caption = ns.UILabel(page, "GameFontNormal", 12)
            caption:SetPoint("TOPLEFT", 32, -cursor); caption:SetSize(entry[4] and 318 or 544, 16); caption:SetWordWrap(false); caption:SetText(entry[2])
            local help = ns.UILabel(page, nil, 10)
            help:SetPoint("TOPLEFT", 32, -cursor - 18); help:SetWidth(540); help:SetHeight(42); help:SetWordWrap(true); help:SetJustifyV("TOP"); help:SetText(entry[3]); help:SetTextColor(unpack(ns.UIColors.muted))
            local measured = ns.ReadPublic(help.GetStringHeight, help)
            local helpHeight = type(measured) == "number" and math.max(16, math.min(42, measured)) or 30
            help:SetHeight(helpHeight)
            if entry[4] then
                local select = ns.UIDropdown(page, entry[4], 200, function(value) ns.SetOption(key, value) end)
                select:SetPoint("TOPRIGHT", -4, -cursor + 4); frame.dropdowns[key] = select
            else
                local check = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
                check:SetSize(24, 24); check:SetPoint("TOPLEFT", 0, -cursor + 2)
                check:SetScript("OnClick", function(self) ns.SetOption(key, self:GetChecked() == true) end)
                frame.checks[key] = check
            end
            cursor = cursor + 18 + helpHeight + 10
        end
        page.optionsHeight = cursor + 4
        page.contentHeight = page.optionsHeight
        page:Hide()
    end
    local research = frame.pages.data
    local instructions = ns.UILabel(research, nil, 11)
    local extraTop = research.optionsHeight + 8
    instructions:SetPoint("TOPLEFT", 32, -extraTop); instructions:SetSize(520, 64); instructions:SetWordWrap(true); instructions:SetJustifyV("TOP")
    instructions:SetText("For useful findings, check the quest giver before and after a chain step. Export after your session and share the text file with the tester name.")
    local export = ns.UIButton(research, "Export quest data", 150, ns.ShowQuestResearch)
    local buttonTop = extraTop + 72
    export:SetPoint("TOPLEFT", 32, -buttonTop)
    frame.researchExport = export
    frame.findingsExport = ns.UIButton(research, "Export guide findings", 175, ns.ShowGuideFindings)
    frame.findingsExport:SetPoint("TOPLEFT", 194, -buttonTop)
    local reset = ns.UIButton(research, "Reset guide skips", 135, ns.ResetGuideSkips)
    reset:SetPoint("TOPRIGHT", -4, -buttonTop)
    ns.UIHelp(reset, "Clear saved quest and step skips for this character across every guide and zone. Quest completion is unchanged.")
    frame.resetSkips = reset
    research.contentHeight = buttonTop + 38
    frame.section = ns.UIDropdown(frame, choices, 280, function(key) frame.sectionKey = key; ns.RenderSettings() end)
    frame.section:SetPoint("TOPLEFT", 22, -51); frame.sectionKey = "leveling"
    frame.note = ns.UILabel(frame, nil, 11)
    frame.note:SetPoint("BOTTOMLEFT", 22, 16); frame.note:SetWidth(390); frame.note:SetHeight(28); frame.note:SetTextColor(unpack(ns.UIColors.muted))
    frame.note:Hide()
    frame:Hide()
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "WowTogetherSettings") end
    ns.RunHooks("settingsCreated", frame)
end

function ns.RenderSettings()
    if not ns.settings then return end
    local page = ns.settings.pages[ns.settings.sectionKey]
    local height = math.max(240, 104 + page.contentHeight + 64)
    if ns.settings:GetHeight() ~= height then
        -- Keep the title in place while switching between short/long pages.
        local left, top = ns.ReadPublic(ns.settings.GetLeft, ns.settings), ns.ReadPublic(ns.settings.GetTop, ns.settings)
        if type(left) == "number" and type(top) == "number" then
            ns.settings:ClearAllPoints(); ns.settings:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        end
        ns.settings:SetHeight(height)
    end
    page:SetHeight(page.contentHeight)
    for key, check in pairs(ns.settings.checks) do check:SetChecked(ns.Option(key)) end
    for key, control in pairs(ns.settings.dropdowns) do control:SetChoice(ns.Option(key)) end
    for key, page in pairs(ns.settings.pages) do page:SetShown(key == ns.settings.sectionKey) end
    ns.settings.section:SetChoice(ns.settings.sectionKey)
end

function ns.ToggleSettings()
    ns.settings:SetShown(not ns.settings:IsShown()); ns.RenderSettings()
end
