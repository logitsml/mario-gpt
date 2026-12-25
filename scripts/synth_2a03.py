"""4-channel NES 2A03 APU synthesizer (44.1 kHz) driven by logged
Mesen 2 APU register writes ($4000..$4015) from lua/capture_run.lua.
"""
import struct
import wave

import numpy as np

CPU_HZ = 1789773.0
SR = 44100
SPF = 735  # 44100 / 60 NTSC samples per frame

DUTY_T = [
    np.array([0, 1, 0, 0, 0, 0, 0, 0], dtype=np.float32),
    np.array([0, 1, 1, 0, 0, 0, 0, 0], dtype=np.float32),
    np.array([0, 1, 1, 1, 1, 0, 0, 0], dtype=np.float32),
    np.array([1, 0, 0, 1, 1, 1, 1, 1], dtype=np.float32),
]
TRI_SEQ = np.array(
    [15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
     0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
    dtype=np.float32,
) / 15.0
LEN_TBL = [
    10, 254, 20, 2, 40, 4, 80, 6, 160, 8, 60, 10, 14, 12, 26, 14,
    12, 16, 24, 18, 48, 20, 96, 22, 192, 24, 72, 26, 16, 28, 32, 30,
]
NOISE_PERIOD = [4, 8, 16, 32, 64, 96, 128, 160, 202, 254, 380, 508, 762, 1016, 2034, 4068]


class PulseChan:
    def __init__(self):
        self.en = False
        self.duty = 2
        self.loop = False
        self.const_v = True
        self.vol = 0
        self.env_div = 0
        self.env_decay = 0
        self.env_start = False
        self.timer = 0
        self.length = 0
        self.phase = 0.0
        self.sweep_en = False
        self.sweep_neg = False
        self.sweep_shift = 0
        self.sweep_per = 0
        self.sweep_cnt = 0

    def write(self, reg, val):
        if reg == 0:
            self.duty = (val >> 6) & 3
            self.loop = bool((val >> 5) & 1)
            self.const_v = bool((val >> 4) & 1)
            self.vol = val & 0x0F
        elif reg == 1:
            self.sweep_en = bool(val & 0x80)
            self.sweep_per = (val >> 4) & 7
            self.sweep_neg = bool(val & 0x08)
            self.sweep_shift = val & 7
            self.sweep_cnt = self.sweep_per
        elif reg == 2:
            self.timer = (self.timer & 0x700) | val
        elif reg == 3:
            self.timer = (self.timer & 0x0FF) | ((val & 7) << 8)
            if self.en:
                self.length = LEN_TBL[(val >> 3) & 0x1F]
            self.env_start = True

    def tick_frame(self):
        for q in range(4):
            if self.env_start:
                self.env_start = False
                self.env_decay = 15
                self.env_div = self.vol
            else:
                if self.env_div == 0:
                    self.env_div = self.vol
                    if self.env_decay > 0:
                        self.env_decay -= 1
                    elif self.loop:
                        self.env_decay = 15
                else:
                    self.env_div -= 1
            if q in (1, 3):
                if not self.loop and self.length > 0:
                    self.length -= 1
                if self.sweep_en and self.sweep_shift > 0 and self.timer >= 8:
                    if self.sweep_cnt == 0:
                        delta = self.timer >> self.sweep_shift
                        self.timer = max(0, self.timer - delta) if self.sweep_neg else min(2047, self.timer + delta)
                        self.sweep_cnt = self.sweep_per
                    else:
                        self.sweep_cnt -= 1

    def render(self, n):
        if not self.en or self.length == 0 or self.timer < 8 or self.timer > 0x7FF:
            return np.zeros(n, dtype=np.float32)
        amp = (self.vol if self.const_v else self.env_decay) / 15.0
        if amp <= 0.0:
            return np.zeros(n, dtype=np.float32)
        freq = CPU_HZ / (16.0 * (self.timer + 1))
        step = (freq * 8.0) / SR
        idx = (self.phase + np.arange(n, dtype=np.float64) * step).astype(np.int64) & 7
        self.phase = (self.phase + n * step) % 8.0
        return (DUTY_T[self.duty][idx] * 2.0 - 1.0) * amp


class TriChan:
    def __init__(self):
        self.en = False
        self.ctrl = False
        self.lin_reload_val = 0
        self.lin_cnt = 0
        self.lin_reload = False
        self.timer = 0
        self.length = 0
        self.phase = 0.0

    def write(self, reg, val):
        if reg == 0:
            self.ctrl = bool(val & 0x80)
            self.lin_reload_val = val & 0x7F
        elif reg == 2:
            self.timer = (self.timer & 0x700) | val
        elif reg == 3:
            self.timer = (self.timer & 0x0FF) | ((val & 7) << 8)
            if self.en:
                self.length = LEN_TBL[(val >> 3) & 0x1F]
            self.lin_reload = True

    def tick_frame(self):
        for q in range(4):
            if self.lin_reload:
                self.lin_cnt = self.lin_reload_val
            elif self.lin_cnt > 0:
                self.lin_cnt -= 1
            if not self.ctrl:
                self.lin_reload = False
            if q in (1, 3) and not self.ctrl and self.length > 0:
                self.length -= 1

    def render(self, n):
        if not self.en or self.length == 0 or self.lin_cnt == 0 or self.timer < 2:
            return np.zeros(n, dtype=np.float32)
        freq = CPU_HZ / (32.0 * (self.timer + 1))
        step = (freq * 32.0) / SR
        idx = (self.phase + np.arange(n, dtype=np.float64) * step).astype(np.int64) & 31
        self.phase = (self.phase + n * step) % 32.0
        return TRI_SEQ[idx] * 2.0 - 1.0


class NoiseChan:
    def __init__(self):
        self.en = False
        self.loop = False
        self.const_v = True
        self.vol = 0
        self.env_div = 0
        self.env_decay = 0
        self.env_start = False
        self.period = 4
        self.length = 0
        self.rng = np.random.default_rng(1985)

    def write(self, reg, val):
        if reg == 0:
            self.loop = bool((val >> 5) & 1)
            self.const_v = bool((val >> 4) & 1)
            self.vol = val & 0x0F
        elif reg == 2:
            self.period = NOISE_PERIOD[val & 0x0F]
        elif reg == 3:
            if self.en:
                self.length = LEN_TBL[(val >> 3) & 0x1F]
            self.env_start = True

    def tick_frame(self):
        for q in range(4):
            if self.env_start:
                self.env_start = False
                self.env_decay = 15
                self.env_div = self.vol
            else:
                if self.env_div == 0:
                    self.env_div = self.vol
                    if self.env_decay > 0:
                        self.env_decay -= 1
                    elif self.loop:
                        self.env_decay = 15
                else:
                    self.env_div -= 1
            if q in (1, 3) and not self.loop and self.length > 0:
                self.length -= 1

    def render(self, n):
        if not self.en or self.length == 0:
            return np.zeros(n, dtype=np.float32)
        amp = (self.vol if self.const_v else self.env_decay) / 15.0
        if amp <= 0.0:
            return np.zeros(n, dtype=np.float32)
        hold = max(1, int(round((self.period / CPU_HZ) * SR)))
        k = (n + hold - 1) // hold
        bits = self.rng.choice([-1.0, 1.0], size=k).astype(np.float32)
        return np.repeat(bits, hold)[:n] * amp


def load_apu_events(apu_bin_path):
    with open(apu_bin_path, "rb") as f:
        raw = f.read()
    ev_by_frame = {}
    for i in range(0, len(raw), 8):
        fr, addr, val, _ = struct.unpack_from("<IHBB", raw, i)
        ev_by_frame.setdefault(fr, []).append((addr, val))
    return ev_by_frame


def synthesize_timeline_wav(apu_bin_path, timeline, out_wav_path):
    """Render mono 44.1 kHz 16-bit PCM WAV synchronized to a 60fps video timeline."""
    ev_by_frame = load_apu_events(apu_bin_path)
    max_fr = max((e["nes_frame"] for e in timeline if e["nes_frame"] is not None), default=0)

    p1, p2, tri, noi = PulseChan(), PulseChan(), TriChan(), NoiseChan()
    needed = {}
    for idx, item in enumerate(timeline):
        nf = item["nes_frame"]
        if nf is not None:
            needed.setdefault(nf, []).append((idx, item.get("gain", 1.0)))

    out_chunks = [np.zeros(SPF, dtype=np.float32) for _ in range(len(timeline))]

    for fr in range(max_fr + 1):
        evs = ev_by_frame.get(fr)
        if evs:
            for addr, val in evs:
                if 0x4000 <= addr <= 0x4003:
                    p1.write(addr - 0x4000, val)
                elif 0x4004 <= addr <= 0x4007:
                    p2.write(addr - 0x4004, val)
                elif 0x4008 <= addr <= 0x400B:
                    tri.write(addr - 0x4008, val)
                elif 0x400C <= addr <= 0x400F:
                    noi.write(addr - 0x400C, val)
                elif addr == 0x4015:
                    p1.en = bool(val & 1)
                    if not p1.en:
                        p1.length = 0
                    p2.en = bool(val & 2)
                    if not p2.en:
                        p2.length = 0
                    tri.en = bool(val & 4)
                    if not tri.en:
                        tri.length = 0
                    noi.en = bool(val & 8)
                    if not noi.en:
                        noi.length = 0
        if fr in needed:
            s = (0.24 * p1.render(SPF) + 0.24 * p2.render(SPF) +
                 0.28 * tri.render(SPF) + 0.14 * noi.render(SPF))
            for idx, gain in needed[fr]:
                out_chunks[idx] = s * gain
        p1.tick_frame()
        p2.tick_frame()
        tri.tick_frame()
        noi.tick_frame()

    audio = np.concatenate(out_chunks)
    kernel = np.array([0.2, 0.6, 0.2], dtype=np.float32)
    audio = np.convolve(audio, kernel, mode="same")
    fade = min(len(audio) // 4, SR // 4)
    if fade > 0:
        audio[:fade] *= np.linspace(0.0, 1.0, fade, dtype=np.float32)
        audio[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)

    pcm = np.clip(audio * 24000.0, -32767, 32767).astype("<i2")
    with wave.open(str(out_wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(pcm.tobytes())
    return len(pcm) / SR
