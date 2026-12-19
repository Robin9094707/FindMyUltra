import tempfile
import unittest
from pathlib import Path
from server.findmy_ultra import Store, location_estimate


def samples():
    return [dict(ts=1000-i*60, lat=51+i*.00001, lon=6, accuracy=30) for i in range(4)]


class LocationTest(unittest.TestCase):
    def test_store_preserves_raw(self):
        with tempfile.TemporaryDirectory() as folder:
            store = Store(Path(folder)/"test.db")
            try:
                store.upsert_device("a", "Tag", None, None, None, "airtag")
                store.insert_reports("a", samples())
                d = store.device_public("a")
                self.assertEqual(d["last"]["lat"], 51)
                self.assertEqual(d["last"]["accuracy"], 30)
                self.assertEqual(d["estimate"]["sample_count"], 4)
                self.assertEqual(d["estimate"]["accuracy"], 20)
                self.assertEqual(d["estimate"]["ts"], 1000)
            finally:
                store.db.close()

    def test_fallback(self):
        for change in (dict(lat=52), dict(accuracy=None), dict(accuracy=0),
                       dict(accuracy=5), dict(ts=1800), dict(lon=float("nan"))):
            points = samples()
            points[0].update(change)
            self.assertIsNone(location_estimate(points))
        self.assertIsNone(location_estimate(samples()[:2]))
        self.assertIsNone(location_estimate([dict(p, ts=1000) for p in samples()]))

    def test_motion(self):
        self.assertIsNone(location_estimate([dict(p, lat=51+i*.00005)
                                             for i, p in enumerate(samples())]))

    def test_dateline(self):
        e = location_estimate([dict(p, lon=(-1)**i*179.99999) for i, p in enumerate(samples())])
        self.assertAlmostEqual(abs(e["lon"]), 180)
