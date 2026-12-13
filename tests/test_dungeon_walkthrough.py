"""Every listed dungeon must remain walkable for both factions in the host simulation."""
import contextlib
import io
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
import dungeon_walkthrough as walkthrough


class EveryDungeonWalkTests(unittest.TestCase):
    def audit(self, faction):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            dead_ends = walkthrough.main(faction)
        self.assertIn(faction + ' dungeons with a dead end:', output.getvalue())
        return dead_ends, output.getvalue()

    def test_horde_dungeon_walk_has_no_dead_ends(self):
        dead, report = self.audit('Horde')
        self.assertEqual(dead, 0, report)

    def test_alliance_dungeon_walk_has_no_dead_ends(self):
        dead, report = self.audit('Alliance')
        self.assertEqual(dead, 0, report)


if __name__ == '__main__':
    unittest.main()
