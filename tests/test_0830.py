"""Dungeon preparation: all-zone collections, prerequisites and pickup UI."""
import json
from pathlib import Path
import unittest

from test_addon import Client
from test_050 import solo, dungeon, world_positions
from test_routes import catalogue, quest, map_canvas, guide as quest_guide
from test_0817 import shipped, groups as shipped_groups


def guide_for(c, group, pickup_quest_id=None):
    result = c.ns.DungeonGuide(group, pickup_quest_id)
    return result[0] if isinstance(result, tuple) else result


def group(c, data):
    for q in data.values():
        q.setdefault('categoryPath', 'dungeons/test-cavern')
    catalogue(c, data)
    c.ns.db.dungeonEntrances = c.lua.table_from({'test-cavern': {'mapID': 501, 'x': .9, 'y': .8}}, recursive=True)
    return next(g for g in c.ns.DungeonGroups().values() if g.key == 'test-cavern')


def accept(c, *ids):
    c.lua.globals().entries = c.lua.table_from([{'questID': i, 'title': 'Accepted', 'isHeader': False} for i in ids], recursive=True)
    c.ns.ReadQuests()


class DungeonCollectionTests(unittest.TestCase):
    def test_all_dungeon_quest_page_audit_has_hashed_sources_and_reviewed_edges(self):
        root = Path(__file__).resolve().parents[1]
        audit = json.loads((root / 'research/dungeon-prerequisite-audit-2026-11-06/audit.json').read_text())
        self.assertEqual(audit['scope']['dungeonEntries'], 28)
        self.assertEqual(audit['scope']['questPagesCaptured'], 341)
        self.assertEqual(audit['scope']['errors'], 0)
        self.assertEqual(len(audit['sources'][0]['captures']), 341)
        self.assertEqual(len(audit['confirmedMissingLinks']), 7)
        for row in audit['sources'][0]['captures']:
            self.assertEqual(row['status'], 200)
            self.assertEqual(len(row['sha256']), 64)

    def test_all_twenty_six_pickups_across_three_maps_are_retained(self):
        c = solo(); world_positions(c)
        g = group(c, {i: quest(str(i), map_id=501 + (i % 3)) for i in range(900, 926)})
        route = c.ns.BuildDungeonRoute(guide_for(c, g), True)
        self.assertEqual({s.id for s in route.stops.values() if s.kind == 'a'}, set(range(900, 926)))
        self.assertEqual(len(route.stops), 27)
        self.assertTrue(route.stops[27].dungeonEntrance)
        self.assertFalse(route.partial)
        self.assertGreater(route.otherMaps, 0)

    def test_required_chain_is_collected_completed_then_goal_picked_up(self):
        c = solo()
        g = group(c, {900: quest('Dungeon goal', previousQuest=899),
                      899: quest('Outside prerequisite', categoryPath='kalimdor/test-coast')})
        guide = guide_for(c, g)
        route = c.ns.BuildDungeonRoute(guide, True)
        steps = [(s.id, s.kind) for s in route.stops.values() if not s.dungeonEntrance]
        self.assertEqual(steps, [(899, 'a'), (899, 'q'), (899, 't'), (900, 'a')])
        self.assertTrue(route.stops[4].planned)
        self.assertEqual({r.id for r in guide.records.values()}, {899, 900})

    def test_live_lordaeron_quests_collect_their_new_prerequisite_chains(self):
        c = shipped(20)
        group = shipped_groups(c)['ruins-of-lordaeron']
        guide = guide_for(c, group)
        self.assertEqual(list(guide.collectionDependencies[92422].values()), [99156])
        self.assertEqual(list(guide.collectionDependencies[99156].values()), [356])
        self.assertEqual(list(guide.collectionDependencies[95216].values()), [451])
        self.assertEqual(list(guide.collectionDependencies[451].values()), [450])
        self.assertEqual(list(guide.collectionDependencies[450].values()), [447])

        route = c.ns.BuildDungeonRoute(guide, False)
        positions = {(stop.id, stop.kind): index for index, stop in enumerate(route.stops.values())}
        for parent, child in ((356, 99156), (99156, 92422),
                              (447, 450), (450, 451), (451, 95216)):
            with self.subTest(parent=parent, child=child):
                self.assertLess(positions[(parent, 't')], positions[(child, 'a')])

    def test_all_dungeon_prerequisites_found_in_current_sources_are_collected_first(self):
        c = shipped()
        dungeon_groups = shipped_groups(c)
        guides = {key: guide_for(c, dungeon_groups[key]) for key in
                  ('uldaman', 'wailing-caverns', 'blackrock-depths')}
        for dungeon, child, parent in (('uldaman', 2341, 2340),
                                       ('wailing-caverns', 1489, 880),
                                       ('blackrock-depths', 4002, 4001)):
            with self.subTest(dungeon=dungeon, parent=parent, child=child):
                self.assertIn(parent, list(guides[dungeon].collectionDependencies[child].values()))

        # Hamuul's prerequisite has known outdoor route stages, so verify the
        # guide orders its completed hand-in before the dungeon quest pickup.
        route = c.ns.BuildDungeonRoute(guides['wailing-caverns'], False)
        positions = {(stop.id, stop.kind): index for index, stop in enumerate(route.stops.values())}
        self.assertLess(positions[(880, 't')], positions[(1489, 'a')])

        self.assertEqual(c.ns.CatalogueQuest(7429).previousQuest, 5525)
        # These repeatable objectives are intentionally not collected by the
        # automatic dungeon-preparation guide, but their faction alternatives
        # remain available to any flow that explicitly selects one.
        for child in (7483, 7484, 7485):
            quest = c.ns.CatalogueQuest(child)
            self.assertEqual(set(quest.prerequisiteAny.values()), {7481, 7482})

    def test_shared_prerequisite_runs_once_and_both_goals_follow_return(self):
        c = solo()
        g = group(c, {900: quest(previousQuest=899), 901: quest(previousQuest=899),
                      899: quest(categoryPath='kalimdor/test-coast')})
        route = c.ns.BuildDungeonRoute(guide_for(c, g), True)
        steps = [(s.id, s.kind) for s in route.stops.values() if not s.dungeonEntrance]
        self.assertEqual(steps.count((899, 'a')), 1)
        for id in (900, 901): self.assertLess(steps.index((899, 't')), steps.index((id, 'a')))

    def test_confirmed_beta_offer_can_override_only_marked_older_prerequisites(self):
        for source, expected in (('Published converted-baseline prerequisites', {900}), ('Beta source', {899, 900})):
            c = solo()
            g = group(c, {900: quest(previousQuest=899, prerequisiteSource=source),
                          899: quest(categoryPath='kalimdor/test-coast')})
            c.ns.offered[900] = True
            guide = guide_for(c, g)
            self.assertEqual({r.id for r in guide.records.values()}, expected)

    def test_accepted_goal_does_not_start_an_obsolete_prerequisite_chain(self):
        c = solo(); g = group(c, {900: quest(previousQuest=899), 899: quest(categoryPath='kalimdor/test-coast')})
        accept(c, 900)
        guide = guide_for(c, g)
        self.assertEqual({r.id for r in guide.records.values()}, {900})
        route = c.ns.BuildDungeonRoute(guide, True)
        self.assertEqual(len(route.stops), 1); self.assertTrue(route.stops[1].dungeonEntrance)

    def test_accepted_goal_stays_collected_when_published_level_is_stale(self):
        c = solo(); g = group(c, {900: quest(minLevel=20, level=25)})
        accept(c, 900)
        guide = guide_for(c, g)
        self.assertIsNotNone(guide)
        route = c.ns.BuildDungeonRoute(guide, True)
        self.assertEqual(len(route.stops), 1); self.assertTrue(route.stops[1].dungeonEntrance)

    def test_actual_offer_with_unknown_pickup_level_does_not_use_target_level_as_a_gate(self):
        c = solo(); g = group(c, {900: quest(minLevel=None, level=25)})
        self.assertIsNone(guide_for(c, g))
        c.ns.offered[900] = True
        guide = guide_for(c, g)
        self.assertEqual(c.ns.BuildDungeonRoute(guide, True).stops[1].id, 900)

    def test_any_prerequisite_picks_one_compatible_branch_and_does_not_infer_candidates(self):
        c = solo()
        g = group(c, {900: quest(prerequisiteAny=[897, 898]), 901: quest(prerequisiteCandidates=[896]),
                      897: quest('Wrong faction', side='Alliance', categoryPath='kalimdor/test-coast'),
                      898: quest('Matching branch', categoryPath='kalimdor/test-coast'),
                      896: quest('Unproven', categoryPath='kalimdor/test-coast')})
        guide = guide_for(c, g)
        ids = {r.id for r in guide.records.values()}
        self.assertIn(898, ids); self.assertNotIn(897, ids); self.assertNotIn(896, ids)

    def test_unmapped_or_unavailable_prerequisite_does_not_bypass_gate(self):
        for changes in ({'starts': [], 'objectives': [], 'ends': []}, {'minLevel': 20}):
            c = solo()
            g = group(c, {900: quest(previousQuest=899),
                          899: quest(categoryPath='kalimdor/test-coast', **changes)})
            route = c.ns.BuildDungeonRoute(guide_for(c, g), True)
            self.assertFalse(any(s.id == 900 or s.dungeonEntrance for s in route.stops.values()))
            self.assertEqual(route.missing, 1)
            self.assertTrue(route.partial)

    def test_other_faction_prerequisite_is_not_a_gate_for_this_character(self):
        c = solo()
        g = group(c, {900: quest(previousQuest=899),
                      899: quest(categoryPath='kalimdor/test-coast', side='Alliance')})
        route = c.ns.BuildDungeonRoute(guide_for(c, g), True)
        self.assertIn(900, {s.id for s in route.stops.values()})
        self.assertTrue(route.stops[len(route.stops)].dungeonEntrance)

    def test_actual_missing_offer_after_prerequisite_return_defers_goal(self):
        c = solo()
        g = group(c, {900: quest(previousQuest=899), 899: quest(categoryPath='kalimdor/test-coast')})
        c.lua.execute('finished[899]=true')
        c.ns.ObservedPickupAvailable = c.lua.eval('function(id) if id==900 then return false end end')
        guide = guide_for(c, g)
        route = c.ns.BuildDungeonRoute(guide, True)
        self.assertEqual(len(route.stops), 0); self.assertEqual(route.missing, 1)
        c.ns.ObservedPickupAvailable = c.lua.eval('function(id) if id==900 then return true end end')
        self.assertEqual(c.ns.BuildDungeonRoute(guide_for(c, g), True).stops[1].id, 900)

    def test_partial_prerequisite_still_routes_known_pickup_without_unlocking_child(self):
        c = solo()
        g = group(c, {900: quest(previousQuest=899),
                      899: quest(categoryPath='kalimdor/test-coast', ends=[])})
        route = c.ns.BuildDungeonRoute(guide_for(c, g), True)
        self.assertEqual(route.stops[1].id, 899)
        self.assertEqual(route.stops[1].kind, 'a')
        self.assertFalse(any(s.id == 900 or s.dungeonEntrance for s in route.stops.values()))
        self.assertTrue(route.partial)

    def test_accepted_goals_are_collected_not_sent_to_objectives(self):
        c = solo(); g = dungeon(c)
        accept(c, 900)
        route = c.ns.BuildDungeonRoute(guide_for(c, g), True)
        self.assertEqual([(s.id, s.kind) for s in route.stops.values() if not s.dungeonEntrance], [(901, 'a')])
        accept(c, 900, 901)
        route = c.ns.BuildDungeonRoute(guide_for(c, g), True)
        self.assertEqual(len(route.stops), 1); self.assertTrue(route.stops[1].dungeonEntrance)

    def test_active_quest_is_not_rejected_by_a_stale_negative_npc_offer(self):
        c = shipped(60); g = shipped_groups(c)['the-drowned-city']
        accept(c, 95775)  # The Drowned City
        c.ns.ObservedPickupAvailable = c.lua.eval('function(id) if id == 95775 then return false end end')

        self.assertTrue(c.ns.CatalogueAllowed(95775, c.ns.profile, c.ns.self))
        guide = guide_for(c, g)
        self.assertIn(95775, {r.id for r in guide.records.values()})
        route = c.ns.BuildDungeonRoute(guide, True)
        self.assertNotIn('did not offer', route.pendingReason or '')

    def test_entering_matching_dungeon_retains_guide_for_the_run_and_handins(self):
        c = solo(); map_canvas(c); g = dungeon(c)
        accept(c, 900, 901)
        c.ns.ShowDungeonQuests(g, True); c.drain()
        c.ns.DungeonEntryKey = c.lua.eval("function() return 'different-dungeon' end")
        c.ns.UpdateSelectedRoute(c.lua.table())
        self.assertFalse(c.ns.selectedRoute.complete)
        c.ns.DungeonEntryKey = c.lua.eval("function() return 'test-cavern' end")
        c.ns.UpdateSelectedRoute(c.lua.table())
        self.assertFalse(c.ns.selectedRoute.complete)
        self.assertEqual(c.ns.routeSelection.dungeonPhase, 'run')
        self.assertIn('Finish', c.ns.routePaused)
        self.assertFalse(c.ns.Completed(900)); self.assertFalse(c.ns.Completed(901))

    def test_entering_before_quests_are_collected_does_not_claim_finished_preparation(self):
        c = solo(); map_canvas(c); g = dungeon(c)
        c.ns.ShowDungeonQuests(g, True); c.drain()
        c.ns.DungeonEntryKey = c.lua.eval("function() return 'test-cavern' end")
        c.ns.UpdateSelectedRoute(c.lua.table())
        self.assertFalse(c.ns.selectedRoute.complete)

    def test_individual_quest_routes_only_that_pickup_without_entrance(self):
        c = solo(); map_canvas(c); g = dungeon(c, start_map=502)
        c.ns.ShowDungeonQuests(g, True, 901); c.drain()
        self.assertEqual(c.ns.routeSelection.pickupQuestID, 901)
        self.assertEqual([(s.id, s.kind) for s in c.ns.selectedRoute.stops.values()], [(901, 'a')])
        self.assertEqual(c.ns.selectedRoute.mapID, 502)
        accept(c, 901); c.ns.UpdateSelectedRoute(c.lua.table())
        self.assertTrue(c.ns.selectedRoute.complete)

    def test_initial_order_uses_directed_travel_links_not_only_distance(self):
        c = solo(); map_canvas(c)
        c.ns.SetOption('travelNetwork', False)
        g = group(c, {900: quest('Walk-near', starts=[{'mapID': 501, 'x': .25, 'y': .4, 'name': 'Near'}]),
                      901: quest('Fast flight', starts=[{'mapID': 502, 'x': .8, 'y': .8, 'name': 'Flight'}])})
        c.lua.execute('''local ns=...
        pathCalls=0
        ns.FindTravelPath=function(a,b)
          pathCalls=pathCalls+1
          if b.mapID==502 then return {seconds=5,legs={}} end
          if a.mapID==502 then return {seconds=20,legs={}} end
          return {seconds=1000,legs={}}
        end''', c.ns)
        c.ns.ShowDungeonQuests(g, True)
        self.assertIsNotNone(c.ns.routePlanning)
        c.drain()
        self.assertEqual(c.ns.selectedRoute.stops[1].id, 901)
        self.assertGreater(c.lua.globals().pathCalls, 0)
        calls = c.lua.globals().pathCalls
        for _ in range(4): c.ns.UpdateSelectedRoute(c.lua.table())
        self.assertEqual(c.lua.globals().pathCalls, calls)

    def test_loading_can_be_cancelled_without_replacing_current_guide(self):
        c = solo(); g = dungeon(c)
        c.ns.ShowDungeonQuests(g, True)
        self.assertIsNotNone(c.ns.routePlanning)
        c.ns.ClearRoute(); c.drain()
        self.assertIsNone(c.ns.routeSelection); self.assertIsNone(c.ns.routePlanning)

    def test_switching_to_dungeon_preparation_reuses_the_same_small_window(self):
        c = solo(); map_canvas(c); g = dungeon(c)
        c.ns.SetOption('arrow', True)
        c.ns.ShowGuideOnMap(quest_guide(c, (900,)))
        c.ns.UpdateNavigation()
        window = c.ns.navigation
        c.ns.ShowDungeonQuests(g, True); c.drain(); c.ns.UpdateNavigation()
        self.assertTrue(c.lua.eval('rawequal')(window, c.ns.navigation))
        self.assertEqual(c.ns.routeSelection.mode, 'dungeon')

    def test_switching_guides_cancels_an_old_dungeon_planning_job(self):
        c = solo(); map_canvas(c); g = dungeon(c)
        c.ns.ShowDungeonQuests(g, True)
        other = guide_for(c, g, 901)
        c.ns.ActivateRoute(other)
        c.drain()
        self.assertEqual(c.ns.routeSelection.pickupQuestID, 901)

    def test_single_pickup_survives_saved_guide_restore(self):
        c = solo(); map_canvas(c); g = dungeon(c)
        c.ns.ShowDungeonQuests(g, True, 901); c.drain(); c.ns.SaveSelectedGuide()
        saved = c.ns.char.guideState
        c.ns.routeSelection = None; c.ns.pendingSavedGuide = saved
        c.ns.RestoreSavedGuide(); c.drain()
        self.assertEqual(c.ns.routeSelection.pickupQuestID, 901)
        self.assertEqual([s.id for s in c.ns.selectedRoute.stops.values()], [901])

    def test_no_outside_quests_are_auto_accepted_and_manual_skips_remain(self):
        c = solo(); map_canvas(c)
        g = group(c, {900: quest('Goal', previousQuest=899),
                      899: quest('Required', categoryPath='kalimdor/test-coast'),
                      898: quest('Outside guide', categoryPath='kalimdor/test-coast')})
        c.ns.SetOption('autoAccept', True)
        c.ns.ShowDungeonQuests(g, True); c.drain()
        c.ns.offered[899] = True
        c.ns.offered[898] = True
        self.assertTrue(c.ns.CanAutoAcceptGuideQuest(899))
        self.assertFalse(c.ns.CanAutoAcceptGuideQuest(898))
        c.ns.char.guideSkips.quests[899] = True
        route = c.ns.BuildDungeonRoute(guide_for(c, g), False)
        self.assertEqual(len(route.stops), 0)
        self.assertTrue(c.ns.GuideQuestSkipped(899))
