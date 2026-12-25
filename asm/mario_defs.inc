; Mario-GPT (D=48 2-bit RNN, 6,232 parameters = 1,624 weight bytes) Memory Map

Z_PTR_L     = $00
Z_PTR_H     = $01
Z_ACC_L     = $02
Z_ACC_H     = $03
Z_TMP0      = $04
Z_TMP1      = $05
Z_TMP2      = $06
Z_TMP3      = $07
Z_ROW       = $08
Z_COL       = $09
Z_SIGN      = $0A
Z_CUR_R     = $0B
Z_CUR_C     = $0C
Z_PLEN      = $0D
Z_ALEN      = $0E
Z_MODE      = $0F   ; 0=typing, 1=inferring, 2=answer shown
Z_PREV_P1   = $10
Z_BEST_ID   = $12
Z_BEST_L    = $13
Z_BEST_H    = $14
Z_PPU_H     = $15
Z_PPU_L     = $16
Z_LEN       = $17
Z_PHASE     = $18
Z_TOTAL_P   = $19
Z_STEP      = $1A
Z_CHUNK     = $1B
Z_OUT_IDX   = $1C

PROMPT_BUF  = $20   ; 24 B ($20..$37)
H_VEC       = $50   ; 48 B ($50..$7F)
H_NEXT      = $80   ; 48 B ($80..$AF)

PPU_BUF     = $0100 ; 96 B ($0100..$015F)
BH_TBL      = $0178 ; 48 B ($0178..$01A7)
BO_TBL      = $01A8 ; 40 B ($01A8..$01CF)
; Stack: $01D0..$01FF (48 B)

; Code: $0200..$05BF (960 B)
WH_TBL      = $05C0 ; 576 B ($05C0..$07FF): 48 x 12 B (2-bit {-2,-1,+1,+2})

; Spare PPU Nametable 1 ($2400..$27BF = 960 B):
; $2400..$25DF (480 B): Wx (40 x 12 B)
; $25E0..$27BF (480 B): Wo (40 x 12 B)
