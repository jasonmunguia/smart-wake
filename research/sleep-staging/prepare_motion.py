"""Verify motion streams from official PhysioNet ZIPs and cache epoch features."""
import argparse
import hashlib
import io
import os
from concurrent.futures import ProcessPoolExecutor
from datetime import datetime
from pathlib import Path
from zipfile import ZipFile
from zoneinfo import ZoneInfo

import numpy as np
import pandas as pd
from fetch import SOURCES, read_url
from motion_features import motion_features
from scipy.io import loadmat


def process(job):
    archive, member, cohort, root, key, expected = job
    relative = Path(member.split("/", 1)[1])
    if cohort == "bidsleep":
        folder = root / cohort / relative.parent
        lab = folder / "labels.mat"
        mat = loadmat(lab, squeeze_me=True)
        origin = datetime.fromisoformat(str(mat["recStart"])).replace(tzinfo=ZoneInfo("America/New_York")).timestamp()
        epochs = len(np.ravel(mat["expert_label"]))
        options = {"sep": ",", "skiprows": 1}
    else:
        person = relative.name.split("_")[0]
        folder = root / cohort / "motion-features" / person
        lab = root / cohort / "labels" / f"{person}_labeled_sleep.txt"
        times = np.loadtxt(lab, usecols=0)
        origin, epochs = times[0], len(times)
        options = {"sep": r"\s+"}
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / "motion-features.npz"
    fingerprint = key + expected + hashlib.sha256(lab.read_bytes()).hexdigest()
    if target.exists():
        with np.load(target) as old:
            if str(old["fingerprint"]) == fingerprint:
                return
    with ZipFile(archive) as z:
        content = z.read(member)
    if hashlib.sha256(content).hexdigest() != expected:
        raise ValueError(f"Motion checksum mismatch for {relative}")
    values = pd.read_csv(io.BytesIO(content), header=None, names=["t", "x", "y", "z"],
                         dtype=float, **options).to_numpy(copy=True)
    del content
    values[:, 0] -= origin
    features = motion_features(values, epochs)
    temporary = target.with_suffix(f".{os.getpid()}.npz")
    np.savez_compressed(temporary, features=features.to_numpy(), columns=features.columns.to_numpy(dtype=str),
                        fingerprint=fingerprint)
    temporary.replace(target)


def main(root, archive, cohort, workers):
    manifest = {path: sha for sha, path in
                (line.split(maxsplit=1) for line in read_url(SOURCES[cohort] + "SHA256SUMS.txt").decode().splitlines())}
    key = hashlib.sha256(Path(__file__).with_name("motion_features.py").read_bytes() +
                         Path(__file__).read_bytes()).hexdigest()
    with ZipFile(archive) as z:
        names = [n for n in z.namelist() if n.endswith(("/motion.csv", "_acceleration.txt"))]
    if len(names) != {"bidsleep": 253, "sleepaccel": 31}[cohort]:
        raise ValueError("Expected a complete dataset archive")
    jobs = [(archive, n, cohort, root, key, manifest[n.split("/", 1)[1]]) for n in names]
    with ProcessPoolExecutor(workers) as pool:
        for i, _ in enumerate(pool.map(process, jobs), 1):
            if i % 25 == 0 or i == len(jobs):
                print(cohort, i, "/", len(jobs), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("cohort", choices=list(SOURCES))
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()
    main(args.data, args.archive, args.cohort, args.workers)
