"""Audit label agreement and repeat the mixed-rate fit without unequal label streams."""
import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from scipy.io import loadmat
from sklearn.model_selection import KFold
from threadpoolctl import threadpool_limits
from train import SEED, STAGES, assemble, classifier, night, usable


def inspect_labels(paths):
    joint = np.zeros((5, 5), dtype=np.int64)
    unequal = []
    pulse_hashes = set()
    for path in paths:
        mat = loadmat(path, squeeze_me=True)
        expert = mat["expert_label"].ravel()
        headband = mat["dreem_label"].ravel()
        subject, pulse, labels = night(path, "bidsleep")
        valid = np.isfinite(pulse).all(axis=1) & (pulse[:, 1] > 0)
        within = (pulse[:, 0] >= 0) & (pulse[:, 0] < 30 * len(labels))
        if not np.any(valid & within):
            raise ValueError(f"No overlapping pulse observations: {path}")
        digest = hashlib.sha256(path.with_name("hr.csv").read_bytes()).hexdigest()
        if digest in pulse_hashes:
            raise ValueError(f"Identical pulse file in multiple nights: {path}")
        pulse_hashes.add(digest)
        if len(expert) != len(headband):
            unequal.append({"participant": subject, "night": path.parent.name,
                            "expert_intervals": len(expert), "headband_intervals": len(headband)})
            continue
        valid_labels = np.isin(expert, range(5)) & np.isin(headband, range(5))
        np.add.at(joint, (expert[valid_labels], headband[valid_labels]), 1)
    agreed_four = joint.trace() + joint[1, 2] + joint[2, 1]
    return {"unequal_label_streams": unequal, "paired_nights": len(paths) - len(unequal),
            "paired_intervals": int(joint.sum()), "five_class_agreement": joint.trace() / joint.sum(),
            "four_class_agreement": agreed_four / joint.sum()}


def grouped_development_scores(mixed, native, columns):
    """Assign entire development participants to one of five test folds."""
    people = np.array(sorted(mixed.subject.unique()))
    folds = []
    for fit_index, test_index in KFold(5, shuffle=True, random_state=SEED).split(people):
        fit = mixed[mixed.subject.isin(people[fit_index])]
        test = native[native.subject.isin(people[test_index])]
        model = classifier().fit(fit[columns], fit.stage.astype(int))
        correct = int((model.predict(test[columns]) == test.stage).sum())
        folds.append({"test_people": people[test_index].tolist(), "scored": len(test),
                      "correct": correct, "accuracy": correct / len(test)})
    return {"folds": folds, "pooled_accuracy": sum(f["correct"] for f in folds) /
            sum(f["scored"] for f in folds)}


def audit(root):
    reference = json.loads(Path(__file__).with_name("results.json").read_text())
    bids = sorted((root / "bidsleep").glob("*/*/labels.mat"))
    external = sorted((root / "sleepaccel/labels").glob("*_labeled_sleep.txt"))
    train_ids, test_ids = set(reference["train_subjects"]), set(reference["test_subjects"])
    if (len(bids), len(external)) != (253, 31) or train_ids & test_ids:
        raise ValueError("Incomplete cohorts or overlapping participant split")
    if train_ids | test_ids != {path.parent.parent.name for path in bids}:
        raise ValueError("Participant IDs do not match published split")
    result = inspect_labels(bids)
    excluded = {(r["participant"], r["night"]) for r in result["unequal_label_streams"]}
    keep = [p for p in bids if p.parent.parent.name in train_ids
            and (p.parent.parent.name, p.parent.name) not in excluded]
    native = usable(assemble(keep, "bidsleep"))
    mixed = pd.concat([native, usable(assemble(keep, "bidsleep", sparse=True))])
    columns = list(mixed.drop(columns=["stage", "subject", "night"]))
    model = classifier().fit(mixed[columns], mixed.stage.astype(int))
    result["sensitivity_training_nights"] = len(keep)
    result["development_cross_validation"] = grouped_development_scores(mixed, native, columns)
    frozen = joblib.load(Path(__file__).with_name("pulse-model-mixed.joblib"))
    light_index = frozen["stages"].index("light")
    for sparse in (False, True):
        data = usable(assemble(external, "sleepaccel", sparse))
        y = data.stage.astype(int)
        predictions = model.predict(data[columns])
        key = "sparse" if sparse else "native"
        result[key + "_external_accuracy_without_unequal_nights"] = float((predictions == y).mean())
        probability = frozen["model"].predict_proba(data[frozen["features"]])[:, light_index]
        calls = data[probability >= .8]
        result[key + "_light_score_at_least_0_8"] = {
            "eligible": len(data), "selected": len(calls), "people_with_calls": int(calls.subject.nunique()),
            "actual_stage_counts": dict(Counter(STAGES[int(s)] for s in calls.stage))}
        if not sparse:
            sample = data[data.last_bpm.eq(60) & data.age_s.le(30)]
            result["external_epochs_at_60_bpm_by_lab_stage"] = dict(Counter(STAGES[int(s)] for s in sample.stage))
            result["external_people_at_60_bpm"] = int(sample.subject.nunique())
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    args = parser.parse_args()
    with threadpool_limits(limits=2):
        print(json.dumps(audit(args.data), indent=2))
