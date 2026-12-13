"""Node positions taken from Polestar: more kinds of fishing pool and more zones than the addon's own records."""
import os
import re
import unittest

import tests.test_gathering_farm_data as G

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class NodePositionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = G.search()
        cls.points = cls.c.lua.eval('function(ns, p, k, m) local r = ns.GatheringFarmPoints(p, k, m); return #r, r[1] and r[1].x, r[1] and r[1].source end')
        cls.raw = cls.c.lua.eval('function(ns, p, k, m) return #ns.NodePositionPoints(p, k, m) end')

    def test_the_file_is_listed_and_credits_its_source(self):
        toc = open(os.path.join(ROOT, 'WowTogether_GatheringPositionData', 'WowTogether_GatheringPositionData.toc')).read()
        self.assertIn('NodePositions.lua', toc)
        text = open(os.path.join(ROOT, 'WowTogether_GatheringPositionData', 'NodePositions.lua')).read()
        self.assertIn('GPL-3.0-only', text)
        self.assertIn('Polestar', text)

    def test_a_packed_point_reads_back_as_a_map_fraction(self):
        text = open(os.path.join(ROOT, 'WowTogether_GatheringPositionData', 'NodePositions.lua')).read()
        digits = re.search(r'digits = "([^"]+)"', text).group(1)
        kinds = re.findall(r'\{"([^"]+)", "(\w+)", \d+, \d+\}', text)
        map_id, body = re.search(r'\[(\d+)\] = "([^"]+)"', text).groups()
        index, packed = body.split(';')[0].split(':')
        name, profession = kinds[int(index) - 1]
        value = {ch: i for i, ch in enumerate(digits)}
        x = (value[packed[0]] * 60 + value[packed[1]]) / 3599
        got = self.c.lua.eval('function(ns, p, k, m) local r = ns.NodePositionPoints(p, k, m); return r[1].x, #r end')(self.c.ns, profession, name, int(map_id))
        self.assertAlmostEqual(got[0], x, places=9)
        self.assertEqual(got[1], len(packed) // 4)

    def test_a_pool_kind_the_addon_had_no_positions_for_now_has_them(self):
        count, x, source = self.points(self.c.ns, 'Fishing', 'Firefin Snapper School', 1434)
        self.assertGreater(count, 0)
        self.assertIn('Polestar', source)
        self.assertTrue(0 <= x <= 1)

    def test_a_zone_wide_fishing_request_takes_every_kind_of_pool(self):
        own = self.c.lua.eval('''function(ns, m) local n = 0
            for _, kind in ipairs({"Floating Debris", "Sagefish School", "Floating Wreckage", "Oily Blackmouth School"}) do
                local r = ns.gatheringPositionData.records["Fishing|" .. kind .. "|" .. m]; n = n + (r and #r.points or 0) end
            return n end''')(self.c.ns, 1434)
        count = self.points(self.c.ns, 'Fishing', 'Fishing pool', 1434)[0]
        self.assertGreaterEqual(count, min(80, own))
        self.assertLessEqual(count, 80)

    def test_points_the_addon_already_had_are_not_taken_twice(self):
        both = self.c.lua.eval('''function(ns) local worst = 1
            local r = ns.GatheringFarmPoints("Mining", "Tin Vein", 1424)
            for i = 1, #r do for j = i + 1, #r do
                local dx, dy = r[i].x - r[j].x, r[i].y - r[j].y
                if r[i].source ~= r[j].source then worst = math.min(worst, math.sqrt(dx * dx + dy * dy)) end
            end end
            return worst, #r end''')(self.c.ns)
        self.assertGreater(both[1], 0)
        self.assertGreaterEqual(both[0], 0.005)

    def test_an_unknown_kind_or_map_gives_nothing(self):
        self.assertEqual(self.raw(self.c.ns, 'Mining', 'No Such Vein', 1424), 0)
        self.assertEqual(self.raw(self.c.ns, 'Mining', 'Tin Vein', 999999), 0)


if __name__ == '__main__':
    unittest.main()
