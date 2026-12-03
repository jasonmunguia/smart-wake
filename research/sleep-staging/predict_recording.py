"""Replay an unlabeled recording using saved research weights. Both CSVs use the same time origin."""
import argparse
import json
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
import torch
from motion_features import motion_features
from sequence_model import load_temporal, sequence_input
from threadpoolctl import threadpool_limits
from train import STAGES, pulse_features


def predict(pulse, motion, epochs, folder):
    if epochs < 1:
        raise ValueError("At least one completed 30-second interval is required")
    frame = pd.concat([pulse_features(pulse, epochs), motion_features(motion, epochs)], axis=1)
    choice = json.loads((folder/"motion-results.json").read_text())["selection"]["chosen"]
    if choice == "temporal_network":
        net, cols, median, scale = load_temporal(folder/"motion-pulse-tcn.pt")
        x = sequence_input(frame, cols, median, scale)
        with torch.inference_mode():
            probs = net(x[None]).softmax(dim=1)[0].T.numpy()
    elif choice == "boosted_trees":
        bundle = joblib.load(folder/"motion-pulse-trees.joblib")
        probs = bundle["model"].predict_proba(frame[bundle["features"]])
    else:
        raise ValueError(f"Unknown model family: {choice}")
    usable = frame.age_s.le(300) & frame.motion_coverage.ge(.8)
    scores = pd.DataFrame(probs, columns=[f"score_{stage}" for stage in STAGES])
    scores.loc[~usable, :] = np.nan
    result = pd.DataFrame({"end_second": 30*(np.arange(epochs)+1),
                           "stage": np.where(usable, np.array(STAGES)[probs.argmax(axis=1)], "unavailable"),
                           "motion_coverage": frame.motion_coverage, "pulse_age_seconds": frame.age_s})
    return pd.concat([result, scores], axis=1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pulse_csv", type=Path, help="Header: seconds,bpm")
    parser.add_argument("motion_csv", type=Path, help="Header: seconds,x,y,z; acceleration in g")
    parser.add_argument("--seconds", type=float, required=True, help="Elapsed time from shared recording start")
    parser.add_argument("--models", type=Path, default=Path(__file__).parent)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    pulse = pd.read_csv(args.pulse_csv)[["seconds", "bpm"]].to_numpy(dtype=float)
    motion = pd.read_csv(args.motion_csv)[["seconds", "x", "y", "z"]].to_numpy(dtype=float)
    with threadpool_limits(limits=3):
        predict(pulse, motion, int(args.seconds // 30), args.models).to_csv(args.out, index=False)
