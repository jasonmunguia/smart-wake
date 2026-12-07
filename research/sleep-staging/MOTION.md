# Wrist motion and pulse for real-time sleep staging

The primary experiment tests whether wrist accelerometry adds information about four sleep stages beyond pulse and time since recording start. Both models are scored on identical 30-second intervals with a known reference stage, a pulse no older than five minutes, and at least 80% coverage of a 10 Hz motion grid. A second replay keeps only the first pulse reading in each five-minute block. Motion is unchanged in that replay.

## Study record

The population fit uses public de-identified recordings. The paired participant splits, sensor coverage rules, model selection, sparse-pulse replay, and secondary five-stage analysis are recorded in this repository. The two available cohorts were examined during the earlier pulse study, which limits claims about a new independent benchmark. Keep the original early-alarm policy while collecting prospective evidence about sensor arrival, battery use, morning alertness and minutes of sleep given up. A daytime test can confirm signal delivery. Only a synchronized EEG or polysomnogram (a full sleep-lab recording) supplies independent stage labels on a new wearer.

## Results

The selected model was a causal temporal convolutional network. Selection accuracy averaged over recorded and sparse pulse was 59.1% for the trees and 62.8% for the temporal network (best epoch 14). Final training used 194 nights from 37 people. The two evaluation groups contained 57 nights from 10 different BIDSleep participants and one night each from 31 SleepAccel participants. Each result below asks whether the model classified the preceding 30 seconds correctly as wake, light (N1 or N2), deep (N3), or REM.

| Evaluation | Scored intervals | Always light | Pulse only | Motion only | Selected pulse + motion | Gain vs pulse, points (95% interval) | Macro F1 |
|---|---:|---:|---:|---:|---:|---:|---:|
| BIDSleep, recorded pulse | 44,504/47,628 | 41.8% | 61.5% | 48.6% | **65.6%** | +4.1 (+2.6 to +5.6) | 0.653 |
| BIDSleep, sparse pulse | 44,490/47,628 | 41.8% | 54.5% | 48.6% | **60.2%** | +5.6 (+2.9 to +9.2) | 0.601 |
| SleepAccel, recorded pulse | 24,941/26,417 | 56.7% | 62.4% | 57.0% | **66.5%** | +4.1 (+1.1 to +7.0) | 0.618 |
| SleepAccel, sparse pulse | 24,936/26,417 | 56.7% | 55.9% | 57.0% | **62.3%** | +6.4 (+3.4 to +9.3) | 0.578 |

With identical boosted-tree settings and sparse pulse in the external lab, adding movement changed accuracy by **+2.8 percentage points** (participant-resampled 95% interval +0.5 to +5.3). It improved the score for 22 of 31 people, tied for 0, and reduced it for 9. Macro F1 averages the balance of precision and recall across the four stages, giving rare stages equal weight. The intervals represent variation between the sampled participants. The number of 30-second intervals greatly exceeds the number of independent sleepers.

![Held-out four-stage accuracy across the two labs and pulse sampling rates](motion-comparison.png)

### Distinguishing the five stages

The five-stage boosted-tree model keeps N1 separate from N2. N1 recall is the fraction of reference N1 intervals correctly identified as N1.

| Evaluation | Five-stage accuracy | Macro F1 | N1 recall |
|---|---:|---:|---:|
| BIDSleep, recorded pulse | 58.8% | 0.501 | 1.5% |
| BIDSleep, sparse pulse | 54.9% | 0.473 | 1.4% |
| SleepAccel, recorded pulse | 57.8% | 0.470 | 1.3% |
| SleepAccel, sparse pulse | 52.8% | 0.435 | 1.0% |

### What the watch can use at alarm time

The compact watch model uses the current 30-second motion interval and has no access to the recording start time. It can use passive pulse collected earlier. When pulse is stale, the model uses movement alone. Each replay starts motion collection at the opening of the last 20 minutes of the recording. The research model above has access to continuous earlier motion.

| Proxy window | Scored / labeled | Four-stage accuracy | Deep among predicted light | Early calls / nights | Reference light at first early call | Median minutes early on called nights |
|---|---:|---:|---:|---:|---:|---:|
| BIDSleep, recorded pulse | 1,781/2,239 | 50.8% | 1.1% | 0/57 | — | — |
| BIDSleep, sparse pulse | 1,781/2,239 | 45.9% | 0.9% | 0/57 | — | — |
| SleepAccel, recorded pulse | 1,092/1,192 | 57.6% | 0.0% | 0/31 | — | — |
| SleepAccel, sparse pulse | 1,092/1,192 | 49.8% | 0.0% | 0/31 | — | — |

The rule made zero early calls across the 88 distinct evaluation nights at either pulse sampling rate. Its precision when making a real early call is therefore unknown. The simulated rule required two consecutive light scores of at least 0.80. The scores are uncalibrated. Recording-end windows may include awake time and can differ from a chosen morning window. The simulation does not measure how someone felt after waking. The watch records its estimates for prospective testing while the existing alarm handles the deadline.

[All counts, confusion matrices, selection curves and checks](motion-results.json) · [Watch model](watch-stage-v1.json) · [Five-stage model](five-stage-trees.joblib) · [Four-stage fitted weights](motion-pulse-tcn.pt)

### When wrist movement is the only live signal

We replayed the final 20-minute windows of the same 31 held-out SleepAccel recordings twice. The first run used the published sparse-pulse condition. In the second, every pulse reading was treated as unavailable. Both runs used the deployed model, the same stage labels and the same 1,092 intervals with adequate motion coverage. The evaluation checks that the refitted export matches the shipped weights byte for byte and that the sparse-pulse confusion matrix matches the original study.

| Input at the watch | Four-stage accuracy | Macro F1 | Early calls |
| --- | --- | --- | --- |
| Sparse pulse and movement | 544/1,092 (49.8%) | 0.325 | 0/31 nights |
| Movement alone | 487/1,092 (44.6%) | 0.235 | 0/31 nights |
| Always predict Light | 462/1,092 (42.3%) | — | — |

Withholding pulse cost 5.2 percentage points on this replay. Actual gaps can coincide with a particular stage or wrist position, so a wearer’s percentage of fresh pulse readings alone cannot predict their accuracy. Prioritize validating prediction timing and pulse availability on-wrist, then evaluate candidate motion features and confidence thresholds against held-out EEG nights. Morning ratings evaluate the wake-up experience. [Full stress-test results](pulse-outage-results.json)

Reproduce with the prepared study data and pinned Python environment by running `python pulse_outage.py /path/to/data`.

## How the chosen wake time affects the result

The final 20 minutes of the 31 SleepAccel recordings contained zero scored Deep intervals in the sparse-pulse replay. To test a wider range of morning stages, we moved the deadline 30, 60 and 90 minutes earlier on those same nights. Each 20-minute window starts with empty motion history. Predictions use samples timestamped through the end of each interval. Actual watch delivery delays require a separate test. The fitted watch model and early-call threshold match the original replay. All 31 recordings spanned all four windows.

| Deadline before recording end | Correct stage / scored intervals | Accuracy | Scored Deep intervals | Early calls |
| --- | ---: | ---: | ---: | ---: |
| 0 min | 544 / 1,092 | 49.8% | 0 | 0 / 31 |
| 30 min | 617 / 1,141 | 54.1% | 31 | 0 / 31 |
| 60 min | 706 / 1,171 | 60.3% | 48 | 0 / 31 |
| 90 min | 691 / 1,160 | 59.6% | 31 | 0 / 31 |

Across the three earlier windows, the model labeled 103 of 110 lab-scored Deep intervals as Light. Its two-interval confidence threshold produced zero early calls at every offset. The offsets reuse participants, and a recording end is a proxy for a wake deadline. The next training experiment should address confusion between Deep and Light using the development participants. Evaluate the proposed decision rule on newly held-out people, reporting how often it calls early and how often those calls land in lab-scored Deep sleep. Wearer ratings answer the separate question of whether waking earlier helps the morning. [Per-window results](window-timing-results.json)

Reproduce with `python pulse_outage.py /path/to/data --vary-deadline`.

## Verification record

Two complete CPU fits from the prepared source data reproduced the metrics, fitted tree artifacts, neural-network parameters and exported watch weights. Replaying the first 20 minutes of a public SleepAccel recording through the unlabeled CSV interface matched the whole-night evaluation on all 40 stage calls and their scores within numerical tolerance. Nine Python tests, 86 Swift trial checks and eight Python-to-Swift feature and prediction comparisons passed. The watch simulator and iPhone companion builds embedded the same final watch model (SHA-256 `d351f720b2cbaf6022234f590faeae93961985a3a633285d6496546f4f90f813`). On December 6, 2026, the signed build installed on a physical Series 7, its bundled model matched the exported weights byte for byte, and the watch’s saved diagnostics confirmed that it had produced stage estimates. This hardware check verifies that inference runs on the watch. Stage accuracy on that wearer, battery consumption over repeated nights, and benefit versus a fixed alarm or AutoSleep still require field testing.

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
