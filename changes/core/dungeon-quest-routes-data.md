# DUNGEON QUEST ROUTES AND VERIFIED DATA

For players:
- Dungeon pages now show available quest chains, entry requirements and known doors, with routes that start at the quests you can do now.
- Quest guidance adds source-backed pickup points, turn-ins, item/inside-instance start notes, outdoor objective tips, and gathering/fishing node positions.
- When installed, QuestieDB, Attune and Polestar can add supported quest, access and walking-path context without being required to run the addon.

Please check:
- Follow a dungeon lead-up below its quest level, then start a dungeon quest route; confirm the page explains what can be done now and the arrow leads to each stop.
- Compare raid and dungeon entry chains, quest start notes and entrance map pins with current Forever data; walk into an unrecorded dungeon to learn its door.
- In Riverglades and another leveling zone, inspect higher-level held-back quests, choose whether to include them, and confirm active quests and hand-ins remain visible.

Developer notes:
- Applied the supplied 0.8.127 handoff update on the current main base, preserving its already-merged route preview and entrance capture. Added the missed no-objective lead-up stage, load-order entries, diagnostics and per-build entrance research export. Polestar-derived dungeon, quest-tip and node data is GPL-3.0-only; both source credits and notices ship with the addon. Questie and Attune are read at runtime only.
- Added QuestieDB corrections/additions for dungeon quest relationships and starts, Polestar instance/access facts, objective tips and closing-quest warnings, node positions, and the optional Nav bridge. Kept the three newer guide-coverage branch commits as research-only audits: they are 0.8.66-based, change no code/data, and defer shared text policy for coordination.
- Host-only checks include both-faction walks across every listed dungeon and route regressions. None of the changes were tested in a live WoW client. Remaining evidence gaps include the level-60 multi-dungeon quest set, Molten Core access without Attune, Seal of Ascension requirements, and two prerequisites missing from the catalogue. Dungeon walks simulate objective completion and do not validate native offers, map pins, terrain or in-game rendering.
