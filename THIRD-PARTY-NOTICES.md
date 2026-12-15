# Third-party notices

## Polestar

Three generated data files in this repository are made from Polestar 0.4.4.2
(https://github.com/fitzforge/polestar), Copyright (c) 2026 The Polestar authors,
licensed GPL-3.0-only and used here with the authors' permission:

| File | Made from | By |
|---|---|---|
| `WowTogether/InstanceFacts.lua` | `Polestar_Codex/Dungeons1.lua` (dungeon and raid pages) | `tools/polestar_instances.py` |
| `WowTogether/QuestNotes.lua` | `Polestar_Guides*/Guides.lua` (authors' notes on quest objectives, quests that close each other) and `Polestar_QuestDB/Quests.lua` (exclusive groups) | `tools/polestar_notes.py` |
| `WowTogether_GatheringPositionData/NodePositions.lua` | `Polestar/Core/NodeData.lua` (herb, ore and fishing pool spawn points) | `tools/polestar_nodes.py` |

All three are derived works of GPL-3.0 material. Anyone who receives them may use, change and
pass them on under the GPL, version 3; a copy of that licence is in `third-party/polestar/LICENSE`.
No Polestar program code is included, only data selected and reshaped. The objective notes are its authors' own sentences, which is
expression and not only fact: for those the GPL notice matters most.

Polestar's own sources for that data are credited in the files copied beside its licence:

- `third-party/polestar/LICENSE-DATA-Codex.txt`: the sources of its dungeon, quest and name data.
- `third-party/polestar/LICENSE-NODES.txt`: its node coordinates include points from Forever Nodes
  by Lvcid, which took them from GatherLite by Wuild, both MIT (Copyright (c) 2026 Lvcid,
  Copyright (c) 2019 Wuild); the MIT text is in that file.

Names and texts of the game belong to Blizzard Entertainment.

## Forever zone quest records

The 15 December 2026 zone refresh uses factual quest identities, relationships,
levels, typed objectives and locations from [QuestieDB](https://github.com/Questie/QuestieDB/tree/4896d15ad43f98f68a4c39979f45f07ba0bc7cd7)
by the Questie and QuestieDB contributors, with permission. The pinned checkout
and file hashes are in `forever_zone_manifest.json`. See upstream LICENSE.md
and PROVENANCE.md for the origins of converted Classic and observed Forever data.

[Warcraft DB Forever](https://forever.warcraftdb.com) and
[Wowhead Forever](https://www.wowhead.com/forever/quests) supplied published
quest and map facts. The inventory and reviewed snapshot in `data-tools`
record page URLs, hashes and source IDs. No quest narrative, page HTML or addon
code from these sources is included in this refresh.

## Read at run time only, nothing copied

- Questie and QuestieDB: read through their public interfaces when installed (`QuestieBridge.lua`).
  The generated correction files (`QuestPrerequisiteCorrections.lua`, `QuestStartCorrections.lua`,
  `QuestAdditions.lua`) are made from QuestieDB data with permission; see each file's header.
- Polestar's walking router (Polestar_Nav, GPL-3.0-or-later; started from Shortest Path Forever by
  Cillian Berragan): called through the global it publishes when Polestar is installed
  (`NavBridge.lua`). None of its code or maps is in this repository; `tests/polestar_nav_host.py`
  loads it from a Polestar folder on the test machine.
- Attune: read when installed (`AttuneBridge.lua`). None of its data is in this repository.
