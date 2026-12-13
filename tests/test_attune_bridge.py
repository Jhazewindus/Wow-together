"""The Attune bridge adds the keys and raid attunements Attune knows and this addon does not."""
import unittest

import attune_host
import test_dungeon_lead_up as D


def access(c, key):
    return [(entry.entry.title, entry.entry.kind, entry.entry['from']) for entry in c.ns.InstanceAccess(key).values()]


class WithoutAttuneTests(unittest.TestCase):
    def test_nothing_is_added_and_nothing_breaks(self):
        c = D.character(60)
        self.assertEqual(c.ns.AttuneSync(), 0)
        self.assertEqual([raid.key for raid in c.ns.instanceRaids.values()], ['onyxias-lair', 'the-barrow-deeps', 'hyjal-summit', 'ahnqiraj-temple', 'blackwing-lair', 'molten-core', 'naxxramas', 'ruins-of-ahnqiraj', 'zulgurub'])                    # The last six from Polestar's raid list.
        self.assertEqual(access(c, 'scarlet-monastery'), [('The Scarlet Key', 'Key', None)])    # Known without Attune now.
        lines = []
        c.ns.AttuneBridgeDiagnostics(lambda text: lines.append(text))
        self.assertEqual(lines, ['Attune bridge: Attune is not installed; nothing is read from it.'])


@unittest.skipUnless(attune_host.available(), 'Attune is not on this machine')
class RealAttuneTests(unittest.TestCase):
    def horde(self):
        c = D.character(60)
        attune_host.install(c)
        self.added = c.ns.AttuneSync()
        return c

    def test_the_three_raids_this_addon_did_not_list_appear(self):
        c = self.horde()
        raids = {raid.key: raid for raid in c.ns.instanceRaids.values()}
        for key in ('molten-core', 'blackwing-lair', 'naxxramas'):
            self.assertIn(key, raids)
            self.assertIsNone(raids[key]['from'])                                   # Listed without Attune now; Attune adds the steps.
        self.assertEqual(raids['molten-core'].name, 'Molten Core')
        self.assertEqual(raids['molten-core'].level, 60)

    def test_molten_core_is_one_quest(self):
        c = self.horde()
        status = list(c.ns.InstanceAccess('molten-core').values())[0]
        self.assertEqual((status.entry.title, status.entry.kind, status.total), ('Molten Core', 'Attunement', 1))
        self.assertEqual(list(status.chain.values()), [7848])                       # Attunement to the Core.

    def test_a_forever_only_key_shows_on_its_dungeon_with_this_factions_quests(self):
        c = self.horde()
        entries = {status.entry.title: status for status in c.ns.InstanceAccess('city-of-dalaran').values()}
        self.assertIn('Dalaran Sewer Key', entries)
        self.assertIn('Tome of Dalaran', entries)
        sewer = entries['Dalaran Sewer Key']
        self.assertEqual(list(sewer.chain.values()), [544, 93680, 545, 92434, 96984])   # The Horde route; the last quest hands the key over.
        self.assertEqual(sewer.entry.itemID, 277507)
        self.assertEqual(entries['Tome of Dalaran'].entry.itemID, 275989)
        self.assertEqual(entries['Tome of Dalaran'].state, 'drop')                  # No quests: it is got inside.

    def test_the_scarlet_key_is_a_drop_with_its_item(self):
        c = self.horde()
        status = list(c.ns.InstanceAccess('scarlet-monastery').values())[0]
        self.assertEqual((status.entry.title, status.entry.itemID, status.state), ('The Scarlet Key', 7146, 'drop'))

    def test_naxxramas_says_it_needs_reputation_and_does_not_pretend_to_a_chain(self):
        c = self.horde()
        status = list(c.ns.InstanceAccess('naxxramas').values())[0]
        self.assertTrue(status.entry.any)                                           # One of three quests, by standing.
        self.assertEqual(status.total, 1)

    def test_what_this_addon_already_describes_is_left_alone(self):
        c = self.horde()
        self.assertEqual(access(c, 'onyxias-lair'), [('Drakefire Amulet', 'Attunement', None)])
        self.assertEqual(access(c, 'scholomance'), [('Skeleton Key', 'Key', None)])
        self.assertEqual(access(c, 'blackrock-depths'), [('Shadowforge Key', 'Key', None), ('Prison Cell Key', 'Key', None)])

    def test_it_reads_attune_once(self):
        c = self.horde()
        self.assertEqual(self.added, 1)                                             # Molten Core: the rest is known without Attune.
        self.assertEqual(c.ns.AttuneSync(), 1)
        self.assertEqual(len(list(c.ns.InstanceAccess('city-of-dalaran').values())), 2)

    def test_this_addons_own_chains_agree_with_attunes(self):
        # Our Onyxia, Scholomance and Blackrock Depths chains were typed from the quest catalogue.
        # Attune's are maintained by a Forever player. They should name the same quests.
        c = self.horde()
        ours = lambda key, faction: list(c.ns.instanceAccess[key][1].chains[faction].values())
        theirs = lambda entry: list(c.ns.AttuneReadEntry(entry).quests.values())
        self.assertEqual(ours('onyxias-lair', 'Horde')[1:], sorted(theirs('30'), key=ours('onyxias-lair', 'Horde').index))
        self.assertEqual(ours('onyxias-lair', 'Horde')[0], 98325)                   # Polestar has Blood and Thunder first; Attune does not list it.
        self.assertEqual(set(ours('onyxias-lair', 'Alliance')), set(theirs('40')))
        self.assertEqual(ours('blackrock-depths', 'Horde'), theirs('120'))
        self.assertTrue(set(ours('scholomance', 'Horde')) <= set(theirs('140')))    # Attune adds two quests that lead in.
        self.assertTrue(set(ours('scholomance', 'Alliance')) <= set(theirs('150')))


@unittest.skipUnless(attune_host.available(), 'Attune is not on this machine')
class BorrowedQuestListTests(unittest.TestCase):
    """A dungeon this addon has no quest list for shows Attune's. (Since the quests of Alcaz Prison,
    Blackmaw Hold and The Shaper's Terrace were added from QuestieDB, no dungeon is in that state for
    the Horde; the tests make one by emptying a dungeon's list.)"""

    def page(self, key, questie=True, empty=False):
        import questiedb_host
        c = D.character(60)
        attune_host.install(c)
        if questie and questiedb_host.available():
            questiedb_host.install(c); questiedb_host.install_zone_table(c)
        group = next(g for g in c.ns.DungeonGroups().values() if g.key == key)
        if empty:
            c.lua.execute('local group = ...; group.ids = {}', group)
        c.ns.ShowInstancePage(group)
        page = c.ns.instancePage
        return c, group, [(row.title.text, row.right.text) for row in page.rows.values() if row.IsShown(row)]

    def test_blackmaw_hold_now_has_a_list_of_our_own(self):
        c, group, rows = self.page('blackmaw-hold')
        titles = [title for title, _ in rows]
        self.assertIn('QUESTS FOR A RUN', titles)
        self.assertNotIn('QUESTS, FROM ATTUNE', titles)

    def test_a_dungeon_with_no_list_of_ours_gets_attunes(self):
        c, group, rows = self.page('blackmaw-hold', empty=True)
        self.assertEqual(len(list(c.ns.AttuneDungeonQuests(group).values())), 10)
        titles = [title for title, _ in rows]
        self.assertIn('QUESTS, FROM ATTUNE', titles)
        self.assertEqual(len(rows), 11)                                             # The heading and ten quests.
        self.assertIn('Beneath Nordrassil', titles)
        self.assertTrue(any(place for _, place in rows[1:]))                        # At least some say where they start.

    def test_the_other_two_are_covered_by_attune_too(self):
        c = D.character(60)
        attune_host.install(c)
        groups = {g.key: g for g in c.ns.DungeonGroups().values()}
        self.assertEqual(len(list(c.ns.AttuneDungeonQuests(groups['alcaz-prison']).values())), 13)
        shapers = next(g for key, g in groups.items() if 'shaper' in key)
        self.assertEqual(len(list(c.ns.AttuneDungeonQuests(shapers).values())), 3)


if __name__ == '__main__':
    unittest.main()
