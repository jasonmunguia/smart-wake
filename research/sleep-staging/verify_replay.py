"""Verify that replaying the first 20 minutes of a public night reproduces whole-night scores."""
import argparse
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from zipfile import ZipFile

import joblib
import numpy as np
import pandas as pd
from motion_study import records
from sequence_model import infer, load_temporal, sequences
from threadpoolctl import threadpool_limits
from train import STAGES, night


def verify(data, archive_path, models, scratch):
    seconds = 1200
    labels = data / "sleepaccel/labels/1066528_labeled_sleep.txt"
    person, pulse, _ = night(labels, "sleepaccel")
    prefix = pulse[(pulse[:, 0] >= 0) & (pulse[:, 0] < seconds)]
    np.savetxt(scratch / "pulse.csv", prefix, delimiter=",", header="seconds,bpm", comments="", fmt="%.17g")
    offset = np.loadtxt(labels, max_rows=1)[0]
    with ZipFile(archive_path) as archive:
        member = next(m for m in archive.namelist() if m.endswith(f"/{person}_acceleration.txt"))
        movement = pd.read_csv(io.BytesIO(archive.read(member)), sep=r"\s+", header=None,
                               names=["seconds", "x", "y", "z"])
    movement["seconds"] -= offset
    movement[(movement.seconds >= 0) & (movement.seconds < seconds)].to_csv(scratch / "motion.csv", index=False)
    subprocess.run([sys.executable, str(Path(__file__).with_name("predict_recording.py")),
                    str(scratch / "pulse.csv"), str(scratch / "motion.csv"), "--seconds", str(seconds),
                    "--out", str(scratch / "scores.csv"), "--models", str(models)], check=True)
    replay = pd.read_csv(scratch / "scores.csv")
    frame = records(data, "sleepaccel", [labels])
    frame = frame[frame.sampling.eq("native")].reset_index(drop=True)
    choice = json.loads((models / "motion-results.json").read_text())["selection"]["chosen"]
    if choice == "boosted_trees":
        bundle = joblib.load(models / "motion-pulse-trees.joblib")
        expected = bundle["model"].predict_proba(frame[bundle["features"]])
    else:
        net, cols, median, scale = load_temporal(models / "motion-pulse-tcn.pt")
        expected = infer(net, sequences(frame, cols, median, scale), "cpu", len(frame))
    intervals = seconds // 30
    usable = (frame.motion_coverage.ge(.8) & frame.age_s.le(300)).to_numpy()[:intervals]
    assert usable.any()
    np.testing.assert_array_equal(replay.stage.eq("unavailable"), ~usable)
    expected = expected[:intervals][usable]
    np.testing.assert_allclose(replay.loc[usable, [f"score_{s}" for s in STAGES]], expected, atol=2e-5)
    np.testing.assert_array_equal(replay.stage[usable], np.array(STAGES)[expected.argmax(axis=1)])
    print(f"Prefix predictions match the whole-night evaluation on {usable.sum()} of {intervals} intervals with usable signals.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("sleepaccel_zip", type=Path)
    parser.add_argument("--models", type=Path, default=Path(__file__).parent)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temporary, threadpool_limits(limits=3):
        verify(args.data, args.sleepaccel_zip, args.models, Path(temporary))
