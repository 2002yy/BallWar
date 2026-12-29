"""One guest admission per room. The invitation pins the host certificate."""
import asyncio
import base64
import hashlib
import hmac
import ipaddress
import secrets
import ssl
import struct
import zlib

import lan

FORMAT = struct.Struct("!4sH32s16s")


class Admission:
    def __init__(self, host, port, pem):
        self.secret = secrets.token_bytes(16)
        self.claimed = False
        fp = hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).digest()
        payload = FORMAT.pack(ipaddress.IPv4Address(lan.address(host)).packed, port, fp, self.secret)
        self.code = "BW2-" + base64.urlsafe_b64encode(payload + zlib.crc32(payload).to_bytes(4, "big")).decode()

    def redeem(self, request, digest, token):
        if self.claimed or not isinstance(request, list) or len(request) != 3:
            return {"error": "邀请码已使用或无效"}
        if not isinstance(request[1], str) or not hmac.compare_digest(request[1].encode(), self.secret.hex().encode()):
            return {"error": "邀请码无效"}
        if request[2] != digest:
            return {"error": "双方游戏包不同，请使用同一版本"}
        self.claimed = True
        return {"token": token}


def unpack(code):
    try:
        text = code.strip()
        if not text.startswith("BW2-") or len(text) > 100:
            raise ValueError
        raw = base64.b64decode(text[4:], altchars=b"-_", validate=True)
        payload = raw[:-4]
        if len(payload) != FORMAT.size or zlib.crc32(payload) != int.from_bytes(raw[-4:], "big"):
            raise ValueError
        host, port, fp, key = FORMAT.unpack(payload)
        if port < 1024:
            raise ValueError
        return lan.address(ipaddress.IPv4Address(host)), port, fp, key
    except (ValueError, TypeError):
        raise ValueError("请粘贴完整的 BW2 邀请码") from None


async def join(code, digest):
    host, port, pin, key = unpack(code)
    # The discovery handshake contains no credential. Verify its exact certificate
    # before sending the invitation over a separate authenticated connection.
    async with asyncio.timeout(9):
        pem = await asyncio.to_thread(ssl.get_server_certificate, (host, port), timeout=4)
        if not hmac.compare_digest(hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).digest(), pin):
            raise ValueError("房间已更换，请重新获取邀请码")
        context = ssl.create_default_context(cadata=pem)
        reader, writer = await asyncio.open_connection(host, port, ssl=context,
            server_hostname="room.ballwar.test", limit=1024)
        try:
            writer.write(lan.encode(["redeem-2", key.hex(), digest]))
            await writer.drain()
            response = await lan.packet(reader)
        finally:
            writer.close()
        if "error" in response:
            raise ValueError(response["error"])
        return dict(host=host, port=port, token=response["token"], certificate=pem,
                    protocol=lan.PROTOCOL, pack=digest)
