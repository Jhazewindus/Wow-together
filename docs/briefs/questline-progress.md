# Follow a questline from the next useful step

## Why

The instance page follows the first previous quest even when several hand-ins
are required or a different alternative is already in the log. Some chains
disappear when their starting item drops in another dungeon. A level change
can restart the current zone guide or drop unfinished work.

## What changes

- Show the remaining requirements in order in quest details. Use the same
  prerequisites on the instance page and on a focused dungeon pickup route.
  Keep accepted work and ready hand-ins visible.
- Use known dungeon entrances for unambiguous item sources. Do not assign
  locations to unknown drops. Keep the route useful when the quest is accepted.
- Show progress and blockers in the leveling list. Extend a running zone guide
  when its character gains a level or takes more local work.

## Files

The quest and routing work covers Catalogue, QuestChains, InstancePage,
DungeonCollection, GuideQuestList, GuidePolicy, LevelingGuides, FixedGuides,
LevelingPath, GuidePersistence, Guide (empty route handling)
and load order in WowTogether. Related evidence is in the dungeon prerequisite
route audit, the existing Stockade regression and the dungeon walkthrough.
Release notes belong in changes/core/questline-progress.md.

## Checks and acceptance

- Inspect both sides of the Drowned City prerequisite fork, complete one side
  and check that the other remains. An accepted quest skips earlier pickups.
- Follow The Stockade Riots from the Deadmines item to the Stormwind hand-ins.
  A source with multiple possible locations must stay unassigned.
- Keep a Riverglades guide open across a level change, finish a ready quest and
  follow a new local pickup. Keep the player's progress, skips and guide choice.
- Check the existing host suite and package workflow. Quest offers, displayed
  directions, and in-game layout require a Forever play-test.
