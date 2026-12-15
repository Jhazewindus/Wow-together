"""Replay the reviewed Forever zone snapshot on packed and full rebuilds.

The snapshot is additive. A nonempty newer field wins. Replacing an obsolete
placeholder requires an explicit identity match. Never map a quest by title.
"""
import json
import re
from pathlib import Path

SNAPSHOT = Path(__file__).with_name("forever_zone_quests.json")
ROLES = ("starts", "objectives", "ends")
GATES = ("previousQuest", "prerequisiteAll", "prerequisiteAny")


def reference(row):
    if row.get("itemID"):
        return "item", row["itemID"]
    return row.get("entityType") or ("npc" if row.get("npc") else "object"), row.get("entityID")


def check_existing(ident, old, entry):
    # A title can survive a redesign. Bind an objective patch to the reviewed
    # typed targets and counts, including the distinction between absent and 1.
    facts = entry["facts"]
    if entry.get("resolvedObjectives"):
        goals = old.get("requirements") or old.get("requiredItems") or []
        if [[*reference(r), r.get("quantity")] for r in goals] != entry["expectedGoals"]:
            raise ValueError(f"Quest {ident} objectives changed since review")
    for role, refs in (("starts", "startRefs"), ("ends", "endRefs")):
        if old.get(role) or not old.get(refs):
            continue
        targets = {reference(r) for r in old[refs]}
        if any(reference(p) not in targets for p in facts.get(role, [])):
            raise ValueError(f"Quest {ident} {role} changed since review")


def apply_zone_refresh(records, path=SNAPSHOT):
    snapshot = json.loads(path.read_text())
    if snapshot.get("schema") != 1:
        raise ValueError("Unknown Forever zone snapshot")
    seen = set()
    for entry in snapshot["records"]:
        ident, facts = entry["id"], entry["facts"]
        if type(ident) is not int or ident <= 0 or ident in seen or not entry["sources"]:
            raise ValueError(f"Invalid Forever zone record {ident}")
        seen.add(ident)
        sources = entry["sources"]
        for source in ("wowhead", "warcraftdb"):
            digest = sources.get(source)
            if digest is not None and not (source == "wowhead" and type(digest) is int and digest > 0):
                if not isinstance(digest, str) or not re.fullmatch("[0-9a-f]{64}", digest):
                    raise ValueError(f"Invalid {source} evidence for quest {ident}")
        for role in ROLES:
            for point in facts.get(role, []):
                if not (type(point.get("mapID")) is int and point["mapID"] > 0 and
                        all(type(point.get(k)) in (int, float) and 0 <= point[k] <= 1 for k in ("x", "y"))):
                    raise ValueError(f"Invalid {role} point for quest {ident}")
        old = records.get(ident)
        if old is None or (entry.get("replaces") and old.get("title") == entry["replaces"]):
            if entry.get("patch"):
                raise ValueError(f"Missing original quest for zone patch {ident}")
            records[ident] = facts
            continue
        if old["title"] != facts["title"]:
            raise ValueError(f"Zone quest {ident} changed identity")
        check_existing(ident, old, entry)
        # A reviewed relation is a unit. Never splice in a second interpretation.
        linked = any(old.get(key) for key in GATES) or old.get("prerequisitesUnverified")
        for key, value in facts.items():
            if linked and key in (*GATES, "prerequisiteSource", "prerequisitesRead"):
                continue
            if key not in old or old[key] in ({}, [], None, ""):
                old[key] = value
        if entry.get("resolvedObjectives") and old.get("objectives") == facts.get("objectives"):
            old.pop("objectiveLocationsIncomplete", None)
            old.pop("missingRequirements", None)
    for key, ids in snapshot["raidQuestIDs"].items():
        if len(set(ids)) != len(ids) or any(records[i].get("categoryPath") != "raids/" + key for i in ids):
            raise ValueError(f"Invalid raid quest list {key}")
    summary = {k: snapshot[k] for k in ("captured", "questieCommit", "inventory", "scope")}
    summary["records"] = len(seen)
    return summary, snapshot["raidQuestIDs"]
