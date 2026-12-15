"""Mount Hyjal's outdoor guide uses the shipped quest package on both factions."""
import unittest

from test_leveling_path import scene
from test_routes import guide


HYJAL = 2482
SUMMIT = {93314, 99600, 99602}


def hyjal_character(faction):
    # At level 60 the Summit quests are in range and must still stay out.
    client = scene(60, faction=faction, map_id=HYJAL, zone='Mount Hyjal', path=False)
    if faction == 'Alliance':
        # The shared scene defaults to a Troll, even for an Alliance character.
        client.lua.execute('function UnitRace() return "Human", "Human", 1 end')
        client.ns.ReadProfile()
    return client


def plan(client, quests):
    route = guide(client, quests)
    route.fixedRoute = True
    client.ns.GenerateFixedGuide(route, False)
    return list(route.fixedPlan.values())


class MountHyjalGuideTests(unittest.TestCase):
    def test_map_lookup_includes_elderwild_and_the_right_final_death_variant(self):
        for faction, local, other in (
            ('Alliance', {92591, 96674}, {92592, 96622}),
            ('Horde', {92592, 96622}, {92591, 96674}),
        ):
            with self.subTest(faction=faction):
                client = hyjal_character(faction)
                zone = client.ns.ZoneGuideForMap(HYJAL)
                self.assertIsNotNone(zone)
                self.assertEqual((zone.mode, zone.zone, zone.homeMapID), ('zone', 'Mount Hyjal', HYJAL))
                ids = {record.id for record in zone.records.values()}
                self.assertEqual((local | {97009, 97010}) - ids, set())
                self.assertEqual((other | SUMMIT | {92521}) & ids, set())

    def test_maerions_misery_uses_its_own_pickup_target_and_return(self):
        client = hyjal_character('Horde')
        quest = client.ns.CatalogueQuest(97009)
        self.assertIn('WowTogether_QuestData', client.data_addons_loaded)
        self.assertEqual((quest.title, quest.areaID, quest.mapID), ("Maerion's Misery", 616, HYJAL))
        self.assertEqual((quest.level, quest.minLevel), (59, 56))
        for point in (quest.starts[1], quest.ends[1]):
            self.assertEqual((point.mapID, point.entityID), (HYJAL, 267097))
            self.assertAlmostEqual(point.x, .632)
            self.assertAlmostEqual(point.y, .258)
        target = quest.objectives[1]
        self.assertEqual((target.mapID, target.entityID), (HYJAL, 249230))
        self.assertEqual((target.itemID, target.quantity), (276100, 12))

    def test_blind_vengeance_unlocks_after_the_hand_in(self):
        client = hyjal_character('Horde')
        ns = client.ns
        # Supply the IDs in reverse to exercise the planner's ordering.
        steps = plan(client, (97010, 97009))
        stages = [(step.id, step.kind, step.mapID) for step in steps]
        self.assertEqual(stages, [(quest, kind, HYJAL) for quest in (97009, 97010) for kind in 'aqt'])
        event = steps[4]
        self.assertAlmostEqual(event.x, .5332)
        self.assertAlmostEqual(event.y, .3344)
        self.assertEqual((event.action, event.useItemName), ('use', 'Explosive Runeshard'))
        ns.active[97009] = "Maerion's Misery"
        ns.readyToTurnIn[97009] = True
        self.assertFalse(ns.CataloguePrerequisitesAllowed(97010, ns.self)[0])
        client.lua.globals().finished[97009] = True
        self.assertTrue(ns.CataloguePrerequisitesAllowed(97010, ns.self))

    def test_either_praise_variant_can_unlock_ends_meet(self):
        for faction, praise in (('Alliance', 93551), ('Horde', 92102)):
            with self.subTest(faction=faction):
                client = hyjal_character(faction)
                ns = client.ns
                self.assertCountEqual(ns.CatalogueQuest(93567).prerequisiteAny.values(), (92102, 93551))
                self.assertFalse(ns.CataloguePrerequisitesAllowed(93567, ns.self)[0])
                client.lua.globals().finished[praise] = True
                self.assertTrue(ns.CataloguePrerequisitesAllowed(93567, ns.self))

    def test_last_wishes_starts_with_the_reward_from_soldiers_solace(self):
        ns = hyjal_character('Horde').ns
        last_wishes = ns.CatalogueQuest(96561)
        self.assertEqual(last_wishes.previousQuest, 96558)
        reward = ns.CatalogueQuest(96558).ends[1]
        pickup = last_wishes.starts[1]
        self.assertEqual((pickup.action, pickup.itemID), ('start-item', 274800))
        self.assertEqual((pickup.mapID, pickup.entityID), (HYJAL, 613848))
        self.assertEqual((pickup.x, pickup.y), (reward.x, reward.y))
        self.assertEqual(last_wishes.ends[1].entityID, 654150)

    def test_elderwild_interactions_use_the_actors_once_without_extra_credit_npcs(self):
        for faction, quest, actors in (
            ('Alliance', 96674, [(265962, 6)]),                 # Capture the escaped sheep.
            ('Horde', 96622, [(265862, 1), (265895, 1)]),      # Deliver to Enho and Maruke.
        ):
            with self.subTest(quest=quest):
                client = hyjal_character(faction)
                steps = [s for s in plan(client, (quest,)) if s.kind == 'q']
                self.assertCountEqual([(s.entityID, s.quantity) for s in steps], actors)
                for step in steps:
                    self.assertEqual((step.mapID, step.action), (HYJAL, 'interact'))
                    self.assertFalse(step.unknownLocation)

    def test_conversations_keep_their_actions_on_the_map(self):
        client = hyjal_character('Alliance')
        steps = [s for s in plan(client, (90750, 91697)) if s.kind == 'q']
        self.assertCountEqual([client.ns.GuideStepAction(s) for s in steps],
                              ['Speak to Peasant', 'Speak to Elder Mistpaw', 'Speak to Elder Pinespeaker'])

    def test_loot_the_bait_before_using_it_and_looting_the_heart(self):
        client = hyjal_character('Horde')
        actions = [client.ns.GuideStepAction(s) for s in plan(client, [93444])
                   if s.id == 93444 and s.kind == 'q']
        self.assertEqual(actions, ['Loot Tender Nightsaber Haunch',
                                   'Use Tender Nightsaber Haunch at the northern ridge of the summit',
                                   'Loot Venom-dripping Heart'])

    def test_water_and_tower_objectives_use_the_provided_items_at_the_event(self):
        client = hyjal_character('Horde')
        for ident, expected in ((95273, 'Use Barkskin Purification Tonic at the bottom of Deadwood Den'),
                                (97010, 'Use Explosive Runeshard at the top of the Horde Mage Tower')):
            actions = [client.ns.GuideStepAction(s) for s in plan(client, [ident])
                       if s.id == ident and s.kind == 'q']
            self.assertEqual(actions, [expected])
