"""The arrow follows a real walking path when Polestar's router is there, and points straight when not.

The first class runs Polestar's actual router and its Kalimdor walking maps (skipped where Polestar
is not on the machine); the second uses a stand-in router to check the arrow's own arithmetic."""
import math
import os
import unittest

import lupa.lua51 as lupa

import polestar_nav_host as host
from test_addon import Client

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BRIDGE = open(os.path.join(ROOT, 'WowTogether', 'NavBridge.lua'), encoding='utf-8').read()

# A stand-in zone map over eastern Durotar: map fractions <-> the continent's yards (x north, y west).
NORTH, SOUTH_SPAN, WEST, EAST_SPAN = 800.0, 2000.0, -3800.0, 1500.0
RAZOR_HILL = (314.0, -4743.0)
SENJIN = (-830.0, -4930.0)


def fraction(world):
    return {'mapID': 1411, 'x': (WEST - world[1]) / EAST_SPAN, 'y': (NORTH - world[0]) / SOUTH_SPAN}


def state(lua):
    """A bare Lua state with the bridge loaded: the game's map conversion stood in for, nothing else of the addon."""
    lua.execute('''
        now = 0
        function GetTime() return now end
        function CreateVector2D(x, y) return {GetXY = function() return x, y end} end
        C_Map = {GetWorldPosFromMapPos = function(map, p)
            local x, y = p:GetXY()
            return 1, CreateVector2D(%r - y * %r, %r - x * %r)
        end}
        C_AddOns = {LoadAddOn = function(name) loadsAsked = (loadsAsked or 0) + 1 end}
        pending = {}
        ns = {profile = {faction = "Horde"}, ReadPublic = function(f, ...) if type(f) == "function" then return f(...) end end}
    ''' % (NORTH, SOUTH_SPAN, WEST, EAST_SPAN))
    lua.eval('function(source) assert(loadstring(source, "@NavBridge.lua"))("WowTogether", ns) end')(BRIDGE)
    return lua.globals().ns


def pump(lua, limit=20000):
    lua.execute('''local limit = ...
        while #pending > 0 and limit > 0 do local f = table.remove(pending, 1); f(); limit = limit - 1 end''', limit)


@unittest.skipUnless(host.available(), 'Polestar is not on this machine')
class RealRouterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lua = lupa.LuaRuntime(unpack_returned_tuples=True, encoding='latin-1')
        cls.ns = state(cls.lua)
        engine = host.install(cls.lua, maps=(1,))
        cls.lua.execute('Polestar_NavEngine.after = function(f) pending[#pending + 1] = f end')
        cls.engine = engine

    def aim(self, at, to):
        return self.lua.eval('function(a, b) return ns.NavAim(a, b) end')(self.lua.table_from(fraction(at)), self.lua.table_from(fraction(to)))

    def test_1_the_first_ask_starts_a_search_and_points_straight_meanwhile(self):
        self.assertIsNone(self.aim(RAZOR_HILL, SENJIN))
        self.assertIn('searching', self.ns.NavDiagnostics())

    def test_2_the_path_comes_back_and_is_longer_than_the_straight_line(self):
        pump(self.lua)
        walk = self.aim(RAZOR_HILL, SENJIN)
        self.assertIsNotNone(walk)
        straight = math.dist(RAZOR_HILL, SENJIN)
        self.assertAlmostEqual(walk.straight, straight, delta=2)
        self.assertGreater(walk.yards, straight)                                   # A real walk is never shorter.
        self.assertLess(walk.yards, straight * 1.6)
        self.assertAlmostEqual(math.hypot(walk.east, walk.north), 25, delta=1.5)    # It aims 25 yards down the path.
        sync = self.engine.FindSync(1, self.lua.table_from({'x': RAZOR_HILL[0], 'y': RAZOR_HILL[1]}),
                                    self.lua.table_from({'x': SENJIN[0], 'y': SENJIN[1]}), self.lua.table_from({'profile': 'Horde'}))
        self.assertAlmostEqual(walk.yards, sync[3].yards, delta=30)                 # The same walk the router finds when asked directly.

    def test_3_walking_on_shortens_it_and_the_arrow_heads_towards_the_goal(self):
        first = self.aim(RAZOR_HILL, SENJIN)
        here = (RAZOR_HILL[0] + first.north * 4, RAZOR_HILL[1] - first.east * 4)     # A hundred yards along the first stretch.
        later = self.aim(here, SENJIN)
        self.assertIsNotNone(later)
        self.assertLess(later.yards, first.yards - 50)
        self.assertGreater(later.north * (SENJIN[0] - here[0]) + (-later.east) * (SENJIN[1] - here[1]), 0)

    def test_4_a_goal_a_few_steps_away_is_walked_straight(self):
        self.assertIsNone(self.aim(RAZOR_HILL, (RAZOR_HILL[0] + 20, RAZOR_HILL[1] + 10)))

    def test_5_a_goal_off_the_maps_has_no_path_and_the_arrow_stays_straight(self):
        sea = (-830.0, -30000.0)                                                    # Far out east of the continent.
        self.assertIsNone(self.aim(RAZOR_HILL, sea))
        pump(self.lua)
        self.assertIsNone(self.aim(RAZOR_HILL, sea))
        self.assertRegex(self.ns.NavDiagnostics(), r'no path: \w+')


class WithoutPolestarTests(unittest.TestCase):
    def test_nothing_changes_and_the_router_is_asked_for_once(self):
        lua = lupa.LuaRuntime(unpack_returned_tuples=True)
        ns = state(lua)
        aim = lua.eval('function(a, b) return ns.NavAim(a, b) end')
        for _ in range(3):
            self.assertIsNone(aim(lua.table_from(fraction(RAZOR_HILL)), lua.table_from(fraction(SENJIN))))
        self.assertEqual(lua.globals().loadsAsked, 1)
        self.assertIn('not loaded', ns.NavDiagnostics())


class ArrowTests(unittest.TestCase):
    """The addon's own arrow with a stand-in router whose path goes a hundred yards east and then to the goal."""

    def setUp(self):
        self.c = Client(quests=())
        self.c.guide_environment(level=5)
        self.c.lua.execute('''
            function CreateVector2D(x, y) return {GetXY = function() return x, y end} end
            C_Map.GetWorldPosFromMapPos = function(map, p) local x, y = p:GetXY(); return 1, CreateVector2D(x * 1000, y * 1000) end
            Polestar_NavEngine = {asked = 0, Find = function(continent, from, to, callback, opts)
                Polestar_NavEngine.asked = Polestar_NavEngine.asked + 1
                Polestar_NavEngine.last = {continent = continent, from = from, to = to, opts = opts, callback = callback}
                return {} end, Cancel = function() Polestar_NavEngine.cancelled = true end, Available = function() return true end}
        ''')

    def test_the_arrow_turns_to_the_path_and_the_distance_is_the_walks(self):
        lua, ns = self.c.lua, self.c.ns
        aim = lua.eval('function(ns, a, b) return ns.NavAim(a, b) end')
        here, goal = lua.table_from({'mapID': 501, 'x': 0.2, 'y': 0.5}), lua.table_from({'mapID': 501, 'x': 0.2, 'y': 0.9})
        self.assertIsNone(aim(ns, here, goal))
        engine = lua.globals().Polestar_NavEngine
        self.assertEqual(engine.asked, 1)
        from_, to = engine.last['from'], engine.last.to
        # The harness's world: x = map x * 1000, y = map y * 1000. A dogleg: out 100 along world y, then to the goal.
        lua.execute('local e = Polestar_NavEngine.last; e.callback({{x = e.from.x, y = e.from.y}, {x = e.from.x, y = e.from.y - 100}, '
                    '{x = e.to.x, y = e.to.y - 100}, {x = e.to.x, y = e.to.y}}, 600, {})')
        walk = aim(ns, here, goal)
        self.assertIsNotNone(walk)
        self.assertAlmostEqual(walk.yards, 100 + abs(to.y - from_.y) + 100, delta=1)
        self.assertAlmostEqual(walk.east, 25, delta=0.01)                           # World y runs west: y - 100 is 100 yards east.
        self.assertAlmostEqual(walk.north, 0, delta=0.01)
        self.assertEqual(engine.asked, 1)                                           # The path is kept, not asked for again.

    def test_another_goal_cancels_the_search_and_asks_again(self):
        lua, ns = self.c.lua, self.c.ns
        aim = lua.eval('function(ns, a, b) return ns.NavAim(a, b) end')
        here = lua.table_from({'mapID': 501, 'x': 0.2, 'y': 0.5})
        aim(ns, here, lua.table_from({'mapID': 501, 'x': 0.2, 'y': 0.9}))
        aim(ns, here, lua.table_from({'mapID': 501, 'x': 0.7, 'y': 0.9}))
        engine = lua.globals().Polestar_NavEngine
        self.assertEqual(engine.asked, 2)
        self.assertTrue(engine.cancelled)
        self.assertEqual(engine.last.opts.profile, ns.profile.faction if ns.profile.faction in ('Horde', 'Alliance') else None)

    def test_the_probe_has_a_line(self):
        self.assertIn("Polestar's router in use", self.c.ns.NavDiagnostics())


if __name__ == '__main__':
    unittest.main()
