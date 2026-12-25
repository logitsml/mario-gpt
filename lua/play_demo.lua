-- Mesen 2 playback, verification, and interactive runner for Mario-GPT.
--
-- GUI usage:
--   1. In Mesen 2: Settings -> Preferences -> Advanced -> Allow scripts to access I/O & OS functions.
--   2. Settings -> NES -> Input -> enable "Allow invalid input (Up+Down / Left+Right)".
--   3. Settings -> NES -> Emulation -> Power-on RAM state = All 0s; disable randomized CPU/PPU alignment.
--   4. Load roms/smb1.nes, then open Debug -> Script Window -> File -> Open -> lua/play_demo.lua -> Run.
--   5. Reset the console (Emulation -> Power Cycle) so the run begins cleanly at Frame 0.
--   - Set INTERACTIVE = true below (or INTERACTIVE=1 in the environment) to hand Controller 1
--     straight back to your keyboard or gamepad as soon as the 4.3 KB boot finishes.
--
-- Headless CLI usage (via Makefile):
--   make play MESEN=/path/to/Mesen ROM=roms/smb1.nes

local INTERACTIVE = (os.getenv("INTERACTIVE") == "1")
local HEADLESS    = (os.getenv("HEADLESS") == "1") and not INTERACTIVE

local function get_repo_root()
    local src = debug.getinfo(1, "S").source
    if src:sub(1, 1) == "@" then src = src:sub(2) end
    src = src:gsub("\\", "/")
    local dir = src:match("^(.*)/[^/]+$") or "."
    return dir:match("^(.*)/lua$") or dir
end

local ROOT = get_repo_root()
local FM2_PATH  = ROOT .. "/movies/mario_gpt.fm2"
local TAPE_PATH = ROOT .. "/movies/mario_gpt_subframe.bin"

local function log_msg(s)
    if emu.log then emu.log(s) end
    io.write(s .. "\n")
    io.flush()
end

-- Load FM2 World 1-1/1-2 speedrun + Stage-1 $06FC ACE prefix
local pads1, pads2, n_fm2 = {}, {}, 0
for line in io.lines(FM2_PATH) do
    if line:sub(1, 1) == "|" then
        n_fm2 = n_fm2 + 1
        local p1, p2 = line:sub(4, 11), line:sub(13, 20)
        local function parse_pad(s)
            return {
                right  = (s:byte(1) == 82),
                left   = (s:byte(2) == 76),
                down   = (s:byte(3) == 68),
                up     = (s:byte(4) == 85),
                start  = (s:byte(5) == 84),
                select = (s:byte(6) == 83),
                b      = (s:byte(7) == 66),
                a      = (s:byte(8) == 65),
            }
        end
        pads1[n_fm2] = parse_pad(p1)
        pads2[n_fm2] = parse_pad(p2)
    end
end

-- Load one-time boot + Port-1 demo tape
local tf = assert(io.open(TAPE_PATH, "rb"), "Missing tape file: " .. TAPE_PATH)
local tape = tf:read("*a")
tf:close()
local tape_len, tape_pos = #tape, 1

local rev8 = {}
for b = 0, 255 do
    local r = 0
    for i = 0, 7 do
        if (b & (1 << (7 - i))) ~= 0 then r = r | (1 << i) end
    end
    rev8[b] = r
end

local frame, poll_frame = 0, 0
local tasbot, strobe, sh1, sh2 = false, 0, 0xFF, 0xFF
local strobes_total, p2_reads_after_boot, infer_strobes = 0, 0, 0
local hit_ace, hit_s1, hit_s15, hit_s2 = false, false, false, false
local user_takeover = false
local last_alen, last_mode = -1, -1
local finished = false

log_msg(string.format("[mario_gpt] Loaded %d FM2 frames and %d controller strobes (%s)",
    n_fm2, tape_len // 2, ROOT))

emu.addMemoryCallback(function()
    if not hit_ace then
        hit_ace = true
        log_msg(string.format("[f=%d] World 1-2 VRAM overflow -> $06FC ACE active", frame))
    end
end, emu.callbackType.exec, 0x06FC)

emu.addMemoryCallback(function()
    if not hit_s1 then
        hit_s1 = true
        tasbot = true
        log_msg(string.format("[f=%d] Stage-1 boot receiver at $0080 active", frame))
    end
end, emu.callbackType.exec, 0x0080)

emu.addMemoryCallback(function()
    if hit_s1 and not hit_s15 then
        hit_s15 = true
        log_msg(string.format("[f=%d] Stage-1.5 RAM+VRAM loader at $0600 active (strobes=%d)", frame, strobes_total))
    end
end, emu.callbackType.exec, 0x0600)

emu.addMemoryCallback(function()
    if hit_s15 and not hit_s2 then
        hit_s2 = true
        if INTERACTIVE then
            tasbot = false
            user_takeover = true
            log_msg(string.format("[f=%d] Mario-GPT booted at $0200 (boot_strobes=%d) -> live user input on Port 1 (Port 2 offline)",
                frame, strobes_total))
        else
            log_msg(string.format("[f=%d] Mario-GPT booted at $0200 (boot_strobes=%d)", frame, strobes_total))
        end
    end
end, emu.callbackType.exec, 0x0200)

emu.addMemoryCallback(function(addr, val)
    if not tasbot then return end
    local b = val & 1
    if strobe == 1 and b == 0 then
        strobes_total = strobes_total + 1
        if hit_s2 and emu.read(0x000F, emu.memType.nesMemory) == 1 then
            infer_strobes = infer_strobes + 1
        end
        if tape_pos + 1 <= tape_len then
            local b1, b2 = tape:byte(tape_pos, tape_pos + 1)
            tape_pos = tape_pos + 2
            sh1, sh2 = rev8[b1], rev8[b2]
        else
            sh1, sh2 = 0, 0
        end
    end
    strobe = b
end, emu.callbackType.write, 0x4016)

emu.addMemoryCallback(function()
    if not tasbot then return end
    local bit = sh1 & 1
    sh1 = (sh1 >> 1) | 0x80
    return 0x40 | bit
end, emu.callbackType.read, 0x4016)

emu.addMemoryCallback(function()
    if hit_s2 then
        p2_reads_after_boot = p2_reads_after_boot + 1
    end
    if not tasbot then return end
    local bit = sh2 & 1
    sh2 = (sh2 >> 1) | 0x80
    return 0x40 | bit
end, emu.callbackType.read, 0x4017)

emu.addEventCallback(function()
    if not tasbot and not user_takeover then
        local idx = poll_frame + 1 + 2
        if pads1[idx] then
            emu.setInput(pads1[idx], 0, 0)
            emu.setInput(pads2[idx], 0, 1)
        end
        poll_frame = poll_frame + 1
    end
end, emu.eventType.inputPolled)

emu.addEventCallback(function()
    frame = frame + 1
    if hit_s2 then
        local mode = emu.read(0x000F, emu.memType.nesMemory)
        local alen = emu.read(0x000E, emu.memType.nesMemory)
        local best = emu.read(0x0012, emu.memType.nesMemory)
        if mode == 1 and alen ~= last_alen and alen > 0 then
            last_alen = alen
            log_msg(string.format("[f=%d] token #%d id=%d (strobes=%d/%d)",
                frame, alen, best, strobes_total, tape_len // 2))
        end
        if last_mode == 1 and (mode == 0 or mode == 2) then
            last_alen = -1
            log_msg(string.format("[f=%d] exchange finished (strobes=%d/%d)",
                frame, strobes_total, tape_len // 2))
        end
        last_mode = mode
    end

    if not finished and not user_takeover and tape_pos > tape_len and frame > 4500 then
        finished = true
        log_msg(string.format("[f=%d] COMPLETE: consumed %d/%d strobes (p2_reads_after_boot=%d, infer_strobes=%d)",
            frame, strobes_total, tape_len // 2, p2_reads_after_boot, infer_strobes))
        assert(p2_reads_after_boot == 0, "Expected 0 Port-2 reads after boot")
        assert(infer_strobes == 0, "Expected 0 controller strobes during inference")
        if HEADLESS then
            emu.stop(0)
        end
    end
end, emu.eventType.endFrame)
