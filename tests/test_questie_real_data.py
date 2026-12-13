"""The bridge against the real QuestieDB 1.1.7 for Forever, when a copy of it is on this machine.

QuestieDB's own code runs unchanged; tests/questiedb_host.py stands in for the two game services
it reads its data through. Skipped when the addon is not present (set QUESTIEDB to its folder).
"""
import unittest

try:
    import questiedb_host
except ModuleNotFoundError as error:
    if error.name != 'cbor2':
        raise
    questiedb_host = None
import test_dungeon_lead_up as D


@unittest.skipUnless(questiedb_host is not None and questiedb_host.available(),
                     'QuestieDB and the optional cbor2 host decoder are not on this machine')
class RealProviderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = D.character(60)
        cls.lib = questiedb_host.install(cls.c)
        questiedb_host.install_zone_table(cls.c)

    def test_it_speaks_the_contract_the_bridge_was_written_for(self):
        self.assertEqual(self.lib.contractVersion, 5)
        self.assertTrue(self.lib.RequireContract(5))
        self.assertEqual(self.c.ns.QuestieBridgeStatus().data, True)

    def test_a_quest_giver_in_a_forever_zone_is_found_where_questiedb_says(self):
        point = self.c.ns.QuestiePickupPoint(93786)                                # A Message in Blood, Riverglades.
        self.assertEqual((point.name, point.mapID), ("Krom'rosh", 2548))
        self.assertAlmostEqual(point.x, 0.5939, places=4)
        self.assertAlmostEqual(point.y, 0.4563, places=4)

    def test_kroldok_moulding_starts_from_an_item_and_says_so(self):
        self.assertIsNone(self.c.ns.QuestiePickupPoint(94973))
        self.assertEqual(self.c.ns.QuestieStartNote(94973), "Starts from an item you loot: Krol'dok Moulding, dropped by Tunk")

    def test_a_quest_given_inside_a_dungeon_says_so(self):
        self.assertEqual(self.c.ns.QuestieStartNote(6561), 'Starts inside the instance, from Argent Guard Thaelrid')   # Blackfathom Villainy

    def test_nearly_every_dungeon_quest_without_a_position_is_now_placed_or_explained(self):
        counts = self.c.lua.eval('''function(ns)
            local missing, placed, explained = 0, 0, 0
            for _, group in ipairs(ns.DungeonGroups()) do
                for _, id in ipairs(group.ids) do
                    if ns.DungeonQuestRelevant(id) == true then
                        local quest = ns.CatalogueQuest(id)
                        local point = ns.NPCPickupPoint(id) or quest.starts and quest.starts[1]
                        if not (point and ns.ValidTravelPoint(point)) then
                            missing = missing + 1
                            if ns.QuestiePickupPoint(id) then placed = placed + 1
                            elseif ns.QuestStartNote(id) then explained = explained + 1 end
                        end
                    end
                end
            end
            return missing, placed, explained
        end''')(self.c.ns)
        missing, placed, explained = counts
        # The positions QuestieDB has are now part of this addon's own data (QuestStartCorrections.lua),
        # so what is still "missing" here is what starts from an item or inside an instance.
        self.assertGreaterEqual(missing, 50)
        self.assertGreaterEqual(placed + explained, missing - 14)                   # All but a handful.

    def test_the_instance_page_shows_it(self):
        self.c.ns.ShowInstancePage(D.kroldok(self.c))
        page = self.c.ns.instancePage
        lines = [row.right.text for row in page.rows.values() if row.IsShown(row) and row.title.text == "1. Krol'dok Moulding"]
        self.assertIn('Starts from an item you loot', lines[0])


if __name__ == '__main__':
    unittest.main()
