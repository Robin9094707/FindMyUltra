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
