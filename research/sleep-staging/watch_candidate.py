"""Fit and export a small watch-window model without time-since-recording or overnight motion."""
import json
from collections import Counter

import numpy as np
from motion_study import WATCH_MOTION, measures
from train import STAGES, classifier

WATCH_PULSE = ["age_s", "last_bpm", "mean_20", "mean_60", "mean_180", "sd_20", "delta_20"]


def export_trees(model, features):
    # scikit-learn 1.7.2 stores the shrinkage-adjusted leaf value at each node.
    trees = []
    for group in model._predictors:
        for predictor in group:
            nodes = predictor.nodes
            trees.append([[int(n["feature_idx"]), float(np.clip(n["num_threshold"], -1e308, 1e308)), int(n["left"]),
                           int(n["right"]), int(n["missing_go_to_left"]), int(n["is_leaf"]),
                           float(n["value"])] for n in nodes])
    return {"features": features, "base": model._baseline_prediction.ravel().tolist(), "trees": trees}


HISTORY_METRICS = ["accel_spread", "step_mean", "moving_fraction"]
HISTORY_FIELDS = [f"window_{name}_{width}" for width in (4, 20) for name in HISTORY_METRICS]


def window_features(frame):
    # Training chunks mimic a cold motion stream every 20 minutes. During evaluation
    # the caller passes only the actual proxy window, whose first epoch starts cold.
    frame = frame.copy()
    order = frame.groupby(["record", "sampling"], sort=False).cumcount() // 40
    grouping = frame.groupby([frame.record, frame.sampling, order], sort=False)[HISTORY_METRICS]
    for width in (4, 20):
        means = grouping.rolling(width, min_periods=1).mean().droplevel([0, 1, 2])
        for name in HISTORY_METRICS:
            frame[f"window_{name}_{width}"] = means[name].reindex(frame.index)
    return frame


def fit_watch(frame, path, history=False):
    if history:
        frame = window_features(frame)
    motion_fields = WATCH_MOTION + (HISTORY_FIELDS if history else [])
    stages = frame.stage.notna() & frame.motion_coverage.ge(.8)
    fresh = stages & frame.age_s.le(300)
    features = motion_fields + WATCH_PULSE
    fusion = classifier().set_params(max_iter=80, max_leaf_nodes=15)
    fusion.fit(frame.loc[fresh, features], frame.stage[fresh].astype(int))
    movement = classifier().set_params(max_iter=80, max_leaf_nodes=15)
    native = stages & frame.sampling.eq("native")
    movement.fit(frame.loc[native, motion_fields], frame.stage[native].astype(int))
    if path is not None:
        payload = {"version": 1, "stages": STAGES, "fusion": export_trees(fusion, features),
                   "motion": export_trees(movement, motion_fields)}
        path.write_text(json.dumps(payload, separators=(",", ":"), allow_nan=False) + "\n")
    return fusion, movement


def watch_evaluation(test, models):
    # Final 20 minutes of recording are a proxy window; lab recording end is not an alarm.
    distance = test.groupby("record", sort=False).cumcount(ascending=False)
    window = test[distance.lt(40)].copy()
    if HISTORY_FIELDS[0] in models[1].feature_names_in_:
        window = window_features(window)
    valid = window.motion_coverage.ge(.8)
    measured = window[valid]
    fresh = measured.age_s.le(300).to_numpy()
    probabilities = np.empty((len(measured), len(STAGES)))
    for selected, model in [(fresh, models[0]), (~fresh, models[1])]:
        features = model.feature_names_in_.tolist()
        if selected.any():
            probabilities[selected] = model.predict_proba(measured.loc[selected, features])
    known = measured.stage.notna().to_numpy()
    result = measures(measured.stage[known].to_numpy(dtype=int), probabilities[known].argmax(axis=1))
    result.update({"window_labeled_epochs": int(window.stage.notna().sum()),
                   "pulse_and_motion": int((fresh & known).sum()), "motion_only": int((~fresh & known).sum()),
                   "nights_scored": int(measured[known].record.nunique())})
    window["light_score"] = np.nan
    window.loc[valid, "light_score"] = probabilities[:, 1]
    result["simulated_early_calls"] = replay(window)
    return result


def replay(window):
    """Choose once per night using sensor scores alone; consult lab labels afterward."""
    early, deadline = Counter(), Counter()
    leads = []
    for _, group in window.groupby("record", sort=False):
        confident = group.light_score.ge(.8).to_numpy()
        # A choice at the very last boundary is the fixed deadline.
        hits = np.flatnonzero((confident[1:] & confident[:-1])[:-1]) + 1
        stages = group.stage.to_numpy()
        last = stages[-1]
        deadline[STAGES[int(last)] if np.isfinite(last) else "unknown"] += 1
        if len(hits):
            first = int(hits[0])
            stage = stages[first]
            early[STAGES[int(stage)] if np.isfinite(stage) else "unknown"] += 1
            leads.append((len(group)-first-1)/2)
    return {"nights": int(window.record.nunique()), "early_calls": len(leads),
            "stage_at_first_call": dict(early), "median_minutes_early_when_called":
            float(np.median(leads)) if leads else None, "stage_at_deadline_all_nights": dict(deadline)}
