"""Render matched-cohort stage accuracy from the completed motion study."""
import argparse
import json
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np
from matplotlib.ticker import PercentFormatter


def plot(folder):
    report = json.loads((folder/"motion-results.json").read_text())
    chosen = report["selection"]["chosen"]
    combined = "combined_trees" if chosen == "boosted_trees" else chosen
    fig, axes = plt.subplots(1, 2, figsize=(9, 4.2), sharey=True, layout="constrained")
    labels = ["Pulse", "Motion", "Pulse + motion"]
    for ax, (cohort, title) in zip(axes, [("bidsleep", "BIDSleep · held-out participants"),
                                          ("sleepaccel", "SleepAccel · external sleep lab")]):
        for i, (key, color) in enumerate(zip(["pulse", "motion", combined], ["#767e89", "#54a2ad", "#233c80"])):
            scores = [report["evaluation"][f"{cohort}_{rate}"][key]["accuracy"] for rate in ("native", "sparse")]
            x = np.arange(2) + (i-1)*.26
            bars = ax.bar(x, scores, width=.24, color=color, label=labels[i])
            ax.bar_label(bars, labels=[f"{s:.1%}" for s in scores], fontsize=8, padding=2)
        ax.set(xticks=[0,1], xticklabels=["Recorded pulse", "Sparse pulse"], title=title, ylim=(0, 1))
        ax.yaxis.set_major_formatter(PercentFormatter(1))
        ax.spines[["top", "right"]].set_visible(False)
    axes[0].set_ylabel("Four-stage accuracy")
    axes[0].legend(loc="upper center", ncol=3, frameon=False, fontsize=8)
    fig.suptitle("Sleep-stage estimates from wrist movement and pulse", fontsize=15)
    fig.savefig(folder/"motion-comparison.png", dpi=180)
    plt.close(fig)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    plot(parser.parse_args().folder)
