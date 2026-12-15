"""Extract a review snapshot of pinned QuestieDB Forever facts, offline.

Run with a checkout at the revision in forever_zone_manifest.json and a JSON
output path.  This file is an input to reconciliation, not an instruction to
publish every row. Converted Classic records need an independent Forever
identity check. No source Lua, dynamic providers or inferred quest-relation
traces are executed. The output excludes descriptions and objective text.
"""
import argparse
import collections
import json
import re
from pathlib import Path

from forever_beta_facts import (
    _merge_verified_facts, entity_name, read_beta_facts, sequence,
)
from import_warcraftdb import clean
from quest_enrichment import enrich

MANIFEST = Path(__file__).with_name("forever_zone_manifest.json")
MAP_NAMES = "support/Forever/Zones/uiMapIdToAreaId.lua"
DYNAMIC_TRACES = "src/corrections/Forever/traces/foreverQuestDynamicTraces.lua"
AUTHORED = "src/corrections/Forever/foreverQuestFixes.lua"
LEGACY = "src/corrections/Forever/legacy/classicQuestFixes.lua"
RELATIONS = {"startedBy", "finishedBy", "preQuestSingle", "preQuestGroup",
             "nextQuestInChain", "exclusiveTo", "objectives", "triggerEnd"}
GATES = {"requiredRaces", "requiredClasses", "requiredLevel", "requiredSkill",
         "requiredMinRep", "requiredMaxRep", "requiredSpell", "requiredSpecialization",
         "requiredRanks", "requiredMaxLevel", "disabledByQuest", "parentQuest",
         "availableUntilCompleted", "availableStartingWith"}


def map_names(root, maps):
    # The forward table includes subzones. Only the canonical reverse table
    # supplies a display name for each native map. Ignore synthetic aliases.
    text = (root / MAP_NAMES).read_text().split("ZoneDB.private.uiMapIdToAreaId =", 1)[1]
    result = {}
    for entry in re.finditer(r"^ +\[(\d+)\] = (\d+), -- (.+)$", text, re.M):
        map_id, area = int(entry[1]), int(entry[2])
        if maps.get(area) != map_id or map_id in result:
            raise ValueError(f"Unverified area/map identity {area}/{map_id}")
        result[map_id] = clean(entry[3])
    if set(result) != set(maps.values()):
        raise ValueError("Missing or unexpected native map names")
    return result


def excluded_fields(root):
    # The old static loader skips nonliteral fields and explicit Assumption:
    # markers. Do not retain a stale inherited giver or gate when a character-
    # dependent provider or an explicitly unverified fix can supersede it.
    dynamic, unverified = collections.defaultdict(set), collections.defaultdict(set)
    for path in (LEGACY, DYNAMIC_TRACES, AUTHORED):
        body = (root / path).read_text()
        for provider in re.finditer(r"^function \w+:(Load\w*)\(\).*?^end\s*$", body, re.M | re.S):
            current = None
            for line in provider[0].splitlines():
                entry = re.match(r"^ +\[(\d+)\]\s*=\s*\{", line)
                if entry:
                    current = int(entry[1])
                field = re.match(r"^ +\[questKeys\.(\w+)\]\s*=", line)
                if not current or not field:
                    continue
                key = re.sub(r"_(add|remove)$", "", field[1])
                if key not in RELATIONS | GATES:
                    continue
                if provider[1] != "Load":
                    dynamic[current].add(key)
                elif re.search(r"--.*\b(?:unverified|assumption)\b", line, re.I):
                    unverified[current].add(key)
                elif key in {"disabledByQuest", "requiredRanks", "requiredSpell", "requiredSpecialization"}:
                    # Not representable in the core eligibility model.
                    unverified[current].add(key)
    return dynamic, unverified


def profession_sources(entities, origins, requirements, map_id):
    # A converted world-drop table for a crafted material does not identify a
    # destination for a Forever profession quest. For example, quest 90854
    # requires two Rugged Armor Kits in Hyjal, not a trip to Tanaris.
    materials = {}
    for requirement in requirements:
        if requirement["entityType"] != "item":
            continue
        item = requirement["entityID"]
        if origins["item"].get(item, {}).get("npcDrops") == "converted-baseline":
            facts = entities["item"][item]
            materials[item] = {**facts, "sources": [
                s for s in facts["sources"] if s["action"] != "loot"
                or any(p["mapID"] == map_id for p in entities["npc"].get(s["entityID"], {}).get("locations", []))
            ]}
    return {**entities, "item": collections.ChainMap(materials, entities["item"])}


def extract(root):
    data, maps, source, origins = read_beta_facts(root, manifest_path=MANIFEST)
    manifest = json.loads(MANIFEST.read_text())
    zones = map_names(root, maps)
    dynamic, unverified = excluded_fields(root)
    for kind, ident, field in source["skipped_nonliteral_fields"]:
        if kind == "quest" and field in RELATIONS | GATES:
            unverified[ident].add(field)

    records, retired, incomplete, withheld = {}, {}, [], {}
    for ident, raw in sorted(data["quest"].items()):
        title = clean(raw.get("name"))
        if "This quest is no longer available within the game." in sequence(raw.get("objectivesText")):
            retired[ident] = title
            continue
        if not title or any(type(raw.get(k)) is not int or not 1 <= raw[k] <= 255
                            for k in ("requiredLevel", "questLevel")):
            incomplete.append(ident)
            continue
        excluded = dynamic.get(ident, set()) | unverified.get(ident, set())
        for field in ("preQuestSingle", "preQuestGroup"):
            # A negative predecessor is a distinct condition, not a hand-in.
            if any(type(q) is not int or q <= 0 for q in sequence(raw.get(field))):
                excluded.add(field)
        if excluded:
            withheld[ident] = sorted(excluded)
            for field in excluded:
                raw.pop(field, None)
        if "requiredLevel" not in raw:
            incomplete.append(ident)
            continue
        records[ident] = {"title": title, "level": raw["questLevel"], "minLevel": raw["requiredLevel"]}

    # Prevent the generic merge from introducing unselected/generated rows.
    data["quest"] = {qid: data["quest"][qid] for qid in records}
    refs, entities = {}, {"npc": {}, "object": {}, "item": {}}
    _merge_verified_facts(records, refs, entities, {}, (data, maps, source, origins))
    for ident, field in source["withheld_fields"]:
        if ident in records:
            records[ident]["prerequisitesUnverified"] = True

    for ident, quest in records.items():
        raw, relation = data["quest"][ident], refs[ident]
        blocked = set(withheld.get(ident, ()))
        if blocked - {"objectives", "triggerEnd", "startedBy", "finishedBy"} or raw.get("requiredMaxLevel"):
            quest["prerequisitesUnverified"] = True
        if "objectives" in blocked or "triggerEnd" in blocked:
            quest["objectiveLocationsIncomplete"] = quest["unmodeledObjectiveKinds"] = True
        if quest.get("mapID") in zones:
            quest["zone"] = zones[quest["mapID"]]
        for field, role, output in (("startedBy", "starts", "startRefs"), ("finishedBy", "ends", "endRefs")):
            # Faction-specific relations must also suppress inverse NPC records.
            if field in blocked:
                relation[role] = []
            if relation[role]:
                quest[output] = relation[role]
        item = raw.get("sourceItemId")
        if type(item) is int and item > 0:
            relation["provided"] = [{"entityType": "item", "entityID": item,
                                     "name": entity_name("item", item, data)}]
        destinations = entities
        if quest.get("mapID") and ("requiredSkill" in blocked or raw.get("requiredSkill")):
            if origins["quest"][ident].get("requiredSkill") != "converted-baseline":
                destinations = profession_sources(entities, origins, relation["requirements"], quest["mapID"])
        enrich(quest, relation, destinations, preserve_reviewed_objectives=True)
        # Retain exact typed goals without treating an unknown quantity as 1.
        items = []
        for goal in quest.get("requirements", ()):
            if goal["entityType"] == "item":
                required = {"itemID": goal["entityID"], "name": goal.get("name", "")}
                if goal.get("quantity"):
                    required["quantity"] = goal["quantity"]
                else:
                    required["quantityUnknown"] = True
                items.append(required)
        if items:
            quest["requiredItems"] = items
        for role in ("starts", "ends", "objectives"):
            for point in quest.get(role, ()):
                if point.get("mapID") not in zones or not (0 <= point["x"] <= 1 and 0 <= point["y"] <= 1):
                    raise ValueError(f"Invalid point in {ident}/{role}")
        if quest.get("categoryPath") == "uncategorized":
            del quest["categoryPath"]
        if not quest.get("requirements"):
            quest.pop("requirements", None)
        if not quest.get("objectives"):
            quest.pop("objectives", None)

    return {**manifest, "area_ui_maps": maps, "zones": zones, "quests": records,
            "origins": {i: origins["quest"][i] for i in records},
            "retired": retired, "missing_identity": incomplete,
            "withheld_fields": withheld, "unresolved_relations": source["withheld_fields"],
            "withheld_assumption_fields": source["withheld_assumption_fields"],
            "dynamic_fields": {i: sorted(fields) for i, fields in dynamic.items()}}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkout", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    facts = extract(args.checkout)
    args.output.write_text(json.dumps(facts, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n")
    print(f'{len(facts["quests"])} candidate quests, {len(facts["retired"])} retired, '
          f'{len(facts["missing_identity"])} incomplete identities')
