"""Notes on quest objectives and the quests that close each other, taken from Polestar's guides."""
import os
import re
import unittest

import test_dungeon_lead_up as D

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEXT = open(os.path.join(ROOT, 'WowTogether', 'QuestNotes.lua'), encoding='utf-8').read()


class FileTests(unittest.TestCase):
    def test_it_credits_polestar_and_is_loaded_before_the_catalogue(self):
        self.assertIn('GPL-3.0-only', TEXT)
        toc = open(os.path.join(ROOT, 'WowTogether', 'WowTogether.toc')).read()
        self.assertLess(toc.index('QuestNotes.lua'), toc.index('\nCatalogue.lua'))
        self.assertLess(toc.index('QuestTips.lua'), toc.index('\nGuideText.lua'))

    def test_no_note_leans_on_polestars_own_route_or_screen(self):
        lines = [line for line in TEXT.split('\n') if re.match(r'^\d+\|', line)]
        self.assertGreater(len(lines), 1000)
        for line in lines:
            quest, phase, key, text = line.split('|', 3)
            self.assertEqual(phase, 'q', line)                                      # Pickup and hand-in labels are left out.
            self.assertNotRegex(text, r'(?i)\b(guide|visit|on the way|then|next|circle on the map)\b', line)
            self.assertNotIn('{', text, line)                                       # Every name was filled in.
            self.assertLessEqual(len(text), 220, line)


class TipTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = D.character(36)

    def test_an_objective_has_its_note(self):
        ns = self.c.ns
        self.assertIn('basilisks bask', ns.QuestObjectiveNote(589))
        self.assertIsNone(ns.QuestObjectiveNote(1))
        self.assertIsNone(ns.QuestObjectiveNote(None))

    def test_a_note_for_the_other_faction_is_not_read(self):
        alliance_only = next(int(line.split('|')[0]) for line in TEXT[TEXT.index('Alliance = [==['):].split('\n')[1:]
                             if re.match(r'^\d+\|', line) and ('\n' + line.split('|')[0] + '|') not in TEXT[:TEXT.index('Alliance = [==[')])
        self.assertIsNone(self.c.ns.QuestObjectiveNote(alliance_only))

    def test_the_step_card_shows_it_and_the_tooltip_has_it_in_full(self):
        ns = self.c.ns
        stop = self.c.lua.table_from({'kind': 'q', 'id': 589, 'mapID': 1434, 'x': 0.3, 'y': 0.3, 'title': 'Singing Blue Shards'})
        shown = ns.GuideStepPresentation(stop)
        self.assertIn('basilisks bask', shown.tip)
        self.assertTrue(shown.why.startswith('Ride south along the road'))
        self.assertLessEqual(len(shown.why), 112)
        lines = list(ns.GuidePresentationTooltipLines(shown, False).values())
        self.assertIn(shown.tip, lines)

    def test_a_quest_closed_by_one_already_done_is_not_offered(self):
        c = D.character(36)
        closed, closer = c.lua.eval('''function(ns)
            local ids = {}
            for id in pairs(ns.questClosedBy) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                local quest = ns.CatalogueQuest(id)
                if quest and (quest.minLevel or 1) <= 36 and ns.CatalogueIdentityAllowed(id, ns.profile) == true
                    and ns.CataloguePickupCheck(id, ns.profile) ~= false then return id, ns.questClosedBy[id][1] end
            end end''')(c.ns)
        self.assertIsNotNone(closed)
        c.lua.execute('local ns, id = ...; local was = ns.Completed; ns.Completed = function(q, ...) if q == id then return true end return was(q, ...) end', c.ns, closer)
        ok, why, code = c.ns.CataloguePickupCheck(closed, c.ns.profile)
        self.assertFalse(ok)
        self.assertEqual(code, 'closed-by-other')
        self.assertIn('closed it', why)

    def test_a_quest_is_not_closed_by_one_it_follows(self):
        c = D.character(36)
        pair = c.lua.eval('''function(ns)
            for id, closers in pairs(ns.questClosedBy) do
                for _, other in ipairs(ns.CatalogueQuest(id) and ns.CataloguePrerequisiteIDs(id) or {}) do
                    return id, other
                end
            end end''')(c.ns)
        self.assertIsNotNone(pair)
        quest, earlier = pair
        c.lua.execute('local ns, id, e = ...; ns.questClosedBy[id] = {e}; local was = ns.Completed; '
                      'ns.Completed = function(q, ...) if q == e then return true end return was(q, ...) end', c.ns, quest, earlier)
        self.assertTrue(c.ns.CatalogueQuestFollows(quest, earlier))
        self.assertIsNone(c.ns.CatalogueAlternativeTaken(quest))

    def test_the_three_machines_of_the_sparklematic_are_one_quest(self):
        """Gnomeregan listed six Sparklematic quests. They are two, each offered at three machines."""
        c = D.character(36)
        c.lua.execute('local ns = ...; local was = ns.Completed; ns.Completed = function(q, ...) if q == 2951 then return true end return was(q, ...) end', c.ns)
        self.assertEqual(c.ns.CatalogueAlternativeTaken(4601), 2951)
        self.assertEqual(c.ns.CatalogueAlternativeTaken(4602), 2951)

    def test_picking_up_a_quest_that_closes_another_says_so(self):
        c = D.character(36)
        pair = c.lua.eval('''function(ns)
            for closed, closers in pairs(ns.questClosedBy) do
                for _, closer in ipairs(closers) do
                    if #ns.QuestsClosedByTaking(closer) > 0 then return closer, ns.QuestClosingWarning(closer) end
                end
            end end''')(c.ns)
        self.assertIsNotNone(pair)
        self.assertIn('for good', pair[1])
        stop = c.lua.table_from({'kind': 'a', 'id': pair[0], 'mapID': 1434, 'x': 0.3, 'y': 0.3})
        self.assertEqual(c.ns.QuestTip(stop), pair[1])

    def test_another_version_of_the_same_quest_is_not_a_loss(self):
        ns = self.c.ns
        for closer in (6074, 6076):                                                 # The Hunter's Path, three versions.
            for lost in ns.QuestsClosedByTaking(closer).values():
                self.assertNotEqual(ns.QuestTitle(lost), ns.QuestTitle(closer))

    def test_the_probe_has_a_line(self):
        self.assertRegex(self.c.ns.QuestTipDiagnostics(), r'Quest tips: \d+ notes for \d+ quests \(Horde\); \d+ quests that another quest closes')


if __name__ == '__main__':
    unittest.main()
