# Refresh Forever zone coverage

Audit every outdoor map in the Forever catalogue against a dated list of quest IDs.
Merge sourced identities, relationships and stage points, including Mount Hyjal
and Elderwild. Keep raid lists separate. Retain curated dungeon membership,
faction and class restrictions and reviewed corrections. Never infer a pickup or
a prerequisite from zone proximity, shared titles or quest order. Keep uncertain
availability out of automatic routing. Report missing stages and withheld IDs.

Use tools/forever_zone*, tools/audit_forever_zones.py, tools/forever_beta_facts.py,
tools/polestar_instances.py, the quest import, enrichment, dataset, correction, pack and release tools, tests/test_instance_facts.py and
THIRD-PARTY-NOTICES.md. Regenerate WowTogether_QuestData/QuestCatalogue.lua and
WowTogether/QuestCatalogue.json and QuestCoverage.json. Check DataStore.lua,
Catalogue.lua, QuestAdditions.lua, InstanceFacts.lua, LevelingGuides.lua,
InstancePage.lua, the quest and guide UI and research/forever-zone-coverage*.
Exercise the real package in tests/test_*quest*, tests/test_*zone*, tests/test_hyjal*,
tests/test_08*, tests/test_09*, the affected per-zone coverage tests, tests/test_optional_data.py and memory-data-fingerprints.json.
Run the repository checks. Play-test both factions in Hyjal and a raid listing.

## Reproduction and limits

The reviewed input is `tools/forever_zone_quests.json`. Its 505 records
comprise 439 new packed records (six were previously runtime supplements),
one replacement for the REUSE placeholder at 7790, and 65 patches. Preserve
the original collection date for the older data. The refresh is dated separately.
Rebuild with `python tools/apply_quest_stage_corrections.py`, then run
`python tools/audit_forever_zones.py` and `python tools/audit_forever_zones.py --check`.
The audit loads the real optional package through the host and applies the
runtime additions before counting unique IDs. See the report for the full
denominator, reasons for holds, all 50 maps, non-world records and gaps.

To prepare a future review, use `tools/forever_zone_inventory.py --help` for the
local capture layout. Reproduce the QuestieDB candidate file with
`python tools/forever_zone_source.py CHECKOUT candidates.json` against the
revision in `tools/forever_zone_manifest.json`. Both tools check input hashes
before reading the pinned QuestieDB files. No third-party Lua is executed.

Reconcile exact IDs and names against the Forever category and quest details.
The snapshot records the SHA-256 for each detail page used, or the Wowhead area
ID for a list observation. Keep current typed requirements and match the
entity kind, ID and count before filling missing positions. Group observed
quest credit with the actual actor when the goal describes a single action.
A recording character's class does not establish a class restriction.
Keep quests with conflicting availability out of automatic leveling. Legacy
positions and host routes still require confirmation on the live realm.
