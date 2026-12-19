import argparse
import tempfile
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch
from aiohttp.test_utils import TestClient, TestServer
from server import findmy_ultra as fmu


class DashboardTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "demo.sqlite3"
        self.store = store = fmu.Store(self.path)
        self.addCleanup(store.db.close)
        creds = fmu.Credentials(Path(tmp.name) / "credentials.json")
        creds.load_or_create()
        self.st = fmu.State(store, fmu.Hub(), argparse.Namespace(demo=True, trust_proxy=False),
                            creds, fmu.WebAuthn(creds))
        self.st.alerts = fmu.Alerts(self.st)
        self.st.notifier = AsyncMock()
        store.upsert_device("tag", "Tag", None, None, None, "airtag")
        store.insert_reports("tag", [{"lat": 51, "lon": 6, "ts": 900, "accuracy": 10}])
        store.add_session("test", "Local", "127.0.0.1", "app")
        self.h = {"Authorization": "Bearer test"}
        self.client = TestClient(TestServer(fmu.build_app(self.st)))
        await self.client.start_server()
        self.addAsyncCleanup(self.client.close)

    async def test_dashboard(self):
        url = "/api/dashboard"
        self.assertEqual((await self.client.get(url)).status, 401)
        body = await (await self.client.get(url, headers=self.h)).json()
        body.update(pins=["item:tag", "item:tag"], folders=[
            {"id": "a", "name": " Tasche ", "members": ["apple:phone", "item:tag"]}])
        result = await (await self.client.put(url, headers=self.h, json=body)).json()
        self.assertEqual(result["pins"], ["item:tag"])
        self.assertEqual(result["folders"][0]["name"], "Tasche")
        self.assertEqual((await self.client.put(url, headers=self.h, json=body)).status, 409)
        other = fmu.Store(self.path)
        self.addCleanup(other.db.close)
        self.assertEqual(other.kv_get("dashboard"), result)
        result["folders"] *= 2
        self.assertEqual((await self.client.put(url, headers=self.h, json=result)).status, 400)

    async def arm(self, minutes):
        with patch.object(fmu, "now", return_value=1000):
            response = await self.client.patch("/api/devices/tag", headers=self.h,
                json={"alerts": {"guard": {"enabled": True, "persistent": True, "repeat_minutes": minutes}}})
            self.assertEqual(response.status, 200)

    async def test_guard(self):
        await self.arm(1)
        send = self.st.notifier.notify
        async def point(t, ts, lat=52, reminder=False):
            with patch.object(fmu, "now", return_value=t):
                await self.st.alerts.check_guard("tag", dict(ts=ts, lat=lat, lon=6), reminder)
        await point(1001, 999)
        send.assert_not_awaited()
        await point(1002, 1002)
        await point(1020, 1002, reminder=True)
        self.assertEqual(send.await_count, 1)
        await point(1063, 1002, reminder=True)
        self.assertEqual(send.await_count, 2)
        await point(1064, 1064, lat=51)
        await point(1200, 1002, reminder=True)
        self.assertEqual(send.await_count, 2)
        await point(1201, 1201)
        self.assertEqual(send.await_count, 3)
        await self.client.patch("/api/devices/tag", headers=self.h, json={"alerts":{"guard":{"enabled":False}}})
        await point(1400, 1400, reminder=True)
        self.assertEqual(send.await_count, 3)

    async def test_single_and_preview(self):
        await self.arm(0)
        for t in (1010, 1500):
            await self.st.alerts.check_guard("tag", dict(ts=t, lat=52, lon=6), False)
        self.st.notifier.notify.assert_awaited_once()
        self.st.notifier.send_bark.return_value = (True, None)
        url = "/api/devices/tag/guard-test"
        self.assertEqual((await self.client.post(url, json={})).status, 401)
        r = await self.client.post(url, headers=self.h, json={"level":"critical", "repeat_sound":False})
        self.assertTrue((await r.json())["ok"])
        self.assertFalse(self.st.notifier.send_bark.await_args.kwargs["repeat_sound"])
        self.assertTrue(self.store.device_row("tag")["alerts"]["guard"]["enabled"])
