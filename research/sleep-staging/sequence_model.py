"""Past-only temporal network. Training, preprocessing and checkpoints stay participant-separated."""
import copy

import numpy as np
import torch
from torch import nn
from torch.nn import functional as F


class TemporalNet(nn.Module):
    def __init__(self, inputs, width=40):
        super().__init__()
        self.project = nn.Conv1d(inputs, width, 1)
        self.blocks = nn.ModuleList(nn.Conv1d(width, width, 3, dilation=d) for d in (1, 2, 4, 8, 16, 32))
        self.out = nn.Conv1d(width, 4, 1)

    def forward(self, x):
        h = self.project(x)
        for conv in self.blocks:
            past = F.pad(h, (2 * conv.dilation[0], 0))
            h = h + F.dropout(F.gelu(conv(past)), p=.12, training=self.training)
        return self.out(h)


def normalization(frame, columns):
    matrix = frame[columns].to_numpy(dtype=np.float32)
    lo, med, hi = np.nanpercentile(matrix, [10, 50, 90], axis=0)
    med = np.nan_to_num(med)
    scale = np.where(np.isfinite(hi-lo) & (hi-lo > 1e-7), hi-lo, 1.)
    return med.astype("float32"), scale.astype("float32")


def sequence_input(frame, columns, median, scale):
    raw = frame[columns].to_numpy(dtype=np.float32)
    measured = np.isfinite(raw)
    value = np.where(measured, np.clip((raw-median)/scale, -6, 6), 0.)
    return torch.from_numpy(np.concatenate([value, measured.astype("float32")], axis=1).T.copy())


def load_temporal(path):
    checkpoint = torch.load(path, weights_only=True, map_location="cpu")
    cols = checkpoint["features"]
    net = TemporalNet(2 * len(cols))
    net.load_state_dict(checkpoint["state"])
    return net.eval(), cols, checkpoint["median"].numpy(), checkpoint["scale"].numpy()


def sequences(frame, columns, median, scale):
    packed = []
    for _, group in frame.groupby(["record", "sampling"], sort=False):
        x = sequence_input(group, columns, median, scale)
        y = group.stage.fillna(-100).to_numpy(dtype="int64", copy=True)
        y[(group.motion_coverage < .8) | ~(group.age_s <= 300)] = -100
        packed.append((x, torch.from_numpy(y), group.index.to_numpy()))
    return packed


def batch(items, device):
    length = max(x.shape[1] for x, _, _ in items)
    x = torch.stack([F.pad(a, (0, length-a.shape[1])) for a, _, _ in items]).to(device)
    y = torch.stack([F.pad(b, (0, length-len(b)), value=-100) for _, b, _ in items]).to(device)
    return x, y


def infer(net, packed, device, rows):
    net.eval()
    probabilities = np.empty((rows, 4), dtype="float32")
    with torch.inference_mode():
        for start in range(0, len(packed), 8):
            items = packed[start:start+8]
            x, _ = batch(items, device)
            scores = net(x).softmax(dim=1).cpu().numpy()
            for i, (_, _, index) in enumerate(items):
                probabilities[index] = scores[i, :, :len(index)].T
    return probabilities


def fit_sequence(train, validation, cols, seed, epochs, device="cpu"):
    torch.set_num_threads(4)
    torch.manual_seed(seed)
    rng = np.random.default_rng(seed)
    median, scale = normalization(train, cols)
    packed = sequences(train, cols, median, scale)
    valid = sequences(validation, cols, median, scale) if validation is not None else None
    net = TemporalNet(2 * len(cols)).to(device)
    optimizer = torch.optim.AdamW(net.parameters(), lr=.001, weight_decay=.001)
    best, best_step, best_state = -1., 0, None
    history = []
    for step in range(1, epochs+1):
        net.train()
        order = rng.permutation(len(packed))
        for start in range(0, len(order), 8):
            x, y = batch([packed[i] for i in order[start:start+8]], device)
            if not (y != -100).any():
                continue
            optimizer.zero_grad(set_to_none=True)
            loss = F.cross_entropy(net(x), y, ignore_index=-100)
            loss.backward()
            nn.utils.clip_grad_norm_(net.parameters(), 2.)
            optimizer.step()
        if valid is None:
            continue
        probs = infer(net, valid, device, len(validation))
        good = validation.stage.notna() & validation.age_s.le(300) & validation.motion_coverage.ge(.8)
        scores = []
        for rate in ("native", "sparse"):
            mask = good & validation.sampling.eq(rate)
            scores.append(float((probs[mask].argmax(axis=1) == validation.stage[mask]).mean()))
        score = sum(scores)/2
        history.append(scores)
        if score > best:
            best, best_step, best_state = score, step, copy.deepcopy(net.state_dict())
        if step >= best_step+5:
            break
    if best_state is not None:
        net.load_state_dict(best_state)
    return net.cpu(), median, scale, (best_step or epochs), history
