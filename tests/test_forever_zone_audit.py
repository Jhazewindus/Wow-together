"""Reconcile the dated regional inventory with the corrected addon catalogue."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import audit_forever_zones as audit


class ForeverZoneAuditTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.report = json.loads(audit.REPORT.read_text())
        cls.inventory = json.loads(audit.INVENTORY.read_text())
        cls.snapshot = json.loads(audit.SNAPSHOT.read_text())

    def test_check_runs_the_package_and_both_profile_listings(self):
        check = subprocess.run([sys.executable, str(ROOT / "tools/audit_forever_zones.py"), "--check"],
                               cwd=ROOT, capture_output=True, text=True, timeout=120)
        self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
        catalogue = self.report["catalogue"]
        self.assertGreater(catalogue["supplemental"], 0)
        self.assertEqual(catalogue["packed"] + catalogue["supplemental"], catalogue["loaded"])

    def test_each_published_id_is_counted_once_even_with_overlapping_sources(self):
        ids = set(self.snapshot["additionalAreas"])
        for name in ("wdb", "wowhead", "wowheadRegional"):
            ids.update(self.inventory[name])
        totals = self.report["totals"]
        self.assertEqual(totals["indexed"], len(ids))
        self.assertEqual(totals["assessed"] + sum(totals["withheld"].values()), len(ids))
        for key in ("indexed", "present", "assessed", "loaded"):
            self.assertEqual(sum(v[key] for v in self.report["byCategory"].values()), totals[key])
        missing = [i for group in self.report["absentAssessedIDs"].values() for i in group]
        self.assertEqual(len(set(missing)), totals["assessed"] - totals["loaded"])
        for group in self.report["withheld"].values():
            self.assertFalse(set(missing).intersection(group["ids"]))

    def test_each_world_map_accounts_for_its_assessed_ids_and_location_gaps(self):
        zones = self.report["zones"]
        maps = {a["mapID"] for a in self.inventory["areas"].values() if a["kind"] == "zone"}
        self.assertCountEqual([z["mapID"] for z in zones], maps)
        world = self.report["byCategory"]["world"]
        self.assertEqual(world["loaded"], world["assessed"])
        for key in ("indexed", "loaded", "starts", "ends", "matchingZoneMap", "incompleteObjectives"):
            self.assertEqual(sum(z[key] for z in zones), world[key])
        for z in zones:
            with self.subTest(zone=z["name"]):
                self.assertEqual(z["mappedObjectives"] + z["incompleteObjectives"] +
                                 z["noRecordedObjective"], z["loaded"])
                for key, issue in (("starts", "noStartPoint"), ("ends", "noEndPoint"),
                                   ("matchingZoneMap", "differentOrMissingMap")):
                    self.assertEqual(z[key] + len(z["gapIDs"].get(issue, [])), z["loaded"])

    def test_hyjal_includes_elderwild_but_deadwind_has_only_seasonal_rows(self):
        zones = {z["mapID"]: z for z in self.report["zones"]}
        hyjal = zones[2482]
        self.assertEqual(hyjal["name"], "Mount Hyjal")
        self.assertTrue(all(hyjal["guideListings"].values()))
        self.assertEqual(hyjal["matchingZoneMap"], hyjal["assessed"])
        elderwild = next(s for s in hyjal["subzones"] if s["areaID"] == 16848)
        self.assertGreater(elderwild["loaded"], 0)
        self.assertLess(elderwild["loaded"], hyjal["loaded"])
        deadwind = zones[1430]
        self.assertEqual(deadwind["withheld"]["sodOnly"], deadwind["indexed"])
        self.assertEqual(deadwind["assessed"], 0)
        self.assertFalse(any(deadwind["guideListings"].values()))

    def test_area_precedence_and_subzone_validation(self):
        inventory = dict(self.inventory, wdb={"1": 616, "2": -284},
                         wowhead={"1": 41, "2": 16848}, wowheadRegional={})
        snapshot = dict(self.snapshot, additionalAreas={"3": 616})
        _, _, assigned, _ = audit.classify(inventory, snapshot)
        self.assertEqual(assigned, {1: 616, 2: 16848, 3: 616})
        inventory["areas"] = dict(inventory["areas"])
        inventory["areas"]["16848"] = dict(inventory["areas"]["16848"], parentArea=41)
        with self.assertRaisesRegex(ValueError, "Unresolved world area 16848"):
            audit.classify(inventory, snapshot)


class ReviewedZoneImportTests(unittest.TestCase):
    def test_fill_only_the_reviewed_goal_and_reject_a_changed_count(self):
        from forever_zones import apply_zone_refresh
        data = json.loads(audit.SNAPSHOT.read_text())
        entry = next(r for r in data["records"] if r["id"] == 94533)
        data.update(records=[entry], raidQuestIDs={})
        original = dict(title="Snargl's Snout", requirements=[
            dict(entityType="item", entityID=265357, quantity=1)],
            objectiveLocationsIncomplete=True, previousQuest=100)
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "quest.json"
            source.write_text(json.dumps(data))
            apply_zone_refresh({94533: original}, source)
            first = json.dumps(original)
            apply_zone_refresh({94533: original}, source)
            self.assertEqual(json.dumps(original), first)
            self.assertEqual(original["previousQuest"], 100)
            self.assertNotIn("objectiveLocationsIncomplete", original)
            point, = original["objectives"]
            self.assertEqual((point["mapID"], point["entityID"], point["itemID"]), (2548, 255906, 265357))
            original["requirements"][0]["quantity"] = 2
            with self.assertRaisesRegex(ValueError, "objectives changed"):
                apply_zone_refresh({94533: original}, source)

    def test_no_withheld_quest_becomes_a_new_leveling_suggestion(self):
        inventory = json.loads(audit.INVENTORY.read_text())
        data = json.loads(audit.SNAPSHOT.read_text())
        _, _, _, withheld = audit.classify(inventory, data)
        for entry in data["records"]:
            if entry["id"] in withheld:
                self.assertTrue(entry["facts"].get("levelingExcluded"), entry["id"])
                self.assertTrue(entry["facts"].get("pickupRequiresOffer"), entry["id"])
