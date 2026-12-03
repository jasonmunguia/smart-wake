"""Draw the external sleep-lab confusion matrices from a completed run."""
import json
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np
from matplotlib.ticker import PercentFormatter

root = Path(__file__).parent
report = json.loads((root / "results.json").read_text())
fig, axes = plt.subplots(1, 2, figsize=(10, 5.1), layout="constrained")
labels = ["Awake", "Light", "Deep", "REM"]
for ax, key, title in zip(axes, ["mixed_sleepaccel_native", "mixed_sleepaccel_sparse"],
                          ["Original study readings", "One reading per 5-minute block"]):
    matrix = np.array(report[key]["confusion_true_rows_predicted_columns"])
    fractions = matrix / matrix.sum(axis=1, keepdims=True)
    grid = ax.imshow(fractions, cmap="Blues", vmin=0, vmax=1)
    for (row, col), value in np.ndenumerate(fractions):
        ax.text(col, row, f"{value:.0%}", ha="center", va="center",
                fontsize=13, color="white" if value > .55 else "#14293b")
    ax.set(xticks=range(4), yticks=range(4), xticklabels=labels, yticklabels=labels,
           xlabel="Model prediction", title=title)
axes[0].set_ylabel("Sleep-lab stage")
fig.suptitle("Which sleep stages did the pulse model recognize?\n"
             "SleepAccel · 31 participants · share of each lab stage", fontsize=15)
fig.colorbar(grid, ax=axes, shrink=.72, format=PercentFormatter(1), pad=.025)
fig.savefig(root / "sleep-lab-results.png", dpi=165)
