import unittest
from unittest.mock import patch

import numpy as np
import pandas as pd
from motion_features import motion_features
from pulse_outage import earlier_deadlines
from watch_candidate import HISTORY_METRICS, replay, window_features


class MotionTests(unittest.TestCase):
    def test_earlier_deadlines_compare_complete_windows_on_the_same_nights(self):
        frame = pd.DataFrame({"record": ["long"] * 220 + ["short"] * 219,
                              "epoch": list(range(220)) + list(range(219))})
        def selected(window, _):
            self.assertEqual(window.record.unique().tolist(), ["long"])
            self.assertEqual(len(window), 40)
            return [window.epoch.iloc[0], window.epoch.iloc[-1]]
        with patch("pulse_outage.watch_evaluation", side_effect=selected):
            result = earlier_deadlines(frame, None)
        self.assertEqual((result["matched_nights"], result["available_nights"]), (1, 2))
        self.assertEqual(result["minutes_before_lab_end"],
                         {"0": [180, 219], "30": [120, 159], "60": [60, 99], "90": [0, 39]})

    def setUp(self):
        t = np.arange(1200) / 10
        self.samples = np.column_stack([t, .01*np.sin(t), .03*np.cos(t), np.ones_like(t)])

    def test_prefix_and_exclusive_edges(self):
        prefix = motion_features(self.samples[:600], 2)
        longer = motion_features(self.samples, 4)
        pd.testing.assert_frame_equal(prefix, longer.iloc[:2])
        self.assertTrue((prefix.motion_coverage == 1).all())

    def test_rotation_and_missing_stream(self):
        turn = self.samples.copy()
        turn[:, 1], turn[:, 2] = -self.samples[:, 2], self.samples[:, 1]
        np.testing.assert_allclose(motion_features(turn, 4), motion_features(self.samples, 4), atol=1e-10)
        empty = motion_features(self.samples[:0], 4)
        self.assertTrue(empty.accel_spread.isna().all())
        self.assertTrue((empty.motion_coverage == 0).all())

    def test_watch_history_resets_and_excludes_future(self):
        frame = pd.DataFrame({name: np.arange(45, dtype=float) for name in HISTORY_METRICS})
        frame["sampling"], frame["record"] = "native", "record"
        frame.loc[38, "step_mean"] = np.nan
        result = window_features(frame)
        self.assertEqual(result.loc[39, "window_step_mean_4"], (36+37+39)/3)
        self.assertEqual(result.loc[40, "window_step_mean_20"], 40.)
        prefix = window_features(frame.iloc[:12])
        pd.testing.assert_frame_equal(prefix, result.iloc[:12])

    def test_replay_uses_only_scores_and_breaks_at_gaps(self):
        frame = pd.DataFrame({"record": ["a"]*6 + ["b"]*4, "light_score":
                              [.9, np.nan, .9, .9, .95, .9, .1, .2, .9, .9],
                              "stage": [1, 1, 2, np.nan, 1, 1, 2, 2, 3, 3]})
        result = replay(frame)
        self.assertEqual(result["early_calls"], 1)
        self.assertEqual(result["stage_at_first_call"], {"unknown": 1})
        self.assertEqual(result["median_minutes_early_when_called"], 1.)
        self.assertEqual(result["stage_at_deadline_all_nights"], {"light": 1, "REM": 1})

    def test_missing_samples_are_not_stillness(self):
        sparse = motion_features(self.samples[::2], 4)
        self.assertTrue(sparse.step_mean.isna().all())
        self.assertTrue((sparse.motion_coverage == .5).all())


if __name__ == "__main__":
    unittest.main()
