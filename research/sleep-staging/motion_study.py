"""Shared subject splits, matched evaluation and archive-backed features."""
import json
from pathlib import Path

import numpy as np
import pandas as pd
from scipy.io import loadmat
from sklearn.metrics import confusion_matrix, f1_score
from train import SEED, STAGES, night, pulse_features

META = {"subject", "record", "sampling", "stage", "stage5"}
WATCH_MOTION = ["accel_spread", "step_mean", "step_p90", "moving_fraction", "orientation_change"]


def records(root, cohort, paths=None):
    if paths is None:
        pattern = "bidsleep/*/*/labels.mat" if cohort == "bidsleep" else "sleepaccel/labels/*_labeled_sleep.txt"
        paths = sorted(root.glob(pattern))
    chunks = []
    for path in paths:
        person, pulse, labels = night(path, cohort)
        if cohort == "bidsleep":
            fine = pd.Series(loadmat(path, squeeze_me=True)["expert_label"].ravel())
            fine = fine.where(fine.isin(range(5)))
        else:
            raw = pd.Series(np.loadtxt(path, usecols=1))
            fine = raw.map({0: 0, 1: 1, 2: 2, 3: 3, 5: 4})
        collapsed = fine.map({0: 0, 1: 1, 2: 1, 3: 2, 4: 3})
        if not np.array_equal(collapsed.to_numpy(), labels.to_numpy(), equal_nan=True):
            raise ValueError(f"Inconsistent label encoding: {path}")
        folder = path.parent if cohort == "bidsleep" else root / cohort / "motion-features" / person
        with np.load(folder / "motion-features.npz") as cached:
            motion = pd.DataFrame(cached["features"], columns=cached["columns"].tolist())
        if len(motion) != len(labels):
            raise ValueError(f"Label and motion feature lengths differ: {path}")
        for sparse in (False, True):
            bpm = pulse_features(pulse, len(labels), sparse)
            frame = pd.concat([bpm, motion], axis=1)
            frame["record"] = f"{person}/{path.parent.name}"
            frame["subject"] = person
            frame["stage"] = labels
            frame["stage5"] = fine
            frame["sampling"] = "sparse" if sparse else "native"
            chunks.append(frame)
    return pd.concat(chunks, ignore_index=True)


def eligible(frame):
    return frame.stage.notna() & frame.motion_coverage.ge(.8) & frame.age_s.le(300)


def measures(y, prediction):
    matrix = confusion_matrix(y, prediction, labels=range(len(STAGES)))
    light = int(matrix[:, 1].sum())
    return {"scored": len(y), "correct": int(matrix.trace()), "accuracy": float(matrix.trace()/len(y)),
            "macro_f1": float(f1_score(y, prediction, labels=range(4), average="macro", zero_division=0)),
            "confusion_true_rows": matrix.tolist(), "predicted_light": light,
            "precision_light": float(matrix[1, 1]/light) if light else None,
            "deep_among_light": float(matrix[2, 1]/light) if light else None}


def paired_change(truth, new, baseline, subjects):
    delta = (new == truth).astype(int) - (baseline == truth).astype(int)
    grouped = pd.DataFrame({"subject": subjects, "delta": delta}).groupby("subject").delta.agg(["sum", "count"])
    totals = grouped.to_numpy()
    which = np.random.default_rng(SEED).integers(len(totals), size=(2000, len(totals)))
    draws = totals[which].sum(axis=1)
    gains = totals[:, 0]/totals[:, 1]
    return {"gain": float(delta.mean()), "bootstrap_95": np.quantile(draws[:, 0]/draws[:, 1], [.025,.975]).tolist(),
            "median_person_gain": float(np.median(gains)), "people_improved": int((gains > 0).sum()),
            "people_tied": int((gains == 0).sum()), "people_worse": int((gains < 0).sum())}


def initial_split():
    result = json.loads(Path(__file__).with_name("results.json").read_text())
    return set(result["train_subjects"]), set(result["test_subjects"])
