import logging
import unittest
from server import findmy_ultra as fmu


class SummaryTest(unittest.TestCase):
    def counts(self, total, text):
        compile(fmu.KEYCHAIN_HELPER, "helper", "exec")
        code = fmu.KEYCHAIN_HELPER.split("class SummaryCounts", 1)[1].split("async def main", 1)[0]
        scope = {"logging": logging}
        exec("class SummaryCounts" + code, scope)
        handler = scope["SummaryCounts"]()
        log = logging.Logger("exporter.icloud")
        log.addHandler(handler)
        log.info("%d record(s) in the zone did not decrypt: %s", total, text)
        return handler.buckets

    def test_counts_only(self):
        self.assertEqual(self.counts(239, "no key held x38, would not decrypt x1, other-type x200"),
                         {"missing": 38, "failed": 1, "other": 200})

    def test_no_guessing(self):
        self.assertEqual(self.counts(100, "no key held x1"), {})
        self.assertEqual(self.counts(3, "malformed"), {})


class LongHistoryTest(unittest.TestCase):
    def test_long_visit(self):
        points = [dict(id=i, ts=i, lat=51+(i%3)*.00001, lon=6, accuracy=10) for i in range(50000)]
        summary = fmu.compute_stays(points, {}, now_ts=50001)
        self.assertEqual(len(summary["stays"]), 1)
        self.assertEqual(summary["stays"][0]["points"], len(points))
        self.assertAlmostEqual(summary["stays"][0]["lat"], 51.00001)

    def test_return_and_outlier(self):
        points = [dict(id=i, ts=i*600, lat=51+(1 if 12 <= i < 24 or i == 3 else 0), lon=6,
                       accuracy=10) for i in range(36)]
        summary = fmu.compute_stays(points, {}, now_ts=22000)
        self.assertEqual(len(summary["stays"]), 3)
        self.assertEqual(len(summary["places"]), 2)
        self.assertEqual(summary["stays"][0]["outliers"], 1)
        self.assertEqual(summary["places"][0]["visits"], 2)
