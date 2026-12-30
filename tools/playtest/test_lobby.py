import json
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import IsolatedAsyncioTestCase
from unittest.mock import Mock, patch

import lan
import lobby


class LobbyState(IsolatedAsyncioTestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        with patch.object(lobby, "addresses", return_value=["127.0.0.1"]):
            self.app = lobby.Lobby(SimpleNamespace(folder=self.root))
        self.app.game = SimpleNamespace(folder=self.root, action="room", bind="127.0.0.1")
        self.app.local = self.root
        self.app.window = Mock()
        self.app.window.poll.return_value = None

    async def check_state(self, connection, page, text):
        (self.root / "connection").write_text(connection, encoding="utf-8")
        await self.app.update()
        state = json.loads((self.root / "state.json").read_bytes())
        self.assertEqual(state["version"], lan.VERSION)
        self.assertEqual(state["page"], page)
        self.assertIn(text, state["message"])
        self.assertFalse(state["code"])

    async def test_guest_connection_states(self):
        for value, text in (("waiting", "就位"), ("live", "进行中"), ("alone", "另一席离线"),
                            ("offline", "重连"), ("timeout", "无回应")):
            await self.check_state(value, "playing", text)
        self.app.window.poll.return_value = 0
        await self.check_state("timeout", "resume", "重新进入")
        await self.check_state("closed", "closed", "关闭房间")
        await self.check_state("incompatible", "closed", "版本不一致")

    async def test_finish_after_window_exit_and_reset(self):
        self.app.window.poll.return_value = 0
        receipt = dict(name="糖方", outcome="胜利", result="叛军获胜", other="private")
        (self.root / "settlement.json").write_bytes(lan.encode(receipt))
        await self.check_state("finished", "finished", "糖方 · 胜利")
        self.assertNotIn("private", str(self.app.status))
        await self.app.command({"action":"leave"})
        self.assertEqual(self.app.status["page"], "home")
        self.assertIsNone(self.app.game)

    async def test_wait_for_replay_until_listener_ends(self):
        self.app.window.poll.return_value = 0
        self.app.ticket = self.root / "ticket"
        self.app.host = SimpleNamespace(frame={"public":{"finished":True,"result":"王廷获胜"}},
                                        joined={0,2}, admission=SimpleNamespace(claimed=True))
        self.app.job = Mock()
        self.app.job.done.return_value = False
        await self.check_state("live", "resume", "结算")
        self.app.job.done.return_value = True
        await self.check_state("live", "finished", "王廷获胜")
