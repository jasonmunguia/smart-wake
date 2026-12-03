# Estimating sleep stage from Apple Watch pulse

We trained a model to estimate awake, light (N1 + N2), deep (N3), or REM at the end of each 30-second interval. Inputs are Apple Watch pulse and elapsed recording time. An expert reviewing brain-wave recordings supplied the training labels. The fitted model recognized **62.6%** of scored intervals in a separate sleep laboratory. With one pulse reading per five-minute block, accuracy fell to **55.4%**. The model is an offline research prototype. Its ability to improve an alarm on a Series 7 remains untested.

## Where the labels came from

- **BIDSleep, 253 nights from 47 healthy adults.** Each person wore a Series 6 and a Dreem 2 EEG headband. We used the expert-reviewed stage for each 30-second interval. All nights from one person stayed together. Training used 196 nights from 37 people and 164,816 eligible intervals. The held-out test used 57 nights from the other 10 people. [PhysioNet dataset v1.0.1](https://physionet.org/content/bidsleep-dataset/1.0.1/) · [Song et al., original study](https://doi.org/10.1109/TBME.2025.3612158)
- **SleepAccel, 31 participants, one night each.** We evaluated the saved models against polysomnography (a full sleep-lab recording) from another research group. No SleepAccel record entered model fitting. [PhysioNet dataset v1.0.0](https://physionet.org/content/sleep-accel/1.0.0/) · [Walch et al., original study](https://doi.org/10.1093/sleep/zsz180)

## How predictions work

The classifier uses gradient boosting (a sequence of small decision trees that correct errors made by earlier trees). It sees pulse level, recent variability and change, sample age and count, and time since the recording began. Every feature uses samples timestamped before the end of the interval being classified. The algorithm abstains when its latest pulse is over five minutes old. Unknown reference labels are excluded. Recording start is a study marker. A real watch user can arm their alarm hours before falling asleep. Sample timestamps also do not establish when watchOS made them available to Smart Wake.

The first model learned from the pulse readings as recorded. On a stress test that kept only the first pulse in each occupied five-minute block, it never predicted REM. We then trained a second model with both the original and thinned versions of each training night. Both versions of a night use the same labels and count as one night. We reused the evaluation sets to study this change. The second model's results are exploratory and would benefit from a fresh cohort. Neither model uses wrist motion, EEG at prediction time, Apple's own stage estimates, or private user data.

## Results

The table shows the percentage of eligible 30-second intervals with the correct four-way prediction. The elapsed-time baseline learns from the training set using only minutes since recording began. The majority baseline always guesses light sleep.

| Cohort and pulse input | Eligible / labeled intervals | Majority | Elapsed time only | First model | Model trained on both sampling rates |
|---|---:|---:|---:|---:|---:|
| BIDSleep, held-out, original | 46,265 / 47,628 | 41.7% | 47.6% | 61.1% | 61.3% |
| BIDSleep, held-out, thinned | 46,209 / 47,628 | 41.6% | 47.6% | 49.1% | 54.8% |
| SleepAccel, original | 26,331 / 26,417 | 56.0% | 53.2% | 60.9% | 62.6% |
| SleepAccel, thinned | 26,300 / 26,417 | 56.0% | 53.2% | 53.4% | 55.4% |

![Four-by-four sleep-lab confusion matrices comparing original pulse readings with five-minute blocks](sleep-lab-results.png)

On external lab data, resampling whole people gives a 95% interval of **59.9–65.4%** for the second model's original-rate accuracy and **52.6–58.2%** for its thinned accuracy. At the original rate, 73.1% of the intervals it called light were truly light. In 6.9% of those light calls the person was in deep sleep. With thinned inputs these figures became 63.6% and 8.4%. These proportions cover the whole recording. They do not measure alarm-time errors or the effects of waking a person early. The JSON includes the counts, each stage's recall and precision, and participant split. [Full evaluation](results.json)

## Reproduce the fit

From this directory, with Python 3.11 and internet access, run the following commands. Downloaded public records stay under the ignored data directory. The fetcher checks every pulse and label file against the source checksum. Load joblib model files only from a trusted source.

```sh
python3.11 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python fetch.py data
.venv/bin/python -m unittest -v test_features
.venv/bin/python train.py data .
MPLBACKEND=Agg .venv/bin/python plot_results.py
```

The fitted files are [the first pulse model](pulse-model.joblib) and [the mixed-rate pulse model](pulse-model-mixed.joblib). Each includes the fitted estimator, ordered input column names, and stage names. To predict, pass an array of timestamp/BPM pairs to `pulse_features` in `train.py` with times in seconds since recording start. Keep rows where `age_s <= 300`, pass the ordered features to the model's `predict`, and look up each integer in the stage list. The result describes the interval just completed.

## Personal calibration

First record passive pulse arrival times, battery use and predictions silently on a Series 7. Evaluate how often usable signals arrive inside the wake window. Compare a future version that adds wrist motion on the same people and sampling conditions. Personal pulse history can supply a baseline, but confirming a person's true stage requires an independent reference. Morning alertness and minutes of sleep traded away can train a separate wake decision through randomized comparisons with fixed-time and AutoSleep alarms. No personal calibration or alarm-outcome evaluation has been run here.

## Attribution

BIDSleep is by Tzu-An Song, Yubo Zhang, Ziyuan Zhou and Joyita Dutta. SleepAccel is by Olivia Walch and colleagues. Both datasets are distributed by PhysioNet under the Open Data Commons Attribution License v1.0. Raw study records are available from the original releases linked above. [PhysioNet platform citation](https://doi.org/10.1038/s44360-026-00096-z) · [Data license](https://opendatacommons.org/licenses/by/1-0/)
