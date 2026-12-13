# Third-party notices

`WowTogether/Media/Sounds/death.ogg` was supplied by the user. The user
confirmed permission for public repository distribution on 2026-11-09. No
separate author attribution or license text was supplied; no broader license
is claimed for this clip.

Profession recipe, rank and trainer facts are attributed in [PROFESSIONS.md](PROFESSIONS.md)
and `ProfessionData.json` (source URLs and checksums). The guide algorithms and
step wording are original; no source guide sequence, website code, prose or
external profession images are included. Icon paths reference Blizzard assets
already installed in the game; this project does not redistribute them.

Guide-card landscape artwork is generated specifically for this project;
no downloaded third-party images are included in that collection. See
`Media/GuideThemes/ARTWORK.md` for its provenance and source atlas.

Dungeon cards reference Blizzard artwork already in the client. Blizzard owns
those assets; no Blizzard image files are redistributed in this addon and the
repository license does not license them. Native APIs and published filename
metadata are attributed in [DUNGEON_ARTWORK.md](DUNGEON_ARTWORK.md). No external
Wowhead image or screenshot is bundled.

Geographic travel facts adapted from [Mapzeroth](https://github.com/tr0tsky0/Mapzeroth),
Forever 0.6.0 (`fd68cfe2153379898680c66a01833846f9933587`). Its addon engine/UI is not included.
Version 0.8.45 also selects directed, faction-scoped single-leg flight connection
and timing facts from that revision's `Data/Forever/Flights.lua`; source checksum
and transformations are in TravelData.json and TRAVEL_DATA.md. The upstream
flight generator and routing code are not included. Ratchet Bragok's neutral
ownership is corroborated by https://warcraft.wiki.gg/wiki/Bragok.
The project publishes this license:

```text
MIT License

Copyright (c) 2026 tr0tsky0

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Older-world factual fallback

Numeric/name facts adapted from CMaNGOS classic-db, pinned revision
`ec4f596146be6467ea93c57397858e329e2db852`, snapshot
`Full_DB/ClassicDB_1_12_1_z2815.sql.gz`:
https://github.com/cmangos/classic-db/tree/ec4f596146be6467ea93c57397858e329e2db852

The source is distributed under GPL version 3. The extracted/adapted factual
catalogue data is supplied in editable Lua source with its source revision,
checksum and transformations documented in QUEST_DATA.md. See
LEGACY_DATA_LICENSE.txt for the full upstream license and
LEGACY_DATA_COPYRIGHT.md for its Blizzard content/copyright notice.
The original addon code retains the repository's Apache-2.0 license.

Version 0.8.32 also selects outdoor elite-target spawn coordinates from this
same licensed numeric snapshot. Reviewed Forever map bounds convert reference
positions only for identity-matched unchanged quests. EliteSpawnData.json records
source hashes and transformations; no source server/event logic is copied or run.

Version 0.8.27 also selects interior creature/object spawn coordinates from
this same licensed snapshot. Explicit client floor rectangles transform only
unambiguous spawns; no source server/event logic is copied or evaluated.
Factual client encounter positions, map/floor IDs and rectangles come from
`eXPeRi91/ClientDB-Diff` revision
`ac1d02cba59374c5d599f78ede0cd3984f4312a1`. CSV URLs/checksums, transformations
and unresolved positions were documented in the retired map data manifest. The CSV metadata is factual game data, not copied code/art. These records are no longer shipped since 0.8.117; the source notes remain for historical attribution.

Changes: select numeric IDs, short entity/quest names, explicit relations,
quantities, spawn coordinates and the player XP-per-level baseline (estimate only); retain only identity-matched unchanged quest
fallbacks; convert proven map points; select actual representative spawns;
annotate source provenance. No source server logic, SQL execution, scripts,
quest descriptions or third-party addon engine/UI are included.

Additional Forever NPC geographic facts come from the same MIT Mapzeroth
revision cited above (`Data/Forever/Pois.lua`, SHA256
`3dfa6f85e6fbe1c5a01389d4bcf445f4fa63391484647cdec663a849111e977d`).
Only IDs, settlement/faction labels and normalized coordinates are read, not
the addon engine. Version 0.8.7 also uses these facts for optional service tips;
GuideServiceData.json records the scope. Neutral settlement ownership is not
used as proof of a flight master's faction.

## Earlier published Forever facts (historical; dungeon viewer data retired in 0.8.117)

Factual IDs, short names, counts, relationships, map bounds, explicit patrol paths and coordinates were selected from Questie/QuestieDB revision
`e0a6eaa86f181ac99262e34126bcd2ed1a1712d6`:
https://github.com/Questie/QuestieDB/tree/e0a6eaa86f181ac99262e34126bcd2ed1a1712d6

The selected source files and SHA256 values are in
`data-tools/forever_source_manifest.json` in the release and
`tools/forever_source_manifest.json` in this repository. Literal data parsing
does not run their providers. No source engine, UI, route logic, functions or
quest prose is included. The inspected source does not provide an explicit
license file; no license grant is asserted for that source. This selection
contains factual game data, rather than copied implementation.

Narrow coordinate observations from public Wowhead Forever comments retain
quest/comment IDs for attribution in the coverage report. Comment prose and
artwork are excluded; observations are labeled as needing beta verification.

## Retired dungeon viewer facts (included through 0.8.116)

DungeonJournalData records factual NPC/item IDs, names, levels and loot relationships
from captured Wowhead Forever zone/NPC pages; the provenance manifest contains each
URL and SHA-256. Website scripts, editorial prose and image files are not bundled.
Map/portrait/icon filenames reference Blizzard client assets checked against the
public wowdev filename list. Blizzard retains its artwork rights; this project's
MIT license does not license Blizzard textures or preview images. This viewer
and its optional data package were removed in 0.8.117; the archived source tree
contains the old source manifests and audit scripts.

The 0.8.31 loot audit also extracts factual item/NPC/container relationships
from the public Vanilla tables at `https://classicdb.ch/`. Individual URLs and
SHA-256s were in the retired `DungeonJournalData.json`. All 933 listed Vanilla NPC tables and
95 treasure-container tables were captured. Only literal game facts are kept;
no website JavaScript, guide prose, screenshots or source addon code is bundled.
Explicit community boss/drop reports on three Wowhead Forever zone pages retain
their comment IDs, authors, dates and page hashes in the provenance manifest.
They are reported beta evidence, not official or exhaustive loot guarantees.

Version 0.8.68 also contains four individually owner-confirmed NPC/item facts
from the user-supplied `ForeverDungeonJournal1.6.3.zip` reference (SHA-256
`7dbb7da3960cc696fde9382fe5b76f517f1a7b2d4fc8e998eb980962dfde0e02`). The
archive had no license notice. The repository retains the archive identity and
the exact selected IDs in `tools/dungeon_fact_corrections.json` and the retired
`DungeonJournalData.json`; it did not bundle the archive. No source code,
interface layout, images, prose or bulk tables were incorporated. These are
selected factual relationships, not a claim that the full reference database
is licensed or that every City of Dalaran encounter is known.

Version 0.8.76 refreshes selected public factual quest IDs, relationships,
quantities, restrictions and positions from Questie/QuestieDB Forever revision
`4ab64311b6f0be1a96b38a5b95bfa27fa95416af`. Exact source file hashes are
recorded in `tools/forever_source_manifest.json` and the generated coverage
report. Only factual game fields are selected; no Questie code, functions,
quest prose, artwork or UI is included. Several unresolved source conflicts and
missing quest locations remain explicitly incomplete.

Version 0.8.75 adds selected public factual NPC/item relationships from
Wowhead Forever NPC pages and cross-checks four newer dungeon guides on
Method.gg. Capture URLs and SHA-256 hashes were recorded in the retired dungeon
manifest. Only numeric identities, names, item attributes and encounter-to-item
relationships were selected. Current releases do not contain these viewer
datasets or either site's code, prose, artwork, page layout or map images.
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

## Read at run time only, nothing copied

- Questie and QuestieDB: read through their public interfaces when installed (`QuestieBridge.lua`).
  The generated correction files (`QuestPrerequisiteCorrections.lua`, `QuestStartCorrections.lua`,
  `QuestAdditions.lua`) are made from QuestieDB data with permission; see each file's header.
- Polestar's walking router (Polestar_Nav, GPL-3.0-or-later; started from Shortest Path Forever by
  Cillian Berragan): called through the global it publishes when Polestar is installed
  (`NavBridge.lua`). None of its code or maps is in this repository; `tests/polestar_nav_host.py`
  loads it from a Polestar folder on the test machine.
- Attune: read when installed (`AttuneBridge.lua`). None of its data is in this repository.
