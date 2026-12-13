"""Generates WowTogether/QuestAdditions.lua: quests QuestieDB has and the catalogue lacks entirely, where a
dungeon's quest route needs them. Run from the repository root with QuestieDB available.

Chosen, in this order:
  A. every quest QuestieDB files under the area of a dungeon of ours (including the three dungeons the
     catalogue has no quests for at all);
  B. every quest missing from the catalogue that one of those, or any catalogue quest, names as a
     prerequisite, and so on back along the chain.
Nothing else: the several hundred other quests QuestieDB has and the catalogue lacks are zone and event
quests, and belong in the catalogue's own capture.
"""
import os, sys
sys.path.insert(0, 'tests')
import test_dungeon_lead_up as D, questiedb_host

# The game areas of the three dungeons the catalogue has no quests for, read off where QuestieDB files their quests.
DUNGEON_AREAS = {16620: 'alcaz-prison', 16554: 'blackmaw-hold', 16985: None}       # None: looked up by name below

STUBS = {'WowTogether/QuestPrerequisiteCorrections.lua': None, 'WowTogether/QuestStartCorrections.lua': None,
         'WowTogether/QuestAdditions.lua': 'local addonName, ns = ...\nns.questAdditions = {}\nns.dungeonAreaAdditions = {}\n'}
kept = {}
for path, stub in STUBS.items():
    if stub is not None:
        if os.path.isfile(path): kept[path] = open(path, encoding='utf-8').read()
        open(path, 'w', encoding='utf-8').write(stub)
try:
    c = D.character(60)
finally:
    for path, text in kept.items(): open(path, 'w', encoding='utf-8').write(text)
questiedb_host.install(c); questiedb_host.install_zone_table(c)
shapers = next(g.key for g in c.ns.DungeonGroups().values() if 'shaper' in g.key)
DUNGEON_AREAS[16985] = shapers

rows = c.lua.eval('''function(ns, dungeonAreas)
    ns.profile.mapID = nil
    local Q = LibQuestieDB.Quest
    local quests = ns.catalogue.quests
    -- Area -> category, from the quests the catalogue does have.
    local votes, areaCategory = {}, {}
    for _, q in pairs(quests) do
        if type(q.areaID) == "number" and q.areaID > 0 and type(q.categoryPath) == "string" and q.categoryPath ~= "uncategorized" then
            votes[q.areaID] = votes[q.areaID] or {}
            votes[q.areaID][q.categoryPath] = (votes[q.areaID][q.categoryPath] or 0) + 1
        end
    end
    for area, list in pairs(votes) do local best, n = nil, 0 for path, count in pairs(list) do if count > n or count == n and path < best then best, n = path, count end end areaCategory[area] = best end
    -- Our dungeons' areas.
    local dungeonOf = {}
    for area, key in pairs(dungeonAreas) do dungeonOf[area] = key end
    for _, group in ipairs(ns.DungeonGroups()) do
        for _, area in ipairs(group.definition and group.definition.areaIDs or {}) do dungeonOf[area] = dungeonOf[area] or group.key end
    end
    local function list(value)
        local out, seen = {}, {}
        for _, id in ipairs(type(value) == "table" and value or {}) do
            if type(id) == "number" and id > 0 and not seen[id] then seen[id] = true; out[#out + 1] = id end
        end
        table.sort(out)
        return out
    end
    local chosen, order = {}, {}
    local function want(id, why)
        if chosen[id] or quests[id] or type(Q.Get(id, "name")) ~= "string" then return end
        chosen[id] = why; order[#order + 1] = id
    end
    for _, id in ipairs(Q.GetAllIds()) do
        local zone = Q.Get(id, "zoneOrSort")
        if not quests[id] and dungeonOf[zone] then want(id, "dungeon") end
    end
    -- Prerequisites the catalogue names but does not have.
    for _, q in pairs(quests) do
        if type(q.previousQuest) == "number" then want(q.previousQuest, "prerequisite") end
        for _, p in ipairs(q.prerequisiteAll or {}) do want(p, "prerequisite") end
        for _, p in ipairs(q.prerequisiteAny or {}) do want(p, "prerequisite") end
    end
    for _, fix in pairs(ns.questPrerequisiteCorrections or {}) do
        for _, p in ipairs(fix.all or {}) do want(p, "prerequisite") end
        for _, p in ipairs(fix.any or {}) do want(p, "prerequisite") end
    end
    -- And back along the chain of everything chosen.
    local index = 1
    while index <= #order do
        local id = order[index]
        for _, p in ipairs(list(Q.Get(id, "preQuestSingle"))) do want(p, "prerequisite") end
        for _, p in ipairs(list(Q.Get(id, "preQuestGroup"))) do want(p, "prerequisite") end
        index = index + 1
    end
    table.sort(order)
    local function point(p) if not p then return "" end return string.format("%d,%.4f,%.4f,%s,%d,%s", p.mapID, p.x, p.y, p.npc and "1" or "0", p.entityID or 0, tostring(p.name or "")) end
    local out = {}
    for _, id in ipairs(order) do
        local zone = Q.Get(id, "zoneOrSort")
        local races = tonumber(Q.Get(id, "requiredRaces")) or 0
        local low = races % 256
        local function has(mask, bit) return math.floor(mask / bit) % 2 == 1 end
        local alliance = has(low, 1) or has(low, 4) or has(low, 8) or has(low, 64)
        local horde = has(low, 2) or has(low, 16) or has(low, 32) or has(low, 128)
        local side = (alliance and not horde) and "Alliance" or (horde and not alliance) and "Horde" or "Both"
        local any, all = list(Q.Get(id, "preQuestSingle")), list(Q.Get(id, "preQuestGroup"))
        if #any == 1 then local dup = false for _, p in ipairs(all) do if p == any[1] then dup = true end end if not dup then all[#all + 1] = any[1] end any = {} end
        local category = dungeonOf[zone] and ("dungeons/" .. dungeonOf[zone]) or areaCategory[zone] or "uncategorized"
        out[#out + 1] = table.concat({id, tostring(Q.Get(id, "name")), tonumber(Q.Get(id, "questLevel")) or 0, tonumber(Q.Get(id, "requiredLevel")) or 0, side, category,
            type(zone) == "number" and zone or 0, tonumber(Q.Get(id, "requiredClasses")) or 0, table.concat(all, " "), table.concat(any, " "),
            point(ns.QuestiePickupPoint(id)), point(ns.QuestieTurnInPoint(id)), point(ns.QuestieObjectivePoint(id)), chosen[id]}, "|")
    end
    return table.concat(out, string.char(10))
end''')(c.ns, c.lua.table_from(DUNGEON_AREAS))

def quote(text): return '"' + text.replace('\\', '\\\\').replace('"', '\\"') + '"'
def point(text):
    if not text: return 'nil'
    mapid, x, y, npc, entity, name = text.split(',', 5)
    return f"{{{mapid}, {x}, {y}, {quote(name)}, {'true' if npc == '1' else 'false'}, {entity}}}"
lines = [l for l in rows.split('\n') if l]
counts = {}
body = []
for line in lines:
    qid, name, level, minimum, side, category, area, classes, all_, any_, start, end, objective, why = line.split('|')
    counts[why] = counts.get(why, 0) + 1
    if category.startswith('dungeons/'): counts[category] = counts.get(category, 0) + 1
    fields = [f"title = {quote(name)}", f"level = {level}", f"minLevel = {minimum}", f"side = {quote(side)}", f"category = {quote(category)}", f"area = {area}"]
    if classes != '0': fields.append(f"classes = {classes}")
    if all_: fields.append('all = {' + ', '.join(all_.split()) + '}')
    if any_: fields.append('any = {' + ', '.join(any_.split()) + '}')
    if start: fields.append('start = ' + point(start))
    if end: fields.append('finish = ' + point(end))
    if objective: fields.append('objective = ' + point(objective))
    body.append(f"    [{qid}] = {{{', '.join(fields)}}},")
header = '''local addonName, ns = ...

-- Quests this addon's own data does not have at all, where a dungeon's quest
-- route needs them.
--
-- From QuestieDB 1.1.7 for Forever (used with permission). QuestieDB has 6,087
-- quests and this addon's catalogue 5,310 of them. These %d are the ones a
-- dungeon needs: every quest QuestieDB files under the area of one of our
-- dungeons, and every missing quest that those, or any quest we have, name as
-- coming first.
--
-- Three dungeons had no quests here at all, so their page was empty and their
-- route could not start: Alcaz Prison, Blackmaw Hold and The Shaper's Terrace.
-- Their areas (16620, 16554, 16985) are where QuestieDB files their quests.
--
-- Each entry: title, level, required level, side, category, area, what comes
-- first, and where it starts, ends and has its objective (map, x, y, name,
-- creature, ID), as far as QuestieDB knows.
--
-- GENERATED by tools/quest_additions.py from QuestieDB. Do not edit by hand:
-- capture these quests in the catalogue itself and regenerate, so this list
-- shrinks.

ns.dungeonAreaAdditions = {["alcaz-prison"] = {16620}, ["blackmaw-hold"] = {16554}, [%s] = {16985}}

ns.questAdditions = {''' % (len(lines), quote(shapers))
open('WowTogether/QuestAdditions.lua', 'w', encoding='utf-8').write(header + '\n' + '\n'.join(body) + '\n}\n')
print('quests added:', len(lines), counts)
