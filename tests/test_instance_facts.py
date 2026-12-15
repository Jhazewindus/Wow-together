"""Instance facts taken from Polestar: entrances, raid doors, how a quest starts, and the chain links
that used to stop Alliance routes at "Pickup requirements are missing from the detailed data"."""
import os
import unittest

import test_instance_access as A

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def group(c, key):
    return next(g for g in c.ns.DungeonGroups().values() if g.key == key)


class InstanceFactTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = A.character()
        cls.c.ns.CatalogueQuest(1051)                                              # Reads the quest data, which applies the facts.

    def test_the_file_credits_polestar_and_its_licence(self):
        text = open(os.path.join(ROOT, 'WowTogether', 'InstanceFacts.lua')).read()
        self.assertIn('Polestar', text)
        self.assertIn('GPL-3.0', text)
        self.assertTrue(os.path.exists(os.path.join(ROOT, 'THIRD-PARTY-NOTICES.md')))

    def test_the_five_dungeons_without_an_entrance_have_one(self):
        ns = self.c.ns
        for key in ('alcaz-prison', 'blackmaw-hold', 'kroldok-stronghold', 'shapers-terrace', 'the-drowned-city'):
            point = ns.DungeonEntrance(group(self.c, key))
            self.assertIsNotNone(point, key)
            self.assertTrue(ns.ValidTravelPoint(point), key)
        self.assertEqual(ns.DungeonEntrance(group(self.c, 'kroldok-stronghold')).mapID, 2548)

    def test_every_dungeon_still_has_an_entrance(self):
        ns = self.c.ns
        missing = [g.key for g in ns.DungeonGroups().values() if not ns.DungeonEntrance(g)]
        self.assertEqual(missing, [])

    def test_raids_have_a_door_and_blackwing_lair_has_two(self):
        ns = self.c.ns
        raids = {raid.key: raid for raid in ns.instanceRaids.values()}
        for key in ('molten-core', 'onyxias-lair', 'blackwing-lair', 'ahnqiraj-temple'):
            self.assertIn(key, raids)
            self.assertTrue(ns.ValidTravelPoint(ns.RaidEntrance(raids[key])), key)
        self.assertEqual(len(list(raids['blackwing-lair'].doors.values())), 1)
        self.assertEqual(ns.RaidEntrance(raids['blackwing-lair']).mapID, 1428)      # The character stands in Burning Steppes.

    def test_a_quest_says_how_it_starts_without_questie(self):
        ns = self.c.ns
        self.assertIsNone(ns.QuestieStartNote and ns.QuestieStartNote(1051) or None)
        self.assertEqual(ns.QuestStartNote(1051), 'Starts inside the instance, from Vorrel Sengutz')
        self.assertEqual(ns.QuestStartNote(2198), 'Starts from an item you loot: Shattered Necklace')

    def test_chain_quests_the_data_had_no_requirements_for_can_be_offered(self):
        ns = self.c.ns
        for quest_id in (78261, 94879, 95786):
            quest = ns.CatalogueQuest(quest_id)
            self.assertIsNotNone(quest, quest_id)
            self.assertTrue(quest.prerequisitesRead, quest_id)
        self.assertEqual(ns.CatalogueQuest(93404).side, 'Both')
        applied = ns.instanceFactsApplied
        self.assertGreaterEqual(applied.verified, 9)
        self.assertGreaterEqual(applied.starts, 100)
        self.assertEqual(applied.entrances, 5)

    def test_the_page_offers_the_entrance_on_the_map(self):
        ns = self.c.ns
        ns.ShowInstancePage(group(self.c, 'kroldok-stronghold'))
        frame = ns.instancePage
        self.assertTrue(frame.door.IsShown(frame.door))
        self.assertEqual(frame.instance.door.mapID, 2548)
        marked = []
        self.c.lua.execute('local list = ...; C_Map.SetUserWaypoint = function(p) list[1] = p end; '
                           'UiMapPoint = {CreateFromCoordinates = function(m, x, y) return {uiMapID = m, x = x, y = y} end}; '
                           'OpenWorldMap = function(m) list[2] = m end', self.c.lua.table_from({}))
        self.assertTrue(ns.ShowEntranceOnMap(frame.instance.door))

    def test_the_probe_reports_what_was_applied(self):
        lines = []
        self.c.ns.InstanceFactsDiagnostics(lambda line: lines.append(line))
        self.assertIn('5 dungeon entrance(s)', lines[0])


if __name__ == '__main__':
    unittest.main()


class AccessTests(unittest.TestCase):
    """Attunements, keys and items from Polestar: the Instances view no longer needs Attune for them."""

    @classmethod
    def setUpClass(cls):
        cls.c = A.character()
        cls.c.ns.CatalogueQuest(1051)

    def access(self, key):
        return {status.title: status for status in self.c.ns.InstanceAccess(key).values()}

    def test_every_instance_polestar_names_has_its_requirement(self):
        ns = self.c.ns
        for key, title in (('city-of-dalaran', 'Dalaran Sewer Key'), ('kroldok-stronghold', "Krol'dok Compound Key"),
                           ('gnomeregan', 'Workshop Key'), ('maraudon', 'Scepter of Celebras'), ('scarlet-monastery', 'The Scarlet Key'),
                           ('zulfarrak', "Mallet of Zul'Farrak"), ('blackwing-lair', "Blackhand's Command"), ('naxxramas', 'The Dread Citadel'),
                           ('blackrock-depths', 'Prison Cell Key')):
            self.assertIn(title, self.access(key), key)
        self.assertEqual(ns.instanceAccessMerged.added, 11)
        self.assertEqual(ns.instanceAccessMerged.updated, 7)                         # Both sides of two, one side of three.

    def test_the_horde_key_to_dalaran_is_five_quests_and_says_where_it_stands(self):
        key = self.access('city-of-dalaran')['Dalaran Sewer Key']
        self.assertEqual(list(key.chain.values()), [544, 93680, 545, 92434, 96984])
        self.assertIn('not started, 5 steps', key.text)
        self.assertIn('Prison Break In', key.text)

    def test_a_key_that_comes_with_a_quest_counts_while_the_quest_is_in_the_log(self):
        c = A.character()
        c.ns.CatalogueQuest(1051)
        c.lua.execute('local ns = ...; ns.active = ns.active or {}; ns.active[96984] = {}', c.ns)
        key = next(s for s in c.ns.InstanceAccess('city-of-dalaran').values() if s.title == 'Dalaran Sewer Key')
        self.assertEqual(key.state, 'have')
        self.assertIn('stays in your log', key.text)

    def test_only_this_factions_version_of_a_key_is_shown(self):
        entries = [s for s in self.c.ns.InstanceAccess('kroldok-stronghold').values()]
        self.assertEqual(len(entries), 1)
        self.assertEqual(entries[0].entry.side, 'Horde')
        self.assertEqual(list(entries[0].chain.values()), [94973, 94974])
        self.assertIn('Tunk', entries[0].how)                                       # The moulding drops first; the quests come after.

    def test_onyxia_keeps_this_addons_wording_and_takes_forevers_first_step(self):
        amulet = self.access('onyxias-lair')['Drakefire Amulet']
        chain = list(amulet.chain.values())
        self.assertEqual(chain[:2], [98325, 4903])                                  # Blood and Thunder comes first in Forever.
        self.assertEqual(len(chain), 15)
        self.assertIn('bags', amulet.entry.note)
        self.assertEqual(self.c.ns.CataloguePrerequisiteIDs(4903)[1], 98325)

    def test_naxxramas_needs_any_one_of_its_three_quests(self):
        c = A.character()
        c.ns.CatalogueQuest(1051)
        first = next(iter(c.ns.InstanceAccess('naxxramas').values()))
        self.assertEqual(first.total, 1)
        c.lua.execute('local ns = ...; local was = ns.CatalogueCompletion; ns.CatalogueCompletion = function(who, id, ...) '
                      'if id == 9122 then return true end return was(who, id, ...) end', c.ns)
        self.assertEqual(next(iter(c.ns.InstanceAccess('naxxramas').values())).state, 'have')

    def test_a_drop_says_where_it_drops(self):
        key = self.access('gnomeregan')['Workshop Key']
        self.assertEqual(key.state, 'drop')
        self.assertIn('Electrocutioner 6000, inside Gnomeregan', key.text)
        self.assertIn("Doan's Strongbox", self.access('scarlet-monastery')['The Scarlet Key'].text)

    def test_quests_forever_added_to_old_dungeons_are_listed(self):
        ids = set(group(self.c, 'zulfarrak').ids.values())
        self.assertTrue({96775, 80411, 82084} <= ids)
        self.assertEqual(self.c.ns.CatalogueQuest(82084).classMask, 128)             # A mage's quest stays a mage's.

    def test_blind_vengeance_is_an_outdoor_hyjal_quest(self):
        quest = self.c.ns.CatalogueQuest(97010)
        self.assertEqual((quest.categoryPath, quest.mapID, quest.previousQuest),
                         ('kalimdor/mount-hyjal', 2482, 97009))
        ids = set(group(self.c, 'dire-maul').ids.values())
        self.assertNotIn(97010, ids)
        self.assertTrue({96076, 97185} <= ids)
