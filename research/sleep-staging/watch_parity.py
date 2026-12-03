"""Generate synthetic wrist and pulse examples scored by the fitted scikit-learn forests."""
import json

import numpy as np
import pandas as pd
from motion_features import motion_features
from motion_study import WATCH_MOTION
from train import pulse_features
from watch_candidate import HISTORY_METRICS, WATCH_PULSE


def make_fixture(models, target):
    rows = []
    for k in range(8):
        i = np.arange(300)
        sample = np.column_stack([(i+.25)/10, (.01+k*.012)*np.sin(i*.027),
                                  .038*np.cos(i*.05), -.96+.001*np.sin(i*.6)])
        sample = sample[(i+k) % 13 != 0]
        movement = motion_features(sample, 1).iloc[0][WATCH_MOTION].to_dict()
        end = 5400.
        ages = np.array([0., 5.+k, 27., 30., 600., 1071., 1830., 5399., 5600.])
        if k % 3 == 0:
            ages = ages[ages > 300]
        pulse = np.column_stack([end-ages, 43.+k*4+np.arange(len(ages))*3])
        features = pulse_features(pulse, 180).iloc[-1][WATCH_PULSE]
        fresh = bool(features.age_s <= 300)
        values = dict(movement)
        for width in (4, 20):
            for name in HISTORY_METRICS:
                values[f"window_{name}_{width}"] = movement[name]
        if fresh:
            values.update(features.dropna().to_dict())
        model = models[0 if fresh else 1]
        fields = model.feature_names_in_.tolist()
        prob = model.predict_proba(pd.DataFrame([values]).reindex(columns=fields))[0]
        rows.append({"scenario": k, "pulse_ages_bpm": np.column_stack([ages, pulse[:, 1]]).tolist(),
                     "values": values, "probabilities": prob.tolist()})
    target.write_text(json.dumps(rows, indent=2, allow_nan=False)+"\n")
