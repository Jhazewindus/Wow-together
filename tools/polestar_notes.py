"""Generates WowTogether/QuestNotes.lua from the guides of Polestar 0.4.4.2 (GPL-3.0-only).

Two things are taken, both keyed by quest so they work whatever order this addon routes in:

  notes   what Polestar's authors wrote beside a quest's objectives ("Use the Taming Rod on a living
          boar"). What they wrote beside pickups and hand-ins is left out: nearly all of it is a
          label or speaks of Polestar's own route. Only notes that still make sense out of their
          route are kept: one that speaks of what came before or comes next is left out.
  closes  quests that taking another quest closes for good (`closedBy` on a guide's pickups, and the
          exclusive groups of Polestar's quest database).

Run from the repository root:  python3 tools/polestar_notes.py
POLESTAR names the folder that holds the Polestar addon folders (default: the copy on this machine).
"""
import collections
import os
import re

import lupa.lua51 as lupa

POLESTAR = os.environ.get('POLESTAR', '/home/claude/w/polestar_x/Polestar')
OUTPUT = 'WowTogether/QuestNotes.lua'
PACKS = ('Polestar_Guides', 'Polestar_Guides_Horde', 'Polestar_Guides_Alliance')
LONGEST = 220
# A note that leans on Polestar's own order of steps is wrong in any other order.
ROUTE_WORDS = re.compile(r'\b(then|next|on the way|on your way|way back|from here|afterwards?|earlier|later|continue|'
                         r'now|already|again|still|this trip|last step|same trip|while here|while you are here|'
                         r'before you leave|come back|coming back|return here|pass(?:ing|ed)?|the road you|guide|the same|ride back|visit|circle on the map)\b', re.I)
PLACEHOLDER = re.compile(r'\{(\w+):(\d+)\}')


def guides(pack):
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute('guides = {}; Polestar = setmetatable({RegisterGuide = function(g) guides[#guides + 1] = g end, '
                'IsPlayerRace = function() return true end}, {__index = function() return function() end end})')
    lua.execute(open(os.path.join(POLESTAR, pack, 'Guides.lua'), encoding='utf-8').read())
    for guide in lua.globals().guides.values():
        steps = guide.steps
        if steps is None and guide.stepsSrc:
            steps = lua.execute(guide.stepsSrc)
        yield guide, steps


def plain(note, names, label=False):
    missing = []

    def name(match):
        value = names.get(match.group(1) + ':' + match.group(2))
        if not value:
            missing.append(match.group(0))
        return value or ''
    text = PLACEHOLDER.sub(name, note)
    if missing or '{' in text:
        return None
    text = re.sub(r'\s+', ' ', text).replace('|', '/').strip()
    if text in ('Below ground', 'Talk to the trainer'):                      # Markers, not advice.
        return None
    if len(text) < 12 or len(text) > LONGEST or ROUTE_WORDS.search(text) or ']' in text or re.search(r'\+\d+$', text):
        return None
    # Beside a pickup or a hand-in Polestar mostly writes a label ("Gor'mul, by the gate"). Those
    # say nothing this addon's own step does not; only a real sentence is worth showing there.
    # ("this visit", "inside the circle on the map") speak of its route or its screen. None are kept.
    if label:
        return None
    return text[0].upper() + text[1:]


def objective_key(goal):
    kind = goal.t
    if kind == 'kill' and isinstance(goal.target, int):
        return 'npc:%d' % goal.target
    if kind == 'collect' and isinstance(goal.item, int):
        return 'item:%d' % goal.item
    if isinstance(goal.object, int):
        return 'object:%d' % goal.object
    return ''


def quest_database_exclusives():
    """Exclusive groups from Polestar's quest database: field 11 of each record."""
    closes = collections.defaultdict(set)
    path = os.path.join(POLESTAR, 'Polestar_QuestDB', 'Quests.lua')
    for line in open(path, encoding='utf-8', errors='replace'):
        match = re.match(r"^(\d+)\t'(.*)$", line.rstrip('\n'))
        if not match:
            continue
        fields = match.group(2).split(';')
        if len(fields) > 10 and fields[10]:
            for other in re.findall(r'\d+', fields[10]):
                if int(other) != int(match.group(1)):
                    closes[int(match.group(1))].add(int(other))
    return closes


def main():
    notes = {'Both': collections.defaultdict(collections.Counter), 'Horde': collections.defaultdict(collections.Counter),
             'Alliance': collections.defaultdict(collections.Counter)}
    closes = collections.defaultdict(set)
    seen = dropped = 0
    for pack in PACKS:
        for guide, steps in guides(pack):
            side = guide.faction if guide.faction in ('Horde', 'Alliance') else 'Both'
            names = dict(guide.names.items()) if guide.names else {}
            for step in (steps.values() if steps else ()):
                goals = [goal for goal in step.goals.values()] if step.goals else []
                for goal in goals:
                    quest = goal.quest
                    if not isinstance(quest, int):
                        continue
                    if goal.t == 'accept' and goal.closedBy:
                        closes[quest].update(other for other in goal.closedBy.values() if isinstance(other, int) and other != quest)
                    if goal.note:
                        seen += 1
                        text = plain(goal.note, names, goal.t in ('accept', 'turnin'))
                        if not text:
                            dropped += 1
                            continue
                        phase = 'a' if goal.t == 'accept' else 't' if goal.t == 'turnin' else 'q'
                        notes[side][(quest, phase, objective_key(goal) if phase == 'q' else '')][text] += 1
                # A step's own note, when the step is the work of exactly one quest.
                working = {goal.quest for goal in goals if isinstance(goal.quest, int) and goal.t not in ('accept', 'turnin')}
                others = {goal.quest for goal in goals if isinstance(goal.quest, int)} - working
                if step.note and len(working) == 1 and not others:
                    seen += 1
                    text = plain(step.note, names)
                    if text:
                        notes[side][(next(iter(working)), 'q', '')][text] += 1
                    else:
                        dropped += 1
    for quest, others in quest_database_exclusives().items():
        closes[quest].update(others)

    blocks, total = {}, 0
    for side, table in notes.items():
        lines = []
        for (quest, phase, key), texts in sorted(table.items()):
            if side != 'Both' and (quest, phase, key) in notes['Both'] and texts.keys() <= notes['Both'][(quest, phase, key)].keys():
                continue
            best = sorted(texts.items(), key=lambda item: (-item[1], -len(item[0]), item[0]))[0][0]
            lines.append('%d|%s|%s|%s' % (quest, phase, key, best))
        blocks[side] = lines
        total += len(lines)
    close_lines = ['    [%d] = {%s},' % (quest, ', '.join(str(other) for other in sorted(others)))
                   for quest, others in sorted(closes.items()) if others]
    out = ['''local addonName, ns = ...

-- What to know about a quest, and which quests close each other.
--
-- From Polestar 0.4.4.2 (https://github.com/fitzforge/polestar): Copyright (c) 2026 The Polestar
-- authors, GPL-3.0-only, used with their permission. The notes are its guide authors' own words, with
-- names filled in; THIRD-PARTY-NOTICES.md at the repository root carries the notices.
--
-- notes:    one block of text per faction, read the first time a note is asked for. A line is
--           <quest>|<a pickup, q objective, t hand-in>|<objective, as npc:ID, item:ID or object:ID, or empty>|<text>
-- closedBy: [quest] = the quests that close it for good once one of them is taken.
--
-- GENERATED by tools/polestar_notes.py. Do not edit by hand.

ns.questNotes = {''']
    for side in ('Both', 'Horde', 'Alliance'):
        out.append('    %s = [==[\n%s\n]==],' % (side, '\n'.join(blocks[side])))
    out.append('}\n\nns.questClosedBy = {')
    out.extend(close_lines)
    out.append('}\n')
    open(OUTPUT, 'w', encoding='utf-8').write('\n'.join(out))
    print('notes read %d, left out %d (route-bound, unnamed or too long); kept %d lines: %s' % (
        seen, dropped, total, {side: len(lines) for side, lines in blocks.items()}))
    print('quests that can be closed: %d; bytes %d' % (len(close_lines), os.path.getsize(OUTPUT)))


if __name__ == '__main__':
    main()
