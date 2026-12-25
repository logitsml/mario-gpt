# Mario-GPT

> [!IMPORTANT]
> **Not affiliated with Nintendo in any way.**
> This is an independent, non-commercial research and educational demonstration and is not endorsed by, sponsored by, or associated with Nintendo Co., Ltd. or Nintendo of America Inc. No Nintendo ROMs, game code, graphics, audio, or copyrighted assets are included in this repository. Running it requires your own legally obtained copy of *Super Mario Bros.* See [Legal disclaimer](#legal-disclaimer) for full details.

Mario-GPT runs a small language model inside an unmodified 1985 *Super Mario Bros.* NES cartridge, booted from power-on Frame 0 using only controller inputs with no resets and no ROM patches.

The model (`6,232` parameters, `1,624` bytes of 2-bit weights) and its `953`-byte 6502 inference engine fit completely inside the stock NES's 2 KB of CPU work RAM (`$0000-$07FF`) and spare PPU nametable VRAM (`$2400-$27BF`). After a one-time `4,416`-byte (`2,208`-strobe) boot load over Ports 1 and 2, Port 2 (`$4017`) is never read again. You type questions with a standard Controller 1 gamepad and Mario-GPT generates answers on the 1.79 MHz 6502 at real-time speed (`19` NES frames per token, ~`3.2` tokens/s at 60 Hz) with zero controller streaming during generation.

## Screenshots

| Live generation at `1x` real time (`0` strobes/f) | World 1-2 VRAM overflow (`$06FC` ACE) |
| --- | --- |
| ![Mario-GPT generating ZERO STREAMING with both controllers idle at 1x real time](assets/mario_gpt_live.png) | ![World 1-2 VRAM overflow injecting Stage-1 bootloader via Ports 1 and 2](assets/mario_gpt_ace.png) |

| One-time 4.3 KB RAM+VRAM boot load | Completed exchange (`0` Port-2 reads after boot) |
| --- | --- |
| ![Stage-1.5 loader writing Mario-GPT into $0200-$07FF](assets/mario_gpt_prog.png) | ![Mario-GPT answering PEACH with ANOTHER CASTLE with Port 2 idle](assets/mario_gpt_answer.png) |

## Verified outputs

Every token below ran on the 6502 CPU in Mesen 2.1.1 from power-on Frame 0 in a single continuous run (`2,208` boot strobes = `4.3 KB` once, `0` Port-2 reads after `$0200`, `0` controller strobes during inference) and matches `scripts/mario_gpt_ref.py` bit for bit:

| Prompt | 6502 Output | Generation time (60 Hz) |
| --- | --- | --- |
| `WHO ARE YOU` | `ITS A ME MARIO!` | 6.65 s |
| `NO STREAM` | `ZERO STREAMING!` | 6.38 s |
| `HOW DO YOU RUN` | `ONLY 2KB RAM!` | 6.42 s |
| `PEACH` | `ANOTHER CASTLE!` | 5.85 s |

## Prerequisites

- **Your own legal copy of *Super Mario Bros.* (NTSC, World / Japan-USA PRG0)** placed at `roms/smb1.nes`. This repository does not distribute any copyrighted game ROM.
- **[Mesen 2](https://github.com/SourMesen/Mesen2)** (tested on Mesen 2.1.1) to play back, verify, or interact with Mario-GPT live.
- **Python 3.10+** with `numpy` and `Pillow` (`pip install -r requirements.txt`) to run the integer reference, rebuild tapes with custom prompts, or render videos.
- **`cc65` (`ca65` and `ld65`)** only if you modify and reassemble the 6502 source in `asm/`.
- **`ffmpeg`** only if you want to capture lossless runs and render the 1080p60 side-by-side MP4 video.

Verify your ROM matches the expected PRG+CHR revision before running:

```bash
python3 scripts/verify_rom.py roms/smb1.nes
```

Expected PRG+CHR body MD5 (excluding the 16-byte iNES header): `8e3630186e35d477231bf8fd50e54cdd` (`base64:jjYwGG411HcjG/j9UOVM3Q==`).

## Quickstart: run in Mesen 2

Pre-built `movies/mario_gpt.fm2` and `movies/mario_gpt_subframe.bin` files are included, so you can run Mario-GPT without installing `cc65` or rebuilding weights.

### Option A: Mesen 2 GUI (watch the demo or type your own prompts)

1. Open Mesen 2 and configure three settings so the power-on World 1-2 TAS stays synchronized:
   - **Settings -> Preferences -> Advanced:** enable **Allow scripts to access I/O and OS functions**.
   - **Settings -> NES -> Input:** enable **Allow invalid input (Up+Down / Left+Right)** (required by `$06FC` opcode bytes).
   - **Settings -> NES -> Emulation:** set **RAM power-on state** to **All 0s** and disable randomized CPU/PPU alignment.
2. Open `roms/smb1.nes`.
3. Open **Debug -> Script Window -> File -> Open** and select `lua/play_demo.lua`.
   - To type your own prompts live on Controller 1 after the 4.3 KB boot finishes, set `INTERACTIVE = true` at the top of `lua/play_demo.lua` (or launch Mesen with `INTERACTIVE=1`).
4. Click **Run** in the Script Window, then select **Emulation -> Power Cycle** so the speedrun starts at Frame 0.

Controls on the Mario-GPT screen (Port 1 only): D-pad moves the cursor, **A** types a character, **SELECT** inserts a space, **B** backspaces (or clears the finished answer), and **START** runs inference.

### Option B: Headless CLI verification

Run the full power-on verification from the terminal using Mesen's `--testrunner` (asserts `p2_reads_after_boot == 0` and `infer_strobes == 0`):

```bash
make play MESEN=/path/to/Mesen ROM=roms/smb1.nes
```

> Note for headless mode: Mesen reads `AllowIoOsAccess` from `settings.json` in its config directory (or alongside the binary in portable mode). Enable script I/O access once in Preferences or set `"AllowIoOsAccess": true` in `settings.json`.

## Rebuilding from source and custom prompts

Install Python dependencies and `cc65` (`brew install cc65` on macOS, `apt install cc65` on Debian/Ubuntu):

```bash
pip install -r requirements.txt
make asm      # Assemble Stage-1, Stage-1.5 loader, Wh stub, and Mario-GPT (953 B)
make ref      # Run the pure-integer 6502 reference check (20/24 exact matches)
make build    # Regenerate movies/mario_gpt.fm2 and movies/mario_gpt_subframe.bin
```

Pass custom uppercase prompts (characters `0-9 A-Z space !`, up to 18 characters):

```bash
python3 scripts/build_mario_gpt.py --questions "WHO ARE YOU" "LUIGI" "STAR" "ACE"
```

To retrain Mario-GPT with your own Q&A pairs, edit `QA_PAIRS` in `scripts/mario_gpt_ref.py`, install PyTorch (`pip install torch`), and run:

```bash
python3 scripts/train_mario_gpt.py
python3 scripts/build_mario_gpt.py
```

## Capturing and rendering the 1080p60 video

`lua/capture_run.lua` records lossless 256×240 RGB frames, per-frame telemetry (`captures/mario_gpt_telem.bin`), and every 2A03 APU register write (`captures/mario_gpt_apu.bin`). `scripts/render_videos.py` composites the final 1080p60 MP4 with synthesized 4-channel NES audio:

```bash
mkdir -p captures
mkfifo captures/mario_gpt.fifo
ffmpeg -y -f rawvideo -pix_fmt rgb24 -s 256x240 -r 60 -i captures/mario_gpt.fifo \
  -c:v libx264rgb -crf 0 -preset ultrafast captures/mario_gpt_raw.mkv &
FFPID=$!

/path/to/Mesen --testrunner --timeout=600 \
  --nes.region=Ntsc --nes.ramPowerOnState=AllZeros \
  --nes.randomizeCpuPpuAlignment=false --nes.randomizeMapperPowerOnState=false \
  --nes.consoleType=Nes001 --nes.autoConfigureInput=false \
  --nes.port1.type=NesController --nes.port2.type=NesController \
  --nes.expPort.type=None --nes.allowInvalidInput=true \
  roms/smb1.nes lua/capture_run.lua
wait $FFPID && rm -f captures/mario_gpt.fifo

python3 scripts/render_videos.py mario_gpt_twitter.mp4
```

## Repository layout

| Path | Contents |
| --- | --- |
| `asm/` | Stage-1 Zero-Page receiver (`stage1_subframe.s`), Stage-1.5 loader (`stage15_loader.s`), one-time `Wh` stub (`wh_stub.s`), and the 953-byte Mario-GPT kernel (`mario_gpt.s`) |
| `scripts/` | Pure-integer reference (`mario_gpt_ref.py`), QAT trainer (`train_mario_gpt.py`), movie/tape builder (`build_mario_gpt.py`), ROM verifier (`verify_rom.py`), 2A03 audio synth (`synth_2a03.py`), and video compositor (`render_videos.py`) |
| `lua/` | Mesen 2 playback/interactive script (`play_demo.lua`) and lossless capture harness (`capture_run.lua`) |
| `models/` | Quantized 2-bit Mario-GPT weights (`mario_gpt_weights.npz`, 2.9 KB) |
| `movies/` | Ready-to-run `mario_gpt.fm2`, `mario_gpt_subframe.bin`, metadata, and the 3,532-frame World 1-2 ACE prefix |
| `docs/` | Memory map, boot chain, and fixed-point arithmetic notes in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) |
| `roms/` | Placeholder for your own legal `smb1.nes` dump (`roms/*.nes` is gitignored) |

## Technical notes and credits

- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) details the World 1-2 `$06FC` boot chain, RAM/VRAM memory map, 2-bit integer arithmetic, and VBlank PPU read timing.
- The World 1-1/1-2 VRAM overflow ACE prefix (`movies/smb1_ace_prefix.fm2`) builds on the SMB1 ACE TAS community's `$06FC` exploit and [Mikola Lysenko's `ratnes`](https://github.com/mikolalysenko/ratnes) technique for arbitrary code execution in *Super Mario Bros.*

## Legal disclaimer

- **Not affiliated with Nintendo in any way.** This is an independent, non-commercial research and educational demonstration. It is not endorsed by, sponsored by, or associated with Nintendo Co., Ltd. or Nintendo of America Inc.
- **Trademarks:** *Nintendo*, *Nintendo Entertainment System (NES)*, *Super Mario Bros.*, *Mario*, and related names and characters are trademarks or registered trademarks of Nintendo. All trademarks belong to their respective owners and are referenced strictly for identification and compatibility.
- **No copyrighted game data:** This repository contains no Nintendo ROM files, PRG-ROM code, CHR-ROM graphics, sound data, or modified game binaries. Every `.s`, `.py`, `.lua`, `.npz`, `.fm2`, and `.bin` file in this repository is original assembly, Python/Lua tooling, newly trained model weights, or controller input sequences. Running the demo requires your own legally obtained copy of *Super Mario Bros.*
- **License and warranty:** The original code and weights in this repository are released under the [MIT License](LICENSE) and provided "as is", without warranty of any kind. You are solely responsible for ensuring your use complies with applicable copyright and local laws.
