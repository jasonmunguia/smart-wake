"""Causal wrist-motion features shared by the two Apple Watch datasets."""
import numpy as np
import pandas as pd

HZ = 10
BINS = 30 * HZ


def motion_features(samples, epochs):
    """Columns are seconds since recording start and x/y/z acceleration in g."""
    samples = samples[np.isfinite(samples).all(axis=1)]
    samples = samples[(samples[:, 0] >= 0) & (samples[:, 0] < epochs * 30)]
    if len(samples) > 1 and np.any(np.diff(samples[:, 0]) < 0):
        samples = samples[np.argsort(samples[:, 0], kind="stable")]
    slots = np.floor(samples[:, 0] * HZ).astype(np.int64)
    first = np.flatnonzero(np.r_[True, slots[1:] != slots[:-1]]) if len(slots) else []
    raw = np.full((epochs * BINS, 3), np.nan, dtype=np.float64)
    raw[slots[first]] = samples[first, 1:4]
    axes = raw.reshape(epochs, BINS, 3)
    seen = np.isfinite(axes[:, :, 0])
    coverage = seen.mean(axis=1)
    valid = coverage >= .8
    out = pd.DataFrame({"motion_coverage": coverage})
    # Compute per-epoch summaries only when at least 24 seconds of bins have data.
    # Fill tiny holes within the completed epoch only for the frequency estimate.
    good = axes[valid]
    fields = ["accel_spread", "step_mean", "step_p90", "moving_fraction",
              "orientation_change", "band_power", "band_fraction", "peak_fraction"]
    summaries = np.full((epochs, len(fields)), np.nan)
    if len(good):
        center = np.nanmean(good, axis=1, keepdims=True)
        spread = np.sqrt(np.nanmean(np.sum((good - center) ** 2, axis=2), axis=1))
        delta = np.linalg.norm(np.diff(good, axis=1), axis=2)
        moving = np.nansum(delta > .015, axis=1) / np.maximum(1, np.isfinite(delta).sum(axis=1))
        early = np.nanmean(good[:, :BINS//2], axis=1)
        late = np.nanmean(good[:, BINS//2:], axis=1)
        angle_proxy = np.linalg.norm(late - early, axis=1)
        spectral = np.full((len(good), 3), np.nan)
        for i, epoch in enumerate(good):
            present = np.flatnonzero(np.isfinite(epoch[:, 0]))
            if present[0] > 5 or present[-1] < BINS - 6 or np.diff(present).max() > 6:
                continue
            signal = np.column_stack([np.interp(np.arange(BINS), present, epoch[present, k])
                                      for k in range(3)])
            signal -= signal.mean(axis=0)
            transformed = np.fft.rfft(signal * np.hanning(BINS)[:, None], axis=0)
            power = (np.abs(transformed) ** 2).sum(axis=1)
            # 4–15 cycles per 30 s (8–30/min). Motion energy, not a measured breathing rate.
            band = power[4:16]
            spectral[i] = [band.sum() / BINS**2, band.sum() / max(power[2:].sum(), 1e-15),
                           band.max() / max(band.sum(), 1e-15)]
        summaries[valid] = np.column_stack([spread, np.nanmean(delta, axis=1),
                                           np.nanquantile(delta, .9, axis=1), moving, angle_proxy,
                                           spectral])
    for k, name in enumerate(fields):
        out[name] = summaries[:, k]
    for width in (4, 20, 60):
        for name in ("accel_spread", "step_mean", "moving_fraction", "band_power", "band_fraction"):
            out[f"{name}_{width}"] = out[name].rolling(width, min_periods=1).mean()
    return out
