"""The Questie bridge reads positions from QuestieDB and party progress from Questie, and needs neither."""
import unittest

import test_dungeon_lead_up as D

# A stand-in shaped like Questie 12.16.0 and its data provider, as read from their source:
#   LibQuestieDB.RequireContract(n) -> true
#   LibQuestieDB.Quest.Get(id, "startedBy") -> {npcIds, objectIds, itemIds}
#   LibQuestieDB.Npc.Get(id, "spawns") -> {[areaId] = {{x, y}, ...}} with 0..100, and -1 for "inside an instance"
#   QuestieLoader:ImportModule("ZoneDB"):GetUiMapIdByAreaId(areaId), :GetDungeonLocation(areaId) -> {{areaId, x, y}}
#   QuestieLoader:ImportModule("QuestieComms"):GetQuest(questId) -> {["Name-Realm"] = {objective...}}
#   Questie.API.RegisterForQuestUpdates(callback), Questie.API.isReady
QUESTIE = r'''
    contractAsked, questieCallbacks = nil, {}
    LibQuestieDB = {
        RequireContract = function(n) contractAsked = n; return contractOK ~= false end,
        Quest = {Get = function(id, key)
            if key == "startedBy" and id == 94973 then return {{7001}, nil, nil} end       -- Krol'dok Moulding: no position in our data
            if key == "startedBy" and id == 94968 then return {{7002}, nil, nil} end       -- Eye of Mugg: we have one already
        end},
        Npc = {Get = function(id, key)
            if id == 7001 and key == "spawns" then return {[9001] = {{41.5, 62.25}}, [9999] = {{10, 10}}, [9002] = {{-1, -1}}} end
            if id == 7001 and key == "name" then return "Overseer Gruk" end
            if id == 7002 and key == "spawns" then return {[9001] = {{50, 50}}} end
        end},
        Object = {Get = function() end},
    }
    local zoneDB = {
        GetUiMapIdByAreaId = function(self, area) return ({[9001] = 2548})[area] end,
        GetDungeonLocation = function(self, area) if area == 8888 then return {{9001, 37.0, 71.5}} end end,
    }
    local comms = {GetQuest = function(self, questId)
        if questId == 94968 then
            return {["Eli-Testrealm"] = {{index = 1, type = "m", fulfilled = 3, required = 8, finished = false}},
                    ["Mara-Testrealm"] = {{index = 1, type = "m", fulfilled = 8, required = 8, finished = true}}}
        end
    end}
    QuestieLoader = {ImportModule = function(self, name) return ({ZoneDB = zoneDB, QuestieComms = comms})[name] end}
    Questie = {API = {isReady = true, RegisterForQuestUpdates = function(callback) questieCallbacks[#questieCallbacks + 1] = callback end}}
'''


def with_questie(level=40):
    c = D.character(level)
    c.lua.execute(QUESTIE)
    return c


class WithoutQuestieTests(unittest.TestCase):
    def test_nothing_is_read_and_nothing_breaks(self):
        c = D.character(40)
        self.assertIsNone(c.ns.QuestiePickupPoint(94973))
        self.assertFalse(c.ns.QuestieFillStart(94973))
        self.assertEqual(list(c.ns.QuestiePartyProgress(94968).values()), [])
        self.assertIsNone(c.ns.QuestiePartyLine(94968))
        self.assertIsNone(c.ns.QuestieDungeonEntrance(D.kroldok(c)))
        lines = []
        c.ns.QuestieBridgeDiagnostics(lambda text: lines.append(text))
        self.assertEqual(lines, ['Questie bridge: Questie is not installed; nothing is read from it.'])
        c.ns.ShowInstancePage(D.kroldok(c))                                         # And the page opens as before.
        self.assertTrue(c.ns.instancePage.IsShown(c.ns.instancePage))


class PositionTests(unittest.TestCase):
    def test_a_quest_we_have_no_pickup_position_for_gets_one_from_questiedb(self):
        c = with_questie()
        self.assertFalse(c.lua.eval('function(ns) for _, p in ipairs(ns.CatalogueQuest(94973).starts or {}) do if ns.ValidTravelPoint(p) then return true end end return false end')(c.ns))
        point = c.ns.QuestiePickupPoint(94973)
        self.assertEqual((point.mapID, point.x, point.y, point.name, point.source), (2548, 0.415, 0.6225, 'Overseer Gruk', 'QuestieDB'))
        self.assertEqual(c.lua.globals().contractAsked, 5)                          # It checked the contract it was written for.

    def test_positions_inside_an_instance_or_in_a_zone_it_cannot_place_are_left_out(self):
        c = with_questie()
        point = c.ns.QuestiePickupPoint(94973)
        self.assertEqual(point.mapID, 2548)                                         # Not area 9999 (unknown) or 9002 (-1, -1).

    def test_filling_marks_the_quest_and_leaves_one_that_has_a_position_alone(self):
        c = with_questie()
        self.assertTrue(c.ns.QuestieFillStart(94973))
        quest = c.ns.CatalogueQuest(94973)
        self.assertTrue(quest.startsFromQuestie)
        self.assertEqual(quest.starts[1].name, 'Overseer Gruk')
        self.assertFalse(c.ns.QuestieFillStart(94973))                              # Once.
        self.assertFalse(c.ns.QuestieFillStart(94968))                              # Eye of Mugg has ours.
        self.assertFalse(c.ns.CatalogueQuest(94968).startsFromQuestie)

    def test_the_instance_page_then_shows_where_instead_of_not_known(self):
        c = with_questie()
        c.ns.ShowInstancePage(D.kroldok(c))
        page = c.ns.instancePage
        # It is a step of the Krol'dok Compound Key now, listed under Getting in.
        lines = [row.right.text for row in page.rows.values() if row.IsShown(row) and row.title.text == "1. Krol'dok Moulding"]
        self.assertEqual(len(lines), 1)
        self.assertIn('Overseer Gruk', lines[0])
        self.assertNotIn('not known', lines[0])

    def test_a_provider_that_no_longer_supports_the_contract_is_not_used(self):
        c = D.character(40)
        c.lua.execute('contractOK = false')
        c.lua.execute(QUESTIE)
        self.assertIsNone(c.ns.QuestiePickupPoint(94973))
        lines = []
        c.ns.QuestieBridgeDiagnostics(lambda text: lines.append(text))
        self.assertIn('no longer supports contract 5', lines[0])

    def test_a_provider_that_throws_is_survived(self):
        c = with_questie()
        c.lua.execute('LibQuestieDB.Quest.Get = function() error("database not ready") end')
        self.assertIsNone(c.ns.QuestiePickupPoint(94973))


class EntranceTests(unittest.TestCase):
    def test_a_dungeon_with_no_entrance_of_ours_takes_questies(self):
        c = with_questie()
        group = D.kroldok(c)
        c.lua.execute('local group = ...; group.definition.entrances = nil', group)   # Without the door this addon now ships.
        self.assertIsNone(c.ns.DungeonEntrance(group))
        c.lua.execute('local group = ...; group.definition.areaIDs = {8888}', group)
        c.ns.frame.OnEvent(c.ns.frame, 'PLAYER_LOGIN')                              # The bridge attaches at login.
        entrance = c.ns.DungeonEntrance(group)
        self.assertEqual((entrance.mapID, entrance.x, entrance.y, entrance.source), (2548, 0.37, 0.715, 'Questie'))


class PartyTests(unittest.TestCase):
    def test_party_members_progress_is_read_from_what_questie_received(self):
        c = with_questie()
        progress = [(m.name, m.done, m.needed, m.finished) for m in c.ns.QuestiePartyProgress(94968).values()]
        self.assertEqual(progress, [('Eli', 3, 8, False), ('Mara', 8, 8, True)])
        self.assertEqual(c.ns.QuestiePartyLine(94968), 'Eli 3/8, Mara done')
        self.assertIsNone(c.ns.QuestiePartyLine(94973))

    def test_it_is_shown_on_the_quests_row(self):
        c = with_questie()
        c.ns.ShowInstancePage(D.kroldok(c))
        page = c.ns.instancePage
        lines = [row.line.text for row in page.rows.values() if row.IsShown(row) and row.title.text == 'Eye of Mugg']
        self.assertIn('Group: Eli 3/8, Mara done', lines[0])

    def test_a_change_in_questies_internals_reads_as_no_party_progress(self):
        c = with_questie()
        c.lua.execute('QuestieLoader.ImportModule = function() error("module renamed") end')
        self.assertEqual(list(c.ns.QuestiePartyProgress(94968).values()), [])


class ListenTests(unittest.TestCase):
    def test_it_registers_for_questies_quest_updates_once(self):
        c = with_questie()
        c.ns.frame.OnEvent(c.ns.frame, 'PLAYER_LOGIN')
        c.ns.frame.OnEvent(c.ns.frame, 'PLAYER_LOGIN')
        self.assertEqual(len(list(c.lua.globals().questieCallbacks.values())), 1)
        c.lua.globals().questieCallbacks[1](94968, 1, 2)                            # Questie reports a change: nothing throws.


if __name__ == '__main__':
    unittest.main()
