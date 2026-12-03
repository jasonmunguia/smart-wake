# Wrist motion and pulse for real-time sleep staging

The primary experiment tests whether wrist accelerometry adds information about four sleep stages beyond pulse and time since recording start. Both models are scored on identical 30-second intervals with a known reference stage, a pulse no older than five minutes, and at least 80% coverage of a 10 Hz motion grid. A second replay keeps only the first pulse reading in each five-minute block. Motion is unchanged in that replay.

## Study record

The population fit uses public de-identified recordings. The paired participant splits, sensor coverage rules, model selection, sparse-pulse replay, and secondary five-stage analysis are recorded in this repository. The two available cohorts were examined during the earlier pulse study, which limits claims about a new independent benchmark. Keep the original early-alarm policy while collecting prospective evidence about sensor arrival, battery use, morning alertness and minutes of sleep given up. A daytime test can confirm signal delivery. Only a synchronized EEG or polysomnogram (a full sleep-lab recording) supplies independent stage labels on a new wearer.

At this implementation checkpoint the full archive download and final refit are in progress. The watch resource in this revision contains a status marker; fitted research weights and measured performance follow in a subsequent revision. The population model requires no personal recordings.

## Development and evaluation

1. Use the previously published 37-person training split from BIDSleep. Omit the two training nights flagged in the label audit. Preserve the original set of 10 held-out people and the independent 31-person SleepAccel cohort. The study groups have been used in earlier research iterations.
2. Fit pulse-only, motion-only, and combined gradient-boosted decision trees using the same eligible training intervals. The pulse model includes elapsed recording time. Each training night is shown with its original pulse sampling and its sparse replay.
3. Compare the combined trees with a causal temporal convolutional network. The network reads preceding intervals using progressively wider spacing. It receives the same numerical features, plus indicators for missing values. Train on 29 development people, choose the model and epoch count by average native- and sparse-pulse four-stage accuracy on the other eight. Refit the selected family on all 37 development people. Use no evaluation people to select the model.
4. Report both test cohorts, the number of eligible intervals, the confusion matrix and macro F1 (each stage receives equal weight). Compute the change versus pulse on the same intervals, with uncertainty estimated by resampling entire people. Report the share of predicted light intervals that were deep. Report the combined-tree comparison with pulse-only trees separately so a change in algorithm family cannot account for the measured contribution of motion. Aggregate sleep-stage accuracy and wake-up benefit require different tests.

The BIDSleep authors report 71% four-stage accuracy using their own evaluation protocol. Differences in subject splits, time context and input availability prevent a direct ranking against this study or a commercial watch. [Original study](https://doi.org/10.1109/TBME.2025.3612158) · [Authors’ model](https://github.com/BIDSLabUMass/SLAMSS-IFS)

A secondary boosted-tree model keeps all five reference stages separate (wake, N1, N2, N3 and REM). It uses the same people, input features and evaluation intervals, and reports end-to-end five-stage accuracy, macro F1 and N1 recall. The primary four-stage target and model-selection rule stay as specified above.

## Motion measurements

The first recorded acceleration in each 100 ms bin is retained. Within a completed interval the features describe how much the wrist moved, how often acceleration changed, and how far its average orientation shifted. The research models also use spectral energy in an 8–30 cycles/min band. This measures periodic motion; its origin is unconfirmed. The calculation includes past intervals and only samples timestamped before the prediction boundary. Actual delays in sensor delivery require a device test.

## Watch-window candidate

A separate compact tree model is designed for a watch that starts collecting motion at the wake window. It uses the just-completed motion interval and up to 90 minutes of passive pulse history. On the same eight development-validation people we compare using that interval alone with adding up to ten minutes of recent movement. Selection uses mean original/sparse four-stage accuracy within cold-start proxy wake windows. Training resets motion history every 20 minutes and the replay starts motion history at the opening of each final 20-minute window. Its inputs omit time since recording start, overnight motion history and spectral features. A motion-only forest supplies an estimate when the last pulse is more than five minutes old. A missing motion interval produces no estimate. The lab replay reports accuracy and coverage over the last 20 minutes of each recording as a proxy for a user-selected wake window. A retrospective policy check records the first pair of consecutive 30-second intervals with light scores of at least 0.8 before the final deadline. It selects using scores alone, then looks up the lab stage. Missing motion breaks a run. Each night contributes at most one early call. The newest estimate is observational and does not authorize waking someone early.

## Reproduction

Use the public BIDSleep v1.0.1 and SleepAccel v1.0.0 ZIP archives. The motion preparation script verifies each motion stream against the source SHA-256 manifest and writes compact per-night features under the data directory. The cache key covers the extractor, label file and motion checksum. Python 3.11 commands from this directory follow.

```sh
python3.11 -m venv .venv
.venv/bin/python -m pip install -r requirements-motion.txt
.venv/bin/python fetch.py data
curl -fL --retry 3 -C - -o data/bidsleep.zip https://physionet.org/content/bidsleep-dataset/get-zip/1.0.1/
curl -fL --retry 3 -C - -o data/sleepaccel.zip https://physionet.org/content/sleep-accel/get-zip/1.0.0/
.venv/bin/python prepare_motion.py data data/bidsleep.zip bidsleep
.venv/bin/python prepare_motion.py data data/sleepaccel.zip sleepaccel
.venv/bin/python -m unittest -v test_features test_motion test_sequence
.venv/bin/python train_motion.py data . --device cpu
.venv/bin/python verify_replay.py data data/sleepaccel.zip
MPLBACKEND=Agg .venv/bin/python plot_motion.py .
```

To replay an unlabeled recording with the selected full-night research model, use two CSV files with headers `seconds,bpm` and `seconds,x,y,z`. Both time columns count from the same recording start. The acceleration units are g. Supply the actual duration in seconds. Each output row contains the ending time of a completed 30-second interval, sensor coverage, age of the last pulse, estimated stage, and four model scores. Intervals with insufficient motion or stale pulse are marked unavailable. The compact watch model adds a motion-only fallback and uses its own feature set.

```sh
.venv/bin/python predict_recording.py pulse.csv motion.csv --seconds 25200 --out estimates.csv
swiftc ../../Watch/MotionStage.swift ../../Tests/MotionParity.swift -o /tmp/smart-wake-parity
/tmp/smart-wake-parity watch-stage-v1.json watch-parity.json
```

Source data by Song and colleagues and Walch and colleagues, distributed by PhysioNet under ODC-By 1.0. [BIDSleep dataset](https://physionet.org/content/bidsleep-dataset/1.0.1/) · [BIDSleep study](https://doi.org/10.1109/TBME.2025.3612158) · [SleepAccel dataset](https://physionet.org/content/sleep-accel/1.0.0/) · [SleepAccel study](https://doi.org/10.1093/sleep/zsz180) · [PhysioNet citation](https://doi.org/10.1038/s44360-026-00096-z)
