"""Train Mario-GPT: a 2-bit recurrent language model (D=48, V=40, 6,232
parameters = 1,624 weight bytes) that fits inside stock 1985 Super Mario Bros.
CPU RAM and spare PPU nametable VRAM with zero controller streaming after boot.

Requires PyTorch (`pip install torch`) only when retraining from scratch.
Pretrained quantized weights live in models/mario_gpt_weights.npz.
"""
import sys
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))
import mario_gpt_ref as ref

VOCAB = ref.VOCAB
CH2ID = ref.CH2ID
V, D = ref.V, ref.D
QA_PAIRS = ref.QA_PAIRS


def clean(s):
    return "".join(c for c in s.upper().replace("-", " ") if c in CH2ID)


def ste_q2(w, scale):
    """Symmetric 4-level 2-bit straight-through quantizer: {-2, -1, +1, +2} * scale."""
    q = torch.where(
        w >= 1.5 * scale, 2.0,
        torch.where(w >= 0.0, 1.0,
                    torch.where(w <= -1.5 * scale, -2.0, -1.0)),
    )
    return w + (q * scale - w).detach()


class MarioGPTRNN(nn.Module):
    def __init__(self):
        super().__init__()
        self.wx = nn.Parameter(torch.randn(V, D) * 1.5)
        self.wh = nn.Parameter(torch.randn(D, D) * 0.25)
        self.bh = nn.Parameter(torch.zeros(D))
        self.wo = nn.Parameter(torch.randn(V, D) * 0.35)
        self.bo = nn.Parameter(torch.zeros(V))

    def forward(self, idx):
        B, T = idx.shape
        wh_q = ste_q2(self.wh, 1.0)
        wx_q = ste_q2(self.wx, 8.0)
        bh_q = self.bh + (self.bh.round().clamp(-64, 64) - self.bh).detach()
        wo_q = ste_q2(self.wo, 1.0)
        bo_q = self.bo + (self.bo.round().clamp(-64, 64) - self.bo).detach()

        h = torch.zeros(B, D, device=idx.device)
        outs = []
        for t in range(T):
            pre = F.linear(h, wh_q, bh_q) + F.embedding(idx[:, t], wx_q)
            h_q = torch.trunc(pre / 8.0).clamp(-7.0, 7.0)
            h = (pre / 8.0).clamp(-7.0, 7.0) + (h_q - (pre / 8.0).clamp(-7.0, 7.0)).detach()
            outs.append(F.linear(h, wo_q, bo_q) * 0.125)
        return torch.stack(outs, dim=1)


def export_quantized(model):
    def q2_codes(w, scale):
        a = w.detach().cpu().numpy()
        return np.where(
            a >= 1.5 * scale, 3,
            np.where(a >= 0.0, 2,
                     np.where(a <= -1.5 * scale, 0, 1)),
        ).astype(np.uint8)

    return {
        "wx": q2_codes(model.wx, 8.0),
        "wh": q2_codes(model.wh, 1.0),
        "bh": np.clip(np.rint(model.bh.detach().cpu().numpy()), -64, 64).astype(np.int8),
        "wo": q2_codes(model.wo, 1.0),
        "bo": np.clip(np.rint(model.bo.detach().cpu().numpy()), -64, 64).astype(np.int8),
    }


def main():
    t0 = time.time()
    samples = [[CH2ID[c] for c in f"{clean(q)}?\n{clean(a)}\n"] for q, a in QA_PAIRS]
    max_l = max(len(s) for s in samples)
    X = torch.full((len(samples), max_l - 1), CH2ID["\n"], dtype=torch.long)
    Y = torch.full((len(samples), max_l - 1), -100, dtype=torch.long)
    for i, s in enumerate(samples):
        X[i, : len(s) - 1] = torch.tensor(s[:-1])
        nl = s.index(CH2ID["\n"])
        for j in range(nl, len(s) - 1):
            Y[i, j] = s[j + 1]

    best_ok, best_sd = -1, None
    for seed in (7, 19, 31, 42):
        torch.manual_seed(seed)
        model = MarioGPTRNN()
        opt = torch.optim.AdamW(model.parameters(), lr=3e-2, weight_decay=1e-4)
        sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, T_max=5000)
        for _ in range(5000):
            loss = F.cross_entropy(model(X).reshape(-1, V), Y.reshape(-1), ignore_index=-100)
            opt.zero_grad()
            loss.backward()
            opt.step()
            sched.step()
        sd = export_quantized(model)
        runner = ref.MarioGPTRunner(sd)
        ok = sum(1 for q, want in QA_PAIRS if runner.answer(q) == clean(want))
        print(f"seed={seed}: loss={loss.item():.4f}, 6502_int_exact={ok}/{len(QA_PAIRS)} ({time.time() - t0:.1f}s)")
        if ok > best_ok:
            best_ok, best_sd = ok, sd
        if ok == len(QA_PAIRS):
            break

    out_path = REPO_ROOT / "models" / "mario_gpt_weights.npz"
    np.savez_compressed(out_path, **best_sd)
    print(f"Saved quantized weights ({best_ok}/{len(QA_PAIRS)} exact on 6502 integer math) to {out_path}")


if __name__ == "__main__":
    main()
