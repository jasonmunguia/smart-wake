"""Regression tests for label-time alignment and missing-data handling."""
import unittest

import numpy as np
import pandas as pd
from train import pulse_features


class FeatureTests(unittest.TestCase):
    def test_future_and_boundary_samples_cannot_change_earlier_feature(self):
        prefix = np.array([[2., 55.], [29., 58.]])
        future = np.array([[30., 130.], [59., 120.], [62., 140.]])
        early = pulse_features(prefix, 1)
        longer = pulse_features(np.vstack([prefix, future]), 3)
        pd.testing.assert_frame_equal(early, longer.iloc[:1])
        self.assertEqual(longer.iloc[1].last_bpm, 120)

    def test_missing_or_old_pulse_cannot_qualify(self):
        pulse = np.array([[-1., 99.], [40., 52.], [45., np.nan]])
        features = pulse_features(pulse, 13)
        self.assertTrue(np.isnan(features.iloc[0].age_s))
        self.assertEqual(features.iloc[1].age_s, 20.)
        self.assertGreater(features.iloc[-1].age_s, 300.)

    def test_sparse_replay_keeps_only_first_in_occupied_block(self):
        pulse = np.array([[301., 70.], [15., 50.], [20., 90.]])
        features = pulse_features(pulse, 11, sparse=True)
        self.assertEqual(features.iloc[9].last_bpm, 50.)
        self.assertEqual(features.iloc[10].last_bpm, 70.)
        self.assertEqual(features.iloc[10].count_20, 2.)


if __name__ == "__main__":
    unittest.main()
