"""Generates WowTogether/InstanceFacts.lua from Polestar's dungeon journal data.

Polestar (https://github.com/fitzforge/polestar, GPL-3.0-only) keeps, for every dungeon and raid of
World of Warcraft: Forever, its entrance, the quests tied to it with where each starts and ends and
whether that is inside, the chain that leads to each quest, and its attunements. This addon's own data
has holes exactly there, so the facts are taken across, used with the Polestar authors' permission.

Run from the repository root:  python3 tools/polestar_instances.py
POLESTAR names the folder that holds Polestar_Codex (default: the copy on this machine).

What is taken, and only where this addon lacks it:
  entrances   for a dungeon of ours with no entrance, and for the raids
  raids       the raid list (name, size, zone, entrance)
  lists       quests Polestar ties to a dungeon and ours does not, for the dungeons new in Forever and
              for any dungeon where one faction has no quests here at all
  starts      "starts inside the instance" and "starts from an item", per quest
  links       what comes first, for quests in a dungeon's chain whose requirements this addon's data
              marks as not verified (the reason the Alliance routes of two dungeons stopped)
  quests      full records for listed quests, and quests in their chains, that the catalogue lacks

Positions marked as being in the Classic Era map frame are converted for the four zones whose maps
Forever redrew (Mulgore, Eastern Plaguelands, Redridge Mountains, Stormwind City).
"""
import os
import re
import sys

sys.path.insert(0, 'tests')
import test_dungeon_lead_up as D

POLESTAR = os.environ.get('POLESTAR', '/home/claude/w/polestar_x/Polestar')
SOURCE = os.path.join(POLESTAR, 'Polestar_Codex', 'Dungeons1.lua')
OUTPUT = 'WowTogether/InstanceFacts.lua'
STUB = 'local addonName, ns = ...\nns.instanceFacts = {}\n'

# Era map percentage -> Forever map percentage: scaleX, offsetX, scaleY, offsetY. Client map bounds
# 1.15.9 -> 1.60.1, as published in QuestieDB's eraToForever helper; every other zone is unchanged.
ERA_TO_FOREVER = {
    1412: (0.8348002068275978, 7.007453108736848, 0.8349418225477033, 13.15387327724201),      # Mulgore
    1423: (0.8997577709204458, -1.6464926382438023, 0.9004358590984077, -3.7790494664060477),  # Eastern Plaguelands
    1433: (0.9999996626080551, -5.086374584221827, 1.0, 0.0),                                  # Redridge Mountains
    1453: (0.7736792385183993, 19.680449646264936, 0.773826866980289, 24.433287807510073),     # Stormwind City
}


def plain(name):
    text = re.sub(r'[^a-z]', '', str(name or '').lower())
    return re.sub(r'^the', '', text)


def quote(text):
    return '"' + str(text).replace('\\', '\\\\').replace('"', '\\"') + '"'


def main():
    kept = open(OUTPUT, encoding='utf-8').read() if os.path.isfile(OUTPUT) else None
    open(OUTPUT, 'w', encoding='utf-8').write(STUB)          # Measure against the addon without these facts.
    try:
        clients = {'Horde': D.character(60)}
        alliance = D.Client(quests=(), use_catalogue=True, party_mode='never',
                            saved_variables={'config': {'uiNext': True, 'levelingPath': False}})
        alliance.guide_environment(level=60)
        alliance.lua.execute(D.T.SCENE, alliance.ns, 60, 0.3, 'Alliance', 1434, 'Stranglethorn Vale')
        alliance.lua.execute('function UnitRace() return "Human", "Human", 1 end')      # The scene's character is a troll.
        alliance.ns.ReadProfile(); alliance.drain()
        clients['Alliance'] = alliance
    finally:
        if kept is not None:
            open(OUTPUT, 'w', encoding='utf-8').write(kept)

    c = clients['Horde']
    lua = c.lua
    lua.execute('polestarRegistered = {}; Polestar = {Dungeons = {Register = function(kind, ...) '
                'polestarRegistered[kind] = {n = select("#", ...), ...} end}}')
    source = open(SOURCE, encoding='utf-8', errors='replace').read()
    lua.eval('function(src) local f, e = loadstring(src, "Dungeons1"); if not f then error(e) end; f() end')(source)
    summaries, pages = lua.globals().polestarRegistered['dungeon'][1], lua.globals().polestarRegistered['dungeon'][2]
    load_page = lua.eval('function(src) local f, e = loadstring(src, "page"); if not f then error(e) end; return f() end')

    def point(place):
        """A Polestar place as (map, x, y) in Forever map fractions, or None."""
        if place is None or place.map is None or place.x is None or place.y is None:
            return None
        x, y = float(place.x), float(place.y)
        if place.f == 'e' and int(place.map) in ERA_TO_FOREVER:
            sx, ox, sy, oy = ERA_TO_FOREVER[int(place.map)]
            x, y = x * sx + ox, y * sy + oy
        if not (0 <= x <= 100 and 0 <= y <= 100):
            return None
        return int(place.map), round(x / 100, 4), round(y / 100, 4)

    ours = {}                                                # plain name -> our group, per faction client
    groups = {faction: {plain(g.name): g for g in client.ns.DungeonGroups().values()} for faction, client in clients.items()}
    our_names = groups['Horde']
    catalogue_has = lua.eval('function(ns, id) return ns.catalogue.quests[id] ~= nil end')
    unverified = lua.eval('function(ns, id) local q = ns.catalogue.quests[id]; return q ~= nil and q.prerequisitesUnverified == true end')
    has_prerequisite = lua.eval('''function(ns, id) local q = ns.catalogue.quests[id]
        return q ~= nil and (type(q.previousQuest) == "number" or (q.prerequisiteAll and #q.prerequisiteAll > 0) or (q.prerequisiteAny and #q.prerequisiteAny > 0)) or false end''')
    has_start = lua.eval('''function(ns, id) local q = ns.catalogue.quests[id]
        for _, p in ipairs(q and q.starts or {}) do if ns.ValidTravelPoint(p) then return true end end return false end''')

    side_known = lua.eval('function(ns, id) local q = ns.catalogue.quests[id]; return q ~= nil and (q.side == "Alliance" or q.side == "Horde" or q.side == "Both" or q.side == "Neutral") end')
    read = lua.eval('function(ns, id) local q = ns.catalogue.quests[id]; return q ~= nil and q.prerequisitesRead == true end')
    ALIASES = {'stormwindstockade': 'stockade'}
    entrances, raids, lists, starts, links, added, sides, verified = {}, [], {}, {}, {}, {}, {}, set()
    access = {}
    lead_chains, lead_have = {}, {}
    polestar_places = {}                                     # quest -> (start, finish) as Polestar has them

    def remember(record):
        if record is None or record.id is None:
            return
        def one(p):
            at = point(p)
            return (at, p.name, p.kind == 'npc', p.id) if at else None
        start, finish = one(record.start) if record.start else None, one(record.finish) if record.finish else None
        old = polestar_places.get(int(record.id), (None, None))
        polestar_places[int(record.id)] = (old[0] or start, old[1] or finish)
    title_of = lua.eval('function(ns, id) local q = ns.catalogue.quests[id]; return q and q.title or tostring(id) end')
    scope = set()                                            # every quest of a dungeon page, its lead-up, and the access chains

    def access_of(our_key, page):
        """What it takes to get in (Polestar's attunements and keys), in this addon's shape."""
        for a in (page.attunement.values() if page.attunement else ()):
            entry = {'id': a.id, 'title': a.name, 'kind': 'Attunement' if a.need == 'each' else {'attunement': 'Attunement', 'key': 'Key'}.get(a.kind, 'Item'),
                     'everyone': a.need == 'each', 'item': int(a.item.id) if a.item else None, 'level': int(a.level) if a.level else None,
                     'side': {'A': 'Alliance', 'H': 'Horde'}.get(a.faction), 'any': bool(a.any), 'keep': None, 'note': a.note,
                     'chains': {'Horde': [], 'Alliance': []}, 'how': []}
            for step in a.steps.values():
                where = summaries[step.instance].name if step.instance and summaries[step.instance] else None
                if step.kind == 'quest':
                    scope.add(int(step.id))
                    remember(step)
                    for faction in ('Horde', 'Alliance'):
                        if step.faction in (None, faction[0]) and entry['side'] in (None, faction):
                            entry['chains'][faction].append(int(step.id))
                    if step.accept:
                        entry['keep'] = int(step.id)
                    if not catalogue_has(c.ns, step.id) and step.id not in added:
                        earlier = list(step.afterAny.values()) or list(step.after.values())
                        start, finish = point(step.start), point(step.finish)
                        added[step.id] = {'title': step.title, 'level': int(step.level or 0), 'minLevel': int(step.minLevel or 0),
                                          'side': {'A': 'Alliance', 'H': 'Horde'}.get(step.faction, 'Both'), 'category': 'uncategorized',
                                          'start': start, 'startName': step.start.name if step.start else None,
                                          'startNpc': bool(step.start and step.start.kind == 'npc'), 'startID': step.start.id if step.start else None,
                                          'finish': finish, 'finishName': step.finish.name if step.finish else None,
                                          'finishNpc': bool(step.finish and step.finish.kind == 'npc'), 'finishID': step.finish.id if step.finish else None,
                                          'previous': int(earlier[-1]) if earlier else None}
                    if step.startItem is not None and step.startItem.id and step.id not in starts:
                        starts[step.id] = ('item', int(step.startItem.id), step.startItem.name)
                elif step.kind == 'drop':
                    entry['how'].append((f"{step.item.name} drops from {step.npc.name}" + (f", inside {where}" if where else ''), point(step.npc)))
                elif step.kind == 'object':
                    text = (f"Pick up the {step.item.name}" if step.item.name == step.object.name else f"{step.item.name} is in {step.object.name}")
                    entry['how'].append((text + (f", inside {where}" if where else ''), point(step.object)))
                elif step.kind == 'use':
                    entry['how'].append((f"Use the {step['from'].name} at {step.at.name} to make the {step.item.name}", point(step.at)))
            access.setdefault(our_key, []).append(entry)
    report = []
    unmatched = []
    for key in sorted(summaries.keys()):
        summary = summaries[key]
        page = load_page(pages[key])
        door = point(summary.entrance)
        doors = [point(d) for d in (summary.entrance.doors.values() if summary.entrance and summary.entrance.doors else [])]
        if summary.kind == 'raid':
            access_of(key, page)
            raids.append((key, summary.name, summary.minLevel or 60, summary.players, summary.zoneName, door, [d for d in doors if d]))
            continue
        alias = ALIASES.get(plain(summary.name))
        group = our_names.get(plain(summary.name)) or our_names.get(plain(key)) or (alias and our_names.get(alias))
        if group is None:
            unmatched.append(summary.name)
            continue
        our_key = group.key
        access_of(our_key, page)
        if door and c.ns.DungeonEntrance(group) is None:
            entrances[our_key] = (door, [d for d in doors if d])
        # Blind Vengeance starts and ends with Maerion in Mount Hyjal. Its runeshard
        # objective is at the Horde Mage Tower there, outside Dire Maul.
        quests = [q for q in page.quests.values() if (our_key, q.id) != ('dire-maul', 97010)]
        chain_records = {}
        if page.chain is not None:
            for k, v in page.chain.items():
                if hasattr(v, 'id') and v.id is not None:
                    chain_records[v.id] = v
                elif isinstance(k, int) and hasattr(v, 'title'):
                    chain_records[k] = v
        counts = {}
        for faction, client in clients.items():
            letter = faction[0]
            mine = groups[faction].get(plain(summary.name)) or groups[faction].get(plain(key)) or (alias and groups[faction].get(alias))
            have = set(mine.ids.values()) if mine else set()
            relevant = [q for q in have if client.ns.DungeonQuestRelevant(q) is True]
            theirs = [q for q in quests if q.faction in (None, letter)]
            # A quest of ours whose faction this addon never recorded is hidden from everyone: Polestar knows it.
            for quest in quests:
                if catalogue_has(c.ns, quest.id) and not side_known(c.ns, quest.id):
                    sides[quest.id] = {'A': 'Alliance', 'H': 'Horde'}.get(quest.faction, 'Both')
            counts[faction] = (len(relevant), len(theirs))
            for quest in theirs:
                if quest.id in have:
                    continue
                lists.setdefault(our_key, [])
                if quest.id not in lists[our_key]:
                    lists[our_key].append(quest.id)
        report.append(f"{summary.name:26s} ours/theirs  Horde {counts['Horde'][0]:2d}/{counts['Horde'][1]:2d}  Alliance {counts['Alliance'][0]:2d}/{counts['Alliance'][1]:2d}"
                      f"{'  +entrance' if our_key in entrances else ''}{'  +' + str(len(lists.get(our_key, []))) + ' quests' if lists.get(our_key) else ''}")

        def record(quest, category):
            start, finish = point(quest.start), point(quest.finish)
            side = {'A': 'Alliance', 'H': 'Horde'}.get(quest.faction, 'Both')
            chain = [q for q in (quest.chain.values() if quest.chain else [])]
            return {'title': quest.title, 'level': int(quest.level or 0), 'minLevel': int(quest.minLevel or 0), 'side': side,
                    'category': category, 'start': start, 'startName': quest.start.name if quest.start else None,
                    'startNpc': bool(quest.start and quest.start.kind == 'npc'), 'startID': quest.start.id if quest.start else None,
                    'finish': finish, 'finishName': quest.finish.name if quest.finish else None,
                    'finishNpc': bool(quest.finish and quest.finish.kind == 'npc'), 'finishID': quest.finish.id if quest.finish else None,
                    'previous': chain[-1] if chain else None}

        lead_have[our_key] = set(group.ids.values())
        lead_chains[our_key] = [(int(q.id), [int(x) for x in (q.chain.values() if q.chain else [])]) for q in quests]
        for told in quests + list(chain_records.values()):
            remember(told)
        for quest in quests:
            scope.add(int(quest.id))
            scope.update(int(q) for q in (quest.chain.values() if quest.chain else []))
        for quest in quests:
            listed = quest.id in lists.get(our_key, []) or quest.id in (set(group.ids.values()))
            if not listed:
                continue
            # How it starts, where this addon cannot say.
            if quest.startItem is not None and quest.startItem.id:
                starts[quest.id] = ('item', int(quest.startItem.id), quest.startItem.name)
            elif quest.start is not None and quest.start.inside is True and not (catalogue_has(c.ns, quest.id) and has_start(c.ns, quest.id)):
                starts[quest.id] = ('inside', 0, quest.start.name)
            if not catalogue_has(c.ns, quest.id) and quest.id not in added:
                added[quest.id] = record(quest, 'dungeons/' + our_key)
            # The chain that leads to it: links for quests whose requirements this addon has not verified.
            chain = [q for q in (quest.chain.values() if quest.chain else [])]
            order = chain + [quest.id]
            for step in order:
                # A quest whose requirements this addon "has not read" is never offered. Being in a
                # published chain, in this order, is the reading.
                if catalogue_has(c.ns, step) and not read(c.ns, step):
                    verified.add(step)
                if step in chain_records and catalogue_has(c.ns, step) and not side_known(c.ns, step):
                    sides[step] = {'A': 'Alliance', 'H': 'Horde'}.get(chain_records[step].faction, 'Both')
            for index in range(1, len(order)):
                later, earlier = order[index], order[index - 1]
                if not catalogue_has(c.ns, later):
                    if later in chain_records and later not in added:
                        added[later] = record(chain_records[later], 'uncategorized')
                    if later in added and added[later]['previous'] is None:
                        added[later]['previous'] = earlier
                elif (unverified(c.ns, later) or later in verified) and not has_prerequisite(c.ns, later):
                    links[later] = earlier
            if chain and not catalogue_has(c.ns, chain[0]) and chain[0] in chain_records and chain[0] not in added:
                added[chain[0]] = record(chain_records[chain[0]], 'uncategorized')

    # What must be done first, where Polestar's quest database (built from the Forever client's own
    # tables) names a quest that is nowhere in this addon's chain for it. Warlord's Command is the
    # case: Forever put Blood and Thunder before it.
    database, masks = {}, {}
    for line in open(os.path.join(POLESTAR, 'Polestar_QuestDB', 'Quests.lua'), encoding='utf-8', errors='replace'):
        match = re.match(r"^(\d+)\t'(.*)$", line.rstrip('\n'))
        if match:
            fields = match.group(2).split(';')
            numbers = lambda index: [int(n) for n in re.findall(r'\d+', fields[index])] if len(fields) > index else []
            database[int(match.group(1))] = (numbers(9), numbers(16))
            masks[int(match.group(1))] = (int(fields[3]) if len(fields) > 3 and fields[3].isdigit() else 0,
                                          int(fields[4]) if len(fields) > 4 and fields[4].isdigit() else 0)
    own = lua.eval('''function(ns, id) local q = ns.CatalogueQuest(id); local all, any = {}, {}
        if not q then return nil end
        if type(q.previousQuest) == "number" then all[#all + 1] = q.previousQuest end
        for _, p in ipairs(q.prerequisiteAll or {}) do if p ~= q.previousQuest then all[#all + 1] = p end end
        for _, p in ipairs(q.prerequisiteAny or {}) do any[#any + 1] = p end
        return all, any end''')
    ancestors = lua.eval('''function(ns, id) local seen, out = {}, {}
        local function walk(q, depth) if depth > 30 then return end
            for _, p in ipairs(ns.CataloguePrerequisiteIDs(q) or {}) do if not seen[p] then seen[p] = true; out[#out + 1] = p; walk(p, depth + 1) end end end
        walk(id, 0); return out end''')
    prerequisites, unknown_before = {}, 0
    for quest in sorted(scope):
        if quest not in database or not catalogue_has(c.ns, quest):
            continue
        one_of, every = database[quest]
        known = set(ancestors(c.ns, quest).values())
        have_all, have_any = (list(v.values()) for v in own(c.ns, quest))
        need = [q for q in every if q not in known]
        new_any = None
        if len(one_of) == 1 and one_of[0] not in known:
            need.append(one_of[0])
        elif len(one_of) > 1 and not (set(one_of) & known):
            new_any = one_of
        if not need and not new_any:
            continue
        wanted = need + (new_any or [])
        if any(not catalogue_has(c.ns, q) for q in wanted):
            unknown_before += 1                               # A quest the catalogue lacks cannot be routed to.
            continue
        if any(quest in set(ancestors(c.ns, q).values()) for q in wanted):
            continue                                          # It would close a circle.
        prerequisites[quest] = (have_all + need, new_any or have_any)

    # Where a quest is picked up or handed in, for a quest this addon has no position for at all.
    has_end = lua.eval('''function(ns, id) local q = ns.catalogue.quests[id]
        for _, p in ipairs(q and q.ends or {}) do if ns.ValidTravelPoint(p) then return true end end return false end''')
    places = {}
    for quest in sorted(scope):
        if not catalogue_has(c.ns, quest) or quest not in polestar_places:
            continue
        start, finish = polestar_places[quest]
        start = start if start and not has_start(c.ns, quest) else None
        finish = finish if finish and not has_end(c.ns, quest) else None
        if start or finish:
            places[quest] = (start, finish)

    # Quests that lead to a dungeon quest without being required for it (the errand that sends you
    # there). Polestar's chain for a quest names them; this addon's list did not have them, so the
    # page never showed them and the route never offered them. Left out: quests of the catalogue's
    # own chain (already walked), and a chain's per-class versions of one step (same title twice).
    leads = 0
    for our_key, chains in sorted(lead_chains.items()):
        group_ids = set(lists.get(our_key, [])) | lead_have[our_key]
        for quest, chain in chains:
            if not catalogue_has(c.ns, quest):
                continue
            known = set(ancestors(c.ns, quest).values())
            titles = [title_of(c.ns, q) for q in chain]
            for member in chain:
                if member in known or member in group_ids or not catalogue_has(c.ns, member):
                    continue
                if titles.count(title_of(c.ns, member)) > 1:
                    continue
                lists.setdefault(our_key, []).append(member)
                group_ids.add(member)
                leads += 1

    def place(p, name=None, npc=False, entity=None):
        if not p:
            return 'nil'
        return f"{{{p[0]}, {p[1]}, {p[2]}, {quote(name or '')}, {'true' if npc else 'false'}, {int(entity or 0)}}}"

    out = ['''local addonName, ns = ...

-- Facts about dungeons and raids that this addon's own data lacks.
--
-- From Polestar 0.4.4.2 (https://github.com/fitzforge/polestar), Copyright (c) 2026 The Polestar
-- authors, GPL-3.0-only, used with their permission. Polestar's dungeon journal data was built from
-- the sources named in its Polestar_Codex/LICENSE-DATA.txt (pfQuest, MIT; QuestieDB; the Forever
-- client's tables; a Forever TrinityCore world database; players' recordings). Facts only: ids, names,
-- levels, coordinates and the order of quests. THIRD-PARTY-NOTICES.md at the repository root carries
-- the notices.
--
--   entrances  the door of a dungeon this addon had no entrance for (map, x, y), and other doors
--   raids      the raids, with size, zone and door
--   lists      quests tied to a dungeon that this addon's list lacks, and the quests that lead to
--              one of its quests without being required for it
--   starts     a quest that starts inside the instance, or from an item
--   links      what comes first, for chain quests whose requirements this addon had not verified
--   sides      the faction of a quest this addon had none recorded for (so it was hidden from all)
--   verified   quests in a dungeon's published chain whose requirements this addon had marked as
--              not read, and so never offered
--   places     where a quest is picked up or handed in, for a quest this addon had no position for
--   prerequisites  what must be done first, for a quest of a dungeon, its lead-up or an access chain
--              where Polestar's quest database names a quest that is nowhere in this addon's
--              chain for it: all = every one of these, any = one of these
--   access     what it takes to get in: attunements, keys and items, with the quests in order per
--              faction, where the item drops, and Polestar's note
--   quests     records for quests the catalogue lacks: title, level, required level, side,
--              category, start and finish (map, x, y, name, creature, ID), what comes first
--
-- GENERATED by tools/polestar_instances.py. Do not edit by hand: put these facts in the dungeon data
-- and the catalogue themselves and regenerate, so this file shrinks.

ns.instanceFacts = {
    entrances = {''']
    for key in sorted(entrances):
        door, doors = entrances[key]
        extra = ', doors = {' + ', '.join(f'{{{d[0]}, {d[1]}, {d[2]}}}' for d in doors) + '}' if doors else ''
        out.append(f'        [{quote(key)}] = {{{door[0]}, {door[1]}, {door[2]}{extra}}},')
    out.append('    },\n    raids = {')
    for key, name, level, players, zone, door, doors in raids:
        extra = ', doors = {' + ', '.join(f'{{{d[0]}, {d[1]}, {d[2]}}}' for d in doors) + '}' if doors else ''
        entrance = f'{{{door[0]}, {door[1]}, {door[2]}{extra}}}' if door else 'nil'
        out.append(f'        {{key = {quote(key)}, name = {quote(name)}, level = {int(level)}, players = {int(players or 0)}, zone = {quote(zone or "")}, entrance = {entrance}}},')
    out.append('    },\n    lists = {')
    for key in sorted(lists):
        out.append(f'        [{quote(key)}] = {{' + ', '.join(str(q) for q in sorted(lists[key])) + '},')
    out.append('    },\n    starts = {')
    for quest in sorted(starts):
        kind, item, name = starts[quest]
        out.append(f'        [{quest}] = {{{quote(kind)}, {item}, {quote(name or "")}}},')
    out.append('    },\n    links = {')
    for quest in sorted(links):
        out.append(f'        [{quest}] = {links[quest]},')
    out.append('    },\n    sides = {')
    for quest in sorted(sides):
        out.append(f'        [{quest}] = {quote(sides[quest])},')
    out.append('    },\n    verified = {')
    ordered = sorted(verified)
    for index in range(0, len(ordered), 14):
        out.append('        ' + ', '.join(str(q) for q in ordered[index:index + 14]) + ',')
    out.append('    },\n    quests = {')
    for quest in sorted(added):
        r = added[quest]
        fields = [f"title = {quote(r['title'])}", f"level = {r['level']}", f"minLevel = {r['minLevel']}", f"side = {quote(r['side'])}",
                  f"category = {quote(r['category'])}"]
        # What comes first, and who may take it, from Polestar's quest database where it has the quest.
        one_of, every = database.get(quest, ([], []))
        exists = lambda q: q != quest and (catalogue_has(c.ns, q) or q in added)
        every = [q for q in every if exists(q)] + ([one_of[0]] if len(one_of) == 1 and exists(one_of[0]) else [])
        one_of = [q for q in one_of if exists(q)] if len(one_of) > 1 else []
        if every or one_of:
            if every:
                fields.append('all = {' + ', '.join(str(q) for q in every) + '}')
            if one_of:
                fields.append('any = {' + ', '.join(str(q) for q in one_of) + '}')
        elif r['previous']:
            fields.append(f"all = {{{r['previous']}}}")
        races, classes = masks.get(quest, (0, 0))
        if classes:
            fields.append(f'classes = {classes}')
        if races and races not in (77, 178, 255):
            fields.append(f'races = {races}')
        if r['start']:
            fields.append('start = ' + place(r['start'], r['startName'], r['startNpc'], r['startID']))
        if r['finish']:
            fields.append('finish = ' + place(r['finish'], r['finishName'], r['finishNpc'], r['finishID']))
        out.append(f'        [{quest}] = {{' + ', '.join(fields) + '},')
    out.append('    },\n    places = {')
    for quest in sorted(places):
        start, finish = places[quest]
        parts = ([f'start = {place(start[0], start[1], start[2], start[3])}'] if start else []) + ([f'finish = {place(finish[0], finish[1], finish[2], finish[3])}'] if finish else [])
        out.append(f'        [{quest}] = {{' + ', '.join(parts) + '},')
    out.append('    },\n    prerequisites = {')
    for quest in sorted(prerequisites):
        every, one_of = prerequisites[quest]
        parts = (['all = {' + ', '.join(str(q) for q in every) + '}'] if every else []) + (['any = {' + ', '.join(str(q) for q in one_of) + '}'] if one_of else [])
        out.append(f'        [{quest}] = {{' + ', '.join(parts) + '},')
    out.append('    },\n    access = {')
    for key in sorted(access):
        out.append(f'        [{quote(key)}] = {{')
        for e in access[key]:
            fields = [f"id = {quote(e['id'])}", f"title = {quote(e['title'])}", f"kind = {quote(e['kind'])}"]
            if e['everyone']:
                fields.append('everyone = true')
            if e['item']:
                fields.append(f"itemID = {e['item']}")
            if e['level']:
                fields.append(f"level = {e['level']}")
            if e['side']:
                fields.append(f"side = {quote(e['side'])}")
            if e['any']:
                fields.append('any = true')
            if e['keep']:
                fields.append(f"keep = {e['keep']}")
            chains = [f"{faction} = {{{', '.join(str(q) for q in quests)}}}" for faction, quests in e['chains'].items() if quests]
            if chains:
                fields.append('chains = {' + ', '.join(chains) + '}')
            if e['how']:
                fields.append('how = {' + ', '.join('{' + quote(text) + (f', {at[0]}, {at[1]}, {at[2]}' if at else '') + '}' for text, at in e['how']) + '}')
            fields.append(f"note = {quote(e['note'] or '')}")
            out.append('            {' + ', '.join(fields) + '},')
        out.append('        },')
    out.append('    },\n}')
    open(OUTPUT, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
    print('\n'.join(report))
    print('not among our dungeons:', unmatched)
    print(f'entrances {len(entrances)} | raids {len(raids)} | lists {sum(len(v) for v in lists.values())} quests in {len(lists)} dungeons | '
          f'starts {len(starts)} | links {len(links)} | sides {len(sides)} | verified {len(verified)} | quest records {len(added)} | '
          f'access {sum(len(v) for v in access.values())} in {len(access)} instances | prerequisites {len(prerequisites)} '
          f'({unknown_before} more name a quest the catalogue lacks) | lead-in quests {leads} | places {len(places)}')


if __name__ == '__main__':
    main()
