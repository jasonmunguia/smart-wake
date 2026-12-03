"""Select on development people, refit, then compare against pulse on identical held-out epochs."""
import argparse
import json
from pathlib import Path

import joblib
import numpy as np
import torch
from motion_study import META, eligible, initial_split, measures, paired_change, records
from sequence_model import fit_sequence, infer, load_temporal, sequences
from sklearn.metrics import confusion_matrix, f1_score
from sklearn.model_selection import train_test_split
from threadpoolctl import threadpool_limits
from train import SEED, classifier
from watch_candidate import fit_watch, watch_evaluation
from watch_parity import make_fixture


def train(root, output, device):
    output.mkdir(parents=True, exist_ok=True)
    train_ids, holdout_ids = initial_split()
    flags = json.loads(Path(__file__).with_name("audit-results.json").read_text())
    excluded = {(r["participant"], r["night"]) for r in flags["unequal_label_streams"]}
    paths = sorted(root.glob("bidsleep/*/*/labels.mat"))
    if len(paths) != 253 or {p.parent.parent.name for p in paths} != train_ids | holdout_ids:
        raise ValueError("Full published BIDSleep cohort is required")
    development_paths = [p for p in paths if p.parent.parent.name in train_ids and
                         (p.parent.parent.name, p.parent.name) not in excluded]
    dev = records(root, "bidsleep", development_paths)
    train_people, validation_people = train_test_split(sorted(train_ids), test_size=8, random_state=SEED)
    fit = dev[dev.subject.isin(train_people)].reset_index(drop=True)
    val = dev[dev.subject.isin(validation_people)].reset_index(drop=True)
    cols = [c for c in dev if c not in META]
    pulse_cols = joblib.load(Path(__file__).with_name("pulse-model-mixed.joblib"))["features"]
    motion_cols = [c for c in cols if c not in pulse_cols]
    idx = eligible(fit)
    model = classifier().fit(fit.loc[idx, cols], fit.stage[idx].astype(int))
    selection = {}
    for rate in ("native", "sparse"):
        v = val[eligible(val) & val.sampling.eq(rate)]
        selection[rate] = float((model.predict(v[cols]) == v.stage).mean())
    _, _, _, steps, curve = fit_sequence(fit, val, cols, SEED, 22, device)
    tree_score = np.mean(list(selection.values()))
    net_score = np.mean(curve[steps-1])
    choice = "temporal_network" if net_score > tree_score else "boosted_trees"
    result = {"classes": ["wake", "light", "deep", "REM"], "train_people": sorted(train_ids),
              "train_nights": len(development_paths), "holdout_people": sorted(holdout_ids),
              "development_validation_people": sorted(validation_people),
              "selection": {"criterion": "mean native and sparse four-stage accuracy",
                            "tree": selection, "network_epoch_native_sparse": curve, "best_epoch": steps,
                            "chosen": choice}, "evaluation": {}}
    print("Selected", choice, "tree", tree_score, "net", net_score, "epochs", steps, flush=True)
    good = eligible(dev)
    trees = {}
    for name, features in [("pulse", pulse_cols), ("motion", motion_cols), ("combined_trees", cols)]:
        tree = classifier().fit(dev.loc[good, features], dev.stage[good].astype(int))
        trees[name] = (tree, features)
    joblib.dump({"model": trees["combined_trees"][0], "features": cols, "stages": result["classes"]},
                output / "motion-pulse-trees.joblib", compress=3)
    bundled = joblib.load(output / "motion-pulse-trees.joblib")
    trees["combined_trees"] = (bundled["model"], bundled["features"])
    if choice == "temporal_network":
        net, med, scale, _, _ = fit_sequence(dev, None, cols, SEED, steps, device)
        torch.save({"state": net.state_dict(), "features": cols, "median": torch.tensor(med),
                    "scale": torch.tensor(scale), "stages": result["classes"]}, output/"motion-pulse-tcn.pt")
        net, saved_cols, med, scale = load_temporal(output/"motion-pulse-tcn.pt")
        if saved_cols != cols:
            raise ValueError("Saved network input columns do not match training")
    fine_names = ["wake", "N1", "N2", "N3", "REM"]
    fine_model = classifier().fit(dev.loc[good, cols], dev.stage5[good].astype(int))
    joblib.dump({"model": fine_model, "features": cols, "stages": fine_names},
                output/"five-stage-trees.joblib", compress=3)
    window_scores = {}
    for history in (False, True):
        candidate = fit_watch(fit, None, history)
        window_scores[str(history)] = [watch_evaluation(val[val.sampling.eq(rate)], candidate)["accuracy"]
                                       for rate in ("native", "sparse")]
    use_history = np.mean(window_scores["True"]) > np.mean(window_scores["False"])
    result["watch_selection"] = {"validation_native_sparse": window_scores, "use_motion_history": bool(use_history)}
    watch = fit_watch(dev, output / "watch-stage-v1.json", history=use_history)
    make_fixture(watch, output / "watch-parity.json")
    for cohort in ("bidsleep", "sleepaccel"):
        subset = [p for p in paths if p.parent.parent.name in holdout_ids] if cohort == "bidsleep" else None
        frame = records(root, cohort, subset)
        if cohort == "sleepaccel" and frame.subject.nunique() != 31:
            raise ValueError("Incomplete external cohort")
        if choice == "temporal_network":
            packed = sequences(frame, cols, med, scale)
            network = infer(net.to(device), packed, device, len(frame)).argmax(axis=1)
        for rate in ("native", "sparse"):
            mask = eligible(frame) & frame.sampling.eq(rate)
            test = frame.loc[mask]
            y = test.stage.to_numpy(dtype=int)
            predictions = {name: tree.predict(test[features]) for name, (tree, features) in trees.items()}
            if choice == "temporal_network":
                predictions[choice] = network[mask]
            strongest = predictions[choice if choice == "temporal_network" else "combined_trees"]
            entry = {name: measures(y, p) for name, p in predictions.items()}
            entry.update({"always_light_accuracy": float((y == 1).mean()),
                          "participant_count": int(test.subject.nunique()), "night_count": int(test.record.nunique()),
                          "labeled_epochs": int((frame.stage.notna() & frame.sampling.eq(rate)).sum()),
                          "paired_improvement": paired_change(y, strongest, predictions["pulse"], test.subject.to_numpy()),
                          "tree_motion_increment": paired_change(y, predictions["combined_trees"], predictions["pulse"],
                                                               test.subject.to_numpy())})
            fine_truth = test.stage5.to_numpy(dtype=int)
            fine_pred = fine_model.predict(test[cols])
            matrix = confusion_matrix(fine_truth, fine_pred, labels=range(5))
            entry["five_stage_secondary"] = {
                "classes": fine_names, "accuracy": float((fine_truth == fine_pred).mean()),
                "macro_f1": float(f1_score(fine_truth, fine_pred, labels=range(5), average="macro")),
                "n1_recall": float(matrix[1,1]/matrix[1].sum()), "confusion_true_rows": matrix.tolist()}
            entry["watch_final_20min"] = watch_evaluation(frame[frame.sampling.eq(rate)], watch)
            result["evaluation"][f"{cohort}_{rate}"] = entry
            print(cohort, rate, {k: round(v["accuracy"], 4) for k,v in entry.items()
                                 if isinstance(v, dict) and "accuracy" in v}, flush=True)
    (output/"motion-results.json").write_text(json.dumps(result, indent=2)+"\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--device", choices=["cpu", "mps"], default="cpu")
    args = parser.parse_args()
    with threadpool_limits(limits=3):
        train(args.data, args.output, args.device)
