"""Pure-integer 6502 reference and weight packer for Mario-GPT
(D=48 2-bit recurrent language model, 6,232 parameters = 1,624 weight bytes,
zero controller streaming after boot).
Mirrors asm/mario_gpt.s bit for bit.
"""
from pathlib import Path
import numpy as np

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_WEIGHTS = REPO_ROOT / "models" / "mario_gpt_weights.npz"

VOCAB = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ ?!\n"
CH2ID = {c: i for i, c in enumerate(VOCAB)}
V, D = 40, 48
Q2_WX = (-16, -8, 8, 16)

QA_PAIRS = [
    ("WHO ARE YOU", "ITS A ME MARIO!"),
    ("YOUR NAME", "ITS A ME MARIO!"),
    ("HI", "HELLO! YAHOO!"),
    ("HELLO", "ITS A ME MARIO!"),
    ("MARIO", "WAHOO! LETS GO!"),
    ("PEACH", "ANOTHER CASTLE!"),
    ("WHERE IS PEACH", "ANOTHER CASTLE!"),
    ("BOWSER", "KING OF KOOPAS!"),
    ("LUIGI", "BROTHER GREEN!"),
    ("TOAD", "CASTLE GUARD!"),
    ("GOOMBA", "STOMP 100 PTS!"),
    ("MUSHROOM", "MAKES ME BIG!"),
    ("STAR", "INVINCIBLE!"),
    ("COINS", "100 FOR 1 UP!"),
    ("HOW DO YOU RUN", "ONLY 2KB RAM!"),
    ("NO STREAM", "ZERO STREAMING!"),
    ("ARE YOU REAL", "LIVE ON 6502!"),
    ("ARE YOU AI", "YES! NES LLM!"),
    ("WHAT CPU", "2A03 6502!"),
    ("WHAT GAME", "SUPER MARIO!"),
    ("WORLD 1 2", "WARP AND ACE!"),
    ("JUMP", "PRESS A YAHOO!"),
    ("BYE", "SO LONG YAHOO!"),
    ("ACE", "1 2 VRAM BUG!"),
]


def asr_trunc(x, sh):
    return (x >> sh) if x >= 0 else -((-x) >> sh)


def i4_clamp(x):
    return -7 if x < -7 else (7 if x > 7 else x)


def dot_q2_48(vec, w_codes):
    s = 0
    for a, c in zip(vec, w_codes):
        if c == 0:
            s -= a + a
        elif c == 1:
            s -= a
        elif c == 2:
            s += a
        else:
            s += a + a
    return s


def pack_2bit_rows(mat):
    """Pack rows of 2-bit codes (0..3), 4 values per byte LSB-first."""
    out = bytearray()
    rows, cols = mat.shape
    for r in range(rows):
        for c in range(0, cols, 4):
            b = (int(mat[r, c]) & 3) | ((int(mat[r, c + 1]) & 3) << 2) | \
                ((int(mat[r, c + 2]) & 3) << 4) | ((int(mat[r, c + 3]) & 3) << 6)
            out.append(b)
    return bytes(out)


def load_model(npz_path=DEFAULT_WEIGHTS):
    z = np.load(npz_path)
    return {k: z[k] for k in z.files}


class MarioGPTRunner:
    def __init__(self, M):
        self.M = M
        self.reset()

    def reset(self):
        self.h = [0] * D

    def step(self, tok_id):
        M = self.M
        wx_row = [Q2_WX[int(c)] for c in M["wx"][tok_id]]
        h_next = [0] * D
        for r in range(D):
            pre = dot_q2_48(self.h, M["wh"][r]) + wx_row[r] + int(M["bh"][r])
            h_next[r] = i4_clamp(asr_trunc(pre, 3))
        self.h = h_next

        best_id, best_val = 0, -9999
        for c in range(V):
            lv = dot_q2_48(self.h, M["wo"][c]) + int(M["bo"][c])
            if lv > best_val:
                best_val = lv
                best_id = c
        return best_id

    def answer(self, q, max_len=20):
        self.reset()
        q_clean = "".join(c for c in q.upper().replace("-", " ") if c in CH2ID)
        nxt = 0
        for ch in f"{q_clean}?\n":
            nxt = self.step(CH2ID[ch])
        ans = []
        while nxt != CH2ID["\n"] and len(ans) < max_len:
            ans.append(VOCAB[nxt])
            nxt = self.step(nxt)
        return "".join(ans)


if __name__ == "__main__":
    M = load_model()
    r = MarioGPTRunner(M)
    ok = 0
    print("=== Mario-GPT pure-integer 6502 reference (D=48 2-bit RNN) ===")
    for q, want in QA_PAIRS:
        got = r.answer(q)
        hit = (got == want)
        if hit:
            ok += 1
        mark = "OK" if hit else f"MISS (want {want!r})"
        print(f"  Q: {q:15s} -> {got:18s} [{mark}]")
    print(f"Exact match on 6502 integer arithmetic: {ok}/{len(QA_PAIRS)}")
