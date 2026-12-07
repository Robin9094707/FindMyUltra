import argparse
import hashlib
import tempfile
import unittest
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from aiohttp.test_utils import TestClient, TestServer

from server import findmy_ultra as fmu


class ChatGPTConnectorTest(unittest.IsolatedAsyncioTestCase):
    origin = "https://tracker.example.com"
    host = {"Host": "tracker.example.com"}
    verifier = "correct-demo-pkce-verifier" * 3

    async def asyncSetUp(self):
        data = tempfile.TemporaryDirectory()
        self.addCleanup(data.cleanup)
        folder = Path(data.name)
        store = fmu.Store(folder / "demo.sqlite3")
        self.addCleanup(store.db.close)
        creds = fmu.Credentials(folder / "credentials.json")
        creds.load_or_create()
        self.password = creds.generated_password
        self.st = fmu.State(store, fmu.Hub(), argparse.Namespace(demo=True, trust_proxy=False),
                            creds, fmu.WebAuthn(creds))
        store.upsert_device("demo-item", "Test-Schlüssel", None, None, None, "airtag")
        for age in (1000, 40):
            store.insert_reports("demo-item", [{"ts": fmu.now() - age, "lat": 51.4, "lon": 6.7,
                                                "accuracy": 10, "battery": "full"}])
        apple_point = {"ts": fmu.now() - 30, "lat": 51.5, "lon": 6.8, "accuracy": 25}
        store.apple_upsert_fmip({"id": "demo-iphone", "name": "Test-iPhone", "online": apple_point})
        store.add_online_report("demo-iphone", apple_point, 0.8)
        store.add_recording("demo-iphone", "Testfahrt", "online", None)
        self.st.mcp = connector = fmu.ChatGPTConnector(self.st, self.origin)
        self.connector = connector
        self.client = TestClient(TestServer(connector.build()))
        await self.client.start_server()
        self.addAsyncCleanup(self.client.close)
        self.admin = TestClient(TestServer(fmu.build_app(self.st)))
        await self.admin.start_server()
        self.addAsyncCleanup(self.admin.close)
        self.auth = {"client_id": fmu.MCP_CLIENT, "redirect_uri": fmu.MCP_REDIRECT, "resource": connector.resource,
                     "response_type": "code", "scope": fmu.MCP_SCOPE, "state": "round-trip",
                     "code_challenge": fmu.b64u(hashlib.sha256(self.verifier.encode()).digest()),
                     "code_challenge_method": "S256"}

    async def rpc(self, method, params=None, token=None, modern=False):
        headers = dict(self.host)
        payload = dict(params or {})
        if token:
            headers["Authorization"] = f"Bearer {token}"
        if modern:
            headers.update({"Mcp-Protocol-Version": fmu.MCP_MODERN, "Mcp-Method": method})
            payload["_meta"] = {fmu.MCP_PROTOCOL_KEY: fmu.MCP_MODERN}
        async with self.client.post("/mcp", headers=headers, json={"jsonrpc": "2.0", "id": 1,
                                                                   "method": method, "params": payload}) as r:
            self.assertEqual(r.status, 200)
            return (await r.json())["result"]

    async def login_form(self, otp=None):
        async with self.client.get("/oauth/authorize", params=self.auth, headers=self.host) as r:
            self.assertEqual(r.status, 200)
            cookie = r.cookies["__Host-fmu-oauth"]
            self.assertTrue(cookie["secure"])
            self.assertTrue(cookie["httponly"])
            tx = cookie.value
        return ({**self.host, "Origin": self.origin, "Cookie": f"__Host-fmu-oauth={tx}"},
                {"transaction": tx, "decision": "allow", "username": "admin", "password": self.password,
                 "totp": otp or ""})

    async def authorize(self, otp=None):
        headers, form = await self.login_form(otp)
        async with self.client.post("/oauth/authorize", headers=headers, data=form, allow_redirects=False) as r:
            self.assertEqual(r.status, 303)
            redirect = urlparse(r.headers["Location"])
            self.assertEqual(redirect._replace(query="").geturl(), fmu.MCP_REDIRECT)
            output = parse_qs(redirect.query)
            self.assertEqual(output["iss"], [self.origin])
            self.assertEqual(output["state"], [self.auth["state"]])
            return output["code"][0]

    async def exchange(self, code, **changes):
        form = {k: self.auth[k] for k in ("client_id", "redirect_uri", "resource")}
        form.update(grant_type="authorization_code", code=code, code_verifier=self.verifier)
        async with self.client.post("/oauth/token", headers=self.host, data={**form, **changes}) as r:
            return r.status, await r.json()

    async def test_mcp_with_authorization_and_revoke(self):
        self.assertEqual((await self.rpc("initialize", {"protocolVersion": "2025-11-25"}))["protocolVersion"],
                         "2025-11-25")
        modern = await self.rpc("server/discover", modern=True)
        self.assertEqual(modern["supportedVersions"], [fmu.MCP_MODERN])
        self.assertEqual(modern["resultType"], "complete")
        self.assertEqual(len((await self.rpc("tools/list", modern=True))["tools"]), 6)
        async with self.client.get(fmu.MCP_RESOURCE_PATH, headers=self.host) as r:
            self.assertEqual((await r.json())["resource"], self.connector.resource)
        async with self.client.get("/api/health", headers=self.host) as r:
            self.assertEqual(r.status, 404)
        async with self.client.post("/mcp", headers={**self.host, "Origin": "https://other.example.com"}) as r:
            self.assertEqual(r.status, 403)
        request = {"name": "list_trackers"}
        protected = await self.rpc("tools/call", request)
        self.assertIn("mcp/www_authenticate", protected["_meta"])
        self.assertNotIn("structuredContent", protected)
        code = await self.authorize()
        self.assertEqual((await self.exchange(code, resource="https://other.example.com/mcp"))[0], 400)
        self.assertEqual((await self.exchange(code, code_verifier="f" * 70))[0], 400)
        status, grant = await self.exchange(code)
        self.assertEqual(status, 200)
        self.assertEqual((await self.exchange(code))[0], 400)
        tracks = await self.rpc("tools/call", request, grant["access_token"], modern=True)
        tracker = tracks["structuredContent"]["trackers"][0]
        self.assertEqual(tracker["name"], "Test-Schlüssel")
        self.assertEqual(tracker["last"]["accuracy_m"], 10)
        history = await self.rpc("tools/call", {"name": "get_location_history",
                                 "arguments": {"tracker_id": tracker["id"], "limit": 1}}, grant["access_token"])
        self.assertEqual(history["structuredContent"]["next_offset"], 1)
        self.assertEqual(len(history["structuredContent"]["points"]), 1)
        for tool, args in (("get_tracker_stays", {"tracker_id": tracker["id"]}),
                           ("list_tracker_alerts", {}), ("get_tracker_sync_status", {})):
            result = await self.rpc("tools/call", {"name": tool, "arguments": args}, grant["access_token"])
            self.assertIn("structuredContent", result)
        apple_history = await self.rpc("tools/call", {"name": "get_location_history",
                                       "arguments": {"tracker_id": "apple:demo-iphone"}}, grant["access_token"])
        self.assertEqual(apple_history["structuredContent"]["points"][0]["source"], "online")
        recordings = await self.rpc("tools/call", {"name": "list_device_recordings",
                                    "arguments": {"tracker_id": "apple:demo-iphone"}}, grant["access_token"])
        self.assertEqual(recordings["structuredContent"]["recordings"][0]["name"], "Testfahrt")
        self.assertIn("ui/initialize", (await self.rpc("resources/read", {"uri": fmu.MCP_WIDGET_URI}))["contents"][0]["text"])
        async with self.admin.get("/api/chatgpt", headers={"Authorization": f"Bearer {grant['access_token']}"}) as r:
            self.assertEqual(r.status, 401)
        refresh = {"grant_type": "refresh_token", "client_id": fmu.MCP_CLIENT, "refresh_token": grant["refresh_token"]}
        async with self.client.post("/oauth/token", headers=self.host, data=refresh) as r:
            self.assertEqual(r.status, 200)
            rotated = await r.json()
        async with self.client.post("/oauth/token", headers=self.host, data=refresh) as r:
            self.assertEqual(r.status, 400)
        self.assertTrue((await self.rpc("tools/call", request, grant["access_token"]))["isError"])
        async with self.admin.post("/api/auth/login", json={"username": "admin", "password": self.password}) as r:
            admin_token = (await r.json())["token"]
        admin = {"Authorization": f"Bearer {admin_token}"}
        async with self.admin.get("/api/chatgpt", headers=admin) as r:
            self.assertEqual((await r.json())["active_connections"], 1)
        async with self.admin.delete("/api/chatgpt", headers=admin) as r:
            self.assertEqual((await r.json())["active_connections"], 0)
        self.assertTrue((await self.rpc("tools/call", request, rotated["access_token"]))["isError"])

    async def test_totp_and_credentials_change(self):
        secret = "JBSWY3DPEHPK3PXP"
        self.st.creds.data["totp"] = {"enabled": True, "secret": secret}
        headers, form = await self.login_form("000")
        async with self.client.post("/oauth/authorize", headers=headers, data=form, allow_redirects=False) as r:
            self.assertEqual(r.status, 401)
        code = await self.authorize(fmu.totp_code(secret))
        status, grant = await self.exchange(code)
        self.assertEqual(status, 200)
        self.st.creds.set_password("an-updated-demo-password")
        result = await self.rpc("tools/call", {"name": "list_trackers"}, grant["access_token"])
        self.assertTrue(result["isError"])


if __name__ == "__main__":
    unittest.main()
