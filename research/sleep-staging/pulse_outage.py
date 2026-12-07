"""Replay the shipped watch model with changes to pulse availability or deadline timing."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from motion_study import initial_split, records
from watch_candidate import fit_watch, watch_evaluation


def earlier_deadlines(sparse, models):
    offsets = (0, 30, 60, 90)
    window_epochs = 40  # 20 minutes of 30-second epochs, as in the original evaluation.
    counts = sparse.groupby("record")["record"].transform("size")
    cohort = sparse.loc[counts.ge(window_epochs + 2 * max(offsets))]
    if cohort.empty:
        raise ValueError("No recording covers all four windows")
    from_end = cohort.groupby("record", sort=False).cumcount(ascending=False)
    windows = {}
    for minutes in offsets:
        last = 2 * minutes
        window = cohort.loc[from_end.ge(last) & from_end.lt(last + window_epochs)]
        windows[str(minutes)] = watch_evaluation(window, models)
    return {"window_minutes": 20, "available_nights": int(sparse.record.nunique()),
            "matched_nights": int(cohort.record.nunique()), "minutes_before_lab_end": windows}


def evaluate(data, *, vary_deadline=False):
    here = Path(__file__).resolve().parent
    study = json.loads((here / "motion-results.json").read_text())
    audit = json.loads((here / "audit-results.json").read_text())
    excluded = {(row["participant"], row["night"]) for row in audit["unequal_label_streams"]}
    people, _ = initial_split()
    training = [path for path in sorted(data.glob("bidsleep/*/*/labels.mat"))
                if path.parent.parent.name in people and (path.parent.parent.name, path.parent.name) not in excluded]
    if len(training) != study["train_nights"]:
        raise ValueError("Missing training nights for reproduction")
    with TemporaryDirectory() as folder:
        export = Path(folder) / "refit.json"
        models = fit_watch(records(data, "bidsleep", training), export, study["watch_selection"]["use_motion_history"])
        if export.read_bytes() != (here / "watch-stage-v1.json").read_bytes():
            raise ValueError("Refit differs from the watch artifact")
    external = records(data, "sleepaccel")
    sparse = external.loc[external.sampling.eq("sparse")].copy()
    baseline = watch_evaluation(sparse, models)
    reference = study["evaluation"]["sleepaccel_sparse"]["watch_final_20min"]
    if baseline["confusion_true_rows"] != reference["confusion_true_rows"] or sparse.record.nunique() != 31:
        raise ValueError("External lab replay differs from the saved evaluation")
    if vary_deadline:
        return earlier_deadlines(sparse, models)
    sparse["age_s"] = float("nan")
    outage = watch_evaluation(sparse, models)
    if outage["scored"] != baseline["scored"] or outage["pulse_and_motion"] != 0:
        raise ValueError("Invalid matched comparison")
    return {"sparse_pulse": baseline, "without_pulse": outage}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("--vary-deadline", action="store_true",
                        help="Replay identical-length windows ending 0, 30, 60 and 90 minutes before lab recording end.")
    args = parser.parse_args()
    print(json.dumps(evaluate(args.data, vary_deadline=args.vary_deadline), indent=2, allow_nan=False))
