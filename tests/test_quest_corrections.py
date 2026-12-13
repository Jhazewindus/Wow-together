"""Quest data corrected from QuestieDB, and the dungeon lead-ups that depend on it.

Seen in play: doing The Drowned City's lead-up, the guide showed "This quest giver did not offer this
quest" and "Later" after one quest, with nothing to do. This addon believed The Drowned City followed
The Vile Reef; two quests sit between them.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))

import dungeon_walkthrough as W
import test_dungeon_lead_up as D


class DataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = D.character(38)
        cls.c.ns.CatalogueQuest(629)                                                # The first read applies the corrections.

    def quest(self, quest):
        return self.c.ns.CatalogueQuest(quest)

    def test_the_corrections_are_applied_when_the_quest_data_loads(self):
        ns = self.c.ns
        self.assertEqual(ns.questPrerequisitesCorrected, 263)                        # 258 from QuestieDB, 5 from Polestar; in-game tester facts win.
        self.assertGreaterEqual(ns.questStartsCorrected, 150)
        self.assertGreaterEqual(ns.questEndsCorrected, 250)

    def test_the_drowned_city_chain_is_in_the_right_order(self):
        self.assertEqual(self.quest(95748).previousQuest, 629)                      # The Gurubashi Legends of Old follows The Vile Reef.
        self.assertEqual(self.quest(95770).previousQuest, 95748)                    # Locating the Lost City follows that.
        self.assertEqual(self.quest(95775).previousQuest, 95770)                    # The Drowned City follows that. (It said 629.)
        self.assertEqual(sorted(self.quest(95776).prerequisiteAll.values()), [95770, 95773])

    def test_a_quest_with_no_prerequisite_of_one_kind_does_not_gain_an_empty_one(self):
        # An empty "one of these" list read as "one of nothing": every corrected quest said "Finish a prerequisite first: ."
        self.assertFalse(self.quest(95775).prerequisiteAny)
        verdict = self.c.ns.CataloguePrerequisitesAllowed(95748, self.c.ns.self)
        self.assertNotIn('Finish a prerequisite first: .', str(verdict))

    def test_the_two_lead_up_quests_have_a_giver_and_a_place_to_hand_in(self):
        for quest in (95748, 95770):
            start, finish = self.quest(quest).starts[1], self.quest(quest).ends[1]
            self.assertEqual((start.name, start.mapID, start.entityID), ("Kin'weelay", 1434, 2519))
            self.assertEqual((finish.name, finish.mapID), ("Kin'weelay", 1434))
            self.assertTrue(self.c.ns.ValidTravelPoint(start))

    def test_a_quest_whose_own_data_was_right_is_untouched(self):
        necklace = self.quest(598)                                                  # Split Bone Necklace: both sources agree.
        self.assertFalse(necklace.prerequisitesCorrected)
        self.assertEqual(sorted(necklace.prerequisiteAll.values()), [596, 629])
        self.assertFalse(self.quest(95775).startsCorrected)                         # It had Kin'weelay's position already.

    def test_what_comes_first_is_shown_for_the_drowned_city(self):
        c = W.walk.__globals__['Client'](quests=(), completed=(629,), use_catalogue=True, party_mode='never',
                                           saved_variables={'config': {'uiNext': True, 'levelingPath': False}})
        c.guide_environment(level=38)
        c.lua.execute(W.T.SCENE, c.ns, 38, 0.3, 'Horde', 1434, 'Stranglethorn Vale')
        c.ns.ReadProfile(); c.drain()
        self.assertEqual(list(c.ns.QuestLeadIn(95775, 20).values()), [95748, 95770])


class OtherFactionTests(unittest.TestCase):
    def test_a_prerequisite_only_the_other_faction_can_do_does_not_block(self):
        # Gahz'rilla is open to both; it is recorded as following The Brassbolts Brothers, which is Alliance only.
        c = D.character(50)
        verdict = c.ns.CataloguePrerequisitesAllowed(2770, c.ns.self)
        self.assertTrue(verdict[0] if isinstance(verdict, tuple) else verdict)
        self.assertTrue(c.ns.CataloguePrerequisiteImpossible(2769))

    def test_a_prerequisite_the_character_can_do_still_blocks(self):
        c = D.character(38)
        verdict = c.ns.CataloguePrerequisitesAllowed(95775, c.ns.self)
        self.assertFalse(verdict[0])
        self.assertIn('Locating the Lost City', verdict[1])


class WalkTests(unittest.TestCase):
    """Do whatever the guide says, step by step, until it has nothing more to say."""

    def test_the_drowned_city_lead_up_can_be_walked_from_start_to_finish_at_38(self):
        c, group, relevant, steps, done, held, left, last = W.walk(38, 'the-drowned-city')
        self.assertEqual(sorted(relevant), [95775, 95776, 95789, 95791, 96774])          # Two more from Polestar's page.
        self.assertEqual(left, [])                                                  # Every quest was picked up.
        self.assertGreaterEqual(steps, 12)                                          # Through the two quests in between.
        g = c.lua.globals()
        for quest in (95748, 95770, 95773):
            self.assertTrue(g.finished[quest])                                      # Each was accepted, done and handed in on the way.

    def test_kroldoks_lead_up_gets_past_a_quest_with_no_place_for_its_objective(self):
        # Food for the Taking: a giver and a hand-in, no place for the objective. The lead-up stopped there.
        c, group, relevant, steps, done, held, left, last = W.walk(60, 'kroldok-stronghold')
        self.assertTrue(c.lua.globals().finished[93787])
        self.assertGreaterEqual(len(done), 3)
        # What is left waits on Krol'dok Moulding, which starts from an item dropped inside.
        self.assertTrue(set(left) <= {94973, 94974})

    def test_zulfarrak_is_not_stopped_by_an_alliance_quest(self):
        c, group, relevant, steps, done, held, left, last = W.walk(60, 'zulfarrak')
        self.assertTrue(c.lua.globals().finished[2770] or 2770 in held)             # Gahz'rilla was taken.


if __name__ == '__main__':
    unittest.main()


class AddedQuestTests(unittest.TestCase):
    """Quests the catalogue did not have at all, added from QuestieDB where a dungeon needs them."""

    @classmethod
    def setUpClass(cls):
        cls.c = D.character(60)
        cls.groups = {group.key: group for group in cls.c.ns.DungeonGroups().values()}

    def relevant(self, key):
        return [quest for quest in self.groups[key].ids.values() if self.c.ns.DungeonQuestRelevant(quest) is True]

    def test_the_three_dungeons_that_had_no_quests_have_them_now(self):
        self.assertEqual(self.c.ns.questsAdded, 151)                                # 49 from QuestieDB, 102 from Polestar.
        self.assertEqual(len(self.relevant('blackmaw-hold')), 10)                  # The Reliquary of Tyr is a class quest, now known as one.
        self.assertEqual(len(self.relevant('alcaz-prison')), 10)
        shapers = next(key for key in self.groups if 'shaper' in key)
        self.assertEqual(len(self.relevant(shapers)), 4)

    def test_an_added_quest_is_a_full_record_with_a_giver(self):
        quest = self.c.ns.CatalogueQuest(92065)
        self.assertEqual((quest.title, quest.level, quest.minLevel, quest.side, quest.categoryPath),
                         ('Blackmaw Reclamation', 60, 47, 'Both', 'dungeons/blackmaw-hold'))
        self.assertEqual((quest.starts[1].name, quest.starts[1].mapID), ('Gatekeeper Rageroar', 1447))
        self.assertTrue(quest.addedFromQuestieDB)
        record = self.c.ns.CatalogueRecord(92065)
        self.assertEqual((record.title, record.mapID), ('Blackmaw Reclamation', 1447))

    def test_those_dungeons_know_which_game_area_they_are(self):
        self.assertEqual(list(self.groups['blackmaw-hold'].definition.areaIDs.values()), [16554])
        self.assertEqual(list(self.groups['alcaz-prison'].definition.areaIDs.values()), [16620])

    def test_their_pages_list_quests_of_our_own(self):
        self.c.ns.ShowInstancePage(self.groups['blackmaw-hold'])
        page = self.c.ns.instancePage
        titles = [row.title.text for row in page.rows.values() if row.IsShown(row)]
        self.assertIn('QUESTS FOR A RUN', titles)
        self.assertIn('Blackmaw Reclamation', titles)
        self.assertTrue(page.collect.enabled)

    def test_a_quest_the_catalogue_already_had_is_not_replaced(self):
        self.assertFalse(self.c.ns.CatalogueQuest(95775).addedFromQuestieDB)


class NewDungeonWalkTests(unittest.TestCase):
    def test_blackmaw_hold_can_be_walked(self):
        c, group, relevant, steps, done, held, left, last = W.walk(60, 'blackmaw-hold')
        self.assertGreaterEqual(len(done), 6)
        self.assertGreaterEqual(steps, 12)

    def test_alcaz_prison_picks_up_the_quest_that_is_taken_outside(self):
        # No Orc Left Behind is taken outside and The Honor of the Kor'kron follows it inside.
        # The first was set aside because of the second, and nothing was offered.
        c, group, relevant, steps, done, held, left, last = W.walk(60, 'alcaz-prison')
        g = c.lua.globals()
        self.assertTrue(g.finished[95309] or g.inLog(95309))
        self.assertGreaterEqual(len(done), 4)

    def test_the_shapers_terrace_can_be_walked(self):
        probe = D.character(60)
        key = next(group.key for group in probe.ns.DungeonGroups().values() if 'shaper' in group.key)
        c, group, relevant, steps, done, held, left, last = W.walk(60, key)
        self.assertEqual(len(done), 4)
