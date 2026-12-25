.segment "CODE"
; Stage-1 Subframe Bootloader at $0080 (60 bytes)
; Loads Stage-1.5 (512 bytes) into $0600..$07FF via $4016/$4017, then JMP $0600.
start:
    ldy #$00
    sty $2001
    sty $00
    lda #$06
    sta $01
loop_pair:
    lda #$01
    sta $4016
    lsr a
    sta $4016
    ldx #$08
bit_loop:
    lda $4016
    lsr a
    rol $02
    lda $4017
    lsr a
    rol $03
    dex
    bne bit_loop
    lda $02
    sta ($00),y
    iny
    lda $03
    sta ($00),y
    iny
    bne loop_pair
    inc $01
    lda $01
    cmp #$08
    bne loop_pair
    jmp $0600
