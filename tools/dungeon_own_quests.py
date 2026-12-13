"""Every dungeon, both factions: with all of its own takable quests in the log, unfinished, is any of them sent back to its giver?"""
import sys
sys.path.insert(0, 'tests'); sys.path.insert(0, 'tools')
from test_addon import Client
import test_leveling_path as T, dungeon_walkthrough as W

def client(faction, quests=()):
    c = Client(quests=quests, use_catalogue=True, party_mode='never', saved_variables={'config': {'uiNext': True, 'levelingPath': False}})
    c.guide_environment(level=60); c.lua.execute(W.BIT)
    c.lua.execute(T.SCENE, c.ns, 60, 0.3, faction, 1434, 'Stranglethorn Vale')
    if faction == 'Alliance': c.lua.execute('function UnitRace() return "Human", "Human", 1 end')
    c.ns.ReadProfile(); c.drain(); return c

bad = total = checked = 0
for faction in ('Horde', 'Alliance'):
    probe = client(faction); probe.ns.CatalogueQuest(1)
    plan = {}
    for g in probe.ns.DungeonGroups().values():
        own = []
        for q in g.ids.values():
            r = probe.ns.DungeonQuestRelevant(q); cq = probe.ns.CatalogueQuest(q)
            ok = r is True or (isinstance(r, tuple) and r[0] is True)
            if ok and cq and cq.categoryPath == 'dungeons/' + g.key: own.append(q)
        if own: plan[g.key] = own
    for key, own in sorted(plan.items()):
        c = client(faction, quests=tuple(own))
        g = next(g for g in c.ns.DungeonGroups().values() if g.key == key)
        c.ns.ShowDungeonQuests(g, True); c.drain()
        route = c.ns.selectedRoute
        stops = list(route.stops.values()) if route and route.stops else []
        back = sorted({s.id for s in stops if s.kind == 't' and s.id in own})
        total += 1; checked += len(own)
        if back:
            bad += 1
            print(faction, key, 'SENT BACK:', [(q, str(c.ns.CatalogueQuest(q).title)) for q in back])
print('dungeon/faction pairs', total, '| own quests put in the log', checked, '| pairs with a hand-in before the run', bad)
