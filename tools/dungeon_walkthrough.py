"""Walks a character (Horde by default; pass Alliance as the argument) through every dungeon's quest route, step by step, and reports where it stops.

For each dungeon: start with nothing done, start the dungeon's quest route, and do whatever the first
stop says (accept, do the objective, hand in), again and again. The walk ends when the route has no
stops. A dungeon is "clean" when every quest that can be picked up outside has by then been picked up,
and what is left starts inside the instance or from an item. Anything else is a dead end, and is printed.
Run from the repository root. Uses QuestieDB, when available, only to explain what is left.
"""
import os, sys
sys.path.insert(0, 'tests')
from test_addon import Client
import test_leveling_path as T

try:
    import questiedb_host
except ImportError:
    questiedb_host = None

HELPERS = r'''
    local ns = ...
    ready = {}
    C_QuestLog.IsComplete = function(id) return ready[id] == true end
    function logAdd(id) entries[#entries + 1] = {questID = id, title = "Quest " .. id, isHeader = false} end
    function logRemove(id) for index = #entries, 1, -1 do if entries[index].questID == id then table.remove(entries, index) end end end
    function inLog(id) for _, entry in ipairs(entries) do if entry.questID == id then return true end end return false end
'''


# The game has a bit library; the test client does not, and without it every class quest is
# "restriction still needs checking" and silently left out of the walk.
BIT = '''bit = bit or {band = function(a, b) local r, p = 0, 1
    while a > 0 and b > 0 do if a % 2 == 1 and b % 2 == 1 then r = r + p end; a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2 end
    return r end, lshift = function(a, n) return a * 2 ^ n end}'''


def walk(level, key, limit=220, faction='Horde'):
    c = Client(quests=(), use_catalogue=True, party_mode='never', saved_variables={'config': {'uiNext': True, 'levelingPath': False}})
    c.lua.execute(BIT)
    c.guide_environment(level=level)
    c.lua.execute(T.SCENE, c.ns, level, 0.3, faction, 1434, 'Stranglethorn Vale')
    if faction == 'Alliance':
        # The scene's character is a troll. An Alliance troll is offered no quest with a race mask.
        c.lua.execute('function UnitRace() return "Human", "Human", 1 end')
    ns = c.ns; ns.ReadProfile(); c.drain()
    c.lua.execute(HELPERS, ns)
    g = c.lua.globals()
    group = next(group for group in ns.DungeonGroups().values() if group.key == key)
    relevant = [quest for quest in group.ids.values() if ns.DungeonQuestRelevant(quest) is True]
    steps, last = 0, None
    while steps < limit:
        ns.ReadQuests(); c.drain()
        started = ns.ShowDungeonQuests(group, True); c.drain()
        ok = started[0] if isinstance(started, tuple) else started
        route = ns.selectedRoute
        stops = list(route.stops.values()) if ok and route and route.stops else []
        if not stops:
            last = str(ns.guideAction)
            break
        stop = stops[0]
        kind, quest = stop.kind, stop.id
        if kind == 'a':
            if g.inLog(quest): last = 'asked to accept a quest already in the log'; break
            g.logAdd(quest)
        elif kind == 't':
            g.logRemove(quest); g.finished[quest] = True; g.ready[quest] = None
        elif kind == 'q':
            # A quest with several objectives has several such stops, and this stand-in for the game
            # has no objective-by-objective progress: the second time, the quest is simply handed in.
            if g.ready[quest]:
                g.logRemove(quest); g.finished[quest] = True; g.ready[quest] = None
            else:
                g.ready[quest] = True
        else:
            last = 'reached: ' + str(kind); break
        steps += 1
    done = [quest for quest in relevant if g.finished[quest]]
    held = [quest for quest in relevant if g.inLog(quest)]
    left = [quest for quest in relevant if quest not in done and quest not in held]
    return c, group, relevant, steps, done, held, left, last


def main(faction='Horde'):
    probe = Client(quests=(), use_catalogue=True, party_mode='never'); probe.guide_environment(level=60)
    probe.lua.execute(BIT)
    probe.lua.execute(T.SCENE, probe.ns, 60, 0.3, 'Horde', 1434, 'Stranglethorn Vale'); probe.ns.ReadProfile(); probe.drain()
    keys = sorted(((group.level or 0), group.key) for group in probe.ns.DungeonGroups().values())
    dead = 0
    for level, key in keys:
        c, group, relevant, steps, done, held, left, last = walk(60, key, faction=faction)
        if not relevant:
            print(f"{group.name:26s} no {faction} quests listed"); continue
        ns = c.ns
        unexplained = []
        def waits_on_unmapped_prerequisite(quest_id, seen=None):
            seen = seen or set()
            if quest_id in seen: return False
            seen.add(quest_id)
            record = ns.CatalogueQuest(quest_id)
            if not record: return True
            parents = []
            if isinstance(record.previousQuest, (int, float)) and record.previousQuest > 0:
                parents.append(int(record.previousQuest))
            for field in ('prerequisiteAll', 'prerequisiteAny'):
                values = getattr(record, field, None)
                if values:
                    parents.extend(int(value) for value in values.values() if isinstance(value, (int, float)) and value > 0)
            for parent in set(parents):
                if ns.Completed(parent): continue
                earlier = ns.CatalogueQuest(parent)
                if not earlier: return True
                starts = earlier.starts
                if not starts or not any(ns.ValidTravelPoint(point) for point in starts.values()): return True
                if waits_on_unmapped_prerequisite(parent, seen): return True
            return False
        for quest in left:
            record = ns.CatalogueQuest(quest)
            point = record.starts and record.starts[1]
            outside = point and ns.ValidTravelPoint(point)
            verdict = ns.CatalogueAllowed(quest, ns.profile, ns.self)
            why = verdict[1] if isinstance(verdict, tuple) else ('allowed' if verdict else 'not allowed')
            # Waiting on another quest of this dungeon that starts inside or from an item is how it should be,
            # and so is a stepping-stone quest that is no longer offered once what it leads to is underway.
            waits_on_inside = any(str(ns.QuestTitle(other)) in str(why) for other in left if other != quest)
            # A mapped pickup is not actionable when its own required chain
            # reaches an earlier quest whose pickup is still unknown. Keep it
            # under Later; do not call the deliberately unmapped chain a route
            # dead end or invent a location for it.
            waiting_on_unknown_source = waits_on_unmapped_prerequisite(quest)
            if outside and not waits_on_inside and not waiting_on_unknown_source and 'No longer offered' not in str(why):
                unexplained.append(f"{quest} {record.title}: has a pickup position but was never picked up ({why})")
        flag = 'DEAD END' if unexplained else 'clean'
        if unexplained: dead += 1
        print(f"{group.name:26s} {flag:8s} {len(relevant):2d} quests: {len(done):2d} handed in, {len(held):2d} taken into the dungeon, {len(left):2d} not picked up | {steps:3d} steps | ended: {str(last)[:70]}")
        for line in unexplained[:4]: print('      ' + line[:150])
    print(faction, 'dungeons with a dead end:', dead)
    return dead


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else 'Horde')
