"""Rebuild the offline Forever quest inventory from local captures.

Supply --warcraftdb with list-1.json through list-N.json, --wowhead with
<areaID>.html for each Kalimdor/Eastern Kingdoms category and the two regional
pages below, and --questiedb with the pinned checkout. The Mount Hyjal category
(616.html or --hyjal) also provides the category tree. Retain the capture date
with --captured YYYY-MM-DD. No network access or third-party Lua execution.

IDs in a list establish scope, not availability. Negative sort IDs represent
classes and other categories. Never treat a regional page as the quest's area,
or a parent map as a quest giver's location.
"""
import argparse
import datetime
import hashlib
import json
import re
from pathlib import Path

from import_warcraftdb import BASE as WDB
from import_wowhead import BASE as WOWHEAD, json_after, list_rows

HERE = Path(__file__).parent
FORWARD = "support/Forever/Zones/areaIdToUiMapId.lua"
REVERSE = "support/Forever/Zones/uiMapIdToAreaId.lua"
FOREVER = (
    "data/Forever/foreverQuestDB.lua",
    "src/corrections/Forever/generated/foreverBaseQuest.lua",
    "src/corrections/Forever/foreverQuestFixes.lua",
    "src/corrections/Forever/traces/foreverQuestTraces.lua",
)
SEASON = {
    "src/corrections/Sod/sodBaseQuests.lua": "e67bc5ef87d2ff8fa37440e17fc644113291da35ffc81d37e6472c1155aeaa83",
    "src/corrections/Sod/sodQuestFixes.lua": "5b71247929af4557a8a4c1dd4e6cd6b4a94d60ae2352a172cb2aec0a57df9f0e",
}
REGIONAL = {41: "deadwind-pass", 16593: "zephras-isle"}
# Explicit development labels only. "Test of Faith" and "Reduce, Reuse,
# Reconcile" are ordinary titles and must survive.
PLACEHOLDER = re.compile(
    r"<(?:UNUSED|NYI|TXT|CHANGE (?:TO|INTO) GOSSIP)>|^\(UNUSED\)|^REUSE(?: *ME)?$|^zzOLD\b|\bTest Quest\b", re.I)


def capture(path, hashes, key):
    raw = path.read_bytes()
    hashes[key] = hashlib.sha256(raw).hexdigest()
    return raw.decode("utf-8")


def add(index, ident, area, name, placeholders):
    if type(ident) is not int or ident < 1 or ident in index or type(area) is not int:
        raise ValueError(f"Invalid or duplicate quest ID or area {ident}/{area}")
    index[ident] = area
    if PLACEHOLDER.search(name):
        placeholders.add(ident)


def warcraftdb(root, placeholders):
    index, areas, hashes = {}, {}, {}
    first = json.loads((root / "list-1.json").read_bytes())
    for page in range(1, first["pages"] + 1):
        data = json.loads(capture(root / f"list-{page}.json", hashes, page))
        if (data["page"], data["pages"], data["total"], data["per_page"]) != (page, first["pages"], first["total"], 100):
            raise ValueError(f"Inconsistent Warcraft DB pagination on page {page}")
        for row in data["rows"]:
            area = row["quest_sort_id"]
            add(index, row["record_id"], area, row["name"], placeholders)
            if area > 0:
                identity = (row["zone"], row["zone_id"])
                if areas.setdefault(area, identity) != identity:
                    raise ValueError(f"Conflicting area for Warcraft DB sort {area}")
    if not index or len(index) != first["total"]:
        raise ValueError("Incomplete Warcraft DB list")
    return index, areas, {"credit": "Warcraft DB Forever", "pageSha256": hashes,
                          "url": WDB + "/api/data/list/quests?page={page}&per_page=100"}


def wowhead(root, hyjal, placeholders):
    hashes, index, regional, pages = {}, {}, {}, {}
    tree = capture(hyjal or root / "616.html", hashes, 616)
    config = json_after(tree, "Filter.init(")
    paths = {int(row["id"]): group["url"] + "/" + row["url"]
             for group in config["categories"] for row in group["categories"]}
    categories = {area: "quests/" + path for area, path in paths.items()
                  if path.startswith(("kalimdor/", "eastern-kingdoms/"))}
    if categories.get(616) != "quests/kalimdor/mount-hyjal":
        raise ValueError("Unexpected Forever zone list")
    categories.update({a: f"zone={a}/{slug}" for a, slug in REGIONAL.items()})
    for area, path in sorted(categories.items()):
        text = tree if area == 616 else capture(root / f"{area}.html", hashes, area)
        url = WOWHEAD + "/" + path
        rows = list_rows(text)
        if url not in text or not 0 < len(rows) < 1000:
            raise ValueError(f"Wrong or truncated Wowhead page for {area}")
        for row in rows:
            if area not in REGIONAL and row["category"] != area:
                raise ValueError(f"Unexpected category in {url}")
            add(regional if area in REGIONAL else index, row["id"], row["category"], row["name"], placeholders)
        pages[area] = {"url": url, "sha256": hashes[area], "rows": len(rows)}
    return index, regional, paths, {"credit": "Wowhead Forever", "pages": pages,
                                     "regionalAreas": sorted(REGIONAL), "categoryTreeArea": 616}


def questiedb(root, wdb_ids):
    manifest = json.loads((HERE / "forever_zone_manifest.json").read_text())
    hashes, files = {}, {}
    for path in (*FOREVER, *SEASON, FORWARD, REVERSE):
        files[path] = capture(root / path, hashes, path)
        expected = SEASON[path] if path in SEASON else manifest["files_sha256"][path]
        if hashes[path] != expected:
            raise ValueError(f"Unreviewed QuestieDB source {path}")

    def ids(paths):
        return {int(i) for path in paths for i in re.findall(r"^(?:        |)\[(\d+)\]\s*=\s*\{", files[path], re.M)}

    def maps(path):
        return {int(a): (int(b), label) for a, b, label in
                re.findall(r"^ +\[(\d+)\] *= *(\d+), *-- *(.+)$", files[path], re.M)}

    seasonal = (wdb_ids & ids(SEASON)) - ids(FOREVER)
    removed = set()
    for line in files[FOREVER[1]].splitlines():
        match = re.match(r"^        \[(\d+)\] = \{", line)
        if match:
            ident = int(match[1])
        if '[questKeys.objectivesText] = {"This quest is no longer available within the game."}' in line:
            removed.add(ident)
    source = {key: manifest[key] for key in ("source", "commit", "credit", "license", "captured")}
    source.update(files_sha256=hashes, removedSource=FOREVER[1], seasonSources=list(SEASON),
                  foreverSources=list(FOREVER))
    return maps(FORWARD), maps(REVERSE), sorted(seasonal), sorted(removed), source


def area_index(areas, paths, forward, reverse):
    # Some quest sort IDs refer to the outside of an instance even though
    # their quests belong in its instance list. Never route on its parent map.
    aliases = {19: 1977, 133: 721, 1417: 1477, 1517: 1337, 1717: 491}
    special = {41: "eastern-kingdoms/deadwind-pass", 16074: "dungeons/karazhan-crypts",
               16236: "raids/scarlet-enclave", 16593: "uncategorized", 16985: "dungeons/shapers-terrace"}
    kinds = {"dungeons": "dungeon", "raids": "raid", "battlegrounds": "battleground"}
    out = {}
    for area, (name, direct) in sorted(areas.items()):
        path = special.get(area, paths.get(aliases.get(area, area)))
        mapped = forward.get(area, (None,))[0]
        if direct and mapped and direct != mapped:
            raise ValueError(f"Conflicting map for area {area}")
        kind = kinds.get((path or "").split("/")[0])
        zone, parent, map_id = name, None, None
        if area in (25, 2257):  # Blackrock Mountain and the Deeprun Tram
            kind = "location"
        elif area == 16941:
            kind = "profession"
        elif not kind or area == 16169:  # Alternate Ashenvale sort on the Warcraft DB list
            map_id = direct or mapped
            parent, zone = reverse[map_id]
            if forward[parent][0] != map_id or areas[parent][1] != map_id:
                raise ValueError(f"Missing canonical map parent for {area}")
            kind = "zone" if parent == area else "alternate" if direct else "subzone"
            path = special.get(parent, paths.get(parent))
        if not path:
            raise ValueError(f"Unclassified area {area}")
        out[area] = dict(name=name, kind=kind, mapID=map_id, zone=zone, categoryPath=path, parentArea=parent)
    return out


def inventory(args):
    placeholders = set()
    wdb, areas, wdb_source = warcraftdb(args.warcraftdb, placeholders)
    wh, regional, paths, wh_source = wowhead(args.wowhead, args.hyjal, placeholders)
    forward, reverse, seasonal, removed, qdb_source = questiedb(args.questiedb, wdb.keys())
    # The Wowhead-only Abyssal Sands category is a subzone of Tanaris.
    for area in (set(wh.values()) | set(regional.values())) - areas.keys():
        if area > 0:
            areas[area] = (forward[area][1].split(" -> ")[0], None)
    return dict(schema=1, captured=args.captured.isoformat(),
                sources=dict(wdb=wdb_source, wowhead=wh_source, questie=qdb_source),
                areas=area_index(areas, paths, forward, reverse), sodOnly=seasonal,
                removed=removed, placeholders=sorted(placeholders),
                wdb=wdb, wowhead=wh, wowheadRegional=regional)


def write_inventory(data, output):
    # Keep one line per area and short, numerically ordered ID groups.
    lines = []
    for key, value in data.items():
        if key in ("wdb", "wowhead", "wowheadRegional", "areas"):
            pairs = [f'"{i}":' + json.dumps(value[i], separators=(",", ":")) for i in sorted(value)]
            width = 1 if key == "areas" else 12
            body = "{\n    " + ",\n    ".join(",".join(pairs[i:i + width]) for i in range(0, len(pairs), width)) + "\n  }"
        else:
            body = json.dumps(value, indent=2 if key == "sources" else None).replace("\n", "\n  ")
        lines.append(f'  "{key}": {body}')
    output.write_text("{\n" + ",\n".join(lines) + "\n}\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("warcraftdb", "wowhead", "questiedb"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--hyjal", type=Path)
    parser.add_argument("--captured", type=datetime.date.fromisoformat, required=True)
    parser.add_argument("--output", type=Path, default=HERE / "forever_zone_inventory.json")
    options = parser.parse_args()
    write_inventory(inventory(options), options.output)
