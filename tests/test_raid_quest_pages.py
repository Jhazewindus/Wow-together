"""Quest lists on raid pages use the optional Forever quest index."""
import unittest

from test_addon import Client
from test_leveling_path import SCENE


def character(lazy=True, quests=()):
    client = Client(quests=quests, default_guide=True, use_lazy_data=lazy, party_mode='never')
    client.guide_environment(level=60)
    client.lua.execute(SCENE, client.ns, 60, .4, 'Horde', 2482, 'Mount Hyjal')
    return client


def show_raid(client, key):
    raid = next(r for r in client.ns.instanceRaids.values() if r.key == key)
    client.ns.ShowInstancePage(raid)
    return client.ns.instancePage


class RaidQuestPages(unittest.TestCase):
    def test_opening_raid_loads_its_own_quest_list_without_a_dungeon_route(self):
        c = character()
        self.assertEqual(c.data_addons_loaded, set())
        raids = {
            'hyjal-summit': {93314: 'The Gods of the Summit', 99600: 'The Darkness Below',
                             99602: 'The Wild King Must Die'},
            'the-barrow-deeps': {97267: 'Unsullied Owl Statuette', 97273: 'The Darkened Glaive'},
        }
        for key, quests in raids.items():
            with self.subTest(key=key):
                page = show_raid(c, key)
                self.assertIn('WowTogether_QuestData', c.data_addons_loaded)
                self.assertCountEqual(page.instance.ids.values(), quests)
                for quest_id, title in quests.items():
                    self.assertEqual(c.ns.CatalogueQuest(quest_id).title, title)
                titles = [row.title.text for row in page.rows.values()]
                self.assertIn('No attunement', titles)
                self.assertIn('QUESTS FOR A RUN', titles)
                self.assertCountEqual(titles[titles.index('QUESTS FOR A RUN') + 1:], quests.values())
                self.assertIsNone(page.instance.group)
                self.assertFalse(page.collect.IsShown(page.collect))
                self.assertFalse(page.door.IsShown(page.door))

    def test_raid_quest_rows_keep_faction_and_log_state_and_ignore_unknown_ids(self):
        c = character(lazy=False, quests=(900,))
        c.ns.catalogue = c.lua.table_from({
            'raidQuestIDs': {'hyjal-summit': [900, 901, 902]},
            'quests': {900: {'title': 'A shared quest', 'level': 60, 'side': 'Both'},
                       901: {'title': 'Alliance only', 'level': 60, 'side': 'Alliance'}},
        }, recursive=True)
        page = show_raid(c, 'hyjal-summit')
        rows = {row.title.text: row for row in page.rows.values()}
        self.assertNotIn('Alliance only', rows)
        self.assertEqual(rows['A shared quest'].right.text, 'In your log  •  Lv 60')
        self.assertIn('1 in your log', page.summary.text)
        self.assertNotIn('A shared quest', [row.title.text for row in show_raid(c, 'the-barrow-deeps').rows.values()])

    def test_missing_quest_package_keeps_raid_access_information(self):
        c = character()
        c.lua.execute('LoadAddOn = function() return false end')
        page = show_raid(c, 'hyjal-summit')
        self.assertEqual(c.data_addons_loaded, set())
        self.assertIn('No attunement', [row.title.text for row in page.rows.values()])
        self.assertEqual(page.summary.text, 'No quests listed')
        self.assertIsNone(page.instance.group)
