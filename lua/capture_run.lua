-- Lossless capture harness for Mario-GPT on Mesen 2.
-- Streams 256x240 RGB frames to captures/mario_gpt.fifo and logs per-frame telemetry
-- plus every 2A03 APU register write ($4000..$4015) for scripts/render_videos.py.
--
-- Usage:
--   mkdir -p captures && mkfifo captures/mario_gpt.fifo
--   ffmpeg -y -f rawvideo -pix_fmt rgb24 -s 256x240 -r 60 -i captures/mario_gpt.fifo \
--          -c:v libx264rgb -crf 0 -preset ultrafast captures/mario_gpt_raw.mkv &
--   Mesen --testrunner ... roms/smb1.nes lua/capture_run.lua

local function get_repo_root()
    local src = debug.getinfo(1, "S").source
    if src:sub(1, 1) == "@" then src = src:sub(2) end
    src = src:gsub("\\", "/")
    local dir = src:match("^(.*)/[^/]+$") or "."
    return dir:match("^(.*)/lua$") or dir
end

local ROOT = get_repo_root()
local CAP  = ROOT .. "/captures/mario_gpt"

local log   = assert(io.open(CAP .. "_capture.log", "w"))
local ff    = assert(io.open(CAP .. ".fifo", "wb"))
local telem = assert(io.open(CAP .. "_telem.bin", "wb"))
local apuf  = assert(io.open(CAP .. "_apu.bin", "wb"))

local pads1, pads2, raw1, raw2, n_fm2 = {}, {}, {}, {}, 0
for line in io.lines(ROOT .. "/movies/mario_gpt.fm2") do
    if line:sub(1, 1) == "|" then
        n_fm2 = n_fm2 + 1
        local p1, p2 = line:sub(4, 11), line:sub(13, 20)
        local function pb(s)
            local b = 0
            local t = {
                right  = (s:byte(1) == 82), left   = (s:byte(2) == 76),
                down   = (s:byte(3) == 68), up     = (s:byte(4) == 85),
                start  = (s:byte(5) == 84), select = (s:byte(6) == 83),
                b      = (s:byte(7) == 66), a      = (s:byte(8) == 65),
            }
            if t.right  then b = b | 0x01 end
            if t.left   then b = b | 0x02 end
            if t.down   then b = b | 0x04 end
            if t.up     then b = b | 0x08 end
            if t.start  then b = b | 0x10 end
            if t.select then b = b | 0x20 end
            if t.b      then b = b | 0x40 end
            if t.a      then b = b | 0x80 end
            return t, b
        end
        pads1[n_fm2], raw1[n_fm2] = pb(p1)
        pads2[n_fm2], raw2[n_fm2] = pb(p2)
    end
end

local tf = assert(io.open(ROOT .. "/movies/mario_gpt_subframe.bin", "rb"))
local tape = tf:read("*a")
tf:close()
local tape_len, tape_pos = #tape, 1

local rev8 = {}
for b = 0, 255 do
    local r = 0
    for i = 0, 7 do if (b & (1 << (7 - i))) ~= 0 then r = r | (1 << i) end end
    rev8[b] = r
end

local frame, poll_frame, cap_frames = 0, 0, 0
local tasbot, strobe, sh1, sh2 = false, 0, 0xFF, 0xFF
local strobes_total, strobes_frame = 0, 0
local last_p1, last_p2 = 0, 0
local hit_s1, hit_s15, hit_s2 = false, false, false
local p2_reads_after_boot, infer_strobes = 0, 0
local cur_phase = 0 -- 0=speedrun, 1=ace($06FC), 2=stage15_load, 3=ui, 4=infer
local last_alen, last_mode = -1, -1

local function write_frame()
    local buf = emu.getScreenBuffer()
    local c = {}
    for i = 1, #buf do
        local px = buf[i]
        c[i] = string.char((px >> 16) & 0xFF, (px >> 8) & 0xFF, px & 0xFF)
    end
    ff:write(table.concat(c))
    cap_frames = cap_frames + 1
    return cap_frames - 1
end

emu.addMemoryCallback(function(addr, val)
    apuf:write(string.pack("<IHBB", frame, addr, val, 0))
end, emu.callbackType.write, 0x4000, 0x4015)

emu.addMemoryCallback(function()
    if cur_phase == 0 then
        cur_phase = 1
        log:write(string.format("[f=%d] PHASE 1: $06FC ACE HIJACK\n", frame)); log:flush()
    end
end, emu.callbackType.exec, 0x06FC)

emu.addMemoryCallback(function()
    if not hit_s1 then
        hit_s1 = true
        tasbot = true
        log:write(string.format("[f=%d] HIT $0080 (Stage-1 boot receiver)\n", frame)); log:flush()
    end
end, emu.callbackType.exec, 0x0080)

emu.addMemoryCallback(function()
    if hit_s1 and not hit_s15 then
        hit_s15 = true
        cur_phase = 2
        log:write(string.format("[f=%d] PHASE 2: Stage-1.5 RAM+VRAM Loader (strobes=%d)\n", frame, strobes_total)); log:flush()
    end
end, emu.callbackType.exec, 0x0600)

emu.addMemoryCallback(function()
    if hit_s15 and not hit_s2 then
        hit_s2 = true
        cur_phase = 3
        log:write(string.format("[f=%d] PHASE 3: Mario-GPT booted (boot_strobes=%d)\n", frame, strobes_total)); log:flush()
    end
end, emu.callbackType.exec, 0x0200)

emu.addMemoryCallback(function(addr, val)
    if not tasbot then return end
    local b = val & 1
    if strobe == 1 and b == 0 then
        strobes_total = strobes_total + 1
        strobes_frame = strobes_frame + 1
        if hit_s2 and emu.read(0x000F, emu.memType.nesMemory) == 1 then
            infer_strobes = infer_strobes + 1
        end
        if tape_pos + 1 <= tape_len then
            local b1, b2 = tape:byte(tape_pos, tape_pos + 1)
            tape_pos = tape_pos + 2
            last_p1, last_p2 = b1, b2
            sh1, sh2 = rev8[b1], rev8[b2]
        else
            last_p1, last_p2 = 0, 0
            sh1, sh2 = 0, 0
        end
    end
    strobe = b
end, emu.callbackType.write, 0x4016)

emu.addMemoryCallback(function()
    if not tasbot then return end
    local bit = sh1 & 1; sh1 = (sh1 >> 1) | 0x80; return 0x40 | bit
end, emu.callbackType.read, 0x4016)

emu.addMemoryCallback(function()
    if hit_s2 then
        p2_reads_after_boot = p2_reads_after_boot + 1
    end
    if not tasbot then return end
    local bit = sh2 & 1; sh2 = (sh2 >> 1) | 0x80; return 0x40 | bit
end, emu.callbackType.read, 0x4017)

emu.addEventCallback(function()
    if not tasbot then
        local idx = poll_frame + 1 + 2
        if pads1[idx] then
            emu.setInput(pads1[idx], 0, 0)
            emu.setInput(pads2[idx], 0, 1)
            last_p1, last_p2 = raw1[idx], raw2[idx]
        end
        poll_frame = poll_frame + 1
    end
end, emu.eventType.inputPolled)

emu.addEventCallback(function()
    frame = frame + 1
    local mode, alen, tpos, best_id = 0, 0, 0, 0
    if hit_s2 then
        mode    = emu.read(0x000F, emu.memType.nesMemory)
        alen    = emu.read(0x000E, emu.memType.nesMemory)
        tpos    = emu.read(0x001A, emu.memType.nesMemory)
        best_id = emu.read(0x0012, emu.memType.nesMemory)
        if strobes_frame == 0 then
            last_p1, last_p2 = 0, 0
        end
        cur_phase = (mode == 1) and 4 or 3
        if mode == 1 and alen ~= last_alen and alen > 0 then
            last_alen = alen
            log:write(string.format("[f=%d] token #%d best=%d step=%d strobes=%d/%d\n",
                frame, alen, best_id, tpos, strobes_total, tape_len // 2))
            log:flush()
        end
        if last_mode == 1 and (mode == 0 or mode == 2) then
            last_alen = -1
            log:write(string.format("[f=%d] exchange complete (strobes=%d/%d p2_reads=%d infer_strobes=%d)\n",
                frame, strobes_total, tape_len // 2, p2_reads_after_boot, infer_strobes))
            log:flush()
        end
        last_mode = mode
    end

    local vid_idx = write_frame()
    local st = emu.getState()
    local pc = st["cpu.pc"] or 0
    telem:write(string.pack("<IIIHHBBBBBBH",
        frame, vid_idx, strobes_total, math.min(65535, strobes_frame), pc,
        last_p1, last_p2, cur_phase, tpos, 0, alen, best_id))

    strobes_frame = 0

    if (tape_pos > tape_len and frame > 4500) or frame >= 12000 then
        log:write(string.format("[f=%d] CAPTURE COMPLETE: cap_frames=%d strobes=%d/%d p2_reads_after_boot=%d infer_strobes=%d\n",
            frame, cap_frames, strobes_total, tape_len // 2, p2_reads_after_boot, infer_strobes))
        log:close()
        ff:close()
        telem:close()
        apuf:close()
        emu.stop(0)
    end
end, emu.eventType.endFrame)
