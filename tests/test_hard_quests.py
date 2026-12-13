"""When all that is left in a zone guide is above the character's level, the guide says so and lets them go on."""
import unittest

import test_leveling_path as T

# Riverglades, level 36, with everything done except the zone's closing chain, which is level 40 and 41
# with a required level of 36. Seen in play: the guide stopped on "Finish The Purple Ones first".
CHAIN = {95417, 95601, 95602, 95427, 95418, 95420, 95424, 95428, 94744, 94745, 94768}


def riverglades(quests=(), done=(), level=36):
    probe = T.scene(level, 0.3, map_id=2548, zone='Riverglades'); T.drain(probe)
    listed = next(g for g in probe.ns.LevelingGuideChoices().values() if g.mode == 'zone' and 'Riverglades' in (g.zone or ''))
    finished = tuple(record.id for record in listed.records.values() if record.id not in CHAIN) + tuple(done)
    c = T.scene(level, 0.3, map_id=2548, zone='Riverglades', quests=quests, completed=finished)
    T.drain(c)
    guide = next(g for g in c.ns.LevelingGuideChoices().values() if g.mode == 'zone' and 'Riverglades' in (g.zone or ''))
    c.ns.ShowGuideOnMap(guide); T.drain(c)
    return c, guide


def held(c, guide):
    """(count, lowest level, highest level) of the quests held back for level alone."""
    result = c.ns.HardQuestsHeldBack(guide)
    return result if isinstance(result, tuple) else (result, None, None)


def stops(c):
    for _ in range(6):
        route = c.ns.selectedRoute
        if route and route.stops and len(list(route.stops.values())):
            break
        c.ns.Refresh(True); T.drain(c)
    route = c.ns.selectedRoute
    return [(stop.kind, stop.id) for stop in route.stops.values()] if route and route.stops else []


class HeldBackTests(unittest.TestCase):
    def test_the_guide_stalls_and_the_reason_can_be_counted(self):
        c, guide = riverglades(quests=(95417,))                                     # The Purple Ones is in the log.
        self.assertEqual(stops(c), [])
        count, lowest, highest = held(c, guide)
        self.assertEqual((count >= 5, lowest, highest), (True, 40, 41))

    def test_allowing_them_gives_the_guide_its_steps_back(self):
        c, guide = riverglades(quests=(95417,))
        self.assertTrue(c.ns.AllowHardQuests(guide, True)); T.drain(c)
        planned = stops(c)
        self.assertIn(('q', 95417), planned)                                        # The quest in the log is worked on...
        self.assertIn(('a', 95602), planned)                                        # ...and the next one is offered.
        self.assertEqual(held(c, guide)[0], 0)

    def test_the_next_part_of_the_chain_is_offered_once_the_first_is_done(self):
        c, guide = riverglades(done=(95417,))
        c.ns.AllowHardQuests(guide, True); T.drain(c)
        self.assertIn(('a', 95601), stops(c))                                       # The second "The Purple Ones".

    def test_the_choice_is_per_guide_and_can_be_taken_back(self):
        c, guide = riverglades(quests=(95417,))
        c.ns.AllowHardQuests(guide, True); T.drain(c)
        self.assertTrue(c.ns.HardQuestsAllowed(95417))
        self.assertFalse(c.ns.HardQuestsAllowed(4903))                              # A quest of some other guide.
        self.assertTrue(c.ns.char.hardGuides[guide.key])
        c.ns.AllowHardQuests(guide, False); T.drain(c)
        self.assertFalse(c.ns.HardQuestsAllowed(95417))
        self.assertEqual(stops(c), [])

    def test_a_quest_the_character_may_not_take_yet_is_not_counted(self):
        c, guide = riverglades(quests=(95417,), level=35)                           # Required level 36.
        self.assertEqual(held(c, guide)[0], 0)

    def test_at_39_the_level_40_and_41_quests_are_no_longer_held_back(self):
        c, guide = riverglades(quests=(95417,), level=39)
        count, lowest, highest = held(c, guide)
        self.assertTrue(count == 0 or lowest >= 42)                                 # Only the zone's far end is still too hard.
        self.assertNotEqual(stops(c), [])                                           # And the guide has steps without being asked.


class StripTests(unittest.TestCase):
    def test_the_strip_under_the_guide_says_why_and_offers_it(self):
        c, guide = riverglades(quests=(95417,)); ns = c.ns
        stops(c)
        ns.InvalidateLevelingPath(); ns.LevelingPath(); T.drain(c)
        strip = ns.navigation.pathStrip
        state = c.lua.table_from({'visible': True})
        self.assertTrue(ns.UpdateLevelingPathStrip(state))
        self.assertRegex(strip.text.text, r'^\d+ quests left here are level 40 to 41\. You are 36\.$')
        self.assertTrue(strip.hard.IsShown(strip.hard))
        self.assertEqual(strip.hard.caption.text, 'Do them anyway')
        self.assertFalse(strip.clean.IsShown(strip.clean))                          # One thing at a time on the right.

    def test_pressing_it_includes_them_and_the_strip_goes_back_to_normal(self):
        c, guide = riverglades(quests=(95417,)); ns = c.ns
        stops(c)
        ns.InvalidateLevelingPath(); ns.LevelingPath(); T.drain(c)
        strip = ns.navigation.pathStrip
        state = c.lua.table_from({'visible': True})
        ns.UpdateLevelingPathStrip(state)
        strip.hard.OnClick(strip.hard); T.drain(c)
        self.assertIn(('q', 95417), stops(c))
        ns.UpdateLevelingPathStrip(state)
        self.assertFalse(strip.hard.IsShown(strip.hard))
        self.assertNotIn('quests left here', strip.text.text)
        self.assertIn('higher-level quests in this guide are now included', list(c.lua.globals().printed.values())[-1])


if __name__ == '__main__':
    unittest.main()
