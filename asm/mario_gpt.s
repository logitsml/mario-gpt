.include "mario_defs.inc"
.segment "CODE"
; Mario-GPT Kernel ($0200-$05BF <= 960 bytes)
; Runs a D=48 2-bit recurrent language model (6,232 params = 1,624 weight bytes)
; entirely inside stock 1985 Super Mario Bros. RAM + spare PPU VRAM.
; Zero controller-port weight streaming: Port 2 ($4017) is never read here.

entry:
    sei
    cld
    lda #$00
    sta $4001
    ldx #Z_PREV_P1 - Z_CUR_R
@clr_z:
    sta Z_CUR_R,x
    dex
    bpl @clr_z

; ============================================================================
; 1. INTERACTIVE 60 HZ GAMEPAD UI (Standard Port 1 $4016 ONLY)
; ============================================================================
ui_loop:
    jsr wait_vblank
    jsr draw_sprites
    jsr restore_scroll

    ; Standard 60 Hz Controller 1 poll ($4016 ONLY)
    lda #$01
    sta $4016
    lsr a
    sta $4016
    ldx #8
@p1:
    lda $4016
    lsr a
    rol Z_TMP0
    dex
    bne @p1
    lda Z_PREV_P1
    eor #$FF
    and Z_TMP0
    ldx Z_TMP0
    stx Z_PREV_P1
    sta Z_TMP1
    tay
    beq ui_loop

    ldx Z_MODE
    cpx #2
    bne @typing
    and #$40            ; B clears answer for next question
    beq ui_loop
    lda #0
    sta Z_PLEN
    sta Z_ALEN
    sta Z_MODE
    jsr wait_vblank
    lda #$20
    ldx #$C8
    ldy #20
    jsr clr_span
    lda #$21
    ldx #$43
    ldy #24
    jsr clr_span
    jsr restore_scroll
    jmp ui_loop

@typing:
    lsr Z_TMP1          ; bit 0 = Right
    bcc @chk_l
    inc Z_CUR_C
    lda Z_CUR_C
    cmp #10
    bcc @sfx_mv
    lda #0
    sta Z_CUR_C
    beq @sfx_mv

@chk_l:
    lsr Z_TMP1          ; bit 1 = Left
    bcc @chk_d
    dec Z_CUR_C
    bpl @sfx_mv
    lda #9
    sta Z_CUR_C
    bne @sfx_mv

@chk_d:
    lsr Z_TMP1          ; bit 2 = Down
    bcc @chk_u
    inc Z_CUR_R
    lda Z_CUR_R
    cmp #4
    bcc @sfx_mv
    lda #0
    sta Z_CUR_R
    beq @sfx_mv

@chk_u:
    lsr Z_TMP1          ; bit 3 = Up
    bcc @chk_st
    dec Z_CUR_R
    bpl @sfx_mv
    lda #3
    sta Z_CUR_R
@sfx_mv:
    lda #$88
@beep_ui:
    jsr play_beep
@go_ui:
    jmp ui_loop

@chk_st:
    lsr Z_TMP1          ; bit 4 = START
    bcc @chk_sel
    lda Z_PLEN
    beq @go_ui
    jmp start_inference

@chk_sel:
    lsr Z_TMP1          ; bit 5 = SELECT -> space (36)
    bcc @chk_b
    lda #36
    bne @append_ch

@chk_b:
    lsr Z_TMP1          ; bit 6 = B -> backspace
    bcc @chk_a
    lda Z_PLEN
    beq @go_ui
    dec Z_PLEN
    ldx Z_PLEN
    lda #$24
    jsr put_prompt_tile
    lda #$D0
    bne @beep_ui

@chk_a:
    lsr Z_TMP1          ; bit 7 = A -> type grid char
    bcc @go_ui
    lda Z_CUR_R
    asl a
    sta Z_TMP2
    asl a
    asl a
    adc Z_TMP2
    adc Z_CUR_C
    cmp #38
    bcs @go_ui
    cmp #26
    bcc @is_alpha
    cmp #36
    bcc @is_num
    beq @append_ch      ; 36 = space
    lda #38             ; 37 = '!'
    bne @append_ch
@is_alpha:
    adc #10             ; C=0 from bcc
    bne @append_ch
@is_num:
    adc #$E6            ; C=0 from bcc -> A - 26
@append_ch:
    ldx Z_PLEN
    cpx #18
    bcs @go_ui
    sta PROMPT_BUF,x
    inc Z_PLEN
    jsr tok_to_tile
    jsr put_prompt_tile
    lda #$60
    bne @beep_ui

clr_span:
    sta $2006
    stx $2006
    lda #$24
@lp:
    sta $2007
    dey
    bne @lp
    rts

put_prompt_tile:
    ldy #$20
    pha
    txa
    clc
    adc #$C8
    bcc put_nt_common
put_ans_tile:
    ldy #$21
    pha
    txa
    clc
    adc #$43
put_nt_common:
    tax
    jsr wait_vblank
    sty $2006
    stx $2006
    pla
    sta $2007
    jmp restore_scroll

tok_to_tile:
    cmp #36
    bcc @ok
    cmp #38
    beq @bang
    lda #$24
    rts
@bang:
    lda #$2B
@ok:
    rts

draw_sprites:
    lda #16
    sta $2003
    lda Z_MODE
    cmp #1
    beq @coin
    cmp #2
    beq @hide
    lda Z_CUR_R
    asl a
    asl a
    asl a
    asl a
    adc #131
    sta $2004
    lda #$FF
    sta $2004
    lda #$01
    sta $2004
    lda Z_CUR_C
    asl a
    asl a
    asl a
    asl a
    adc #49
    sta $2004
    lda #$FF
    sta $2004
    rts
@coin:
    lda Z_STEP
    and #$03
    ora #$60
    sta Z_TMP3
    lda #60
    ldx #$01
    jsr @ch
    lda #68
    ldx #$81
@ch:
    sta $2004
    lda Z_TMP3
    sta $2004
    stx $2004
    lda #74
    sta $2004
    rts
@hide:
    lda #$FE
    ldx #5
@hl:
    sta $2004
    dex
    bne @hl
    rts

play_beep:
    sta $4002
    lda #$86
    sta $4000
    lda #$18
    sta $4003
    rts

wait_vblank:
    bit $2002
@wv:
    bit $2002
    bpl @wv
    rts

restore_scroll:
    lda #$00
    sta $2005
    sta $2005
    lda #$10
    sta $2000
    lda #$1E
    sta $2001
    rts

; ============================================================================
; 2. 100% RESIDENT D=48 2-BIT RNN ENGINE (ZERO PORT-2 STREAMING)
; ============================================================================
start_inference:
    ldx Z_PLEN
    lda #37             ; '?'
    sta PROMPT_BUF,x
    inx
    lda #39             ; '\n'
    sta PROMPT_BUF,x
    inx
    stx Z_TOTAL_P

    lda #0
    ldx #47
@zh:
    sta H_VEC,x
    dex
    bpl @zh
    sta Z_STEP
    sta Z_ALEN
    lda #1
    sta Z_MODE
    lda #$38
    jsr play_beep

step_loop:
    ldx Z_STEP
    cpx Z_TOTAL_P
    bcs @use_gen
    lda PROMPT_BUF,x
    bcc @got_tok
@use_gen:
    lda Z_BEST_ID
@got_tok:

    ; 1. Read 12 B Wx[A] from PPU ($2400 + A * 12) -> PPU_BUF
    ldy #$24
    asl a
    asl a
    sta Z_TMP0
    asl a
    bcc @nc1
    iny
    clc
@nc1:
    adc Z_TMP0
    bcc @nc2
    iny
@nc2:
    sty Z_PPU_H
    sta Z_PPU_L
    lda #12
    jsr read_ppu_buf

    ; 2. Hidden update: unpack Wx inline (12 groups x 4 rows = 48 rows)
    ;    pre = dot_q2_48(H_VEC, Wh[r]) + wx_val + bh[r]; H_NEXT[r] = clamp_i4(asr_trunc(pre, 3))
    lda #<WH_TBL
    sta Z_PTR_L
    lda #>WH_TBL
    sta Z_PTR_H
    lda #0
    sta Z_ROW
    sta Z_CHUNK         ; byte index 0..11 into PPU_BUF (Wx row)
@wx_g:
    ldy Z_CHUNK
    lda PPU_BUF,y
    sta Z_OUT_IDX       ; 4 packed Wx codes for rows r..r+3
    lda #4
    sta Z_PHASE
@wh_lp:
    jsr dot_q2_48
    lda Z_OUT_IDX
    lsr Z_OUT_IDX
    lsr Z_OUT_IDX
    and #$03
    tay
    lda q2_wx_tbl,y
    jsr acc_add_a
    ldx Z_ROW
    lda BH_TBL,x
    jsr acc_add_a
    lda Z_ACC_H
    sta Z_SIGN
    bpl @hp
    lda #0
    sec
    sbc Z_ACC_L
    sta Z_ACC_L
    lda #0
    sbc Z_ACC_H
@hp:
    bne @hcl
    lda Z_ACC_L
    lsr a
    lsr a
    lsr a
    cmp #7
    bcc @hok
@hcl:
    lda #7
@hok:
    bit Z_SIGN
    bpl @hst
    eor #$FF
    clc
    adc #1
@hst:
    sta H_NEXT,x
    inc Z_ROW
    dec Z_PHASE
    bne @wh_lp
    inc Z_CHUNK
    lda Z_CHUNK
    cmp #12
    bne @wx_g

    ldx #47
@cp_h:
    lda H_NEXT,x
    sta H_VEC,x
    dex
    bpl @cp_h

    ; Skip Wo during prompt prefill (0..Z_TOTAL_P-2) for 5x faster prompt ingestion!
    inc Z_STEP
    lda Z_STEP
    cmp Z_TOTAL_P
    bcc @next_st

    ; 3. Output projection + Argmax (5 chunks x 8 rows x 12 B = 480 B from PPU $25E0)
    lda #$25
    sta Z_PPU_H
    lda #$E0
    sta Z_PPU_L
    lda #0
    sta Z_OUT_IDX
    sta Z_BEST_L
    lda #$80
    sta Z_BEST_H
    lda #5
    sta Z_CHUNK
@wo_ch:
    lda #96
    jsr read_ppu_buf
    lda Z_PPU_L
    clc
    adc #96
    sta Z_PPU_L
    bcc @wo_nc
    inc Z_PPU_H
@wo_nc:
    lda #<PPU_BUF
    sta Z_PTR_L
    lda #>PPU_BUF
    sta Z_PTR_H
    lda #8
    sta Z_ROW
@wo_r:
    jsr dot_q2_48
    ldx Z_OUT_IDX
    lda BO_TBL,x
    jsr acc_add_a
    lda Z_BEST_L
    cmp Z_ACC_L
    lda Z_BEST_H
    sbc Z_ACC_H
    bvc @wv
    eor #$80
@wv:
    bpl @wo_nx
    lda Z_ACC_L
    sta Z_BEST_L
    lda Z_ACC_H
    sta Z_BEST_H
    lda Z_OUT_IDX
    sta Z_BEST_ID
@wo_nx:
    inc Z_OUT_IDX
    dec Z_ROW
    bne @wo_r
    dec Z_CHUNK
    bne @wo_ch

    lda Z_BEST_ID
    cmp #39
    beq @done_inf
    ldx Z_ALEN
    cpx #20
    bcs @done_inf
    inc Z_ALEN
    jsr tok_to_tile
    jsr put_ans_tile
    lda #$55
    jsr play_beep
@next_st:
    jmp step_loop

@done_inf:
    lda #2
    sta Z_MODE
    lda #$42
    jsr play_beep
    jmp ui_loop

; ============================================================================
; 3. COMPACT HELPERS
; ============================================================================
read_ppu_buf:
    sta Z_LEN
    jsr wait_vblank
    lda Z_LEN
    cmp #12
    bne @no_spr
    jsr draw_sprites
@no_spr:
    lda Z_PPU_H
    sta $2006
    lda Z_PPU_L
    sta $2006
    lda $2007
    ldx #0
@rd:
    lda $2007
    sta PPU_BUF,x
    inx
    cpx Z_LEN
    bne @rd
    jmp restore_scroll

; Unified 48-dim 2-bit dot product: code 0=-2, 1=-1, 2=+1, 3=+2
dot_q2_48:
    lda #0
    sta Z_ACC_L
    sta Z_ACC_H
    sta Z_COL
    tay
@b:
    lda (Z_PTR_L),y
    sta Z_TMP0
    sty Z_TMP2
    lda #4
    sta Z_TMP1
@d:
    ldx Z_COL
    inc Z_COL
    lda Z_TMP0
    lsr Z_TMP0
    lsr Z_TMP0
    and #$03
    tay
    lda H_VEC,x
    cpy #1
    beq @no2
    cpy #2
    beq @no2
    asl a               ; code 0 or 3 -> 2 * h (signed int8 in [-14..+14])
@no2:
    cpy #2
    bcs @add            ; code 2 or 3 -> positive
    eor #$FF
    clc
    adc #1              ; code 0 or 1 -> negate
@add:
    jsr acc_add_a
    dec Z_TMP1
    bne @d
    ldy Z_TMP2
    iny
    cpy #12
    bne @b
    lda Z_PTR_L
    clc
    adc #12
    sta Z_PTR_L
    bcc @rt
    inc Z_PTR_H
@rt:
    rts

acc_add_a:
    clc
    pha
    adc Z_ACC_L
    sta Z_ACC_L
    pla
    bmi @neg
    bcc @rt
    inc Z_ACC_H
@rt:
    rts
@neg:
    bcs @rt
    dec Z_ACC_H
    rts

q2_wx_tbl:
    .byte $F0, $F8, $08, $10
