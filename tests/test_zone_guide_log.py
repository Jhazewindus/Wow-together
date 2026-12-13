"""A zone guide never says it is finished, or stalls, while the log holds quests of that zone it can lead you on.

Seen in play, Riverglades, level 36 to 37: the guide showed "Guide complete" with seven Riverglades quests in the
log, two of them ready to hand in.
"""
import unittest

import test_leveling_path as T

# The log from the report: id, and whether it was ready to hand in.
LOG = {93976: True,     # The Goblin Trader [36], ready
       94535: False,    # Bristle Hills Bandits [38]
       94532: False,    # Gnoll Infestation [38]
       95982: False,    # Not My Circus [38]: cook ten stews, nowhere to point at
       94533: False,    # Snargl's Snout [40+], elite
       95428: True,     # Clugfist's Decree [41], ready
       94739: False}    # Bloodmaster's Ring [42+], elite


def riverglades(level=37, log=LOG):
    probe = T.scene(level, 0.3, map_id=2548, zone='Riverglades'); T.drain(probe)
    listed = next(g for g in probe.ns.LevelingGuideChoices().values() if g.mode == 'zone' and 'Riverglades' in (g.zone or ''))
    finished = tuple(record.id for record in listed.records.values() if record.id not in log)
    c = T.scene(level, 0.3, map_id=2548, zone='Riverglades', quests=tuple(log), completed=finished)
    # The game says which quests in the log are finished; the addon reads that on every refresh.
    c.lua.execute('local ready = ...; C_QuestLog.IsComplete = function(id) return ready[id] == true end',
                  c.lua.table_from({quest: True for quest, ready in log.items() if ready}))
    c.ns.ReadQuests(); T.drain(c)
    guide = next(g for g in c.ns.LevelingGuideChoices().values() if g.mode == 'zone' and 'Riverglades' in (g.zone or ''))
    c.ns.ShowGuideOnMap(guide); T.drain(c)
    for _ in range(6):
        route = c.ns.selectedRoute
        if route and route.stops and len(list(route.stops.values())):
            break
        c.ns.Refresh(True); T.drain(c)
    route = c.ns.selectedRoute
    stops = [(stop.kind, stop.id) for stop in route.stops.values()] if route and route.stops else []
    return c, guide, stops, route


class LogTests(unittest.TestCase):
    def test_every_quest_of_the_zone_in_the_log_belongs_to_the_guide(self):
        c, guide, stops, route = riverglades()
        records = {record.id for record in guide.records.values()}
        for quest in LOG:
            self.assertIn(quest, records)                                           # 95428 and 94739 are level 41 and 42: they were left out.

    def test_the_guide_has_steps_and_is_not_complete(self):
        c, guide, stops, route = riverglades()
        self.assertGreaterEqual(len(stops), 6)
        self.assertIsNone(route.pendingReason)

    def test_a_quest_it_cannot_point_at_does_not_stop_the_others(self):
        # Not My Circus comes first in the plan and has no place to go to. It used to be the only thing shown.
        c, guide, stops, route = riverglades()
        self.assertNotIn(95982, [quest for _, quest in stops])                      # Stepped over...
        self.assertIn(('q', 94532), stops)                                          # ...and Gnoll Infestation is offered.
        self.assertIn(('q', 94535), stops)

    def test_a_quest_ready_to_hand_in_is_offered_whatever_its_level(self):
        c, guide, stops, route = riverglades()
        self.assertIn(('t', 93976), stops)                                          # The Goblin Trader.
        self.assertIn(('t', 95428), stops)                                          # Clugfist's Decree, level 41 at 37.

    def test_when_the_only_quest_left_cannot_be_pointed_at_the_guide_still_says_why(self):
        c, guide, stops, route = riverglades(log={95982: False})
        self.assertEqual(stops, [])
        self.assertIn('Briny Seafood Stew', route.pendingReason)
        self.assertIn('Exact location missing', route.pendingReason)


if __name__ == '__main__':
    unittest.main()


class WholeZoneTests(unittest.TestCase):
    """The part of a zone guide the character is in holds every quest of the zone they may take, not only its ten levels."""

    def part(self, level, zone='Riverglades', map_id=2548):
        c = T.scene(level, 0.3, map_id=map_id, zone=zone); T.drain(c)
        guides = [g for g in c.ns.LevelingGuideChoices(True, None, 'all').values() if g.mode == 'zone' and zone in (g.zone or '')]
        mine = next(g for g in guides if g.sectionLow <= level <= g.sectionHigh)
        return c, mine, {record.id for record in mine.records.values()}

    def test_riverglades_at_36_holds_the_quests_labelled_41_and_up(self):
        c, guide, records = self.part(36)
        self.assertEqual((guide.sectionLow, guide.sectionHigh), (31, 40))
        for quest in (95428, 95424, 95420, 95418, 95427):                           # The chain past level 40: all takable at 36.
            self.assertIn(quest, records)
        self.assertGreater(len(records), 60)                                        # It was 50.

    def test_a_quest_the_character_may_not_take_yet_stays_out(self):
        c, guide, records = self.part(36)
        self.assertNotIn(94745, records)                                            # Carving a Path: required level 38.
        c, guide, later = self.part(38)
        self.assertIn(94745, later)                                                 # At 38 it joins.

    def earlier_part(self, level):
        c = T.scene(level, 0.3, map_id=2548, zone='Riverglades'); T.drain(c)
        guide = next(g for g in c.ns.LevelingGuideChoices(True, None, 'all').values()
                     if g.mode == 'zone' and 'Riverglades' in (g.zone or '') and g.sectionLow == 31)
        return len(list(guide.records.values()))

    def test_below_the_zones_level_nothing_is_added(self):
        # Nothing in Riverglades can be taken at 30, so the part is what its own ten levels give it.
        self.assertLess(self.earlier_part(30), self.earlier_part(36))
        self.assertEqual(self.earlier_part(30), self.earlier_part(31))

    def test_only_the_part_the_character_is_in_reaches_upward(self):
        # At 41 the character is in the next part: the one below is history and is not extended.
        self.assertEqual(self.earlier_part(41), self.earlier_part(30))

    def test_an_old_world_zone_gains_only_what_can_be_taken_now(self):
        c, guide, records = self.part(33, zone='Stranglethorn', map_id=1434)
        level = lambda quest: c.ns.CatalogueQuest(quest)
        self.assertTrue(all((level(quest).minLevel or 0) <= 33 or (level(quest).level or 0) <= 43 for quest in records))

    def test_levelling_up_brings_the_newly_takable_quests_into_the_running_guide(self):
        c, guide, records = self.part(37)
        c.ns.ShowGuideOnMap(guide); T.drain(c)
        before = len(list(c.ns.routeSelection.records.values()))
        c.lua.execute('function UnitLevel() return 38 end')
        c.ns.ReadProfile()
        result = c.ns.RefreshZoneGuideForLevel()
        self.assertTrue(result[0] if isinstance(result, tuple) else result)
        after = len(list(c.ns.routeSelection.records.values()))
        self.assertGreater(after, before)
        self.assertIn(94745, {record.id for record in c.ns.routeSelection.records.values()})
        self.assertIn('you can now take', list(c.lua.globals().printed.values())[-1])

    def test_a_refresh_with_nothing_new_leaves_the_guide_alone(self):
        c, guide, records = self.part(37)
        c.ns.ShowGuideOnMap(guide); T.drain(c)
        running = c.ns.routeSelection
        self.assertFalse(c.ns.RefreshZoneGuideForLevel())
        self.assertTrue(c.lua.eval('function(a, b) return a == b end')(c.ns.routeSelection, running))
