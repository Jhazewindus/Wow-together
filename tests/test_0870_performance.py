"""Fixed route stays repeatable after Questie data updates and caches geometry."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from benchmark_addon import client, digest  # noqa: E402


class RouteGeometryCacheTests(unittest.TestCase):
    def test_mulgore_order_is_stable_and_repeated_distances_are_cached(self):
        c = client()
        guide = c.ns.ZoneGuideForMap(1412, True)
        c.ns.GenerateFixedGuide(guide, False)

        fingerprint = digest("|".join(":".join(str(stop[key]) for key in
            ("id", "kind", "mapID", "x", "y", "guideStep")) for stop in guide.fixedPlan.values()))
        self.assertEqual(fingerprint, "ea8be4ef47f297d73ac53c9400ec4b436aef8d0b07ffac67284bf9dfe0311841")
        planned_quests = [int(stop['id']) for stop in guide.fixedPlan.values() if stop['kind'] == 'q']
        self.assertIn(98430, planned_quests)  # Questie now supplies its Mulgore starter.
        self.assertIn(98477, planned_quests)  # Unstable Magic
        # A Donation of Runecloth follows the wool, silk and mageweave hand-ins.
        steps = [(stop.id, stop.kind) for stop in guide.fixedPlan.values()]
        for earlier in (99196, 99197, 99198):
            self.assertLess(steps.index((earlier, 't')), steps.index((99199, 'a')))

        cache = guide.optimization.geometryCache
        self.assertGreater(cache.calls, 0)
        self.assertGreater(cache.hits, cache.misses)
        self.assertEqual(cache.calls, cache.hits + cache.misses)
        self.assertEqual(cache.resets, 0)

    def test_guide_browser_reuses_prerequisite_walks_for_one_fresh_query(self):
        c = client()
        query = c.ns.NewQuestQuery()
        choices = c.ns.LevelingGuideChoices(True, query, "party")
        cache = query.levelPathCache
        self.assertTrue(cache)
        size = lambda: sum(sum(1 for _ in paths.items()) for _, paths in cache.items())
        before = size()

        for index in range(1, len(choices) + 1):
            c.ns.GuideLevelSuitable(choices[index], query)

        after = size()
        self.assertGreater(before, 0)
        self.assertEqual(after, before, "Repeated browser checks should reuse this query's prerequisite results")


if __name__ == "__main__":
    unittest.main()
