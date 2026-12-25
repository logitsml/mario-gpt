# Architecture notes

Mario-GPT boots on an unmodified NTSC *Super Mario Bros.* (1985) cartridge (`PRG0` / `World`) using only controller inputs on Ports 1 and 2 (`$4016` and `$4017`). The NES provides 2,048 bytes of CPU work RAM (`$0000-$07FF`), 2,048 bytes of PPU nametable RAM (`$2000-$27FF`), a 1.79 MHz MOS 6502 (Ricoh 2A03) without hardware multiply or divide, and 8 KB of fixed CHR-ROM tiles baked into the cartridge.

## Boot chain (power-on to `$0200`)

```text
Power-on Frame 0
  -> World 1-1 & 1-2 TAS (frames 0..3531, standard 60 Hz FM2)
  -> World 1-2 VRAM buffer overflow redirects NMI execution to $06FC
  -> Stage-1 synthesis (frames 3532..4031, 500 frames at 60 Hz)
       Each frame writes Port 1 -> $06FC and Port 2 -> $06FD; the CPU executes
       those two bytes as one 2-byte instruction (with $06FE = $00), writing a
       60-byte boot receiver into Zero Page ($0080-$00BB), then JMP $0080.
  -> Stage-1.5 loader ($0600-$07FF, 512 bytes loaded via $4016/$4017)
       Draws a live progress bar while writing the 953-byte Mario-GPT kernel
       into $0200-$05B8, then loads the palette ($3F00), visible nametable
       ($2000-$23FF), PPU weights Wx/Wo ($2400-$27BF), biases ($0178-$01CF),
       OAM Mario sprite, and a 59-byte stub into $00C0-$00FA.
  -> One-time Wh stub ($00C0-$00FA)
       Loads the 576-byte recurrent matrix Wh into $05C0-$07FF (overwriting
       Stage-1.5), then jumps to $0200.
  -> Mario-GPT ($0200-$05B8)
       Polls standard 60 Hz Controller 1 ($4016) only. Port 2 ($4017) is never
       read again, and inference performs zero controller strobes.
```

The entire one-time boot payload after Stage-1 is `4,416` bytes (`2,208` controller strobes, completed in `78` NES frames).

### Unconditional Stage-1 synthesis

At the `$06FC` NMI entry point, CPU registers hold `A = $06`, `X = $FF`, and `Y = $32`. Every target byte of `asm/stage1_subframe.s` is synthesized at `$0080+i` via breadth-first search starting from an unconditional store (`STA zp`, `STX zp`, or `STY zp`), followed by `INC`/`DEC`/`ASL`/`LSR` zero-page instructions. Because the sequence never reads prior RAM contents at `$0080-$00BB`, the resulting 60-byte receiver matches byte for byte regardless of initial RAM values. A leading `CMP $000A` (`$CD $0A`) clears SMB1's Start/Select edge-trigger mask (`$074A/$074B`) before any opcode using bits 4 or 5 executes.

## Pure-integer 2-bit RNN arithmetic

Mario-GPT is a 48-dimensional recurrent language model over a 40-token vocabulary (`0-9`, `A-Z`, space, `?`, `!`, `\n`), totaling `6,232` parameters (`1,624` packed weight bytes):

- `Wx` (`40 × 48`, 2-bit): `480` bytes in spare PPU Nametable 1 (`$2400-$25DF`)
- `Wo` (`40 × 48`, 2-bit): `480` bytes in spare PPU Nametable 1 (`$25E0-$27BF`)
- `Wh` (`48 × 48`, 2-bit): `576` bytes in CPU RAM (`$05C0-$07FF`)
- `bh` (`48`, `int8`) + `bo` (`40`, `int8`): `88` bytes in CPU Page 1 (`$0178-$01CF`)

Every weight matrix uses four symmetric 2-bit codes packed four per byte LSB-first:

| 2-bit code | `Wh` / `Wo` value | `Wx` value |
| --- | --- | --- |
| `0` (`00`) | `-2` | `-16` |
| `1` (`01`) | `-1` | `-8` |
| `2` (`10`) | `+1` | `+8` |
| `3` (`11`) | `+2` | `+16` |

Because hidden activations `h[i]` stay clamped in `[-7..+7]`, `2 * h[i]` stays in `[-14..+14]` and fits in signed `int8`. In `dot_q2_48` (`asm/mario_gpt.s`), each weight requires at most one left shift (`ASL A` for codes `0` and `3`), one two's-complement negation (for codes `0` and `1`), and one signed 16+8 accumulation — no lookup table, hardware multiplier, divider, or softmax.

At each step `t`:

1. Read the 12-byte packed `Wx[tok]` row from PPU `$2400 + tok * 12` into `PPU_BUF` during one VBlank.
2. For each row `r = 0..47`, compute `pre = dot_q2_48(h, Wh[r]) + Wx[tok, r] + bh[r]`, take the truncating arithmetic shift `asr_trunc(pre, 3)`, and clamp to `[-7..+7]`.
3. During prompt ingestion (`Z_STEP < Z_TOTAL_P - 1`), skip `Wo` and loop immediately to the next prompt character.
4. Once prompt ingestion reaches `'\n'` and for every generated token, read `Wo` from PPU `$25E0-$27BF` in five 96-byte VBlank chunks (`8` rows per chunk), evaluate `logit[c] = dot_q2_48(h, Wo[c]) + bo[c]`, and keep the signed 16-bit argmax.

## Memory map

| Address range | Size | Contents |
| --- | --- | --- |
| `$0000-$001F` | 32 B | Zero-page pointers, accumulators, cursor and step state |
| `$0020-$0037` | 24 B | `PROMPT_BUF` (typed prompt + `?\n`) |
| `$0050-$00AF` | 96 B | `H_VEC` (48 B current hidden state) + `H_NEXT` (48 B next state) |
| `$00C0-$00FF` | 64 B | One-time `wh_stub.bin` during boot only (unused after `$0200`) |
| `$0100-$015F` | 96 B | `PPU_BUF` (12 B `Wx[tok]` or 96 B = 8 rows of `Wo` per VBlank) |
| `$0178-$01CF` | 88 B | `BH_TBL` (48 B hidden biases) + `BO_TBL` (40 B output biases) |
| `$01D0-$01FF` | 48 B | 6502 hardware stack (`SP = $FF`) |
| `$0200-$05BF` | 960 B | Mario-GPT engine + Port-1 keyboard UI (`asm/mario_gpt.s`, 953 B assembled) |
| `$05C0-$07FF` | 576 B | `WH_TBL` (`48 × 12 B` packed 2-bit recurrent weights, overwrites Stage-1.5) |
| PPU `$2000-$23FF` | 1,024 B | Visible Mario-GPT nametable and attributes |
| PPU `$2400-$25DF` | 480 B | `Wx` (`40 × 12 B` packed 2-bit input embeddings, scaled ×8) |
| PPU `$25E0-$27BF` | 480 B | `Wo` (`40 × 12 B` packed 2-bit output projection) |

## VBlank timing

An NTSC NES VBlank lasts 2,273 CPU cycles. `read_ppu_buf` polls `BIT $2002` twice so every PPU transfer begins on dot 1 of a fresh VBlank, then copies either 12 bytes (`Wx`) or 96 bytes (`Wo`) out of `$2007` and restores `$2000/$2005` scroll registers. A 96-byte transfer takes ~1,687 CPU cycles (leaving ~586 cycles of margin inside VBlank), so background rendering and the Mario/coin OAM sprites stay active throughout inference with no screen flicker. Each generated character takes 19 NES frames (~3.2 tokens/s at 60 Hz).
