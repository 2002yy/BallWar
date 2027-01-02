import asyncio
import hashlib
from pathlib import Path
import secrets
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zlib
import base64

import invite
import lan


class Invitations(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        args = SimpleNamespace(folder=Path(folder.name), flash_rounds=0,
                               digest=hashlib.sha256(b"test pack").hexdigest())
        self.room = lan.Room(args)
        context, pem = await asyncio.to_thread(lan.certificate, args.folder)
        self.net = await asyncio.start_server(self.room.client, "127.0.0.1", 0,
                                               limit=1024, ssl=context)
        self.port = self.net.sockets[0].getsockname()[1]
        self.room.admission = invite.Admission("127.0.0.1", self.port, pem)
        self.code = self.room.admission.code
        self.digest = args.digest

    async def asyncTearDown(self):
        self.net.close()
        await self.net.wait_closed()

    async def test_reissue_only_before_first_connection(self):
        ticket = await invite.join(self.code, self.digest)
        self.assertTrue(self.room.reissue())
        self.assertNotIn(ticket["token"], self.room.tokens)
        new = await invite.join(self.room.admission.code, self.digest)
        self.assertNotEqual(ticket["token"], new["token"])
        self.room.joined.add(2)
        self.assertFalse(self.room.reissue())
        self.assertEqual(self.room.tokens[new["token"]], 2)

    async def test_ready_countdown_cancels_and_starts_once(self):
        from unittest.mock import Mock
        room = self.room
        room.engine = Mock()
        room.clients = {0: Mock(), 2: Mock()}
        room.ready.add(0)
        room.check_launch(5)
        self.assertIsNone(room.launch_at)
        room.ready.add(2)
        room.check_launch(6)
        self.assertEqual(room.launch_at, 9)
        room.ready.remove(0)
        room.check_launch(8)
        self.assertIsNone(room.launch_at)
        room.ready.add(0)
        room.check_launch(12)
        room.check_launch(14.99)
        self.assertFalse(room.started)
        room.check_launch(15)
        room.check_launch(16)
        room.engine.write.assert_called_once_with(lan.encode("start"))

    async def test_intentional_shutdown_and_engine_loss(self):
        from unittest.mock import Mock, patch
        for shutdown in (True, False):
            room = lan.Room(self.room.args)
            if shutdown:
                room.done.set()
            reader = asyncio.StreamReader()
            reader.feed_data(lan.encode(room.pipe_key))
            reader.feed_eof()
            with patch.object(room, "log") as log:
                await room.simulation(reader, Mock())
                if shutdown:
                    log.assert_not_called()
                else:
                    log.assert_called_once_with("lost_engine")

    async def test_rematch_restricted_to_previous_guest_after_result(self):
        ticket = await invite.join(self.code, self.digest)
        self.room.rematch_code = "new"
        self.room.started = True
        self.room.frame = {"public":{"finished":False, "tick":10}}
        self.assertEqual(await invite.rematch(ticket), "")
        self.room.frame["public"]["finished"] = True
        self.assertEqual(await invite.rematch(dict(ticket, token="unknown")), "")
        host = next(token for token,f in self.room.tokens.items() if f == 0)
        self.assertEqual(await invite.rematch(dict(ticket, token=host)), "")
        self.assertEqual(await invite.rematch(ticket), "new")
        self.room.rematch_code = ""
        self.assertEqual(await invite.rematch(ticket), "")

    async def test_single_guest_and_version_check(self):
        with self.assertRaisesRegex(ValueError, "游戏包"):
            await invite.join(self.code, "wrong version")
        ticket = await invite.join(self.code, self.digest)
        self.assertEqual(self.room.tokens[ticket["token"]], 2)
        with self.assertRaisesRegex(ValueError, "已使用"):
            await invite.join(self.code, self.digest)

    async def test_two_simultaneous_guests(self):
        results = await asyncio.gather(invite.join(self.code, self.digest),
                                       invite.join(self.code, self.digest), return_exceptions=True)
        self.assertEqual(sum(isinstance(r, dict) for r in results), 1)
        self.assertEqual(sum(isinstance(r, ValueError) for r in results), 1)

    async def test_pin_and_credential_checked_separately(self):
        _, _, pin, secret = invite.unpack(self.code)
        for fp, key, error in [(secrets.token_bytes(32), secret, "更换"),
                               (pin, secrets.token_bytes(16), "无效")]:
            data = invite.FORMAT.pack(bytes([127, 0, 0, 1]), self.port, fp, key)
            text = base64.urlsafe_b64encode(data + zlib.crc32(data).to_bytes(4, "big")).decode()
            with self.assertRaisesRegex(ValueError, error):
                await invite.join("BW4-" + text, self.digest)
            self.assertFalse(self.room.admission.claimed)

    async def test_corrupt_code_never_connects(self):
        for text in ("", "BW1-", self.code[:-1], self.code + "x", "BW1-" + self.code[4:], "BW2-" + self.code[4:]):
            with self.assertRaises(ValueError):
                invite.unpack(text)

    async def test_changed_driver_same_pack_and_old_protocol_do_not_claim(self):
        with self.assertRaisesRegex(ValueError, "版本过旧"):
            await invite.join("BW3-" + self.code[4:], self.digest)
        with patch.object(lan, "script_version", return_value="different"):
            with self.assertRaisesRegex(ValueError, "联机脚本"):
                await invite.join(self.code, self.digest)
        self.assertFalse(self.room.admission.claimed)
        ticket = await invite.join(self.code, self.digest)
        self.assertEqual(ticket["scripts"], self.room.scripts)
        self.assertEqual(ticket["protocol"], lan.PROTOCOL)

    async def test_rotation_invalidates_only_unclaimed_invitations(self):
        admission = self.room.admission
        admission.rotate()
        with self.assertRaisesRegex(ValueError, "无效"):
            await invite.join(self.code, self.digest)
        new = admission.code
        await invite.join(new, self.digest)
        admission.rotate()
        self.assertEqual(admission.code, new)
        with self.assertRaisesRegex(ValueError, "已使用"):
            await invite.join(new, self.digest)

    def test_fingerprint_tracks_external_code_and_normalizes_checkout(self):
        folder = self.room.args.folder
        for name in lan.DRIVERS:
            (folder / name).write_bytes((lan.HERE / name).read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
        self.assertEqual(lan.script_version(folder), self.room.scripts)
        for name in ("lan_mail.gd", "lan_relief.gdshader", "lan_blast.gd", "lan_blast.gdshader"):
            with self.subTest(driver=name):
                driver = folder / name
                original = driver.read_bytes()
                driver.write_bytes(b"changed")
                self.assertNotEqual(lan.script_version(folder), self.room.scripts)
                driver.write_bytes(original)
