"""Reconcile the dated Forever indexes with the Lua 5.1 host, offline.

Run from the checkout with the test dependencies installed. The report measures
published identities, static points, and guide listings separately. None of
these establishes quest availability or route quality on a live character.
"""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
INVENTORY = ROOT / "tools/forever_zone_inventory.json"
SNAPSHOT = ROOT / "tools/forever_zone_quests.json"
REPORT = ROOT / "research/forever-zone-coverage-2026-12-15.json"
sys.path.insert(0, str(ROOT / "tests"))
from test_addon import Client
from test_leveling_path import drain, scene

WORLD = {"zone", "subzone", "alternate"}
CAPITALS = set(range(1453, 1459))
PROFILES = {"Alliance": ("Human", 1), "Horde": ("Troll", 8)}


def classify(inventory, snapshot):
    """Choose one published category per ID before folding in subzones."""
    if inventory.get("schema") != 1 or snapshot.get("schema") != 1:
        raise ValueError("Unknown Forever inventory or snapshot format")
    areas = {int(k): v for k, v in inventory["areas"].items()}
    maps = {}
    for area, row in areas.items():
        if row["kind"] not in WORLD:
            continue
        parent, map_id = row["parentArea"], row["mapID"]
        if (not map_id or map_id <= 0 or parent not in areas
                or areas[parent]["kind"] != "zone" or areas[parent]["mapID"] != map_id):
            raise ValueError(f"Unresolved world area {area}")
        if row["kind"] == "zone":
            if parent != area or map_id in maps:
                raise ValueError(f"Ambiguous parent for map {map_id}")
            maps[map_id] = area

    sources, assigned = {}, {}
    for name in ("wdb", "wowhead", "wowheadRegional", "additionalAreas"):
        raw = snapshot[name] if name == "additionalAreas" else inventory[name]
        sources[name] = set(map(int, raw))
        for key, area in raw.items():
            ident = int(key)
            if area and area > 0 and area not in areas:
                raise ValueError(f"Unknown {name} area {area} for quest {ident}")
            if not assigned.get(ident):
                assigned[ident] = area if area and area > 0 else None

    # The flags overlap. Retain the strongest reason once, including for
    # historical records still searchable in the host.
    reasons = {}
    for key in ("removed", "placeholders", "sodOnly", "incomplete"):
        for ident in (snapshot if key == "incomplete" else inventory)[key]:
            if ident in assigned:
                reasons.setdefault(ident, key)
    return areas, sources, assigned, reasons


def quest_facts(ns, ident, quest):
    """Keep unknown objectives separate from partially mapped requirements."""
    points = {}
    for field in ("starts", "ends", "objectives"):
        locations = list(quest[field].values()) if quest[field] else []
        if not all(ns.ValidTravelPoint(p) for p in locations):
            raise ValueError(f"Invalid {field} point for quest {ident}")
        points[field] = bool(locations)
    requirements = [ref for field in ("requirements", "requiredItems", "missingRequirements")
                    if quest[field] for ref in quest[field].values()]
    partial = bool(quest.objectiveLocationsIncomplete
                   or (quest.missingRequirements and len(quest.missingRequirements))
                   or (requirements and not points["objectives"]))
    return dict(mapID=quest.mapID, level=quest.level or 0, supplemental=bool(quest.addedFromQuestieDB),
                **points, incompleteObjectives=partial,
                mappedObjectives=points["objectives"] and not partial,
                noRecordedObjective=not points["objectives"] and not partial,
                unknownQuantities=any(ref.quantityUnknown for ref in requirements),
                unverifiedGates=not quest.prerequisitesRead or bool(quest.prerequisitesUnverified),
                offerRequired=bool(quest.pickupRequiresOffer),
                excludedFromLeveling=bool(ns.IsLevelingExcludedQuest(ident)))


def load_catalogue():
    client = Client(quests=(), use_lazy_data=True, default_guide=True, party_mode="never")
    ns = client.ns
    ns.CatalogueQuest(0)  # Trigger the real package loader, additions and corrections.
    facts = {i: quest_facts(ns, i, q) for i, q in ns.catalogue.quests.items()}
    if ("WowTogether_QuestData" not in client.data_addons_loaded
            or len(facts) != ns.catalogue.count + ns.questsAdded
            or sum(q["supplemental"] for q in facts.values()) != ns.questsAdded):
        raise ValueError("Host catalogue did not load the expected packed and supplemental records")
    return facts


def guide_listings(areas):
    """Count unique IDs in host zone sections, independent of source category."""
    names = {a["mapID"]: a["zone"] for a in areas.values() if a["kind"] == "zone"}
    guides = defaultdict(lambda: defaultdict(set))
    for side, (race, race_id) in PROFILES.items():
        c = scene(level=55, faction=side)
        c.lua.execute("""
            local race, id, names = ...
            function UnitRace() return race, race, id end
            C_Map.GetMapInfo = function(map)
                return {name = names[map], mapType = 3, parentMapID = 1415}
            end
        """, race, race_id, c.lua.table_from(names))
        c.ns.db.config.classQuests = False
        c.ns.ReadProfile()
        drain(c)
        for guide in c.ns.LevelingGuideChoices(True, None, "all").values():
            if guide.mode == "zone":
                guides[guide.homeMapID][side].update(r.id for r in guide.records.values())
    return guides


def inventory_counts(ids, facts, reasons):
    assessed = ids - reasons.keys()
    return dict(indexed=len(ids), present=len(ids & facts.keys()),
                withheld=dict(sorted(Counter(reasons[i] for i in ids & reasons.keys()).items())),
                assessed=len(assessed), loaded=len(assessed & facts.keys()))


def summarize(ids, facts, reasons, map_id=None):
    counts = inventory_counts(ids, facts, reasons)
    loaded = (ids - reasons.keys()) & facts.keys()
    for key in ("supplemental", "starts", "ends", "objectives", "mappedObjectives",
                "incompleteObjectives", "noRecordedObjective", "unknownQuantities",
                "unverifiedGates", "offerRequired", "excludedFromLeveling"):
        counts[key] = sum(facts[i][key] for i in loaded)
    levels = [facts[i]["level"] for i in loaded if facts[i]["level"] > 0]
    counts["positiveLevels"] = len(levels)
    counts["levelRange"] = [min(levels), max(levels)] if levels else None
    counts["withMap"] = sum((facts[i]["mapID"] or 0) > 0 for i in loaded)
    if map_id:
        counts["matchingZoneMap"] = sum(facts[i]["mapID"] == map_id for i in loaded)
    return counts


def gaps(ids, facts, reasons, map_id):
    assessed = ids - reasons.keys()
    loaded = sorted(assessed & facts.keys())
    issues = {
        "absent": sorted(assessed - facts.keys()),
        "differentOrMissingMap": [i for i in loaded if facts[i]["mapID"] != map_id],
        "noStartPoint": [i for i in loaded if not facts[i]["starts"]],
        "noEndPoint": [i for i in loaded if not facts[i]["ends"]],
        "incompleteObjectives": [i for i in loaded if facts[i]["incompleteObjectives"]],
        "unverifiedGates": [i for i in loaded if facts[i]["unverifiedGates"]],
    }
    return {k: v for k, v in issues.items() if v}


def audit():
    inventory = json.loads(INVENTORY.read_text())
    snapshot = json.loads(SNAPSHOT.read_text())
    areas, sources, assigned, reasons = classify(inventory, snapshot)
    facts = load_catalogue()
    listings = guide_listings(areas)
    by_area, by_kind, by_zone = defaultdict(set), defaultdict(set), defaultdict(set)
    for ident, area in assigned.items():
        row = areas.get(area)
        if row and row["kind"] in WORLD:
            by_area[area].add(ident)
            by_zone[row["parentArea"]].add(ident)
            by_kind["world"].add(ident)
        else:
            by_kind[row["kind"] if row else "noPositiveArea"].add(ident)
    zones = []
    for area, row in sorted(areas.items()):
        if row["kind"] != "zone":
            continue
        map_id, ids = row["mapID"], by_zone[area]
        subzones = [dict(areaID=k, name=v["name"], kind=v["kind"],
                         **summarize(by_area[k], facts, reasons, map_id))
                    for k, v in sorted(areas.items())
                    if v["kind"] in {"subzone", "alternate"} and v["parentArea"] == area]
        zones.append(dict(areaID=area, name=row["zone"], mapID=map_id, capital=map_id in CAPITALS,
                          **summarize(ids, facts, reasons, map_id), subzones=subzones,
                          guideListings={side: len(listings[map_id][side]) for side in PROFILES},
                          gapIDs=gaps(ids, facts, reasons, map_id)))

    all_ids = set(assigned)
    supplements = sum(q["supplemental"] for q in facts.values())
    totals = summarize(all_ids, facts, reasons)
    scope = {k: summarize(v, facts, reasons) for k, v in sorted(by_kind.items())}
    scope["world"]["matchingZoneMap"] = sum(z["matchingZoneMap"] for z in zones)
    world = [z for z in zones if not z["capital"]]
    return {
        "captured": snapshot["captured"],
        "inputs": [str(p.relative_to(ROOT)) for p in (INVENTORY, SNAPSHOT)],
        "method": [
            "Host Lua 5.1 only. Indexed and present count unique IDs before exclusions. An ID in several sources counts once.",
            "Use the first positive category from Warcraft DB, Wowhead zone, Wowhead regional, then QuestieDB additions. Fold subzones and aliases into parents.",
            "Withhold from assessment in order of explicit removal, placeholder title, Season of Discovery only in QuestieDB, then incomplete Warcraft DB entries without usable facts. Flags do not imply retirement. Some remain searchable.",
            "Assessed excludes withheld IDs. Loaded and all stage counts refer to assessed quests present after runtime corrections and additions.",
            "Starts, ends and objectives count quests with static points on any map. Item or instance starts may lack a point. Matching zone map compares the catalogue category map.",
            "Mapped objectives have points with no recorded gaps. Incomplete objectives include partial locations and unmet mapping requirements. No recorded objective may include deliveries.",
            "Level range uses positive quest levels. Guide listings count unique IDs per home map across all sections for level 55 Human and Troll mages with class quests off.",
            "Guide listings can include cross-zone steps. Neither listings nor recorded points establish live eligibility or a playable route."
        ],
        "catalogue": dict(packed=len(facts) - supplements, supplemental=supplements,
                          loaded=len(facts), outsideInventory=len(facts.keys() - all_ids)),
        "sources": {k: inventory_counts(v, facts, reasons) for k, v in sources.items()},
        "questieOnlyIDs": sorted(sources["additionalAreas"] - sources["wdb"]
                                 - sources["wowhead"] - sources["wowheadRegional"]),
        "totals": totals, "byCategory": scope,
        "withheld": {key: {"ids": sorted(i for i, reason in reasons.items() if reason == key),
                           "present": sum(i in facts for i, reason in reasons.items() if reason == key)}
                     for key in totals["withheld"]},
        "absentAssessedIDs": {k: sorted(ids - reasons.keys() - facts.keys())
                              for k, ids in sorted(by_kind.items())},
        "maps": dict(total=len(zones), nonCapital=len(world),
                     nonCapitalWithListings=sum(any(z["guideListings"].values()) for z in world),
                     noListings=[z["name"] for z in world if not any(z["guideListings"].values())]),
        "zones": zones,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail if the checked-in report is stale")
    args = parser.parse_args()
    report = audit()
    content = json.dumps(report, indent=2, ensure_ascii=False) + "\n"
    if args.check:
        if not REPORT.is_file() or REPORT.read_text() != content:
            sys.exit("Stale coverage report. Run python tools/audit_forever_zones.py")
    else:
        REPORT.write_text(content)
    print(json.dumps({"maps": report["maps"], "world": report["byCategory"]["world"]}))


if __name__ == "__main__":
    main()
