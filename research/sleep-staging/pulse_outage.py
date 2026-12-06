"""Evaluate the shipped fallback in external lab windows with every pulse withheld."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from motion_study import initial_split, records
from watch_candidate import fit_watch, watch_evaluation


def evaluate(data):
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
    sparse["age_s"] = float("nan")
    outage = watch_evaluation(sparse, models)
    if outage["scored"] != baseline["scored"] or outage["pulse_and_motion"] != 0:
        raise ValueError("Invalid matched comparison")
    return {"sparse_pulse": baseline, "without_pulse": outage}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    print(json.dumps(evaluate(parser.parse_args().data), indent=2, allow_nan=False))
