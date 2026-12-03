"""Fit and externally evaluate a causal, four-class Apple Watch pulse model."""
import argparse
import json
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import joblib
import numpy as np
import pandas as pd
from scipy.io import loadmat
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.metrics import classification_report, cohen_kappa_score, confusion_matrix
from sklearn.model_selection import GroupShuffleSplit
from threadpoolctl import threadpool_limits

STAGES = ["wake", "light", "deep", "REM"]
SEED = 20261203


def pulse_features(pulse, epochs, sparse=False):
    """Times in seconds from recording start. Row k uses only [0, 30*(k+1))."""
    last_edge = 30 * epochs
    pulse = pulse[(pulse[:, 0] >= 0) & (pulse[:, 0] < last_edge)]
    pulse = pulse[np.isfinite(pulse).all(axis=1) & (pulse[:, 1] > 0)]
    pulse = pulse[np.argsort(pulse[:, 0], kind="stable")]
    if sparse and len(pulse):
        bins = (pulse[:, 0] // 300).astype(int)
        pulse = pulse[np.r_[True, np.diff(bins) != 0]]
    frame = pd.DataFrame(pulse, columns=["second", "bpm"])
    groups = frame.groupby((frame.second // 30).astype(int))
    bpm = groups.bpm.agg(["mean", "std", "min", "max", "count"]).reindex(range(epochs))
    features = pd.DataFrame(index=bpm.index)
    edges = 30 * (features.index.to_numpy() + 1)
    features["elapsed_min"] = edges / 60
    features["age_s"] = edges - groups.second.max().reindex(features.index).ffill()
    features["last_bpm"] = groups.bpm.last().reindex(features.index).ffill()
    features["within_epoch_sd"] = bpm["std"]
    features["within_epoch_range"] = bpm["max"] - bpm["min"]
    for width in (4, 20, 60, 180):
        window = bpm["mean"].rolling(width, min_periods=1)
        features[f"mean_{width}"] = window.mean()
        features[f"sd_{width}"] = window.std()
        features[f"count_{width}"] = bpm["count"].fillna(0).rolling(width, min_periods=1).sum()
        features[f"delta_{width}"] = features.last_bpm - features[f"mean_{width}"]
    return features


def night(data, cohort):
    if cohort == "bidsleep":
        mat = loadmat(data, squeeze_me=True)
        start = datetime.fromisoformat(str(mat["recStart"])).replace(tzinfo=ZoneInfo("America/New_York"))
        pulse = pd.read_csv(data.with_name("hr.csv"), names=["second", "bpm"], dtype=float).to_numpy()
        pulse[:, 0] -= start.timestamp()
        labels = np.asarray(mat["expert_label"]).ravel()
        subject = data.parent.parent.name
        rem = 4
    else:
        subject = data.name.split("_")[0]
        pulse_file = data.parents[1] / "heart_rate" / f"{subject}_heartrate.txt"
        pulse = np.loadtxt(pulse_file, delimiter=",", ndmin=2)
        times, labels = np.loadtxt(data, unpack=True)
        if not np.allclose(times - times[0], np.arange(len(times)) * 30):
            raise ValueError(f"Irregular label intervals in {data}")
        pulse[:, 0] -= times[0]
        rem = 5
    y = pd.Series(labels).map({0: 0, 1: 1, 2: 1, 3: 2, rem: 3})
    return subject, pulse, y


def assemble(files, cohort, sparse=False):
    nights = []
    for path in files:
        subject, pulse, y = night(path, cohort)
        features = pulse_features(pulse, len(y), sparse)
        features["subject"] = subject
        features["night"] = str(path.parent.name if cohort == "bidsleep" else subject)
        features["stage"] = y
        nights.append(features)
    return pd.concat(nights, ignore_index=True)


def usable(frame):
    return frame.loc[frame.stage.notna() & frame.age_s.le(300)]


def evaluate(model, clock, frame, columns, majority):
    rows = usable(frame)
    y = rows.stage.astype(int)
    preds = model.predict(rows[columns])
    clock_preds = clock.predict(rows[["elapsed_min"]])
    counts = confusion_matrix(y, preds, labels=range(4))
    by_person = pd.DataFrame({"subject": rows.subject, "correct": y == preds})
    totals = by_person.groupby("subject").correct.agg(["sum", "count"]).to_numpy()
    rng = np.random.default_rng(SEED)
    draws = totals[rng.integers(len(totals), size=(2000, len(totals)))].sum(axis=1)
    interval = np.quantile(draws[:, 0] / draws[:, 1], [.025, .975])
    return {
        "participants": int(frame.subject.nunique()),
        "nights": len(frame[["subject", "night"]].drop_duplicates()),
        "labeled_epochs": int(frame.stage.notna().sum()),
        "scored_epochs": len(rows),
        "accuracy": float((preds == y).mean()),
        "accuracy_95pct_subject_bootstrap": interval.tolist(),
        "always_training_majority_accuracy": float((y == majority).mean()),
        "elapsed_time_only_accuracy": float((y == clock_preds).mean()),
        "kappa": float(cohen_kappa_score(y, preds)),
        "sleep_wake_accuracy": float(((preds == 0) == (y == 0)).mean()),
        "per_class": classification_report(y, preds, labels=range(4), target_names=STAGES,
                                           output_dict=True, zero_division=0),
        "confusion_true_rows_predicted_columns": counts.tolist(),
        "deep_fraction_among_predicted_light": float(counts[2, 1] / counts[:, 1].sum()),
    }


def classifier():
    return HistGradientBoostingClassifier(max_iter=100, learning_rate=.085, max_leaf_nodes=23,
                                          min_samples_leaf=80, l2_regularization=2,
                                          early_stopping=False, random_state=SEED)


def main(root, output):
    bids = sorted((root / "bidsleep").glob("*/*/labels.mat"))
    external = sorted((root / "sleepaccel/labels").glob("*_labeled_sleep.txt"))
    if not bids or not external:
        raise ValueError("Fetch both source datasets first")
    subjects = np.array([p.parent.parent.name for p in bids])
    splitter = GroupShuffleSplit(n_splits=1, test_size=.2, random_state=SEED)
    train_idx, test_idx = next(splitter.split(bids, groups=subjects))
    train_files = [bids[i] for i in train_idx]
    test_files = [bids[i] for i in test_idx]
    train = assemble(train_files, "bidsleep")
    fit = usable(train)
    columns = list(fit.drop(columns=["subject", "night", "stage"]))
    model = classifier().fit(fit[columns], fit.stage.astype(int))
    clock = classifier().fit(fit[["elapsed_min"]], fit.stage.astype(int))
    majority = int(fit.stage.mode().iloc[0])
    output.mkdir(parents=True, exist_ok=True)
    target = output / "pulse-model.joblib"
    joblib.dump({"model": model, "features": columns, "stages": STAGES}, target, compress=3)
    frozen = joblib.load(target)["model"]
    assert np.array_equal(model.predict(fit[columns].iloc[:500]), frozen.predict(fit[columns].iloc[:500]))
    results = {"seed": SEED, "classes": STAGES, "train_subjects": sorted(set(subjects[train_idx])),
               "test_subjects": sorted(set(subjects[test_idx])), "train_nights": len(train_files),
               "train_scored_epochs": len(fit), "train_labeled_epochs": int(train.stage.notna().sum()),
               "training_majority": STAGES[majority]}
    assert not set(results["train_subjects"]).intersection(results["test_subjects"])
    # Follow-up experiment after the original sparse replay. Same held-out people.
    sparse_train = usable(assemble(train_files, "bidsleep", sparse=True))
    mixed = pd.concat([fit, sparse_train], ignore_index=True)
    augmented = classifier().fit(mixed[columns], mixed.stage.astype(int))
    augmented_path = output / "pulse-model-mixed.joblib"
    joblib.dump({"model": augmented, "features": columns, "stages": STAGES}, augmented_path, compress=3)
    frozen_mixed = joblib.load(augmented_path)["model"]
    results["extra_sparse_training_views"] = len(sparse_train)
    for cohort, files in [("bidsleep", test_files), ("sleepaccel", external)]:
        for sparse in (False, True):
            data = assemble(files, cohort, sparse)
            key = cohort + ("_sparse" if sparse else "_native")
            results[key] = evaluate(frozen, clock, data, columns, majority)
            results["mixed_" + key] = evaluate(frozen_mixed, clock, data, columns, majority)
            print(key, results[key]["accuracy"], results["mixed_" + key]["accuracy"], flush=True)
    (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    with threadpool_limits(limits=2):
        main(args.data, args.output)
