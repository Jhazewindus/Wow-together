"""Scoped Swamp audit must cover title-cased guide labels without hiding gaps."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from test_addon import Client, ROOT


class SwampCoverageTests(unittest.TestCase):
    def test_swamp_chain_and_cross_zone_delivery_use_published_points(self):
        client = Client(quests=(), use_catalogue=True)
        for quest_id, map_id, npc, item in ((93663, 1435, 255831, 260452),
                                            (93465, 1443, 255003, 258774)):
            quest = client.ns.CatalogueQuest(quest_id)
            self.assertFalse(quest.objectiveLocationsIncomplete)
            point = quest.objectives[len(quest.objectives)]
            self.assertEqual((point.mapID, point.entityID, point.itemID, point.action),
                             (map_id, npc, item, 'loot'))
        keystone, wall, _ = client.ns.CatalogueQuest(93465).objectives.values()
        self.assertEqual((keystone.entityID, keystone.itemID), (613836, 259357))
        self.assertEqual((wall.action, wall.useItemID, wall.entityID), ('use', 259357, 613843))
        visions = client.ns.CatalogueQuest(93679)
        self.assertEqual((visions.previousQuest, visions.nextInChain), (93678, 93684))
        self.assertEqual((visions.starts[1].entityID, visions.ends[1].entityID), (1776, 1776))
        self.assertEqual((visions.objectives[1].action, visions.objectives[1].mapID), ('event', 1435))
        delivery = client.ns.CatalogueQuest(94929)
        self.assertEqual((delivery.side, delivery.previousQuest), ('Alliance', 1398))
        self.assertEqual((delivery.starts[1].mapID, delivery.ends[1].mapID), (1435, 2548))
        self.assertEqual(delivery.providedItems[1].entityID, 266891)
        self.assertFalse(delivery.objectives and len(delivery.objectives))

    def test_catalogue_spelling_compiles_all_faction_chapters_and_keeps_global_report(self):
        global_path = ROOT / 'WowTogether/GuideAudit.json'
        before = global_path.read_bytes()
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / 'audit.json'
            run = subprocess.run([sys.executable, str(ROOT / 'tools/audit_quest_guides.py'),
                                  '--zone', 'Swamp of Sorrows', '--output', str(output),
                                  '--require-complete'], cwd=ROOT, capture_output=True,
                                 text=True, timeout=120)
            self.assertEqual(run.returncode, 2, run.stdout + run.stderr)
            report = json.loads(output.read_text())
        self.assertEqual(global_path.read_bytes(), before)
        self.assertEqual(report['fixed_zone_guides_checked'], 6)
        chapters = {(g['faction'], g['key'].split(':')[-1]): g['steps'] for g in report['guides']}
        self.assertEqual(chapters, {('Horde','31-40'):46, ('Horde','41-50'):43,
                                   ('Horde','51-60'):38, ('Alliance','31-40'):37,
                                   ('Alliance','41-50'):14, ('Alliance','51-60'):15})
        gaps = {s: set() for s in ('a','q','t')}
        quantities = set()
        for guide in report['guides']:
            self.assertTrue(guide['flow_state_valid'])
            for stage, ids in guide['missing_location_quest_ids_by_stage'].items():
                gaps[stage].update(ids)
            quantities.update(guide['unverified_objective_quantity_quest_ids'])
        self.assertEqual(gaps['a'], set())
        self.assertEqual(gaps['q'], {3374,93429,93585})
        self.assertEqual(gaps['t'], set())
        self.assertEqual(quantities, {3374,1398,2623,93465})
