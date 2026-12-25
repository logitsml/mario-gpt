.segment "CODE"
; Stage-1.5 One-Time RAM+VRAM Loader for Mario-GPT at $0600 (<= 512 bytes)
; 1. Draws a live progress bar while loading $0200..$05BF (960 B kernel) + 64 B pad
; 2. Loads 32 B palette ($3F00), 1,024 B nametable ($2000), 1,024 B PPU weights Wx/Wo ($2400),
;    88 B biases bh/bo ($0178..$01CF), 16 B Mario OAM, and the 64 B Wh stub ($00C0), then JMP $00C0.
s15_start:
    ldx #$FF
    txs
    lda #$00
    sta $2000
    sta $2001
    sta $4015
    lda #$01
    sta $4015

    ; Stream 16 B progress-screen BG palette ($3F00..$3F0F)
    bit $2002
    lda #$3F
    sta $2006
    lda #$00
    sta $2006
    ldy #$08
    jsr stream_ppu_pairs

    ; Clear nametable $2000..$23BF ($24) and attrs $23C0..$23FF ($00)
    lda #$20
    sta $2006
    lda #$00
    sta $2006
    ldy #$04
    ldx #$00
    lda #$24
clr_nt:
    sta $2007
    inx
    bne clr_nt
    dey
    bne clr_nt
    lda #$23
    sta $2006
    lda #$C0
    sta $2006
    ldx #$40
    lda #$00
clr_at:
    sta $2007
    dex
    bne clr_at

    lda #$23
    sta $2006
    lda #$D8
    sta $2006
    ldx #$08
    lda #$55
bar_at:
    sta $2007
    dex
    bne bar_at

    ; Stream 20-byte title ($2146) and 20-byte subtitle ($2186)
    lda #$21
    sta $2006
    lda #$46
    sta $2006
    ldy #$0A
    jsr stream_ppu_pairs
    lda #$21
    sta $2006
    lda #$86
    sta $2006
    ldy #$0A
    jsr stream_ppu_pairs

    ; Draw 16-tile empty bar ($21E8)
    lda #$21
    sta $2006
    lda #$E8
    sta $2006
    ldy #$10
    lda #$28
bar_bg:
    sta $2007
    dey
    bne bar_bg

    jsr reset_ppu
    lda #$0E
    sta $2001

    ; Stream $0200..$05FF (64 frames x 16 B = 1,024 B: 960 B kernel + 64 B pad)
    lda #$00
    sta $00
    sta $04
    sta $05
    lda #$02
    sta $01

load_frame:
    bit $2002
    bpl load_frame
    lda #$22
    sta $2006
    lda #$2E
    sta $2006
    lda #$00
    sta $2007
    lda $01
    sta $2007
    lda $00
    lsr a
    lsr a
    lsr a
    lsr a
    sta $2007
    lda $00
    and #$0F
    sta $2007

    lda $05
    and #$03
    bne skip_bar
    lda #$21
    sta $2006
    lda #$E8
    clc
    adc $04
    sta $2006
    lda #$25
    sta $2007
    inc $04
    lda #$83
    sta $4000
    lda #$28
    sec
    sbc $04
    asl a
    asl a
    asl a
    sta $4002
    lda #$08
    sta $4003
skip_bar:
    inc $05
    jsr reset_ppu

    ldy #$00
    lda #$08
    sta $06
pair_lp:
    jsr read_pair
    lda $02
    sta ($00),y
    iny
    lda $03
    sta ($00),y
    iny
    dec $06
    bne pair_lp

    lda $00
    clc
    adc #$10
    sta $00
    bne jmp_lf
    inc $01
    lda $01
    cmp #$06
    beq done_s15
jmp_lf:
    jmp load_frame

done_s15:
    ; Blank PPU to stream final palette, UI nametable, 1 KB PPU weights (Wx/Wo), and 88 B biases!
    lda #$00
    sta $4000
    sta $2000
    sta $2001

    ; 32 B Palette -> $3F00
    bit $2002
    lda #$3F
    sta $2006
    lda #$00
    sta $2006
    ldy #16
    jsr stream_ppu_pairs

    ; 2,048 B Nametable ($2000) + Wx/Wo Weights ($2400) = 8 x 128 pairs
    lda #$20
    sta $2006
    lda #$00
    sta $2006
    lda #8
    sta $06
ppu_pg:
    ldy #128
    jsr stream_ppu_pairs
    dec $06
    bne ppu_pg

    ; 88 B Biases (BH_TBL 48 B + BO_TBL 40 B) -> $0178..$01CF (44 pairs)
    ldy #0
bias_lp:
    jsr read_pair
    lda $02
    sta $0178,y
    iny
    lda $03
    sta $0178,y
    iny
    cpy #88
    bne bias_lp

    ; Stream 16 B Mario OAM (sprites 0..3), then hide remaining 60 sprites (240 B)
    lda #$00
    sta $2003
    ldy #8
oam_m:
    jsr read_pair
    lda $02
    sta $2004
    lda $03
    sta $2004
    dey
    bne oam_m
    lda #$FE
    ldx #240
clr_oam:
    sta $2004
    dex
    bne clr_oam

    ; Stream 64-byte one-time Wh loader stub -> $00C0..$00FF (32 pairs) and execute it!
    ldy #0
stub_lp:
    jsr read_pair
    lda $02
    sta $00C0,y
    iny
    lda $03
    sta $00C0,y
    iny
    cpy #64
    bne stub_lp
    jmp $00C0

stream_ppu_pairs:
    jsr read_pair
    lda $02
    sta $2007
    lda $03
    sta $2007
    dey
    bne stream_ppu_pairs
    rts

reset_ppu:
    lda #$00
    sta $2005
    sta $2005
    lda #$10
    sta $2000
    rts

read_pair:
    lda #$01
    sta $4016
    lsr a
    sta $4016
    ldx #$08
rp_lp:
    lda $4016
    lsr a
    rol $02
    lda $4017
    lsr a
    rol $03
    dex
    bne rp_lp
    rts
