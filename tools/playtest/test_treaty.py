import json
import unittest
from types import SimpleNamespace

from lan import Room, legal, view_for


class Contracts(unittest.TestCase):
    def setUp(self):
        self.frame = {
            "public": {"tick": 200},
            "private": {
                "0": {"mail": {"rev": 3, "actions": {"accept": [4]}}, "options": {"focus": [-1]}},
                "2": {"mail": {"rev": 3, "actions": {"withdraw": [4]}}},
                "5": {"role": "test", "options": {}}
            }
        }
        self.room = Room(SimpleNamespace(flash_rounds=0))
        self.room.started = True
        self.room.frame = self.frame
        self.room.clients = {0: True, 2: True}
        self.sent = []
        self.room.engine = SimpleNamespace(write=self.sent.append)

    def test_wrong_actor_target_and_old_revision(self):
        view = self.room.view(0)
        for msg in ([200,"accept",3,3], [200,"accept",4,2], [200,"accept",4,3.0],
                    [200,"accept",4], [200,"withdraw",4,3], [200,"accept",4,3,0],
                    [201,"accept",4,3], [79,"accept",4,3], [200,"focus",4]):
            self.assertFalse(legal(view, msg), msg)
        self.assertTrue(legal(view, [200,"accept",4,3]))

    def test_bot_and_human_separation(self):
        self.assertNotIn("mail", self.room.view(5))
        self.assertNotIn("mail", self.room.view(0)["public"])
        self.assertNotIn("withdraw", json.dumps(self.room.view(0)))
        self.assertFalse(self.room.order(0, [200,"accept",4,3], "auto"))
        self.assertFalse(self.room.order(0, [200,"accept",4,3], "flash"))

    def test_disconnected_signing_and_repeat(self):
        msg = [200,"accept",4,3]
        self.room.clients.pop(2)
        self.assertFalse(self.room.order(0,msg,"client"))
        self.room.clients[2] = True
        self.assertTrue(self.room.order(0,msg,"client"))
        self.assertFalse(self.room.order(0,msg,"client"))
        self.assertEqual(len(self.sent),1)
        self.assertEqual(json.loads(self.sent[0])["rev"],3)

    def test_private_actions_are_seat_bound(self):
        mail = self.frame["private"]["0"]["mail"]
        for kind in ("contact", "poach", "switch_side", "join_switch", "pass_switch"):
            mail["actions"] = {kind: [5]}
            msg = [200, kind, 5, 3]
            self.assertTrue(legal(self.room.view(0), msg))
            self.assertFalse(legal(self.room.view(2), msg))
            self.assertFalse(legal(self.room.view(0), [200, kind, 1, 3]))
            self.assertFalse(legal(self.room.view(0), [200, kind, 5, 2]))
            self.assertFalse(self.room.order(0, msg, "auto"))

    def test_ai_peer_remains_available_without_other_player(self):
        self.room.clients.pop(2)
        self.frame["private"]["0"]["mail"]["peer"] = 3
        self.assertTrue(self.room.order(0, [200, "accept", 4, 3], "client"))

    def test_offline_replacement_requires_human_consent(self):
        self.room.clients.pop(2)
        self.frame["private"]["0"]["mail"]["actions"] = {
            "switch_side": [2, 5], "join_switch": [4]}
        self.assertFalse(self.room.order(0, [200, "switch_side", 2, 3], "client"))
        self.assertFalse(self.room.order(0, [200, "join_switch", 4, 3], "client"))
        self.assertTrue(self.room.order(0, [200, "switch_side", 5, 3], "client"))
