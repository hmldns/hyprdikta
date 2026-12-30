"""Check CPU units, simultaneous peaks, and interrupted measurements."""

import os
import runpy
import unittest
from pathlib import Path

summarize = runpy.run_path(
    str(Path(__file__).resolve().parents[1] / "scripts/benchmark")
)["summarize"]


def row(t, engine_mib, widget_mib):
    def unit(cpu_us, mib):
        return {
            "cpu": cpu_us,
            "user": cpu_us * 0.75,
            "system": cpu_us * 0.25,
            "epoch": 1,
            "pss": mib,
            "charged": mib + 10,
        }

    return (
        t,
        t * 100,
        t * 60,
        {
            "engine": unit(t * 500000, engine_mib),
            "widget": unit(t * 100000, widget_mib),
        },
    )


class Benchmark(unittest.TestCase):
    def test_whole_app(self):
        result = summarize([row(0, 60, 10), row(1, 30, 50), row(2, 25, 45)])
        self.assertEqual(result["host_busy_pct"], 40)
        app = result["app"]
        self.assertEqual(app["core_pct"], 60)
        self.assertEqual(
            app["capacity_pct"], round(60 / os.sysconf("SC_NPROCESSORS_ONLN"), 3)
        )
        self.assertEqual((app["user_s"], app["system_s"]), (0.9, 0.3))
        # Sum the services at each instant before finding the peak.
        self.assertEqual(app["peak_pss_mib"], 80)
        self.assertEqual(app["pss_mib"], 70)
        self.assertEqual(app["charged_mib"], 90)

    def test_discontinuity(self):
        for field in ("epoch", "cpu"):
            rows = [row(1, 40, 20), row(2, 50, 20)]
            rows[-1][3]["widget"][field] = 0
            with self.assertRaises(RuntimeError):
                summarize(rows)


if __name__ == "__main__":
    unittest.main()
