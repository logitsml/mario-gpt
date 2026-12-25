"""Assemble the World 1-2 ACE .fm2 movie and one-time boot + Port-1 demo tape
for Mario-GPT from compiled 6502 binaries (asm/build/) and quantized weights.

After the 4,416-byte (2,208-strobe) one-time boot load finishes, Port 2 ($4017)
is never read again and all remaining frames in the tape are standard 60 Hz
Port-1-only gamepad presses.
"""
import argparse
import json
import sys
from collections import deque
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))
import mario_gpt_ref as mr

BUILD_DIR = REPO_ROOT / "asm" / "build"
MOVIES_DIR = REPO_ROOT / "movies"

BTN_R, BTN_L, BTN_D, BTN_U = 0x01, 0x02, 0x04, 0x08
BTN_START, BTN_SEL, BTN_B, BTN_A = 0x10, 0x20, 0x40, 0x80

KEY_GRID = [
    list("ABCDEFGHIJ"),
    list("KLMNOPQRST"),
    list("UVWXYZ0123"),
    ["4", "5", "6", "7", "8", "9", " ", "!", None, None],
]
KEY_POS = {}
for _r in range(4):
    for _c in range(10):
        _ch = KEY_GRID[_r][_c]
        if _ch is not None and _ch not in KEY_POS:
            KEY_POS[_ch] = (_r, _c)


def enc_fm2(val):
    chars = "RLDUTSBA"
    return "".join(chars[i] if (val & (1 << i)) else "." for i in range(8))


def bfs_zp_unconditional(target_val):
    """Shortest opcode sequence starting with an unconditional store (STA=$06,
    STX=$FF, STY=$32) so initial RAM contents at the target byte do not matter.
    """
    q = deque([
        (0x06, [0x8D]),
        (0xFF, [0x8E]),
        (0x32, [0x8C]),
    ])
    seen = {0x06, 0xFF, 0x32}
    for v, path in list(q):
        if v == target_val:
            return path
    while q:
        v, path = q.popleft()
        for nv, op in (
            ((v + 1) & 0xFF, 0xEE),
            ((v - 1) & 0xFF, 0xCE),
            ((v << 1) & 0xFF, 0x0E),
            ((v >> 1) & 0xFF, 0x4E),
        ):
            if nv == target_val:
                return path + [op]
            if nv not in seen:
                seen.add(nv)
                q.append((nv, path + [op]))
    raise RuntimeError(f"No BFS path -> {target_val:02X}")


def build_fm2_with_stage1(stage1_bin, base_addr=0x0080, out_fm2=None):
    with open(MOVIES_DIR / "smb1_ace_prefix.fm2") as f:
        lines = f.readlines()
    header = [l for l in lines if not l.startswith("|")]
    prefix = [l for l in lines if l.startswith("|")][:3532]

    # Clear SMB1 $074A/$074B Start/Select ($30) edge-trigger mask on the first ACE frame.
    ace_frames = [f"|0|{enc_fm2(0xCD)}|{enc_fm2(0x0A)}||\n"]
    mask1, mask2 = 0x00, 0x00

    def emit_pair(j1, j2):
        nonlocal mask1, mask2
        if ((j1 & 0x30) & mask1) or ((j2 & 0x30) & mask2):
            ace_frames.append(f"|0|{enc_fm2(0xCD)}|{enc_fm2(0x0A)}||\n")
            mask1, mask2 = 0x00, 0x00
        ace_frames.append(f"|0|{enc_fm2(j1)}|{enc_fm2(j2)}||\n")
        mask1 = j1 & 0x30
        mask2 = j2 & 0x30

    for i, b in enumerate(stage1_bin):
        addr = base_addr + i
        for op in bfs_zp_unconditional(b):
            emit_pair(op, addr)

    # JMP $0080 ($4C $80 $00); $06FE already holds $00.
    emit_pair(0x4C, base_addr)

    for _ in range(20):
        ace_frames.append("|0|........|........||\n")

    if out_fm2:
        with open(out_fm2, "w") as f:
            f.writelines(header)
            f.writelines(prefix)
            f.writelines(ace_frames)
    return len(prefix), len(ace_frames)


def smb_tile(ch):
    if "0" <= ch <= "9":
        return ord(ch) - ord("0")
    if "A" <= ch <= "Z":
        return ord(ch) - ord("A") + 0x0A
    if ch == " ":
        return 0x24
    if ch == "-":
        return 0x28
    if ch == "!":
        return 0x2B
    if ch == ".":
        return 0xAF
    return 0x24


def smb_str(s, width=None):
    if width is not None:
        s = s.ljust(width)[:width]
    return bytes(smb_tile(c) for c in s)


class StrobeTape:
    """Flat sequence of (Port 1, Port 2) controller port strobe byte pairs."""

    def __init__(self):
        self.buf = bytearray()

    def push_aligned(self, data: bytes):
        self.buf.extend(data)
        if len(self.buf) % 2 == 1:
            self.buf.append(0x00)

    def push_p1_frame(self, p1_byte: int):
        assert len(self.buf) % 2 == 0
        self.buf.append(p1_byte & 0xFF)
        self.buf.append(0x00)


def emit_typing(tape: StrobeTape, cur_r, cur_c, text, idle_frames=12):
    for _ in range(idle_frames):
        tape.push_p1_frame(0x00)
    for ch in text:
        if ch == " ":
            tape.push_p1_frame(BTN_SEL)
            for _ in range(5):
                tape.push_p1_frame(0x00)
            continue
        tr, tc = KEY_POS[ch]
        dr_d = (tr - cur_r) % 4
        dr_u = (cur_r - tr) % 4
        if dr_d <= dr_u:
            for _ in range(dr_d):
                tape.push_p1_frame(BTN_D)
                tape.push_p1_frame(0x00)
                tape.push_p1_frame(0x00)
        else:
            for _ in range(dr_u):
                tape.push_p1_frame(BTN_U)
                tape.push_p1_frame(0x00)
                tape.push_p1_frame(0x00)
        cur_r = tr

        dc_r = (tc - cur_c) % 10
        dc_l = (cur_c - tc) % 10
        if dc_r <= dc_l:
            for _ in range(dc_r):
                tape.push_p1_frame(BTN_R)
                tape.push_p1_frame(0x00)
                tape.push_p1_frame(0x00)
        else:
            for _ in range(dc_l):
                tape.push_p1_frame(BTN_L)
                tape.push_p1_frame(0x00)
                tape.push_p1_frame(0x00)
        cur_c = tc

        tape.push_p1_frame(BTN_A)
        for _ in range(5):
            tape.push_p1_frame(0x00)

    for _ in range(12):
        tape.push_p1_frame(0x00)
    tape.push_p1_frame(BTN_START)
    return cur_r, cur_c


def build_nametable():
    nt = bytearray([0x24] * 960)
    ap = [[0] * 16 for _ in range(15)]

    def put(row, col, text, pal=0):
        for i, ch in enumerate(text):
            c = col + i
            if 0 <= row < 30 and 0 <= c < 32:
                nt[row * 32 + c] = smb_tile(ch)
                ap[row // 2][c // 2] = pal

    put(2, 6, "MARIO-GPT", pal=0)
    put(2, 20, "6K 2-BIT", pal=1)
    put(4, 3, "-" * 26, pal=3)
    put(6, 3, "ASK", pal=1)
    for c2 in range(4, 15):
        ap[3][c2] = 0
    put(8, 3, "MARIO", pal=2)
    for c2 in range(0, 16):
        ap[5][c2] = 0
    put(12, 3, "-" * 26, pal=3)

    rows_txt = [
        "ABCDEFGHIJ",
        "KLMNOPQRST",
        "UVWXYZ0123",
        "456789.!  ",
    ]
    for r, rtxt in enumerate(rows_txt):
        y = 16 + r * 2
        for c, ch in enumerate(rtxt):
            put(y, 6 + c * 2, ch, pal=3)

    put(25, 4, "A TYPE  B DEL  START ASK", pal=3)
    put(27, 4, "ZERO STREAMING  2KB RAM ", pal=3)

    attr = bytearray(64)
    for by in range(8):
        for bx in range(8):
            tl = ap[by * 2][bx * 2]
            tr = ap[by * 2][bx * 2 + 1]
            bl = ap[by * 2 + 1][bx * 2] if by * 2 + 1 < 15 else 0
            br = ap[by * 2 + 1][bx * 2 + 1] if by * 2 + 1 < 15 else 0
            attr[by * 8 + bx] = tl | (tr << 2) | (bl << 4) | (br << 6)
    return bytes(nt) + bytes(attr)


def build_all(questions=None):
    if questions is None:
        questions = ["WHO ARE YOU", "NO STREAM", "HOW DO YOU RUN", "PEACH"]

    s1 = (BUILD_DIR / "stage1_subframe.bin").read_bytes()
    s15 = (BUILD_DIR / "stage15_loader.bin").read_bytes()
    kern = (BUILD_DIR / "mario_gpt.bin").read_bytes()
    stub = (BUILD_DIR / "wh_stub.bin").read_bytes()

    assert len(s15) == 512, f"stage15_loader must be 512 B, got {len(s15)}"
    assert len(kern) == 960, f"mario_gpt must be 960 B, got {len(kern)}"
    assert len(stub) == 64, f"wh_stub must be 64 B, got {len(stub)}"

    n_pre, n_ace = build_fm2_with_stage1(s1, 0x0080, MOVIES_DIR / "mario_gpt.fm2")
    print(f"Built movies/mario_gpt.fm2: prefix={n_pre}, stage1_ace={n_ace} frames")

    M = mr.load_model()
    wx_bytes = mr.pack_2bit_rows(M["wx"])  # 480 B -> PPU $2400..$25DF
    wo_bytes = mr.pack_2bit_rows(M["wo"])  # 480 B -> PPU $25E0..$27BF
    wh_bytes = mr.pack_2bit_rows(M["wh"])  # 576 B -> RAM $05C0..$07FF
    bh_bytes = bytes(int(v) & 0xFF for v in M["bh"])  # 48 B -> RAM $0178..$01A7
    bo_bytes = bytes(int(v) & 0xFF for v in M["bo"])  # 40 B -> RAM $01A8..$01CF

    tape = StrobeTape()
    tape.push_aligned(s15)

    s15_pal = bytes([
        0x0F, 0x30, 0x10, 0x00,
        0x0F, 0x27, 0x37, 0x16,
        0x0F, 0x26, 0x37, 0x16,
        0x0F, 0x10, 0x00, 0x0F,
    ])
    tape.push_aligned(s15_pal)
    tape.push_aligned(smb_str("PROGRAMMING 6502 RAM", 20))
    tape.push_aligned(smb_str("MARIO-GPT 6K RAMONLY", 20))
    tape.push_aligned(kern.ljust(1024, b"\x00"))

    mario_pal = bytes([
        0x0F, 0x30, 0x10, 0x00,
        0x0F, 0x27, 0x37, 0x17,
        0x0F, 0x26, 0x37, 0x16,
        0x0F, 0x10, 0x00, 0x27,
        0x0F, 0x16, 0x37, 0x17,
        0x0F, 0x27, 0x37, 0x28,
        0x0F, 0x30, 0x10, 0x00,
        0x0F, 0x26, 0x37, 0x16,
    ])
    tape.push_aligned(mario_pal)
    tape.push_aligned(build_nametable())
    tape.push_aligned(wx_bytes + wo_bytes + bytes(64))
    tape.push_aligned(bh_bytes + bo_bytes)
    tape.push_aligned(bytes([13, 0x3A, 0, 24, 13, 0x37, 0, 32, 21, 0x4F, 0, 24, 21, 0x4F, 0x40, 32]))
    tape.push_aligned(stub)
    tape.push_aligned(wh_bytes)

    boot_bytes = len(tape.buf)
    boot_strobes = boot_bytes // 2
    assert boot_bytes == 4416, f"Expected 4416 boot bytes, got {boot_bytes}"

    expected = []
    cur_r, cur_c = 0, 0
    runner = mr.MarioGPTRunner(M)
    for qi, q_raw in enumerate(questions):
        q = q_raw.upper().strip()
        if qi > 0:
            for _ in range(85):
                tape.push_p1_frame(0x00)
            tape.push_p1_frame(BTN_B)
            tape.push_p1_frame(0x00)
        cur_r, cur_c = emit_typing(tape, cur_r, cur_c, q, idle_frames=(22 if qi == 0 else 10))
        ans = runner.answer(q)
        expected.append({"q": q, "a": ans})
        print(f"  Q{qi + 1}: {q!r:16s} -> expected {ans!r} (0 streamed weight bytes)")

    for _ in range(95):
        tape.push_p1_frame(0x00)

    for i in range(boot_bytes + 1, len(tape.buf), 2):
        assert tape.buf[i] == 0x00, f"Non-zero Port 2 byte at offset {i}"

    tape_path = MOVIES_DIR / "mario_gpt_subframe.bin"
    tape_path.write_bytes(tape.buf)
    (MOVIES_DIR / "mario_gpt_meta.json").write_text(json.dumps({
        "questions": expected,
        "boot_bytes": boot_bytes,
        "boot_strobes": boot_strobes,
        "total_strobes": len(tape.buf) // 2,
        "total_bytes": len(tape.buf),
        "weight_bytes_during_inference": 0,
    }, indent=2) + "\n")
    print(f"Wrote {tape_path}: {len(tape.buf):,} bytes ({boot_strobes:,} boot strobes + {(len(tape.buf) - boot_bytes) // 2:,} 60 Hz P1 frames)")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Build Mario-GPT ACE movie and boot tape")
    ap.add_argument("--questions", nargs="+", help="Uppercase prompts (e.g. 'WHO ARE YOU' 'NO STREAM' 'PEACH')")
    args = ap.parse_args()
    build_all(args.questions)
