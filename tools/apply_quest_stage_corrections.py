"""Apply reviewed quest and stage facts to a packed catalogue, without recapture.

The full dataset builder and supplemental importer apply the same corrections.
This command preserves unrelated records and source capture provenance.
"""
import argparse
import collections
import copy
import json
from pathlib import Path

from build_quest_dataset import own_lua
from import_warcraftdb import apply_corrections, apply_riverglades_zone, apply_stage_corrections, riverglades_zone_summary
from pack_data import quest_code
from forever_zones import apply_zone_refresh

ROOT = Path(__file__).resolve().parents[1]


def apply(directory):
    path = directory / 'QuestCatalogue.lua'
    if not path.is_file():
        package_path = ROOT / 'WowTogether_QuestData' / 'QuestCatalogue.lua'
        if package_path.is_file():
            path = package_path
    catalogue = own_lua(path, 'catalogue')
    before = copy.deepcopy(catalogue['quests'])
    exclusions = json.loads((Path(__file__).resolve().parent / 'quest_exclusions.json').read_text())
    for exclusion in exclusions:
        for ident in exclusion['questIDs']:
            quest = catalogue['quests'].get(ident)
            if quest is None:
                continue
            if quest['title'] != exclusion['title']:
                raise ValueError('Guide exclusion quest identity changed; review required')
            quest['levelingExcluded'] = exclusion['reason']
    riverglades_source = apply_riverglades_zone(catalogue['quests'])
    apply_corrections(catalogue['quests'], allow_partial_additions=False)
    stage_changes = apply_stage_corrections(catalogue['quests'])
    reviewed_changes = {i for i, q in catalogue['quests'].items() if i not in before or q != before[i]}
    old_raids = catalogue.get('raidQuestIDs')
    zone_source, catalogue['raidQuestIDs'] = apply_zone_refresh(catalogue['quests'])
    changed = sorted(i for i, q in catalogue['quests'].items() if i not in before or q != before[i])
    if not changed and old_raids == catalogue['raidQuestIDs']:
        return []
    catalogue['count'] = len(catalogue['quests'])
    code = quest_code(catalogue, own_lua(path, 'questEntities'),
                      own_lua(path, 'worldQuestChecks'), None)
    metadata_directory = ROOT / 'WowTogether' if directory.resolve() == (ROOT / 'WowTogether_QuestData').resolve() else directory
    metadata = json.loads((metadata_directory / 'QuestCatalogue.json').read_text())
    coverage = json.loads((metadata_directory / 'QuestCoverage.json').read_text())
    records = catalogue['quests']
    metadata['count'] = len(records)
    metadata['detailed_quests'] += sum(1 for ident in changed if ident not in before
                                       and records[ident].get('questAdditionSource'))
    coverage['summary']['count'] = metadata['count']
    coverage['summary']['detailed_quests'] = metadata['detailed_quests']
    for key, role in (('with_starters', 'starts'), ('with_objectives', 'objectives'), ('with_turnins', 'ends')):
        metadata[key] = sum(bool(q.get(role)) for q in records.values())
        coverage['summary'][key] = metadata[key]
    metadata['with_prerequisites'] = sum(bool(q.get('previousQuest') or q.get('prerequisiteAll')
                                                or q.get('prerequisiteAny')) for q in records.values())
    coverage['summary']['with_prerequisites'] = metadata['with_prerequisites']
    metadata['with_series'] = sum(bool(q.get('series')) for q in records.values())
    metadata['unverified_prerequisites'] = sum(bool(q.get('prerequisitesUnverified')) for q in records.values())
    metadata['incomplete_objective_locations'] = sum(bool(q.get('objectiveLocationsIncomplete')) for q in records.values())
    reviewed = sorted(set(metadata.get('reviewed_stage_corrections', [])) | set(stage_changes))
    metadata['reviewed_stage_corrections'] = reviewed
    coverage['reviewed_stage_corrections'] = reviewed
    metadata['reviewed_quest_corrections'] = sorted(set(metadata.get('reviewed_quest_corrections', [])) | reviewed_changes)
    metadata['forever_zone_refresh'] = coverage['forever_zone_refresh'] = zone_source
    metadata['repeatable_quests'] = sum(q.get('repeatable') is True for q in records.values())
    # Keep the original addition counts, but measure locations after enrichment.
    initial = metadata.get('riverglades_source', riverglades_source)
    riverglades_source.update(riverglades_zone_summary(records))
    for key in ('added', 'updated'):
        if key in initial:
            riverglades_source[key] = initial[key]
    metadata['riverglades_source'] = coverage['riverglades_source'] = riverglades_source
    sweep_path = ROOT / 'research/dungeon-prerequisite-sweep-2026-11-28.json'
    if sweep_path.is_file():
        sweep = json.loads(sweep_path.read_text())
        sweep_summary = {
            'captured': sweep['captured'],
            'dungeonCategories': sweep['scope']['dungeonCategories'],
            'uniqueListedQuestIDs': sweep['scope']['uniqueListedQuestIDs'],
            'pagesCaptured': sweep['scope']['pagesCaptured'],
            'pagesUnavailableCurrentSweep': sweep['scope']['pagesUnavailableCurrentSweep'],
            'newlyVerifiedEdges': [row['questID'] for row in sweep['newlyVerifiedEdges']],
            'addedPrerequisiteQuest': sweep['addedPrerequisiteQuest']['questID'],
            'addedPrerequisiteQuests': sweep.get('addedPrerequisiteQuests', []),
        }
        metadata['dungeon_prerequisite_sweep'] = sweep_summary
        coverage['dungeon_prerequisite_sweep'] = sweep_summary
    zones = collections.defaultdict(lambda: {'quests': 0, 'pickups': 0, 'objectives': 0,
                                            'turnins': 0, 'complete_locations': 0, 'missing_quest_ids': []})
    for ident, q in sorted(records.items()):
        zone = q.get('categoryPath') or q.get('zone') or 'Unknown category'
        if zone == 'uncategorized' and q.get('mapID'):
            zone = 'map:' + str(q['mapID']) + ' / ' + (q.get('zone') or 'Published zone ' + str(q['areaID']))
        row = zones[zone]
        row['quests'] += 1
        for role, key in (('starts', 'pickups'), ('objectives', 'objectives'), ('ends', 'turnins')):
            row[key] += bool(q.get(role))
        complete = bool(q.get('starts') and q.get('ends') and q.get('prerequisitesRead')
                        and not q.get('objectiveLocationsIncomplete') and (q.get('objectives') or not q.get('requirements')))
        if complete:
            row['complete_locations'] += 1
        else:
            row['missing_quest_ids'].append(ident)
    coverage['zones'] = dict(sorted(zones.items()))
    path.write_text(code)
    (metadata_directory / 'QuestCatalogue.json').write_text(json.dumps(metadata, indent=2) + '\n')
    (metadata_directory / 'QuestCoverage.json').write_text(json.dumps(coverage, indent=2) + '\n')
    return changed


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, default=Path(__file__).resolve().parents[1] / 'WowTogether_QuestData')
    args = parser.parse_args()
    print('Changed quest records:', apply(args.directory))
