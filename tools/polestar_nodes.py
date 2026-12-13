"""Generates WowTogether_GatheringPositionData/NodePositions.lua from Polestar's node spawn points.

Polestar's Core/NodeData.lua holds every herb, ore and fishing pool spawn point it knows for World of
Warcraft: Forever (26,281 points on 50 maps, in 75 kinds), packed four characters a point. This addon's
own position data has about a fifth of that and four kinds of fishing pool against Polestar's eleven.

Run from the repository root:  python3 tools/polestar_nodes.py
POLESTAR names the folder that holds the Polestar addon folder (default: the copy on this machine).

The points are kept in Polestar's packing (x then y in 3599ths of the map, two base-60 digits each),
so the file stays small and a zone's points are only unpacked when a route asks for them. Polestar
keeps most maps in the Classic Era map frame; the two of those that Forever redrew and that have
nodes (Eastern Plaguelands, Redridge Mountains) are converted here, so every map in the output is in
the frame the game reports positions in.
"""
import os
import re

POLESTAR = os.environ.get('POLESTAR', '/home/claude/w/polestar_x/Polestar')
SOURCE = os.path.join(POLESTAR, 'Polestar', 'Core', 'NodeData.lua')
OUTPUT = 'WowTogether_GatheringPositionData/NodePositions.lua'
DIGITS = '0123456789ABCDEFGHIJKLMNOPQRSTUVWYabcdefghijklmnopqrstuvwy+/'
STEPS = 3599
PROFESSIONS = {'186': 'Mining', '182': 'Herbalism', '356': 'Fishing'}

# Era map percentage -> Forever map percentage: scaleX, offsetX, scaleY, offsetY (see polestar_instances.py).
ERA_TO_FOREVER = {
    1412: (0.8348002068275978, 7.007453108736848, 0.8349418225477033, 13.15387327724201),
    1423: (0.8997577709204458, -1.6464926382438023, 0.9004358590984077, -3.7790494664060477),
    1433: (0.9999996626080551, -5.086374584221827, 1.0, 0.0),
    1453: (0.7736792385183993, 19.680449646264936, 0.773826866980289, 24.433287807510073),
}


def decode(digits):
    value = {ch: i for i, ch in enumerate(DIGITS)}
    points = []
    for i in range(0, len(digits) - 3, 4):
        a, b, c, d = (value[ch] for ch in digits[i:i + 4])
        points.append(((a * 60 + b) / STEPS, (c * 60 + d) / STEPS))
    return points


def encode(points):
    out = []
    for x, y in points:
        xi, yi = round(x * STEPS), round(y * STEPS)
        if 0 <= xi <= STEPS and 0 <= yi <= STEPS:
            out.append(DIGITS[xi // 60] + DIGITS[xi % 60] + DIGITS[yi // 60] + DIGITS[yi % 60])
    return ''.join(out)


def read():
    text = open(SOURCE, encoding='utf-8', errors='replace').read()
    kinds = re.findall(r'\{ "([^"]+)", (\d+), (\d+), (\d+), (\d+), "([^"]*)", (\d+) \}', text)
    section = text[text.index('\tmaps = {'):text.index('\tbeasts')]
    maps = {}
    for map_id, frame, body in re.findall(r'\[(\d+)\] = "([el]);([^"]*)"', section):
        per_kind = {}
        for part in body.split(';'):
            if ':' in part:
                index, digits = part.split(':', 1)
                per_kind[int(index)] = decode(digits)
        maps[int(map_id)] = (frame, per_kind)
    return kinds, maps


def main():
    kinds, maps = read()
    total, converted, per_profession = 0, 0, {}
    lines = []
    for map_id in sorted(maps):
        frame, per_kind = maps[map_id]
        parts = []
        for index in sorted(per_kind):
            points = per_kind[index]
            if frame == 'e' and map_id in ERA_TO_FOREVER:
                sx, ox, sy, oy = ERA_TO_FOREVER[map_id]
                points = [((x * 100 * sx + ox) / 100, (y * 100 * sy + oy) / 100) for x, y in points]
                converted += len(points)
            packed = encode(points)
            if packed:
                parts.append(f'{index}:{packed}')
                count = len(packed) // 4
                total += count
                profession = PROFESSIONS.get(kinds[index - 1][1], '?')
                per_profession[profession] = per_profession.get(profession, 0) + count
        lines.append(f'        [{map_id}] = "{";".join(parts)}",')
    kind_lines = []
    for name, line, skill, variant, icon, items, obj in kinds:
        item = items.split(',')[0] if items else '0'
        kind_lines.append(f'        {{"{name}", "{PROFESSIONS.get(line, "?")}", {skill}, {item or 0}}},')
    header = f'''local addonName, namespace = ...
local ns = _G.WowTogetherSharedNamespace or namespace

-- Where herbs, ore and fishing pools are: {total:,} spawn points on {len(maps)} maps, in {len(kinds)} kinds.
--
-- From Polestar 0.4.4.2 (https://github.com/fitzforge/polestar), Core/NodeData.lua: Copyright (c) 2026
-- The Polestar authors, GPL-3.0-only, used with their permission. Its points are a Forever world
-- database's spawns merged with players' recorded gathers and with coordinates from Forever Nodes by
-- Lvcid, which took them from GatherLite by Wuild (both MIT: Copyright (c) 2026 Lvcid, Copyright (c)
-- 2019 Wuild). THIRD-PARTY-NOTICES.md at the repository root carries the notices in full.
-- Legacy and unconfirmed, like this package's other positions: the player's own finds come first.
--
-- kinds: name, profession, skill needed, the item it mainly gives (0: not known).
-- maps:  per map, each kind's points as "<kind number>:<points>", kinds split by ";". A point is four
--        characters: x then y in {STEPS}ths of the map, two base-60 digits each, in the frame the game
--        reports positions in. Digits: {DIGITS}
--
-- GENERATED by tools/polestar_nodes.py. Do not edit by hand.

ns.nodePositions = {{
    steps = {STEPS},
    digits = "{DIGITS}",
    source = "Polestar 0.4.4.2 Core/NodeData.lua; GPL-3.0-only, parts MIT; legacy, unconfirmed",
    kinds = {{
'''
    open(OUTPUT, 'w', encoding='utf-8').write(header + '\n'.join(kind_lines) + '\n    },\n    maps = {\n' + '\n'.join(lines) + '\n    },\n}\n')
    print(f'points {total} on {len(maps)} maps, kinds {len(kinds)}; converted from the Era frame: {converted}; by profession {per_profession}')
    print('bytes', os.path.getsize(OUTPUT))


if __name__ == '__main__':
    main()
