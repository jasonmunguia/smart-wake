"""Fetch the two public cohorts' pulse and stage files, verifying PhysioNet hashes."""
import argparse
import hashlib
import ssl
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.request import urlopen

import certifi

SOURCES = {
    "bidsleep": "https://physionet.org/files/bidsleep-dataset/1.0.1/",
    "sleepaccel": "https://physionet.org/files/sleep-accel/1.0.0/",
}


def read_url(url):
    for attempt in range(4):
        try:
            with urlopen(url, timeout=45, context=ssl.create_default_context(cafile=certifi.where())) as response:
                return response.read()
        except OSError:
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


def fetch(job):
    url, path, expected = job
    if path.exists() and hashlib.sha256(path.read_bytes()).hexdigest() == expected:
        return
    data = read_url(url)
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError(f"Checksum mismatch: {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    scratch = path.with_suffix(".part")
    scratch.write_bytes(data)
    scratch.replace(path)


def main(root):
    for cohort, url in SOURCES.items():
        manifest = read_url(url + "SHA256SUMS.txt").decode().splitlines()
        jobs = []
        for line in manifest:
            digest, name = line.split(maxsplit=1)
            if name.endswith(("/hr.csv", "/labels.mat", "_heartrate.txt", "_labeled_sleep.txt")):
                jobs.append((url + name, root / cohort / name, digest))
        with ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(fetch, jobs))
        print(f"{cohort}: {len(jobs)} source files verified", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    main(parser.parse_args().data)
