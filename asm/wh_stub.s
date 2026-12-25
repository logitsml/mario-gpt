.segment "CODE"
; One-time 59-byte boot stub loaded at $00C0 by stage15_loader.s.
; Loads 576 B Wh -> $05C0..$07FF (overwriting Stage-1.5), then jumps to $0200.
    lda #$00
    sta $00
    lda #$05
    sta $01
    ldy #$C0
lp:
    lda #$01
    sta $4016
    lsr a
    sta $4016
    ldx #$08
rp:
    lda $4016
    lsr a
    rol $02
    lda $4017
    lsr a
    rol $03
    dex
    bne rp
    lda $02
    sta ($00),y
    iny
    lda $03
    sta ($00),y
    iny
    bne chk
    inc $01
chk:
    lda $01
    cmp #$08
    bne lp
    jmp $0200
