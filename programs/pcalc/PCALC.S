;---------------------------------------------------------------
; PCALC.S - a programmer's calculator for the VX-4 (HD61700)
;
; 8/16/32/64-bit words, signed (2'S) or unsigned, in DEC, BIN, OCT or
; HEX, with a carry flag, a 20-entry history and a help list. Drawn in
; a 3x5 font into the ROM's dot image (LEDTP) and sent with DOTDS once
; a key. Started with MODE110 from its launcher (P8); BRK or Q goes back
; to BASIC, and everything (history, mode, word size) is kept for next
; time: it all lives here, above RAMTOP.
;
; build.ts fills in @ORG@ and the tables (@FONT@, @KEYTAB@, @HELP@,
; @THUMB@, @HMAX@) and turns TEXT "..." into DB lines ending in 0.
;
; Values are 8 bytes, the low byte first, kept cut to the word size
; (zero above it). $30 = 1 and $31 = 0 throughout, as the ROM has them.
; The state is at the end, so the code at the start never changes (the
; GUI recognises an installed copy by its first bytes).
;---------------------------------------------------------------

LEDTP:	EQU	&H123C		;the ROM's dot image of the LCD: 4 bands x 192
DOTDS:	EQU	&H930F		;ROM: the dot image to the LCD
CLS:	EQU	&H2ADF		;ROM: clear the screen

; key codes (KEYTAB): characters as themselves, and these
K_EXE:	EQU	&H01
K_BS:	EQU	&H02
K_BRK:	EQU	&H03
K_UP:	EQU	&H04
K_DOWN:	EQU	&H05
K_LEFT:	EQU	&H06
K_RIGHT:EQU	&H07
K_MODE:	EQU	&H08
K_ENG:	EQU	&H09
K_SHIFT:EQU	&H0A
K_CLS:	EQU	&H0B
K_HELP:	EQU	&H0C		;EXP, left of EXE: Help
K_MPLUS:	EQU	&H0D		;M+
K_MR:		EQU	&H0E		;MR
K_CALC:	EQU	&H0F		;CALC: the number in all bases
K_MEMO:	EQU	&H10		;MEMO: its bytes in hex and ASCII

; modes (MODE goes DEC, HEX, BIN, OCT: MNEXT)
M_DEC:	EQU	&H01
M_BIN:	EQU	&H02
M_OCT:	EQU	&H03
M_HEX:	EQU	&H04

HMAX:	EQU	@HMAX@		;the help list's last top line

	ORG	@ORG@
	START	MAIN

	JP	MAIN

;---------------------------------------------------------------
; Entry from MODE110 (as the monitor's and Snowball's): keep IE for the
; exit, then draw and take keys until BRK or Q
;---------------------------------------------------------------
MAIN:	PPSW	$2
	PPSM	$4,3
	LDW	$0,SAVEIE
	ST	$4,($0)
	PST	ie,&H00		;no interrupts: the keyboard is polled
	PST	ua,&H55		;IX and IZ in RAM
	LD	$30,&H01
	LD	$31,&H00
	LDW	$2,SHIFTK
	ST	$31,($2)
	LDW	$2,SCROLL
	ST	$31,($2)
	LDW	$2,PSIG		;the panel not drawn yet
	LD	$0,&HFF
	ST	$0,($2)
	LDW	$2,HELPF
	ST	$31,($2)
	LDW	$2,BASESF
	ST	$31,($2)
	LDW	$2,BANNERF	;the banner first
	ST	$30,($2)
	LDW	$2,MODE		;(0 was Help, once)
	LD	$0,($2)
	ANC	$0,$0
	JR	NZ,MA1
	LD	$0,M_DEC
	ST	$0,($2)
MA1:	CAL	CLRERR
	CAL	SETW
	CAL	SCANKEY		;a key still held from the start (S, 8)
	LDW	$2,KLAST	;counts as already seen
	ST	$0,($2)
LOOP:	CAL	REDRAW
	CAL	WAITKEY
	CAL	HANDLE
	JR	LOOP

; EXIT: back to BASIC through END
EXIT:	LDW	$2,CLS
	CAL	ROMCALL
	LDW	$0,SAVEIE
	LD	$0,($0)
	PST	ie,$0
	PRE	us,&H1CD0
	PST	ua,&H54
	JP	&H3523

; ROMCALL: call the ROM routine at $2,$3 (it returns through &H5323,
; which switches the bank back)
ROMCALL:LDW	$0,&H5323
	PHSW	$1
	PST	ua,&H54
	JP	$2

; CLRERR: no message
CLRERR:	LDW	$2,ERRMSG
	XRW	$4,$4
	STW	$4,($2)
	RTN

;---------------------------------------------------------------
; Keys
;---------------------------------------------------------------
; HANDLE: act on key $0
HANDLE:	LD	$10,$0
	CAL	CLRERR		;a message lasts until the next key
	LDW	$2,BANNERF	;the banner goes; the key does what it does
	ST	$31,($2)
	LDW	$2,HELPF
	LD	$1,($2)
	ANC	$1,$1
	JP	NZ,HELPKEY
	LDW	$2,BASESF
	LD	$1,($2)
	ANC	$1,$1
	JP	NZ,BASEKEY
	SBC	$10,K_HELP
	JP	Z,HELPON
	SBC	$10,K_CALC	;CALC: the value picked, or the entry, or the result
	JP	Z,BASESON
	SBC	$10,K_MEMO	;MEMO: the same value's bytes
	JP	Z,ASCON
	SBC	$10,K_UP
	JP	Z,SCRUP
	SBC	$10,K_DOWN
	JP	Z,SCRDN
	SBC	$10,K_MPLUS	;M+ (S M+: M-): the line picked, or the entry, or the result
	JP	Z,MPLUS
	LDW	$2,SCROLL	;any other key: back to the newest line
	ST	$31,($2)
	SBC	$10,K_SHIFT
	JR	NZ,HD1
	LDW	$2,SHIFTK	;red S: the next key is shifted
	LD	$0,($2)
	XR	$0,$30
	ST	$0,($2)
	RTN
HD1:	LDW	$2,SHIFTK
	LD	$0,($2)
	ST	$31,($2)
	ANC	$0,$0
	JR	Z,HD3
	SBC	$10,K_MODE	;S MODE: the modes the other way
	JP	Z,MODEBACK
	SBC	$10,K_MR	;S MR: the memory cleared
	JP	Z,MCLEAR
	LDW	$2,SHTAB	;shifted: look the key up (key, symbol; 0 ends)
HD2:	LD	$0,($2)
	ANC	$0,$0
	RTN	Z		;no symbol on it: ignored
	ADW	$2,$30
	LD	$1,($2)
	ADW	$2,$30
	SBC	$0,$10
	JR	NZ,HD2
	LD	$10,$1
HD3:	LDW	$2,KACT		;(code, handler) entries; 0 ends
HD4:	LD	$0,($2)
	ADW	$2,$30
	LDW	$4,($2)
	ADW	$2,$30
	ADW	$2,$30
	ANC	$0,$0
	JR	Z,HD5
	SBC	$0,$10
	JR	NZ,HD4
	LD	$0,$10
	JP	$4
HD5:	LD	$0,$10
	JP	DIGKEY

; the red-S symbols used here: key, symbol
SHTAB:	DB	&H59,&H26	;Y &
	DB	&H4F,&H7C	;O |
	DB	&H53,&H7E	;S ~
	DB	&H4B,&H3C	;K <
	DB	&H4C,&H3E	;L >
	DB	&H54,&H25	;T %
	DB	&H48,&H5B	;H [
	DB	&H4A,&H5D	;J ]
	DB	0

; the keys' handlers (code, handler; 0 ends); digits go to DIGKEY
KACT:	DB	K_EXE
	DW	EQUALS
	DB	&H3D		;=
	DW	EQUALS
	DB	K_BS
	DW	RUBOUT
	DB	K_BRK
	DW	EXIT
	DB	&H51		;Q
	DW	EXIT
	DB	K_CLS
	DW	CLEARALL
	DB	&H5A		;Z
	DW	CLEARALL
	DB	K_MODE
	DW	MODEKEY
	DB	K_MR
	DW	MRECALL
	DB	K_ENG
	DW	ENGKEY
	DB	K_LEFT
	DW	WSDOWN
	DB	K_RIGHT
	DW	WSUP
	DB	&H2B		;+
	DW	BINOP
	DB	&H2D		;-
	DW	BINOP
	DB	&H2A		;*
	DW	BINOP
	DB	&H2F		;/
	DW	BINOP
	DB	&H25		;%
	DW	BINOP
	DB	&H26		;&
	DW	BINOP
	DB	&H7C		;|
	DW	BINOP
	DB	&H5E		;^
	DW	BINOP
	DB	&H3C		;<
	DW	BINOP
	DB	&H3E		;>
	DW	BINOP
	DB	&H5B		;[
	DW	BINOP
	DB	&H5D		;]
	DW	BINOP
	DB	&H7E		;~
	DW	UNARY
	DB	&H4E		;N
	DW	UNARY
	DB	&H57		;W
	DW	UNARY
	DB	&H52		;R
	DW	UNARY
	DB	&H4D		;M
	DW	UNARY
	DB	&H50		;P
	DW	RULERKEY
	DB	0
	DW	0

; HELPKEY: keys while the help list shows
HELPKEY:SBC	$10,K_UP
	JR	NZ,HK1
	LDW	$2,HELPTOP
	LD	$0,($2)
	ANC	$0,$0
	RTN	Z
	SB	$0,$30
	ST	$0,($2)
	RTN
HK1:	SBC	$10,K_DOWN
	JR	NZ,HK2
	LDW	$2,HELPTOP
	LD	$0,($2)
	SBC	$0,HMAX
	RTN	NC
	AD	$0,$30
	ST	$0,($2)
	RTN
HK2:	SBC	$10,K_HELP	;EXP (again), MODE, EXE or CLS: Help goes
	JR	Z,HK4
	SBC	$10,K_MODE
	JR	Z,HK4
	SBC	$10,K_EXE
	JR	Z,HK4
	SBC	$10,K_CLS
	JR	NZ,HK3
HK4:	LDW	$2,HELPF
	ST	$31,($2)
	RTN
HK3:	SBC	$10,K_BRK
	JP	Z,EXIT
	SBC	$10,&H51	;Q
	JP	Z,EXIT
	RTN

; SCRUP, SCRDN: the history one line up or down (DRAWED keeps it in range)
SCRUP:	LDW	$2,HCOUNT	;SCROLL: the value picked, counted back (0: none)
	LD	$1,($2)
	LDW	$2,SCROLL
	LD	$0,($2)
	SBC	$0,$1
	RTN	NC
	AD	$0,$30
	ST	$0,($2)
	RTN
SCRDN:	LDW	$2,SCROLL
	LD	$0,($2)
	ANC	$0,$0
	RTN	Z
	SB	$0,$30
	ST	$0,($2)
	RTN

; HELPON: EXP shows Help, from the top
HELPON:	LDW	$2,HELPF
	ST	$30,($2)
	LDW	$2,HELPTOP
	ST	$31,($2)
	LDW	$2,SHIFTK
	ST	$31,($2)
	RTN

; MPLUS: M+ adds to the memory (S M+ takes away): the value picked in the
; history, or else the number being typed, or else the last result
MPLUS:	LDW	$2,SHIFTK
	LD	$0,($2)
	ST	$31,($2)
	LDW	$2,MPSUB
	ST	$0,($2)
	CAL	PICKV
	PRE	ix,MEM
	PRE	iz,VT
	LD	$6,&H08
	LD	$7,$31
	LDW	$2,MPSUB
	LD	$0,($2)
	ANC	$0,$0
	JR	NZ,MP4
	CAL	ADDN
	JR	MP5
MP4:	CAL	SUBN
MP5:	LDW	$2,MEM
	JP	MASK

; PICKV: VT <- the value picked in the history, or else the number being
; typed, or else the last result
PICKV:	LDW	$2,SCROLL
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,MP1
	LDW	$2,HCOUNT	;the value picked: the (HCOUNT - SCROLL)-th oldest
	LD	$1,($2)
	SB	$1,$0
	LD	$0,$1
	JP	HGET		;into VT, fitted to the word
MP1:	LDW	$4,ACC
	LDW	$2,ENTERING
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,MP2
	LDW	$4,EV
MP2:	LDW	$2,VT
	JP	COPY8

; BASESON: CALC shows the value (PICKV) in all bases (BASESF 1); ASCON:
; MEMO shows its bytes in hex and ASCII (BASESF 2); BASEKEY: any key goes
; back from either (BRK and Q still quit)
ASCON:	LD	$0,&H02
	JR	BS1
BASESON:LD	$0,$30
BS1:	LDW	$2,BASESF
	ST	$0,($2)
	CAL	PICKV
	LDW	$2,BVAL
	LDW	$4,VT
	CAL	COPY8
	LDW	$2,SHIFTK
	ST	$31,($2)
	RTN
BASEKEY:LDW	$2,BASESF
	ST	$31,($2)
	JP	HK3

; MRECALL: MR pastes the memory as the number being typed
MRECALL:LDW	$2,EV
	LDW	$4,MEM
	CAL	COPY8
	LDW	$2,ENTERING
	ST	$30,($2)
	RTN

; MCLEAR: S MR empties the memory
MCLEAR:	LDW	$2,MEM
	JP	ZERO8

; MODEKEY, MODEBACK: the next mode in the order DEC, HEX, BIN, OCT (S MODE:
; the one before); round at the ends
MODEKEY:LDW	$4,MNEXT
	JR	MK1
MODEBACK:LDW	$4,MPREV
MK1:	LDW	$2,MODE
	LD	$0,($2)
	LD	$1,$31
	ADW	$4,$0
	LD	$0,($4)
	ST	$0,($2)
	RTN
;		 (0)   DEC   BIN   OCT   HEX
MNEXT:	DB	M_DEC,M_HEX,M_OCT,M_DEC,M_BIN
MPREV:	DB	M_DEC,M_OCT,M_HEX,M_BIN,M_DEC

; RULERKEY: P, in BIN: the bit ruler on or off (the screen drawn afresh)
RULERKEY:LDW	$2,MODE
	LD	$0,($2)
	SBC	$0,M_BIN
	RTN	NZ
	LDW	$2,RULER
	LD	$0,($2)
	XR	$0,$30
	ST	$0,($2)
	LDW	$2,PSIG
	LD	$0,&HFF
	ST	$0,($2)
	RTN

; ENGKEY: 2's complement on or off
ENGKEY:	LDW	$2,TWOS
	LD	$0,($2)
	XR	$0,$30
	ST	$0,($2)
	RTN

; WSUP, WSDOWN: the next word size up or down. Values are sign-extended
; (2'S) or zero-extended going up, cut going down.
WSUP:	LDW	$2,WIDX
	LD	$0,($2)
	SBC	$0,&H03
	RTN	Z
	LDW	$2,TWOS
	LD	$1,($2)
	ANC	$1,$1
	JR	Z,WU1
	LDW	$2,ACC
	CAL	SEXTW
	LDW	$2,EV
	CAL	SEXTW
	LDW	$2,LASTB
	CAL	SEXTW
	LDW	$2,MEM
	CAL	SEXTW
WU1:	LDW	$2,WIDX
	LD	$0,($2)
	AD	$0,$30
	JR	WS9
WSDOWN:	LDW	$2,WIDX
	LD	$0,($2)
	ANC	$0,$0
	RTN	Z
	SB	$0,$30
WS9:	ST	$0,($2)
	CAL	SETW
	LDW	$2,ACC
	CAL	MASK
	LDW	$2,EV
	CAL	MASK
	LDW	$2,MEM
	CAL	MASK
	LDW	$2,LASTB
	JP	MASK

; SETW: NBYT and NBITS from WIDX (0-3: 8, 16, 32, 64 bits)
SETW:	LDW	$2,WIDX
	LD	$0,($2)
	LD	$1,$30
SW1:	ANC	$0,$0
	JR	Z,SW2
	BIU	$1
	SB	$0,$30
	JR	SW1
SW2:	LDW	$2,NBYT
	ST	$1,($2)
	BIU	$1
	BIU	$1
	BIU	$1
	LDW	$2,NBITS
	ST	$1,($2)
	RTN

; BASE: $0 <- the number base of the mode (2, 8, 10 or 16)
BASE:	LDW	$2,MODE
	LD	$0,($2)
	LD	$1,$31
	LDW	$2,BASETAB
	ADW	$2,$0
	LD	$0,($2)
	RTN
BASETAB:DB	&H0A,&H0A,&H02,&H08,&H10	;HELP (unused), DEC, BIN, OCT, HEX

; DIGKEY: digit $0 (0-9, A-F) into the entry, if the mode takes it and
; the value still fits the word: EV = EV x base + digit
DIGKEY:	SB	$0,&H30
	RTN	C
	SBC	$0,&H0A
	JR	C,DK1
	SB	$0,&H11		;A -> 0
	RTN	C
	AD	$0,&H0A
	SBC	$0,&H10
	RTN	NC
DK1:	LDW	$2,DIGIT
	ST	$0,($2)
	CAL	BASE
	LDW	$2,DIGIT
	LD	$1,($2)
	SBC	$1,$0
	RTN	NC		;not a digit of this base
	LD	$25,$0		;the base
	LDW	$2,ENTERING	;a new entry starts at 0
	LD	$0,($2)
	ANC	$0,$0
	JR	NZ,DK2
	LDW	$2,EV
	CAL	ZERO8
DK2:	LDW	$2,P		;P (16 bytes) = EV; VA = EV, VAZ above it 0
	CAL	ZERO8
	LDW	$2,PH
	CAL	ZERO8
	LDW	$2,P
	LDW	$4,EV
	CAL	COPY8
	LDW	$2,VA
	LDW	$4,EV
	CAL	COPY8
	SBC	$25,&H0A	;P x base: in 9 bytes, the 9th for what goes over
	JR	NZ,DK3
	CAL	SHL9		;x 10 = (x 4 + x) x 2
	CAL	SHL9
	PRE	ix,P
	PRE	iz,VA
	LD	$6,&H09
	LD	$7,$31
	CAL	ADDN
	LD	$25,$30
	JR	DK4
DK3:	BID	$25		;2, 8, 16: 1, 3, 4 shifts
	SBC	$25,&H04
	JR	C,DK4
	JR	NZ,DK5
	LD	$25,&H03
	JR	DK4
DK5:	LD	$25,&H04
DK4:	CAL	SHL9
	SB	$25,$30
	JR	NZ,DK4
	LDW	$2,K16		;+ the digit
	CAL	ZERO8
	LDW	$2,K16H
	CAL	ZERO8
	LDW	$2,DIGIT
	LD	$0,($2)
	LDW	$2,K16
	ST	$0,($2)
	PRE	ix,P
	PRE	iz,K16
	LD	$6,&H09
	LD	$7,$31
	CAL	ADDN
	LDW	$2,P		;anything above the word: too big, ignored
	CAL	ABOVEW
	RTN	NZ
	LDW	$2,EV
	LDW	$4,P
	CAL	COPY8
	LDW	$2,ENTERING
	ST	$30,($2)
	RTN

; SHL9: P's low 9 bytes one bit left
SHL9:	PRE	ix,P
	LD	$6,&H09
	LD	$7,$31
	JP	SHLN

; ABOVEW: NZ if the 16-byte number at $2,$3 has a bit set at or above
; the word size
ABOVEW:	LDW	$4,NBYT
	LD	$0,($4)
	LD	$1,$31
	ADW	$2,$0
	LD	$4,&H10
	SB	$4,$0		;bytes to look at
	LD	$5,$31
AW1:	LD	$0,($2)
	OR	$5,$0
	ADW	$2,$30
	SB	$4,$30
	JR	NZ,AW1
	ANC	$5,$5
	RTN

; RUBOUT: the entry's last digit off: EV = EV / base (in DEC with 2'S, as
; C does: toward zero)
RUBOUT:	LDW	$2,ENTERING
	LD	$0,($2)
	ANC	$0,$0
	RTN	Z
	LDW	$2,VA
	LDW	$4,EV
	CAL	COPY8
	CAL	BASE
	LDW	$2,VB
	CAL	ZERO8
	LDW	$2,VB
	ST	$0,($2)
	LDW	$2,TWOS		;signed only in DEC
	LD	$0,($2)
	PHS	$0
	LDW	$4,MODE
	LD	$1,($4)
	SBC	$1,M_DEC
	JR	Z,RB1
	ST	$31,($2)
RB1:	CAL	DIVIDE
	PPS	$0
	LDW	$2,TWOS
	ST	$0,($2)
	LDW	$2,EV
	LDW	$4,DQ
	CAL	COPY8
	PRE	ix,EV		;nothing left: no entry
	LDM	$16,(ix+$31),8
	ORM	$16,$20,4
	OR	$16,$17
	OR	$16,$18
	OR	$16,$19
	RTN	NZ
	LDW	$2,ENTERING
	ST	$31,($2)
	RTN

; CLEARALL: start again (the history stays)
CLEARALL:LDW	$2,ACC
	CAL	ZERO8
	LDW	$2,EV
	CAL	ZERO8
	LDW	$2,ENTERING
	ST	$31,($2)
	LDW	$2,PENDOP
	ST	$31,($2)
	LDW	$2,LASTOP
	ST	$31,($2)
	LDW	$2,CARRY
	ST	$31,($2)
	LDW	$2,FLAGS
	ST	$31,($2)
	RTN

;---------------------------------------------------------------
; The calculation: ACC (op) entry, left to right as typed
;---------------------------------------------------------------
; BINOP: + - * / % & | ^ < > [ ] (key $0). A number typed since the
; last operator finishes the one pending (or starts the sum); with none,
; the operator just replaces the pending one.
BINOP:	LDW	$2,NEWOP
	ST	$0,($2)
	LDW	$2,ENTERING
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,BO9
	ST	$31,($2)
	LDW	$2,PENDOP
	LD	$0,($2)
	ANC	$0,$0
	JR	NZ,BO2
	LD	$0,&H20		;the first number: "  n"
	LDW	$4,EV
	CAL	HPUSH
	LDW	$2,ACC
	LDW	$4,EV
	CAL	COPY8
	JR	BO9
BO2:	LDW	$4,EV		;"op n", then "= result"
	CAL	HPUSH
	LDW	$2,VB
	LDW	$4,EV
	CAL	COPY8
	LDW	$2,PENDOP
	LD	$0,($2)
	CAL	APPLY
	LDW	$2,ERRMSG
	LDW	$0,($2)
	ORC	$0,$1
	JR	NZ,BO9
	LD	$0,&H3D
	LDW	$4,ACC
	CAL	HPUSH
BO9:	LDW	$2,NEWOP
	LD	$0,($2)
	LDW	$2,PENDOP
	ST	$0,($2)
	RTN

; EQUALS: EXE or =. Finish the pending operation (with the number typed,
; or ACC again); with none pending, repeat the last one.
EQUALS:	LDW	$2,ENTERING
	LD	$20,($2)
	ST	$31,($2)
	LDW	$2,PENDOP
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,EQ5
	LDW	$2,LASTOP
	ST	$0,($2)
	LDW	$2,PENDOP
	ST	$31,($2)
	LDW	$4,EV		;the number typed, or ACC again
	ANC	$20,$20
	JR	NZ,EQ1
	LDW	$4,ACC
EQ1:	LDW	$2,LASTB
	CAL	COPY8
	JR	EQ7
EQ5:	ANC	$20,$20		;nothing pending
	JR	Z,EQ6
	LD	$0,&H20		;a number alone: it is the result
	LDW	$4,EV
	CAL	HPUSH
	LDW	$2,ACC
	LDW	$4,EV
	JP	COPY8
EQ6:	LDW	$2,LASTOP	;EXE again: the last operation again
	LD	$0,($2)
	ANC	$0,$0
	RTN	Z
EQ7:	LDW	$2,LASTOP
	LD	$0,($2)
	LDW	$4,LASTB
	CAL	HPUSH
	LDW	$2,VB
	LDW	$4,LASTB
	CAL	COPY8
	LDW	$2,LASTOP
	LD	$0,($2)
	CAL	APPLY
	LDW	$2,ERRMSG	;(no result line after an error)
	LDW	$0,($2)
	ANC	$0,$0
	RTN	NZ
	ANC	$1,$1
	RTN	NZ
	LD	$0,&H3D
	LDW	$4,ACC
	JP	HPUSH

; UNARY: ~ N W R M (key $0) on the number being typed, or on ACC (which
; then goes in the history with the operator)
UNARY:	LDW	$2,NEWOP
	ST	$0,($2)
	LDW	$2,FOP
	ST	$0,($2)
	LDW	$2,CARRY
	ST	$31,($2)
	LDW	$2,FLAGS
	ST	$31,($2)
	LDW	$4,ACC
	LDW	$2,ENTERING
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,UN1
	LDW	$4,EV
UN1:	LDW	$2,USRC
	STW	$4,($2)
	LDW	$2,VA
	CAL	COPY8
	LDW	$2,OA		;(for the flags)
	LDW	$4,VA
	CAL	COPY8
	LDW	$2,NEWOP
	LD	$10,($2)
	LDW	$2,UOPTAB
	CAL	DISPATCH
	LDW	$2,ERRMSG
	LDW	$0,($2)
	ANC	$0,$0
	RTN	NZ
	ANC	$1,$1
	RTN	NZ
	LDW	$2,VA
	CAL	MASK
	CAL	SETF
	LDW	$2,USRC
	LDW	$6,($2)
	LDW	$2,$6
	LDW	$4,VA
	CAL	COPY8
	LDW	$2,ENTERING
	LD	$0,($2)
	ANC	$0,$0
	RTN	NZ
	LDW	$2,NEWOP
	LD	$0,($2)
	LDW	$4,ACC
	JP	HPUSH

; DISPATCH: call the handler for $10 in the table at $2,$3 ((code,
; handler) entries, 0 ends)
DISPATCH:LD	$0,($2)
	ADW	$2,$30
	LDW	$4,($2)
	ADW	$2,$30
	ADW	$2,$30
	ANC	$0,$0
	RTN	Z
	SBC	$0,$10
	JR	NZ,DISPATCH
	JP	$4

; APPLY: ACC = ACC (op $0) VB, setting CARRY; on an error ERRMSG is set
; and ACC is left as it was
APPLY:	LD	$10,$0
	LDW	$2,FOP
	ST	$10,($2)
	LDW	$2,CARRY
	ST	$31,($2)
	LDW	$2,FLAGS
	ST	$31,($2)
	LDW	$2,VA
	LDW	$4,ACC
	CAL	COPY8
	LDW	$2,OA		;the operands kept, for the flags
	LDW	$4,ACC
	CAL	COPY8
	LDW	$2,OB
	LDW	$4,VB
	CAL	COPY8
	LDW	$2,OPTAB
	CAL	DISPATCH
	LDW	$2,ERRMSG
	LDW	$0,($2)
	ANC	$0,$0
	RTN	NZ
	ANC	$1,$1
	RTN	NZ
	LDW	$2,VA
	CAL	MASK
	CAL	SETF
	LDW	$2,ACC
	LDW	$4,VA
	JP	COPY8

; SETF: FLAGS <- Z (&H10: the result is 0), N (&H20: its top bit) and V
; (&H40: as signed numbers the result is wrong) for the operation FOP on
; OA (and OB), the result in VA. V: + - * <, N, and / with 2'S (MIN / -1).
SETF:	LD	$20,$31
	PRE	ix,VA
	LDM	$8,(ix+$31),8
	OR	$8,$9
	OR	$8,$10
	OR	$8,$11
	OR	$8,$12
	OR	$8,$13
	OR	$8,$14
	OR	$8,$15
	JR	NZ,SF1
	OR	$20,&H10
SF1:	LDW	$2,OA		;the signs: $21 OA, $22 OB, $23 the result
	CAL	SGN
	LD	$21,$0
	LDW	$2,OB
	CAL	SGN
	LD	$22,$0
	LDW	$2,VA
	CAL	SGN
	LD	$23,$0
	ANC	$23,$23
	JR	Z,SF2
	OR	$20,&H20
SF2:	LDW	$2,FOP
	LD	$0,($2)
	SBC	$0,&H2B
	JR	Z,SFADD
	SBC	$0,&H2D
	JR	Z,SFSUB
	SBC	$0,&H2A
	JR	Z,SFMUL
	SBC	$0,&H2F
	JR	Z,SFDIV
	SBC	$0,&H3C
	JR	Z,SFSHL
	SBC	$0,&H4E
	JR	Z,SFNEG
SFST:	LDW	$2,FLAGS
	ST	$20,($2)
	RTN
SFV:	OR	$20,&H40
	JR	SFST
SFADD:	SBC	$21,$22		;+: the same signs in, the other out
	JR	NZ,SFST
SFA1:	SBC	$23,$21
	JR	NZ,SFV
	JR	SFST
SFSUB:	SBC	$21,$22		;-: different signs in, OA's not out
	JR	Z,SFST
	JR	SFA1
SFNEG:	AN	$21,$23		;N: negative in and out (only MIN)
	JR	NZ,SFV
	JR	SFST
SFDIV:	LDW	$2,TWOS		;/ with 2'S: not 0, and the sign not OA's
	LD	$0,($2)		;times OB's (only MIN / -1)
	ANC	$0,$0
	JR	Z,SFST
	ANC	$20,&H10
	JR	NZ,SFST
	XR	$21,$22
	SBC	$21,$23
	JR	NZ,SFV
	JR	SFST
SFMUL:	LDW	$2,NBYT		;*: the signed product's top half (P's,
	LD	$24,($2)	;less OB if OA < 0 and OA if OB < 0) all
	ANC	$21,$21		;copies of the result's sign
	JR	Z,SM1
	CAL	PHI
	PRE	ix,$2
	PRE	iz,OB
	LD	$6,$24
	LD	$7,$31
	CAL	SUBN
SM1:	ANC	$22,$22
	JR	Z,SM2
	CAL	PHI
	PRE	ix,$2
	PRE	iz,OA
	LD	$6,$24
	LD	$7,$31
	CAL	SUBN
SM2:	LD	$5,$31
	ANC	$23,$23
	JR	Z,SM3
	LD	$5,&HFF
SM3:	CAL	PHI
SM4:	LD	$0,($2)
	SBC	$0,$5
	JR	NZ,SFV
	ADW	$2,$30
	SB	$24,$30
	JR	NZ,SM4
	JR	SFST
SFSHL:	LDW	$2,FLAGS	;<: shifted back (arithmetic), not OA
	ST	$20,($2)
	CAL	SHCNT
	LDW	$2,VA
	CAL	SGN
	LD	$24,$0
	LDW	$2,VT
	LDW	$4,VA
	CAL	COPY8
	LDW	$2,VT
	CAL	SEXTW
SS1:	ANC	$25,$25
	JR	Z,SS2
	PRE	ix,P		;(one past VT's top)
	LD	$6,&H08
	LD	$7,$24
	CAL	SHRN
	SB	$25,$30
	JR	SS1
SS2:	LDW	$2,VT
	CAL	MASK
	PRE	ix,VT
	LDM	$8,(ix+$31),8
	PRE	ix,OA
	LDM	$16,(ix+$31),8
	XRM	$8,$16,8
	OR	$8,$9
	OR	$8,$10
	OR	$8,$11
	OR	$8,$12
	OR	$8,$13
	OR	$8,$14
	OR	$8,$15
	LDW	$2,FLAGS
	LD	$20,($2)
	JR	NZ,SFV
	JR	SFST

; PHI: $2,$3 <- P + NBYT ($24): the top half of a product
PHI:	LDW	$2,P
	LD	$0,$24
	LD	$1,$31
	ADW	$2,$0
	RTN

; SGN: $0 <- the sign (top bit, 0 or 1) of the word at $2,$3
SGN:	LDW	$4,NBYT
	LD	$0,($4)
	LD	$1,$31
	ADW	$2,$0
	SBW	$2,$30
	LD	$0,($2)
	ANC	$0,&H80
	LD	$0,$31
	RTN	Z
	LD	$0,$30
	RTN

OPTAB:	DB	&H2B
	DW	OPADD
	DB	&H2D
	DW	OPSUB
	DB	&H2A
	DW	OPMUL
	DB	&H2F
	DW	OPDIV
	DB	&H25
	DW	OPMOD
	DB	&H26
	DW	OPAND
	DB	&H7C
	DW	OPOR
	DB	&H5E
	DW	OPXOR
	DB	&H3C
	DW	OPSHL
	DB	&H3E
	DW	OPSHR
	DB	&H5B
	DW	OPROL
	DB	&H5D
	DW	OPROR
	DB	0
	DW	0

UOPTAB:	DB	&H7E
	DW	UNOT
	DB	&H4E
	DW	UNEG
	DB	&H57
	DW	USWAP
	DB	&H52
	DW	UREV
	DB	&H4D
	DW	UMASK
	DB	0
	DW	0

;---------------------------------------------------------------
; Operations on VA and VB (both cut to the word); the result in VA,
; CARRY set by those that carry
;---------------------------------------------------------------
; OPADD: carry out of the word: for 64 bits the carry out of the add,
; else the bit just above the word
OPADD:	PRE	ix,VA
	PRE	iz,VB
	LD	$6,&H08
	LD	$7,$31
	CAL	ADDN
	CAL	OUTBIT
	JP	SETC

; OPSUB: a borrow (VA < VB)
OPSUB:	PRE	ix,VA
	PRE	iz,VB
	LD	$6,&H08
	LD	$7,$31
	CAL	SUBN
	JP	SETC

; OPMUL: the full 128-bit product; carry if any of it is above the word
OPMUL:	LD	$25,&H40
	CAL	MULN
	LDW	$2,P
	CAL	ABOVEW
	LD	$7,$31
	JR	Z,OM1
	LD	$7,$30
OM1:	CAL	SETC
	LDW	$2,VA
	LDW	$4,P
	JP	COPY8

OPDIV:	CAL	DIVIDE
	RTN	NZ
	LDW	$2,VA
	LDW	$4,DQ
	JP	COPY8

OPMOD:	CAL	DIVIDE
	RTN	NZ
	LDW	$2,VA
	LDW	$4,DQH
	JP	COPY8

OPAND:	CAL	LDAB
	ANM	$8,$16,8
	JR	STA
OPOR:	CAL	LDAB
	ORM	$8,$16,8
	JR	STA
OPXOR:	CAL	LDAB
	XRM	$8,$16,8
STA:	PRE	ix,VA
	STM	$8,(ix+$31),8
	RTN
LDAB:	PRE	ix,VA
	LDM	$8,(ix+$31),8
	PRE	ix,VB
	LDM	$16,(ix+$31),8
	RTN

; OPSHL: VB times left (at most the word size + 1: after that it is all
; 0 anyway); CARRY = the last bit out
OPSHL:	CAL	SHCNT
SL0:	ANC	$25,$25
	RTN	Z
	PRE	ix,VA
	LD	$6,&H08
	LD	$7,$31
	CAL	SHLN
	CAL	OUTBIT
	CAL	SETC
	LDW	$2,VA
	CAL	MASK
	SB	$25,$30
	JR	SL0

; OPSHR: VB times right; with 2'S an arithmetic shift (the sign comes in)
OPSHR:	CAL	SHCNT
	LDW	$2,TWOS
	LD	$24,($2)
	ANC	$24,$24
	JR	Z,SR0
	LDW	$2,VA
	CAL	SEXTW
SR0:	ANC	$25,$25
	RTN	Z
	LD	$7,$31		;what comes in: the sign with 2'S, else 0
	ANC	$24,$24
	JR	Z,SR1
	LDW	$2,VA7
	LD	$7,($2)
	BIU	$7
	LD	$7,$31
	JR	NC,SR1
	LD	$7,$30
SR1:	PRE	ix,VAZ		;(one past VA's top)
	LD	$6,&H08
	CAL	SHRN
	CAL	SETC
	SB	$25,$30
	JR	SR0

; OPROL, OPROR: rotate within the word, VB mod the word size times;
; CARRY = the last bit that went round
OPROL:	CAL	ROTCNT
RL0:	ANC	$25,$25
	RTN	Z
	PRE	ix,VA
	LD	$6,&H08
	LD	$7,$31
	CAL	SHLN
	CAL	OUTBIT
	CAL	SETC
	LD	$24,$7
	LDW	$2,VA
	CAL	MASK
	ANC	$24,$24
	JR	Z,RL1
	LDW	$2,VA
	LD	$0,($2)
	OR	$0,$30
	ST	$0,($2)
RL1:	SB	$25,$30
	JR	RL0

OPROR:	CAL	ROTCNT
RR0:	ANC	$25,$25
	RTN	Z
	LDW	$2,VA
	LD	$7,($2)
	AN	$7,$30
	CAL	SETC
	LD	$24,$7
	PRE	ix,VAZ
	LD	$6,&H08
	LD	$7,$31
	CAL	SHRN
	ANC	$24,$24
	JR	Z,RR1
	CAL	TOPBYTE		;the word's top bit
	LD	$0,($2)
	OR	$0,&H80
	ST	$0,($2)
RR1:	SB	$25,$30
	JR	RR0

; TOPBYTE: $2,$3 <- the address of VA's top byte in the word
TOPBYTE:LDW	$2,NBYT
	LD	$0,($2)
	LD	$1,$31
	LDW	$2,VA
	ADW	$2,$0
	SBW	$2,$30
	RTN

; SHCNT: $25 <- VB, at most the word size + 1
SHCNT:	LDW	$2,NBITS
	LD	$25,($2)
	AD	$25,$30		;the most
	CAL	LDAB
	OR	$17,$18
	OR	$17,$19
	OR	$17,$20
	OR	$17,$21
	OR	$17,$22
	OR	$17,$23
	RTN	NZ
	SBC	$16,$25
	RTN	NC
	LD	$25,$16
	RTN

; ROTCNT: $25 <- VB mod the word size
ROTCNT:	LDW	$2,NBITS
	LD	$25,($2)
	SB	$25,$30
	LDW	$2,VB
	LD	$0,($2)
	AN	$25,$0
	RTN

; OUTBIT: $7 <- the bit just above the word after a shift left or an
; add (for 64 bits, $7 already holds it)
OUTBIT:	LDW	$2,NBYT
	LD	$0,($2)
	SBC	$0,&H08
	RTN	Z
	LD	$1,$31
	LDW	$2,VA
	ADW	$2,$0
	LD	$7,($2)
	AN	$7,$30
	RTN

; SETC: CARRY <- $7 (keeps $7)
SETC:	LDW	$2,CARRY
	ST	$7,($2)
	RTN

; DIVIDE: VA / VB: the quotient in DQ, the remainder in DQH. With 2'S
; as C does it: the quotient toward zero, the remainder with VA's sign.
; NZ (and ERRMSG) if VB is 0.
DIVIDE:	CAL	LDAB
	ORM	$16,$20,4	;(VB's 8 bytes ORed together)
	OR	$16,$17
	OR	$16,$18
	OR	$16,$19
	JR	NZ,DV1
	LDW	$2,ERRMSG
	LDW	$4,MDIV0
	STW	$4,($2)
	ANC	$30,$30		;NZ
	RTN
DV1:	LDW	$2,NEGQ
	ST	$31,($2)
	LDW	$2,NEGR
	ST	$31,($2)
	LDW	$2,TWOS
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,DV3
	LDW	$2,VA		;signed: divide the sizes, then the signs
	CAL	SEXTW
	LDW	$2,VB
	CAL	SEXTW
	LDW	$2,VA7
	LD	$0,($2)
	ANC	$0,&H80
	JR	Z,DV2
	LDW	$2,NEGQ
	ST	$30,($2)
	LDW	$2,NEGR
	ST	$30,($2)
	LDW	$2,VA
	CAL	NEG8
DV2:	LDW	$2,VB7
	LD	$0,($2)
	ANC	$0,&H80
	JR	Z,DV3
	LDW	$2,NEGQ
	LD	$0,($2)
	XR	$0,$30
	ST	$0,($2)
	LDW	$2,VB
	CAL	NEG8
DV3:	CAL	UDIV
	LDW	$2,NEGQ
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,DV4
	LDW	$2,DQ
	CAL	NEG8
DV4:	LDW	$2,NEGR
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,DV5
	LDW	$2,DQH
	CAL	NEG8
DV5:	LDW	$2,DQ
	CAL	MASK
	LDW	$2,DQH
	CAL	MASK
	ANC	$31,$31		;Z
	RTN

; UDIV: DQ (16 bytes) = VA (low) and 0 (high), then 64 times: shift it
; left one, and if the high half (the remainder so far) >= VB take VB
; off it and set the quotient's new bit
UDIV:	LDW	$2,DQ
	LDW	$4,VA
	CAL	COPY8
	LDW	$2,DQH
	CAL	ZERO8
	LD	$25,&H40
	PRE	ix,DQ		;leading zero bytes: nothing to do for them
	LDM	$16,(ix+$31),8
UZ0:	SBC	$25,&H09
	JR	C,UZ9
	ANC	$23,$23
	JR	NZ,UZ9
	BYUM	$16,8
	SB	$25,&H08
	JR	UZ0
UZ9:	STM	$16,(ix+$31),8
UD1:	PRE	ix,DQ
	LD	$6,&H10
	LD	$7,$31
	CAL	SHLN
	LD	$24,$7		;a bit out of the top: it is bigger than VB
	LDW	$2,VT
	LDW	$4,DQH
	CAL	COPY8
	PRE	ix,VT
	PRE	iz,VB
	LD	$6,&H08
	LD	$7,$31
	CAL	SUBN
	ANC	$24,$24		;a bit out of the top: bigger than VB
	JR	NZ,UD3
	ANC	$7,$7		;a borrow: smaller, skip
	JR	NZ,UD2
UD3:	LDW	$2,DQH
	LDW	$4,VT
	CAL	COPY8
	LDW	$2,DQ
	LD	$0,($2)
	OR	$0,$30
	ST	$0,($2)
UD2:	SB	$25,$30
	JR	NZ,UD1
	RTN

; MULN: P (16 bytes) = VA x VB, unsigned, looking at the top $25 bits
; of VB (VB is used up)
MULN:	LDW	$2,P
	CAL	ZERO8
	LDW	$2,PH
	CAL	ZERO8
	PRE	ix,VB		;leading zero bytes: nothing to do for them
	LDM	$16,(ix+$31),8
MZ0:	SBC	$25,&H09
	JR	C,MZ9
	ANC	$23,$23
	JR	NZ,MZ9
	BYUM	$16,8
	SB	$25,&H08
	JR	MZ0
MZ9:	STM	$16,(ix+$31),8
MU1:	PRE	ix,P
	LD	$6,&H10
	LD	$7,$31
	CAL	SHLN
	PRE	ix,VB
	LD	$6,&H08
	LD	$7,$31
	CAL	SHLN		;VB's next bit
	ANC	$7,$7
	JR	Z,MU2
	PRE	ix,P
	PRE	iz,VA		;VA, then VAZ: 16 bytes, the top 8 zero
	LD	$6,&H10
	LD	$7,$31
	CAL	ADDN
MU2:	SB	$25,$30
	JR	NZ,MU1
	RTN

; UNOT, UNEG, USWAP, UREV, UMASK: on VA
UNOT:	PRE	ix,VA
	LDM	$8,(ix+$31),8
	INVM	$8,8
	JR	STA

UNEG:	LDW	$2,VA
	JP	NEG8

; USWAP: the word's bytes in the other order
USWAP:	CAL	TOPBYTE		;$2: the high end
	LDW	$4,NBYT
	LD	$8,($4)
	BID	$8		;pairs
	ANC	$8,$8
	RTN	Z
	LDW	$4,VA		;the low end
UW1:	LD	$6,($4)
	LD	$7,($2)
	ST	$7,($4)
	ST	$6,($2)
	ADW	$4,$30
	SBW	$2,$30
	SB	$8,$30
	JR	NZ,UW1
	RTN

; UREV: the word's bits in the other order: take bits off the bottom of
; VA, put them on the bottom of VT
UREV:	LDW	$2,VT
	CAL	ZERO8
	LDW	$2,NBITS
	LD	$25,($2)
UR1:	PRE	ix,VAZ
	LD	$6,&H08
	LD	$7,$31
	CAL	SHRN
	PRE	ix,VT
	LD	$6,&H08
	CAL	SHLN
	SB	$25,$30
	JR	NZ,UR1
	LDW	$2,VA
	LDW	$4,VT
	JP	COPY8

; UMASK: 1 << VA (VA must be below the word size)
UMASK:	LDW	$2,NBITS
	LD	$1,($2)
	LDW	$2,VA
	LD	$0,($2)
	LDW	$2,VA		;VA's other bytes 0, and VA < NBITS
	CAL	ABOVE1
	JR	NZ,UM9
	SBC	$0,$1
	JR	NC,UM9
	LD	$4,$0
	AN	$4,&H07		;the bit in its byte
	LD	$5,$30
UM1:	ANC	$4,$4
	JR	Z,UM2
	BIU	$5
	SB	$4,$30
	JR	UM1
UM2:	BID	$0		;the byte
	BID	$0
	BID	$0
	LDW	$2,VA
	CAL	ZERO8
	LD	$1,$31
	LDW	$2,VA
	ADW	$2,$0
	ST	$5,($2)
	RTN
UM9:	LDW	$2,ERRMSG
	LDW	$4,MNOBIT
	STW	$4,($2)
	RTN

; ABOVE1: NZ if any of bytes 1-7 at $2,$3 is not 0 (keeps $0, $1)
ABOVE1:	LD	$5,$31
	LD	$4,&H07
AB1:	ADW	$2,$30
	LD	$6,($2)
	OR	$5,$6
	SB	$4,$30
	JR	NZ,AB1
	ANC	$5,$5
	RTN

;---------------------------------------------------------------
; Many-byte arithmetic in memory
;---------------------------------------------------------------
; ADDN: (ix) <- (ix) + (iz), $6 bytes from the low one; the carry in and
; out in $7 (0 or 1)
ADDN:	LD	$0,(ix+$31)
	LDI	$1,(iz+$31)
	LD	$2,$31
	AD	$0,$7
	JR	NC,AN1
	LD	$2,$30
AN1:	AD	$0,$1
	JR	NC,AN2
	LD	$2,$30
AN2:	LD	$7,$2
	STI	$0,(ix+$31)
	SB	$6,$30
	JR	NZ,ADDN
	RTN

; SUBN: (ix) <- (ix) - (iz), $6 bytes; the borrow in and out in $7
SUBN:	LD	$0,(ix+$31)
	LDI	$1,(iz+$31)
	LD	$2,$31
	SB	$0,$7
	JR	NC,SN1
	LD	$2,$30
SN1:	SB	$0,$1
	JR	NC,SN2
	LD	$2,$30
SN2:	LD	$7,$2
	STI	$0,(ix+$31)
	SB	$6,$30
	JR	NZ,SUBN
	RTN

; SHLN: (ix) one bit left, $6 bytes from the low one; $7 comes in at
; bit 0 and the top bit goes out in $7
SHLN:	SBC	$6,&H08		;8 bytes at a time in $16-$23
	JR	C,LS2
	LDM	$16,(ix+$31),8
	SBC	$31,$7		;C = $7
	ROU	$16
	ROU	$17
	ROU	$18
	ROU	$19
	ROU	$20
	ROU	$21
	ROU	$22
	ROU	$23
	STIM	$16,(ix+$31),8	;(no flags)
	LD	$7,$31
	JR	NC,LS0
	LD	$7,$30
LS0:	SB	$6,&H08
	JR	NZ,SHLN
	RTN
LS2:	SBC	$31,$7		;then a byte at a time
	LD	$0,(ix+$31)
	ROU	$0
	STI	$0,(ix+$31)
	LD	$7,$31
	JR	NC,LS1
	LD	$7,$30
LS1:	SB	$6,$30
	JR	NZ,LS2
	RTN

; SHRN: one bit right, $6 bytes; IX one past the top byte (it goes
; down); $7 comes in at the top and bit 0 goes out in $7
SHRN:	SBC	$6,&H08		;8 bytes at a time in $16-$23
	JR	C,RS2
	LDDM	$23,(ix-$30),8	;$23 the top; IX left at the lowest of the 8
	SBC	$31,$7
	ROD	$23
	ROD	$22
	ROD	$21
	ROD	$20
	ROD	$19
	ROD	$18
	ROD	$17
	ROD	$16
	STM	$16,(ix+$31),8
	LD	$7,$31
	JR	NC,RS4
	LD	$7,$30
RS4:	SB	$6,&H08
	JR	NZ,SHRN
	RTN
RS2:	SBC	$31,$7		;then a byte at a time
	LDD	$0,(ix-$30)
	ROD	$0
	ST	$0,(ix+$31)
	LD	$7,$31
	JR	NC,RS9
	LD	$7,$30
RS9:	SB	$6,$30
	JR	NZ,RS2
	RTN

; COPY8: 8 bytes from $4,$5 to $2,$3
COPY8:	PRE	iz,$4
	LDM	$16,(iz+$31),8
	PRE	ix,$2
	STM	$16,(ix+$31),8
	RTN

; ZERO8: 8 zero bytes at $2,$3
ZERO8:	PRE	ix,$2
	XRM	$16,$16,8
	STM	$16,(ix+$31),8
	RTN

; NEG8: the 8 bytes at $2,$3 negated (0 - x)
NEG8:	PRE	ix,$2
	LDM	$16,(ix+$31),8
	INVM	$16,8
	STM	$16,(ix+$31),8
	PRE	iz,ONE
	LD	$6,&H08
	LD	$7,$31
	JP	ADDN

; MASK: the bytes at $2,$3 above the word made 0
MASK:	LDW	$4,NBYT
	LD	$0,($4)
	LD	$1,$31
	ADW	$2,$0
MS1:	SBC	$0,&H08
	RTN	Z
	ST	$31,($2)
	ADW	$2,$30
	AD	$0,$30
	JR	MS1

; SEXTW: the word at $2,$3 sign-extended to 8 bytes
SEXTW:	LDW	$4,NBYT
	LD	$0,($4)
; SEXT: the $0 bytes at $2,$3 sign-extended to 8 bytes
SEXT:	LD	$1,$31
	ADW	$2,$0
	LDW	$4,$2
	SBW	$4,$30
	LD	$6,($4)		;the top byte
	LD	$7,$31
	ANC	$6,&H80
	JR	Z,SX1
	LD	$7,&HFF
SX1:	SBC	$0,&H08
	RTN	Z
	ST	$7,($2)
	ADW	$2,$30
	AD	$0,$30
	JR	SX1

;---------------------------------------------------------------
; History: the last 20 lines, each an operator, the word size then and
; the value
;---------------------------------------------------------------
; HPUSH: add (op $0, the value at $4,$5)
HPUSH:	LD	$20,$0
	LDW	$2,HNEXT
	LD	$0,($2)
	CAL	HREC		;$12,$13 <- record $0
	ST	$20,($12)
	ADW	$12,$30
	LDW	$2,WIDX
	LD	$0,($2)
	ST	$0,($12)
	ADW	$12,$30
	LDW	$2,$12
	CAL	COPY8
	LDW	$2,HNEXT
	LD	$0,($2)
	AD	$0,$30
	SBC	$0,&H14
	JR	NZ,HP1
	LD	$0,$31
HP1:	ST	$0,($2)
	LDW	$2,HCOUNT
	LD	$0,($2)
	SBC	$0,&H14
	RTN	Z
	AD	$0,$30
	ST	$0,($2)
	RTN

; HREC: $12,$13 <- the address of record $0 (0-19): HIST + 10 x $0
HREC:	LD	$12,$0
	LD	$13,$31
	BIUW	$12		;x 2
	LDW	$14,$12
	BIUW	$12
	BIUW	$12		;x 8
	ADW	$12,$14
	LDW	$14,HIST
	ADW	$12,$14
	RTN

; HGET: VT <- the value of the k-th oldest record ($0), fitted to the
; word size now (sign-extended from its own with 2'S); $0 <- its operator
HGET:	LDW	$2,HNEXT
	LD	$1,($2)
	AD	$1,&H14
	LDW	$2,HCOUNT
	LD	$4,($2)
	SB	$1,$4
	AD	$0,$1		;HNEXT - HCOUNT + k (+ 20), mod 20
HG1:	SBC	$0,&H14
	JR	C,HG2
	SB	$0,&H14
	JR	HG1
HG2:	CAL	HREC
	LD	$10,($12)	;the operator (not in $16-$23: COPY8 uses them)
	ADW	$12,$30
	LD	$11,($12)	;its word size
	ADW	$12,$30
	LDW	$2,VT
	LDW	$4,$12
	CAL	COPY8
	LDW	$2,TWOS
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,HG3
	LD	$0,$30		;its bytes: 1 << size
HG4:	ANC	$11,$11
	JR	Z,HG5
	BIU	$0
	SB	$11,$30
	JR	HG4
HG5:	LDW	$2,VT
	CAL	SEXT
HG3:	LDW	$2,VT
	CAL	MASK
	LD	$0,$10
	RTN

;---------------------------------------------------------------
; Numbers as text
;---------------------------------------------------------------
; FMT: VT (cut to the word) as digits in the mode's base, at DIGBUF:
; DIGP <- the first digit, DIGN <- how many, NEGF <- 1 for a minus (DEC
; with 2'S). $0 = 1: all the word's digits (leading zeros), 0: from the
; first that isn't 0.
FMT:	LDW	$2,PADF
	ST	$0,($2)
	LDW	$2,NEGF
	ST	$31,($2)
	LDW	$2,MODE
	LD	$0,($2)
	SBC	$0,M_DEC
	JP	Z,FMTDEC
	LD	$25,&H04	;bits a digit
	LD	$26,&H0F
	SBC	$0,M_HEX
	JR	Z,FM1
	LD	$25,&H01
	LD	$26,&H01
	SBC	$0,M_BIN
	JR	Z,FM1
	LD	$25,&H03
	LD	$26,&H07
FM1:	LDW	$2,WIDX		;digits in a word (DIGTAB: 4 per mode)
	LD	$1,($2)
	SB	$0,&H02
	BIU	$0
	BIU	$0
	AD	$0,$1
	LD	$1,$31
	LDW	$2,DIGTAB
	ADW	$2,$0
	LD	$24,($2)
	LDW	$2,DIGN
	ST	$24,($2)
	PRE	iz,VT
	LDM	$16,(iz+$31),8
	LDW	$4,DIGEND	;written backwards from the end
FM2:	LD	$0,$16
	AN	$0,$26
	CAL	HEXCH
	SBW	$4,$30
	ST	$0,($4)
	SBC	$25,&H04	;HEX: 4 bits in one go
	JR	NZ,FM4
	DIDM	$23,8
	JR	FM5
FM4:	LD	$27,$25
FM3:	BID	$23		;the value right one bit
	ROD	$22
	ROD	$21
	ROD	$20
	ROD	$19
	ROD	$18
	ROD	$17
	ROD	$16
	SB	$27,$30
	JR	NZ,FM3
FM5:	SB	$24,$30
	JR	NZ,FM2
	JR	TRIM

; DIGTAB: digits in a word, for 8, 16, 32 and 64 bits, in BIN, OCT, HEX
DIGTAB:	DB	&H08,&H10,&H20,&H40	;BIN
	DB	&H03,&H06,&H0B,&H16	;OCT
	DB	&H02,&H04,&H08,&H10	;HEX

; HEXCH: $0 (0-15) as its digit character
HEXCH:	AD	$0,&H30
	SBC	$0,&H3A
	RTN	C
	AD	$0,&H07
	RTN

; TRIM: DIGP <- the first digit (from $4,$5); unless PADF, leading zeros
; go (one digit always stays)
TRIM:	LDW	$2,PADF
	LD	$0,($2)
	ANC	$0,$0
	JR	NZ,TR9
	LDW	$2,DIGN
	LD	$1,($2)
TR1:	SBC	$1,$30
	JR	Z,TR8
	LD	$0,($4)
	SBC	$0,&H30
	JR	NZ,TR8
	ADW	$4,$30
	SB	$1,$30
	JR	TR1
TR8:	ST	$1,($2)
TR9:	LDW	$2,DIGP
	STW	$4,($2)
	RTN

; FMTDEC: decimal. The binary number goes into BCD by doubling the BCD
; and adding the next bit, 64 times (as the ROM does it, &H0AB2): 20
; digits in $4-$13, then out from the top.
FMTDEC:	LDW	$2,TWOS
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,FD0
	LDW	$2,VT
	CAL	SEXTW
	LDW	$2,VT7
	LD	$0,($2)
	ANC	$0,&H80
	JR	Z,FD0
	LDW	$2,NEGF
	ST	$30,($2)
	LDW	$2,VT
	CAL	NEG8
FD0:	PRE	iz,VT
	LDM	$16,(iz+$31),8
	XRM	$4,$4,8
	XRM	$12,$12,2
	LD	$24,&H40
FD1:	BIU	$16		;the next bit from the top
	ROU	$17
	ROU	$18
	ROU	$19
	ROU	$20
	ROU	$21
	ROU	$22
	ROU	$23
	LD	$2,$31
	JR	NC,FD2
	LD	$2,$30
FD2:	ADBM	$12,$12,2	;BCD x 2
	ADBM	$4,$4,8
	JR	NC,FD3
	ADBM	$12,&H01,2
FD3:	ANC	$2,$2
	JR	Z,FD4
	ADBM	$4,&H01,8	;+ the bit (BCD x 2 is even: no carry)
FD4:	SB	$24,$30
	JR	NZ,FD1
	PRE	ix,BCDB
	STM	$4,(ix+$31),8
	PRE	ix,BCDB8
	STM	$12,(ix+$31),2
	LDW	$2,BCDB8	;from the top byte down, two digits a byte
	ADW	$2,$30
	ADW	$2,$30
	LDW	$4,DIGBUF
	LD	$24,&H0A
FD5:	SBW	$2,$30
	LD	$0,($2)
	DID	$0
	AD	$0,&H30
	ST	$0,($4)
	ADW	$4,$30
	LD	$0,($2)
	AN	$0,&H0F
	AD	$0,&H30
	ST	$0,($4)
	ADW	$4,$30
	SB	$24,$30
	JR	NZ,FD5
	LDW	$2,DIGN
	LD	$0,&H14
	ST	$0,($2)
	LDW	$2,PADF
	ST	$31,($2)
	LDW	$4,DIGBUF
	JP	TRIM

; EMIT: digits DIGP[$8] to DIGP[$9 - 1] onto LINEBUF at $14,$15, a
; 2-dot gap (9) between groups (4 digits in HEX and BIN, 3 in OCT,
; none in DEC) counted from the number's end (DIGN)
EMIT:	LDW	$2,MODE
	LD	$0,($2)
	LD	$10,$31		;the group size
	SBC	$0,M_DEC
	JR	Z,EM1
	LD	$10,&H04
	SBC	$0,M_OCT
	JR	NZ,EM1
	LD	$10,&H03
EM1:	LDW	$2,DIGN		;$11 <- (DIGN - $8) mod group
	LD	$11,($2)
	SB	$11,$8
	ANC	$10,$10
	JR	Z,EM3
EM2:	SBC	$11,$10
	JR	C,EM3
	SB	$11,$10
	JR	EM2
EM3:	LDW	$2,DIGP
	LDW	$12,($2)
	LD	$0,$8
	LD	$1,$31
	ADW	$12,$0		;the first digit to emit
	LD	$7,$8		;the digit's index
EM4:	SBC	$7,$9
	RTN	Z
	ANC	$10,$10
	JR	Z,EM6
	SBC	$7,$8		;a gap before it: not the first, and (DIGN - i) mod g = 0
	JR	Z,EM5
	ANC	$11,$11
	JR	NZ,EM5
	LD	$0,&H09
	ST	$0,($14)
	ADW	$14,$30
EM5:	ANC	$11,$11		;(DIGN - (i + 1)) mod g
	JR	NZ,EM7
	LD	$11,$10
EM7:	SB	$11,$30
EM6:	LD	$0,($12)
	ST	$0,($14)
	ADW	$12,$30
	ADW	$14,$30
	AD	$7,$30
	JR	EM4

;---------------------------------------------------------------
; The screen
;---------------------------------------------------------------
; REDRAW: the whole screen, then to the LCD
REDRAW:	LDW	$2,BANNERF
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,RD00
	CAL	CLRLCD		;the banner: all of it, the panel drawn again after
	CAL	DRAWBANNER
	JR	RD2
RD00:	LDW	$2,BASESF
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,RD0
	LDW	$2,PSIG		;the bases: all of it, the panel drawn again after
	LD	$0,&HFF
	ST	$0,($2)
	CAL	CLRLCD
	LDW	$2,BASESF	;1 CALC, 2 MEMO
	LD	$0,($2)
	SBC	$0,&H02
	JR	Z,RD01
	CAL	DRAWBASES
	JR	RD2
RD01:	CAL	DRAWASC
	JR	RD2
RD0:	LDW	$2,HELPF
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,RD1
	LDW	$2,PSIG		;Help: all of it, and the panel drawn again after
	LD	$0,&HFF
	ST	$0,($2)
	CAL	CLRLCD
	CAL	DRAWHELP
	JR	RD2
RD1:	CAL	PANELQ		;the panel only when it changes
	JR	Z,RD3
	CAL	CLRLCD
	CAL	PANEL
	LD	$0,$30		;the edit area is clear
	JR	RD4
RD3:	LD	$0,$31
RD4:	LDW	$2,EDCLR
	ST	$0,($2)
	CAL	DRAWED
RD2:	LDW	$2,DOTDS
	JP	ROMCALL

; STATUS: $14 and STATB <- the status row's flags: 1 S (red S pressed),
; 2 M (the memory is not 0), 4 down (scrolled back), 8 up (more above);
; &H10 Z, &H20 N, &H40 V, &H80 C
STATUS:	LDW	$2,SHIFTK
	LD	$14,($2)
	PRE	iz,MEM
	LDM	$0,(iz+$31),8
	OR	$0,$1
	OR	$0,$2
	OR	$0,$3
	OR	$0,$4
	OR	$0,$5
	OR	$0,$6
	OR	$0,$7
	JR	Z,SU1
	OR	$14,&H02
SU1:	LDW	$2,SCROLL
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,SU9
	OR	$14,&H04
	LDW	$2,HCOUNT
	LD	$1,($2)
	SBC	$0,$1
	JR	NC,SU9
	OR	$14,&H08
SU9:	LDW	$2,FLAGS	;Z N V as they are in FLAGS
	LD	$0,($2)
	OR	$14,$0
	LDW	$2,CARRY	;and C
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,SU8
	OR	$14,&H80
SU8:	LDW	$2,STATB
	ST	$14,($2)
	RTN

; PANELQ: NZ if what the panel shows (MODE to CARRY, the status) is not
; what it showed last time (PSIG); PSIG updated
PANELQ:	PRE	ix,MODE
	LDM	$8,(ix+$31),6
	CAL	STATUS
	PRE	ix,PSIG
	LDM	$16,(ix+$31),7
	STM	$8,(ix+$31),7
	XRM	$16,$8,7
	OR	$16,$17
	OR	$16,$18
	OR	$16,$19
	OR	$16,$20
	OR	$16,$21
	OR	$16,$22
	RTN

; CLREDIT: the edit area (x 0-151) all 0
CLREDIT:PRE	ix,LEDTP
	XRM	$16,$16,8
	LD	$1,&H04		;4 bands
CE1:	LD	$0,&H13		;19 x 8 = 152 bytes
CE2:	STIM	$16,(ix+$31),8
	SB	$0,$30
	JR	NZ,CE2
	LDIM	$8,(ix+$31),8	;over the panel's 40
	LDIM	$8,(ix+$31),8
	LDIM	$8,(ix+$31),8
	LDIM	$8,(ix+$31),8
	LDIM	$8,(ix+$31),8
	SB	$1,$30
	JR	NZ,CE1
	RTN

; CLRLCD: the dot image all 0
CLRLCD:	PRE	ix,LEDTP
	XRM	$16,$16,8
	LD	$0,&H60		;96 x 8 = 768 bytes
CL1:	STIM	$16,(ix+$31),8
	SB	$0,$30
	JR	NZ,CL1
	RTN

; PANEL: the divider; on the right three of the modes (DEC HEX BIN, or
; HEX BIN OCT when OCT is in use: the list moves up) with the one in use
; inverted; on the left the word size, then 2'S (inverted when on), then
; the history's arrows; along the bottom, under a line, the status: N Z C
; V M S, each inverted while it is set
PANEL:	LD	$16,&H98	;x = 152, the divider
	LD	$17,$31
	LD	$18,&H98
	LD	$19,&H1F
	CAL	BOX
	LDW	$2,MODE		;the first one shown: 1 for OCT, else 0
	LD	$0,($2)
	LD	$1,$31
	LDW	$4,MPOS
	ADW	$4,$0
	LD	$0,($4)
	LD	$23,$31
	SBC	$0,&H03
	JR	NZ,PN0
	LD	$23,$30
PN0:	LD	$9,$30		;y = 1, 9, 17
PN1:	LD	$0,$23
	LD	$1,$31
	LDW	$4,MORDER	;this one's mode
	ADW	$4,$0
	LD	$20,($4)
	AD	$0,$0
	LDW	$4,MTEXT	;and its name
	ADW	$4,$0
	LDW	$24,($4)
	LDW	$2,MODE
	LD	$0,($2)
	SBC	$0,$20
	JR	NZ,PN2
	CAL	INVBOX
PN2:	LD	$8,&HB0		;x = 176
	LDW	$4,$24
	CAL	TEXT
	AD	$23,$30
	AD	$9,&H08
	SBC	$9,&H19
	JR	C,PN1
	LDW	$2,WIDX		;left: the word size, at x = 155, y = 1
	LD	$0,($2)
	BIU	$0
	BIU	$0
	LD	$1,$31
	LDW	$4,WTEXT
	ADW	$4,$0
	LD	$8,&H9B
	LD	$9,$30
	CAL	TEXT
	LD	$9,&H09		;then 2'S, at y = 9 (inverted when on)
	LDW	$2,TWOS
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,PN3
	LD	$16,&H9A	;x 154-171
	LD	$18,&HAB
	CAL	INVBX
PN3:	LD	$8,&H9D		;x = 157
	LDW	$4,TTWOS
	CAL	TEXT
	LDW	$2,STATB	;then the history's arrows, y 18-20: up,
	LD	$0,($2)		;x 156-160 (more above)
	ANC	$0,&H08
	JR	Z,PN5
	LD	$16,&H9E
	LD	$18,&H9E
	LD	$17,&H12
	CAL	TRI
PN5:	LDW	$2,STATB	;down, x 163-167 (a value picked)
	LD	$0,($2)
	ANC	$0,&H04
	JR	Z,PN6
	LD	$16,&HA5
	LD	$18,&HA5
	LD	$17,&H14
	LD	$14,&HFF
	CAL	TRI0
PN6:	LD	$16,&H98	;the status row: a line over it, y = 24
	LD	$17,&H18
	LD	$18,&HBE
	LD	$19,&H18
	CAL	BOX
	LD	$9,&H1A		;then N Z C V M S at y = 26, always; each
	LDW	$4,FLAGTAB	;inverted while it is set (STATB)
PF1:	LD	$1,($4)		;its bit (0 ends)
	ANC	$1,$1
	RTN	Z
	ADW	$4,$30
	LDW	$2,STATB
	LD	$0,($2)
	AN	$0,$1
	JR	Z,PF2
	LD	$16,($4)	;its box, x $16 to + 4
	LD	$18,$16
	AD	$18,&H04
	PHSW	$5
	CAL	INVBX
	PPSW	$4
PF2:	LD	$8,($4)		;the letter at x + 1
	AD	$8,$30
	ADW	$4,$30
	PHSW	$5
	CAL	TEXT		;(the letter: the next 2 bytes)
	PPSW	$4
	ADW	$4,$30
	ADW	$4,$30
	JR	PF1

; TRI: a solid triangle, 3 rows: its point at x $16 (= $18), y $17, then
; a row 3 wide and one 5 wide, below ($14 = 1, from TRI) or above ($14 =
; FF, from TRI0)
TRI:	LD	$14,$30
TRI0:	LD	$15,&H03
TRL:	LD	$19,$17
	CAL	BOX
	SB	$16,$30
	AD	$18,$30
	AD	$17,$14
	SB	$15,$30
	JR	NZ,TRL
	RTN

; FLAGTAB: the status row, N Z C V M S: the bit in STATB, the box's x
; (x 155-189, 6 apart), the letter (as TEXT)
FLAGTAB:DB	&H20,&H9B
	TEXT	"N"
	DB	&H10,&HA1
	TEXT	"Z"
	DB	&H80,&HA7
	TEXT	"C"
	DB	&H40,&HAD
	TEXT	"V"
	DB	&H02,&HB3
	TEXT	"M"
	DB	&H01,&HB9
	TEXT	"S"
	DB	0

; INVBOX: the black box behind a right-hand item at y $9: x 173-190,
; y $9 - 1 to $9 + 5; INVBX: from x $16 to $18 (both keep $8, $9, $14-$27)
INVBOX:	LD	$16,&HAD
	LD	$18,&HBE
INVBX:	LD	$17,$9
	SB	$17,$30
	LD	$19,$9
	AD	$19,&H05
	JP	BOX

; the modes in their order on the panel (and MODE's): DEC, HEX, BIN, OCT
MORDER:	DB	M_DEC,M_HEX,M_BIN,M_OCT
MTEXT:	DW	TDEC
	DW	THEX
	DW	TBIN
	DW	TOCT
;		 (0)  DEC  BIN  OCT  HEX: where each is in MORDER
MPOS:	DB	&H00,&H00,&H02,&H03,&H01
TDEC:	TEXT	"DEC"
TBIN:	TEXT	"BIN"
TOCT:	TEXT	"OCT"
THEX:	TEXT	"HEX"
TTWOS:	TEXT	"2'S"
WTEXT:	TEXT	"W8 "		;4 bytes each
	TEXT	"W16"
	TEXT	"W32"
	TEXT	"W64"
TCURSOR:TEXT	"_"
MDIV0:	TEXT	"DIVIDE BY 0"
MNOBIT:	TEXT	"NO SUCH BIT"

; DRAWED: the history and the entry, 5 lines at y = 1, 7, 13, 19, 25;
; a 64-bit BIN value takes 2 lines. SCROLL lines up from the bottom.
; With the ruler (RULER, in BIN) the top line is the ruler, and the
; window has WROWS = 4 lines under it.
DRAWED:	LD	$1,&H05		;WROWS: 5, or 4 under the ruler
	LDW	$2,MODE
	LD	$0,($2)
	SBC	$0,M_BIN
	JR	NZ,DE0
	LDW	$2,RULER
	LD	$0,($2)
	SB	$1,$0
DE0:	LDW	$2,WROWS
	ST	$1,($2)
	LD	$0,$30		;lines a history value takes
	LDW	$2,MODE
	LD	$1,($2)
	SBC	$1,M_BIN
	JR	NZ,DE1
	LDW	$2,NBYT
	LD	$1,($2)
	SBC	$1,&H08
	JR	NZ,DE1
	LD	$0,&H02
DE1:	LDW	$2,LPI
	ST	$0,($2)
	CAL	MKENTRY		;the entry's text: ELINES lines
	LDW	$2,HCOUNT	;T = HCOUNT x LPI + ELINES
	LD	$0,($2)
	LDW	$2,LPI
	LD	$1,($2)
	SBC	$1,$30
	JR	Z,DE2
	AD	$0,$0
DE2:	LDW	$2,ELINES
	LD	$1,($2)
	AD	$0,$1
	LDW	$2,TLINES
	ST	$0,($2)
	LD	$1,$0		;SCROLL at most T - WROWS
	LDW	$2,WROWS
	LD	$5,($2)
	SB	$1,$5
	JR	NC,DE3
	LD	$1,$31
DE3:	LDW	$2,SCROLL	;the lines scrolled: none unless the value picked
	LD	$4,($2)		;would be below the window: the lines under it,
	ANC	$4,$4		;(SCROLL - 1) x LPI + ELINES, + LPI - WROWS; at
	JR	Z,DE4		;most T - WROWS
	LDW	$2,LPI
	LD	$5,($2)
	SBC	$5,$30
	JR	Z,DE31
	AD	$4,$4		;SCROLL x LPI
DE31:	LDW	$2,ELINES
	LD	$5,($2)
	AD	$4,$5
	LDW	$2,WROWS
	LD	$5,($2)
	SB	$4,$5
	JR	NC,DE32
	LD	$4,$31
DE32:	SBC	$4,$1
	JR	C,DE4
	LD	$4,$1
DE4:	SB	$0,$4		;vis: the lines down to the window's bottom
	LDW	$2,VIS
	ST	$0,($2)
	LD	$1,$31		;skip: the lines above the window
	LDW	$2,WROWS	;row0: the window's first line used (5 - WROWS:
	LD	$6,($2)		;under the ruler)
	LD	$5,&H05
	SB	$5,$6
	SBC	$0,$6
	JR	C,DE5
	LD	$1,$0
	SB	$1,$6
	JR	DE6
DE5:	LD	$5,&H05
	SB	$5,$0
DE6:	LDW	$2,SKIP
	ST	$1,($2)
	LDW	$2,ROW0
	ST	$5,($2)
	CAL	EDQ		;the history as last drawn: only the entry again
	JP	Z,DEP
	LDW	$2,EDCLR
	LD	$0,($2)
	ANC	$0,$0
	JR	NZ,DE11
	CAL	CLREDIT
DE11:	CAL	RULERLN
	LDW	$2,GLINE
	ST	$31,($2)
	LDW	$2,HK
	ST	$31,($2)
DE7:	LDW	$2,HK		;each history value, the oldest first
	LD	$0,($2)
	LDW	$2,HCOUNT
	LD	$1,($2)
	SBC	$0,$1
	JR	Z,DE9
	CAL	HLINE
	LDW	$2,HK
	LD	$0,($2)
	AD	$0,$30
	ST	$0,($2)
	JR	DE7
DE9:	LDW	$2,HIL		;then the entry (never picked)
	ST	$31,($2)
	LDW	$2,ELINES
	LD	$0,($2)
	SBC	$0,$30
	JR	Z,DE10
	LDW	$4,EBUF1	;its top line
	LDW	$2,PENDOP
	LD	$0,($2)
	CAL	DRAWLN
	LDW	$4,EBUF2
	LD	$0,&H20
	JP	DRAWLN
DE10:	LDW	$4,EBUF2
	LDW	$2,PENDOP
	LD	$0,($2)
	JP	DRAWLN

; RULERLN: with the ruler on (WROWS 4), the top line: over each group of
; 4 binary digits the number of its lowest bit, right-aligned over the
; group's last digit (28 24 ... 4 0 for 32 digits a line; 64 bits: the
; same over both halves)
RULERLN:LDW	$2,WROWS
	LD	$0,($2)
	SBC	$0,&H05
	RTN	Z
	LDW	$2,NBITS	;$24: the digits a line, at most 32
	LD	$24,($2)
	SBC	$24,&H21
	JR	C,RU1
	LD	$24,&H20
RU1:	LD	$26,&H13	;$26: a group's last digit, x = 7 + 12
RU2:	SB	$24,&H04	;its lowest bit
	LDW	$14,BLINE
	LD	$0,$24
	CAL	DEC2
	ST	$31,($14)
	LD	$8,$26
	SBC	$24,&H0A
	JR	C,RU3
	SB	$8,&H04		;2 digits: one place to the left
RU3:	LD	$9,$30
	LDW	$4,BLINE
	CAL	TEXT
	AD	$26,&H12	;the next group: 18 dots on
	ANC	$24,$24
	JR	NZ,RU2
	RTN

; EDQ: Z if only the entry need be drawn again: the history shows as it
; did (MODE, TWOS, WIDX, NBYT, HNEXT, HCOUNT, SCROLL, ELINES as in EDSIG),
; not scrolled, and the edit area not cleared; EDSIG updated
EDQ:	PRE	ix,MODE
	LDM	$8,(ix+$31),4
	PRE	ix,HNEXT
	LDM	$12,(ix+$31),2
	LDW	$2,SCROLL
	LD	$14,($2)
	LDW	$2,ELINES
	LD	$15,($2)
	PRE	ix,EDSIG
	LDM	$16,(ix+$31),8
	STM	$8,(ix+$31),8
	XRM	$16,$8,8
	OR	$16,$17
	OR	$16,$18
	OR	$16,$19
	OR	$16,$20
	OR	$16,$21
	OR	$16,$22
	OR	$16,$23
	OR	$16,$14		;scrolled
	LDW	$2,EDCLR
	LD	$0,($2)
	OR	$16,$0
	RTN

; DEP: the entry only: its rows cleared (row 4 is band 3; row 3 is band
; 2's rows 3-7), then drawn
DEP:	PRE	ix,&H147C	;band 3, x 0-151
	XRM	$16,$16,8
	LD	$0,&H13
DP1:	STIM	$16,(ix+$31),8
	SB	$0,$30
	JR	NZ,DP1
	LDW	$2,ELINES
	LD	$0,($2)
	SBC	$0,$30
	JR	Z,DP3
	PRE	ix,&H13BC	;band 2, x 0-151: rows 0-2 kept
	LD	$8,&HE0
	LD	$9,$8
	LD	$10,$8
	LD	$11,$8
	LD	$12,$8
	LD	$13,$8
	LD	$14,$8
	LD	$15,$8
	LD	$1,&H13
DP2:	LDM	$16,(ix+$31),8
	ANM	$16,$8,8
	STIM	$16,(ix+$31),8
	SB	$1,$30
	JR	NZ,DP2
DP3:	LDW	$2,TLINES	;GLINE: the entry's first line
	LD	$0,($2)
	LDW	$2,ELINES
	LD	$1,($2)
	SB	$0,$1
	LDW	$2,GLINE
	ST	$0,($2)
	JP	DE9

; HLINE: history value HK as its line(s), if they are in the window
HLINE:	LDW	$2,GLINE	;all of it above the window: skip it
	LD	$0,($2)
	LDW	$2,LPI
	LD	$1,($2)
	AD	$0,$1
	LDW	$2,SKIP
	LD	$1,($2)
	SBC	$1,$0
	JR	C,HL1
	LDW	$2,GLINE
	ST	$0,($2)
	RTN
HL1:	LDW	$2,SCROLL	;HIL: this is the value picked
	LD	$1,($2)
	LD	$0,$31
	ANC	$1,$1
	JR	Z,HL3
	LDW	$2,HCOUNT
	LD	$0,($2)
	SB	$0,$1
	LDW	$2,HK
	LD	$1,($2)
	SBC	$0,$1
	LD	$0,$31
	JR	NZ,HL3
	LD	$0,$30
HL3:	LDW	$2,HIL
	ST	$0,($2)
	LDW	$2,HK
	LD	$0,($2)
	CAL	HGET
	LDW	$2,HOP
	ST	$0,($2)
	LD	$0,$30		;padded
	CAL	FMT
	LDW	$2,LPI
	LD	$0,($2)
	SBC	$0,$30
	JR	Z,HL2
	LD	$8,$31		;BIN, 64 bits: 0-31, then 32-63
	LD	$9,&H20
	LDW	$14,LINEBUF
	CAL	EMIT
	LD	$0,$31
	ST	$0,($14)
	LDW	$4,LINEBUF
	LDW	$2,HOP
	LD	$0,($2)
	CAL	DRAWLN
	LD	$8,&H20
	LD	$9,&H40
	LDW	$14,LINEBUF
	CAL	EMIT
	LD	$0,$31
	ST	$0,($14)
	LDW	$4,LINEBUF
	LD	$0,&H20
	JP	DRAWLN
HL2:	CAL	NUMTEXT		;one line: the number (with its sign) at LINEBUF
	LDW	$4,LINEBUF
	LDW	$2,HOP
	LD	$0,($2)
	JP	DRAWLN

; NUMTEXT: the whole number FMT made, as text at LINEBUF (a minus first
; if NEGF), 0 at the end; $14,$15 at that 0
NUMTEXT:LDW	$14,LINEBUF
	LDW	$2,NEGF
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,NT1
	LD	$0,&H2D
	ST	$0,($14)
	ADW	$14,$30
NT1:	LD	$8,$31
	LDW	$2,DIGN
	LD	$9,($2)
	CAL	EMIT
	ST	$31,($14)
	RTN

; MKENTRY: the bottom line(s): the number being typed and the cursor, or
; just the cursor, or the message. EBUF2 is the bottom line, EBUF1 the
; one above it when a BIN number takes two (ELINES = 2).
MKENTRY:LDW	$2,ELINES
	ST	$30,($2)
	LDW	$2,ERRMSG
	LDW	$4,($2)
	ANC	$4,$4
	JR	NZ,ME1
	ANC	$5,$5
	JR	Z,ME2
ME1:	LDW	$14,EBUF2	;the message
ME0:	LD	$0,($4)
	ST	$0,($14)
	ADW	$4,$30
	ADW	$14,$30
	ANC	$0,$0
	JR	NZ,ME0
	RTN
ME2:	LDW	$14,EBUF2
	LDW	$2,ENTERING
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,ME9
	LDW	$2,VT
	LDW	$4,EV
	CAL	COPY8
	LD	$0,$31		;not padded
	CAL	FMT
	LDW	$2,MODE
	LD	$0,($2)
	SBC	$0,M_BIN
	JR	NZ,ME5
	LDW	$2,DIGN
	LD	$9,($2)
	SBC	$9,&H21
	JR	C,ME5
	LDW	$2,ELINES	;over 32 binary digits: the top ones above
	LD	$0,&H02
	ST	$0,($2)
	LD	$8,$31
	SB	$9,&H20
	LDW	$14,EBUF1
	CAL	EMIT
	ST	$31,($14)
	LD	$8,$9
	LDW	$2,DIGN
	LD	$9,($2)
	LDW	$14,EBUF2
	CAL	EMIT
	JR	ME9
ME5:	CAL	NUMTEXT
	LDW	$4,LINEBUF	;to EBUF2
	LDW	$14,EBUF2
ME6:	LD	$0,($4)
	ANC	$0,$0
	JR	Z,ME9
	ST	$0,($14)
	ADW	$4,$30
	ADW	$14,$30
	JR	ME6
ME9:	LD	$0,&H5F		;the cursor
	ST	$0,($14)
	ADW	$14,$30
	ST	$31,($14)
	RTN

; DRAWLN: the next line (GLINE), if it is in the window: operator $0 at
; x = 0 (none if 0), the text at $4,$5 from x = 8 (DEC: right-aligned,
; the digits ending where the cursor's place starts, x 147)
DRAWLN:	LD	$20,$0
	LDW	$24,$4
	LDW	$2,GLINE
	LD	$0,($2)
	AD	$0,$30
	ST	$0,($2)
	SB	$0,$30		;this line's number
	LDW	$2,VIS
	LD	$1,($2)
	SBC	$0,$1
	RTN	NC
	LDW	$2,SKIP
	LD	$1,($2)
	SB	$0,$1
	RTN	C
	LDW	$2,ROW0		;row = ROW0 + line - SKIP; y = 1 + 6 x row
	LD	$1,($2)
	AD	$0,$1
	LD	$9,$0
	AD	$9,$0
	AD	$9,$9
	AD	$9,$0
	AD	$9,$0
	AD	$9,$30
	LDW	$2,LINEY
	ST	$9,($2)
	LDW	$2,HIL		;the value picked: on a black bar, x 0-150
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,DL5
	LD	$16,$31
	LD	$17,$9
	SB	$17,$30
	LD	$18,&H96
	LD	$19,$9
	AD	$19,&H05
	CAL	BOX
DL5:	ANC	$20,$20
	JR	Z,DL1
	LDW	$2,OPBUF
	ST	$20,($2)
	LDW	$4,OPBUF
	LD	$8,$31
	CAL	TEXT
DL1:	LD	$8,&H07		;x = 7: 32 binary digits and the cursor end at 151
	LDW	$2,MODE
	LD	$0,($2)
	SBC	$0,M_DEC
	JR	NZ,DLB
	LD	$8,&H23		;DEC: right-aligned, the cursor's place last
	LDW	$2,$24		;(ending at x 151): x = 7 + 4 x (35 - the
DL2:	LD	$0,($2)		;length without the cursor)
	ANC	$0,$0
	JR	Z,DL4
	SBC	$0,&H5F
	JR	Z,DL21
	SB	$8,$30
DL21:	ADW	$2,$30
	JR	DL2
DL4:	BIU	$8
	BIU	$8
	AD	$8,&H07
	JR	DL3
DLB:	SBC	$0,M_BIN	;BIN under the ruler: right-aligned, so the digits
	JR	NZ,DL3		;sit under it as a full word's do: x = 7 + the
	LDW	$2,WROWS	;word's width (n = 8, 16 or 32 digits: 4n + n/2
	LD	$0,($2)		;- 2) - the text's (4 a character, 2 a gap; not
	SBC	$0,&H05		;the cursor); from x 7 if it is wider
	JR	Z,DL3
	LDW	$2,NBITS
	LD	$0,($2)
	SBC	$0,&H21
	JR	C,DLB1
	LD	$0,&H20
DLB1:	LD	$8,$0
	BIU	$8
	BIU	$8
	BID	$0
	AD	$8,$0
	AD	$8,&H05
	LDW	$2,$24
DLB2:	LD	$0,($2)
	ADW	$2,$30
	ANC	$0,$0
	JR	Z,DL3
	SBC	$0,&H5F
	JR	Z,DLB2
	LD	$1,&H04
	SBC	$0,&H09
	JR	NZ,DLB3
	LD	$1,&H02
DLB3:	SB	$8,$1
	SBC	$8,&H07
	JR	NC,DLB2
	LD	$8,&H07
DL3:	LDW	$2,LINEY
	LD	$9,($2)
	LDW	$4,$24
	JP	TEXT

; DRAWHELP: the help list in a window with a scroll bar
; DRAWBANNER: a frame, and two lines in double-height letters, the EXP
; key as a key cap
DRAWBANNER:LDW	$12,BFRAME
DN1:	LD	$16,($12)	;the frame (x0, y0, x1, y1; 255 ends)
	SBC	$16,&HFF
	JR	Z,DN2
	ADW	$12,$30
	LD	$17,($12)
	ADW	$12,$30
	LD	$18,($12)
	ADW	$12,$30
	LD	$19,($12)
	ADW	$12,$30
	PHSW	$13
	CAL	BOX
	PPSW	$12
	JR	DN1
DN2:	LD	$8,&H35		;x 53, y 3
	LD	$9,&H03
	LDW	$4,BANNER1
	CAL	TEXT2
	LD	$8,&H3C		;x 60, y 18
	LD	$9,&H12
	LDW	$4,BANNER2
	JP	TEXT2
BFRAME:	DB	&H00,&H00,&HBE,&H00
	DB	&H00,&H1F,&HBE,&H1F
	DB	&H00,&H00,&H00,&H1F
	DB	&HBE,&H00,&HBE,&H1F
	DB	&HFF
BANNER1:TEXT	"MADE BY PAUL & CLAUDE"
BANNER2:TEXT	"PRESS \ FOR HELP"

; TEXT2: the string at $4,$5 at x $8, y $9 in the 3x5 font, each dot 1
; wide and 2 high; \ is the EXP key, a key cap 10 wide from y - 2 to y + 10
TEXT2:	LDW	$24,$4
T21:	LD	$0,($24)
	ANC	$0,$0
	RTN	Z
	ADW	$24,$30
	LDW	$20,KEYCAP	;\: the EXP key, 11 wide
	LD	$14,&H0B
	SBC	$0,&H5C
	JR	Z,T2K
	LDW	$20,AMPER	;&: drawn bigger, 6 wide
	LD	$14,&H06
	SBC	$0,&H26
	JR	Z,T2K
	SB	$0,&H20		;FONT + 3 x (character - 32)
	LD	$1,$31
	LDW	$20,$0
	ADW	$20,$0
	ADW	$20,$0
	LDW	$2,FONT
	ADW	$20,$2
	LD	$14,&H03	;3 columns
T22:	LD	$15,($20)	;its dots, the top row in bit 4
	ADW	$20,$30
	LD	$22,$9
	LD	$23,&H05
T23:	ANC	$15,&H10
	JR	Z,T24
	LD	$16,$8
	LD	$18,$8
	LD	$17,$22
	LD	$19,$22
	AD	$19,$30
	CAL	BOX
T24:	BIU	$15
	AD	$22,&H02
	SB	$23,$30
	JR	NZ,T23
	AD	$8,$30
	SB	$14,$30
	JR	NZ,T22
	AD	$8,$30		;the gap
	JR	T21
T2K:				;its boxes ($20), from x, y - 2
T2K1:	LD	$16,($20)
	SBC	$16,&HFF
	JR	Z,T2K2
	ADW	$20,$30
	LD	$17,($20)
	ADW	$20,$30
	LD	$18,($20)
	ADW	$20,$30
	LD	$19,($20)
	ADW	$20,$30
	AD	$16,$8
	AD	$18,$8
	AD	$17,$9
	AD	$19,$9
	SB	$17,&H02
	SB	$19,&H02
	CAL	BOX
	JR	T2K1
T2K2:	AD	$8,$14
	JR	T21
; KEYCAP: the EXP key as on the keyboard: a black cap, 10 x 13, the corners
; rounded, around a white E with a double stroke (6 x 9), as boxes (one per
; run of black down a column)
KEYCAP:	DB	&H00,&H01,&H00,&H0B
	DB	&H01,&H00,&H01,&H0C
	DB	&H02,&H00,&H02,&H01
	DB	&H02,&H0B,&H02,&H0C
	DB	&H03,&H00,&H03,&H01
	DB	&H03,&H03,&H03,&H05
	DB	&H03,&H07,&H03,&H09
	DB	&H03,&H0B,&H03,&H0C
	DB	&H04,&H00,&H04,&H01
	DB	&H04,&H0B,&H04,&H0C
	DB	&H05,&H00,&H05,&H01
	DB	&H05,&H03,&H05,&H05
	DB	&H05,&H07,&H05,&H09
	DB	&H05,&H0B,&H05,&H0C
	DB	&H06,&H00,&H06,&H01
	DB	&H06,&H03,&H06,&H05
	DB	&H06,&H07,&H06,&H09
	DB	&H06,&H0B,&H06,&H0C
	DB	&H07,&H00,&H07,&H01
	DB	&H07,&H03,&H07,&H05
	DB	&H07,&H07,&H07,&H09
	DB	&H07,&H0B,&H07,&H0C
	DB	&H08,&H00,&H08,&H0C
	DB	&H09,&H01,&H09,&H0B
	DB	&HFF

; AMPER: a 5 x 10 ampersand, as boxes (one per run of dots down a column)
AMPER:	DB	&H00,&H03,&H00,&H05
	DB	&H00,&H07,&H00,&H0A
	DB	&H01,&H02,&H01,&H02
	DB	&H01,&H06,&H01,&H06
	DB	&H01,&H0B,&H01,&H0B
	DB	&H02,&H02,&H02,&H02
	DB	&H02,&H05,&H02,&H05
	DB	&H02,&H07,&H02,&H07
	DB	&H02,&H0B,&H02,&H0B
	DB	&H03,&H03,&H03,&H04
	DB	&H03,&H08,&H03,&H0A
	DB	&H04,&H07,&H04,&H07
	DB	&H04,&H0A,&H04,&H0B
	DB	&HFF

; DRAWBASES: BVAL in all bases, labels on a black bar down the left:
; HEX (and the count of 1 bits, the leading and trailing zeros), DEC
; unsigned (and signed, if the top bit is set), OCT, BIN (2 lines at 64)
DRAWBASES:LDW	$2,MODE		;MODE and TWOS, kept
	LDW	$0,($2)
	LDW	$2,SAVEMT
	STW	$0,($2)
	LD	$16,$31		;the bar, x 0-13
	LD	$17,$31
	LD	$18,&H0D
	LD	$19,&H1F
	CAL	BOX
	LDW	$12,BLABEL
	LD	$9,$30
DB1:	LDW	$4,($12)
	LD	$0,$4
	OR	$0,$5
	JR	Z,DB2
	LD	$8,$30
	PHSW	$13
	CAL	TEXT
	PPSW	$12
	ADW	$12,$30
	ADW	$12,$30
	AD	$9,&H06
	JR	DB1
DB2:	LDW	$2,TWOS		;the numbers unsigned
	ST	$31,($2)
	LD	$0,M_HEX	;HEX, padded
	LD	$1,$30
	CAL	BFMT
	LD	$9,$30
	CAL	BTEXT
	LD	$0,M_DEC	;DEC
	LD	$1,$31
	CAL	BFMT
	LDW	$14,BLINE
	LDW	$4,LINEBUF
	CAL	CPYS
	LDW	$2,BVAL
	CAL	SGN
	ANC	$0,$0
	JR	Z,DB3
	LDW	$4,TEQ		;" = " and the number signed
	CAL	CPYS
	LDW	$2,BPTR
	STW	$14,($2)
	LDW	$2,TWOS
	ST	$30,($2)
	LD	$0,M_DEC
	LD	$1,$31
	CAL	BFMT
	LDW	$2,BPTR
	LDW	$14,($2)
	LDW	$4,LINEBUF
	CAL	CPYS
	LDW	$2,TWOS
	ST	$31,($2)
DB3:	LD	$8,&H11
	LD	$9,&H07
	LDW	$4,BLINE
	CAL	TEXT
	LD	$0,M_OCT	;OCT, padded
	LD	$1,$30
	CAL	BFMT
	LD	$9,&H0D
	CAL	BTEXT
	LDW	$2,MODE		;BIN, padded
	LD	$0,M_BIN
	ST	$0,($2)
	LD	$0,$30
	CAL	FMT
	LDW	$2,NBYT
	LD	$0,($2)
	SBC	$0,&H08
	JR	Z,DB4
	CAL	NUMTEXT
	LD	$9,&H13
	CAL	BTEXT
	JR	DB5
DB4:	LD	$8,$31		;64 bits: 63-32, then 31-0
	LD	$9,&H20
	LDW	$14,LINEBUF
	CAL	EMIT
	ST	$31,($14)
	LD	$9,&H13
	CAL	BTEXT
	LD	$8,&H20
	LD	$9,&H40
	LDW	$14,LINEBUF
	CAL	EMIT
	ST	$31,($14)
	LD	$9,&H19
	CAL	BTEXT
DB5:	LD	$20,$31		;the 1 bits: $20 how many, $21 the highest,
	LD	$21,&HFF	;$22 the lowest (FF: none), $23 the bit
	LD	$22,&HFF
	LD	$23,$31
	LDW	$2,BVAL
	LD	$5,&H08
BC1:	LD	$0,($2)
	LD	$4,&H08
BC2:	ANC	$0,$30
	JR	Z,BC3
	AD	$20,$30
	LD	$21,$23
	SBC	$22,&HFF
	JR	NZ,BC3
	LD	$22,$23
BC3:	BID	$0
	AD	$23,$30
	SB	$4,$30
	JR	NZ,BC2
	ADW	$2,$30
	SB	$5,$30
	JR	NZ,BC1
	LDW	$2,NBITS	;CLZ: the zeros above the highest 1 (the
	LD	$0,($2)	;word size - 1 - it); CTZ: below the lowest
	SBC	$21,&HFF	;(it); for 0 both the word size
	JR	NZ,BC4
	LD	$21,$0
	LD	$22,$0
	JR	BC5
BC4:	SB	$0,$30
	SB	$0,$21
	LD	$21,$0
BC5:	LDW	$14,BLINE	;"ONES n CLZ n CTZ n" on the HEX line
	LDW	$4,TONES
	CAL	CPYS
	LD	$0,$20
	CAL	DEC2
	LDW	$4,TCLZ
	CAL	CPYS
	LD	$0,$21
	CAL	DEC2
	LDW	$4,TCTZ
	CAL	CPYS
	LD	$0,$22
	CAL	DEC2
	ST	$31,($14)
	LD	$8,&H60		;x = 96
	LD	$9,$30
	LDW	$4,BLINE
	CAL	TEXT
	LDW	$2,SAVEMT	;MODE and TWOS back
	LDW	$0,($2)
	LDW	$2,MODE
	STW	$0,($2)
	RTN

; BFMT: VT <- BVAL, as text at LINEBUF in mode $0 (padded if $1)
BFMT:	LDW	$2,MODE
	ST	$0,($2)
	LD	$0,$1
	LDW	$2,VT
	LDW	$4,BVAL
	PHSW	$1
	CAL	COPY8
	PPSW	$0
	CAL	FMT
	JP	NUMTEXT

; BTEXT: LINEBUF at x 17, y $9
BTEXT:	LD	$8,&H11
	LDW	$4,LINEBUF
	JP	TEXT

; CPYS: the string at $4,$5 copied to $14,$15, which is left at its 0
CPYS:	LD	$0,($4)
	ST	$0,($14)
	ANC	$0,$0
	RTN	Z
	ADW	$4,$30
	ADW	$14,$30
	JR	CPYS

; DEC2: $0 (0-99) in decimal at $14,$15, which moves on
DEC2:	LD	$1,$31		;the tens
D22:	SBC	$0,&H0A
	JR	C,D23
	SB	$0,&H0A
	AD	$1,$30
	JR	D22
D23:	ANC	$1,$1
	JR	Z,D25
	AD	$1,&H30
	ST	$1,($14)
	ADW	$14,$30
D25:	AD	$0,&H30
	ST	$0,($14)
	ADW	$14,$30
	RTN

; DRAWASC: BVAL's bytes, the top one first, each in hex with its
; character under it (. for those outside &H20-&H7E); the labels on a
; black bar down the left, as CALC has them
DRAWASC:LD	$16,$31		;the bar, x 0-13
	LD	$17,$31
	LD	$18,&H0D
	LD	$19,&H1F
	CAL	BOX
	LD	$8,$30
	LD	$9,$30
	LDW	$4,THEX
	CAL	TEXT
	LD	$8,$30
	LD	$9,&H07
	LDW	$4,TASC
	CAL	TEXT
	LDW	$2,NBYT		;$24: the bytes still to show
	LD	$24,($2)
	LD	$8,&H11		;x = 17, 12 dots a byte
DA5:	ANC	$24,$24
	RTN	Z
	SB	$24,$30
	LDW	$2,BVAL
	LD	$0,$24
	LD	$1,$31
	ADW	$2,$0
	LD	$25,($2)	;the byte
	LDW	$14,BLINE	;in hex, on the top line
	LD	$0,$25
	BID	$0
	BID	$0
	BID	$0
	BID	$0
	CAL	HEXCH
	ST	$0,($14)
	ADW	$14,$30
	LD	$0,$25
	AN	$0,&H0F
	CAL	HEXCH
	ST	$0,($14)
	ADW	$14,$30
	ST	$31,($14)
	LD	$9,$30
	LDW	$4,BLINE
	CAL	TEXT
	LD	$0,$25		;its character, under the middle of the two
	SBC	$0,&H20
	JR	C,DA6
	SBC	$0,&H7F
	JR	C,DA7
DA6:	LD	$0,&H2E
DA7:	LDW	$14,BLINE
	ST	$0,($14)
	ADW	$14,$30
	ST	$31,($14)
	AD	$8,&H02
	LD	$9,&H07
	LDW	$4,BLINE
	CAL	TEXT
	AD	$8,&H0A
	JR	DA5

BLABEL:	DW	THEX
	DW	TDEC
	DW	TOCT
	DW	TBIN
	DW	0
TEQ:	TEXT	" = "
TONES:	TEXT	"ONES "
TCLZ:	TEXT	"  CLZ "
TCTZ:	TEXT	"  CTZ "
TASC:	TEXT	"ASC"

DRAWHELP:LDW	$2,HFRAME	;the lines (x0, y0, x1, y1; 255 ends)
DH1:	LD	$16,($2)
	SBC	$16,&HFF
	JR	Z,DH2
	ADW	$2,$30
	LD	$17,($2)
	ADW	$2,$30
	LD	$18,($2)
	ADW	$2,$30
	LD	$19,($2)
	ADW	$2,$30
	PHSW	$3
	CAL	BOX
	PPSW	$2
	JR	DH1
DH2:	LDW	$2,HELPTOP	;the thumb: rows from THUMB
	LD	$0,($2)
	AD	$0,$0
	LD	$1,$31
	LDW	$2,THUMB
	ADW	$2,$0
	LD	$17,($2)
	ADW	$2,$30
	LD	$19,($2)
	LD	$16,&HB9
	LD	$18,&HBB
	CAL	BOX
	LD	$23,$31		;4 text lines
DH3:	LDW	$2,HELPTOP
	LD	$0,($2)
	AD	$0,$23
	AD	$0,$0
	LD	$1,$31
	LDW	$2,HELPTAB
	ADW	$2,$0
	LDW	$4,($2)
	LD	$0,$23		;y = 3 + 7 x line
	LD	$9,$0
	BIU	$9
	BIU	$9
	BIU	$9
	SB	$9,$0
	AD	$9,&H03
	LD	$8,&H04
	PHS	$23
	CAL	TEXT
	PPS	$23
	AD	$23,$30
	SBC	$23,&H04
	JR	NZ,DH3
	RTN

; the window, the bar and its arrows (x0, y0, x1, y1)
HFRAME:	DB	&H00,&H00,&HBE,&H00	;the border
	DB	&H00,&H1F,&HBE,&H1F
	DB	&H00,&H00,&H00,&H1F
	DB	&HBE,&H00,&HBE,&H1F
	DB	&HB6,&H00,&HB6,&H1F	;the bar's left side, x = 182
	DB	&HBA,&H02,&HBA,&H02	;the up arrow
	DB	&HB9,&H03,&HBB,&H03
	DB	&HB8,&H04,&HBC,&H04
	DB	&HB8,&H1B,&HBC,&H1B	;the down arrow
	DB	&HB9,&H1C,&HBB,&H1C
	DB	&HBA,&H1D,&HBA,&H1D
	DB	&HB8,&H07,&HBC,&H07	;the track
	DB	&HB8,&H18,&HBC,&H18
	DB	&HB8,&H07,&HB8,&H18
	DB	&HBC,&H07,&HBC,&H18
	DB	&HFF

; BOX: the dots x $16-$18, y $17-$19 set: a byte mask ORed into each
; column of each band the box covers (keeps $8, $9, $14-$27)
BOX:	LDW	$4,LEDTP	;the band's first column
	LD	$10,$31		;the band's top row
BB1:	LD	$0,$17		;lo = max(y0, top)
	SBC	$0,$10
	JR	NC,BB2
	LD	$0,$10
BB2:	LD	$1,$10		;hi = min(y1, top + 7)
	AD	$1,&H07
	SBC	$1,$19
	JR	C,BB3
	LD	$1,$19
BB3:	SBC	$1,$0		;nothing in this band
	JR	C,BB9
	SB	$0,$10
	SB	$1,$10
	LD	$6,$0		;mask = TOPM(lo) and BOTM(hi)
	LD	$7,$31
	LDW	$2,TOPM
	ADW	$2,$6
	LD	$11,($2)
	LD	$6,$1
	LDW	$2,BOTM
	ADW	$2,$6
	LD	$12,($2)
	AN	$11,$12
	LD	$6,$16		;from x0
	LDW	$2,$4
	ADW	$2,$6
	LD	$13,$18		;x1 - x0 + 1 columns
	SB	$13,$16
	AD	$13,$30
BB4:	LD	$0,($2)
	OR	$0,$11
	ST	$0,($2)
	ADW	$2,$30
	SB	$13,$30
	JR	NZ,BB4
BB9:	LDW	$2,&H00C0	;the next band
	ADW	$4,$2
	AD	$10,&H08
	SBC	$10,&H20
	JR	C,BB1
	RTN
TOPM:	DB	&HFF,&H7F,&H3F,&H1F,&H0F,&H07,&H03,&H01	;rows r-7 of a band
BOTM:	DB	&H80,&HC0,&HE0,&HF0,&HF8,&HFC,&HFE,&HFF	;rows 0-r

; DOTADR: $6,$7 <- LEDTP + 192 x (y $9 / 8) + x $8
DOTADR:	LD	$0,$9
	BID	$0
	BID	$0
	BID	$0
	LDW	$6,LEDTP
	LDW	$2,&H00C0
DA1:	ANC	$0,$0
	JR	Z,DA2
	ADW	$6,$2
	SB	$0,$30
	JR	DA1
DA2:	LD	$2,$8
	LD	$3,$31
	ADW	$6,$2
	RTN

; TEXT: the string at $4,$5 (0 ends; 9 is a 2-dot gap) at x $8, y $9 in
; the 3x5 font, XORed in (white on a black box)
TEXT:	CAL	DOTADR
	LD	$18,$9		;r = y mod 8: SHT + 64 r, DGT + 96 r
	AN	$18,&H07
	LD	$19,$31
	DIUW	$18
	BIUW	$18
	LDW	$20,$18		;32 r
	BIUW	$18		;64 r
	LDW	$16,$18
	ADW	$16,$20
	LDW	$2,DGT
	ADW	$16,$2
	LDW	$2,SHT
	ADW	$18,$2
	LD	$22,&HC0	;the next band: + 192
TX1:	LD	$0,($4)
	ADW	$4,$30
	ANC	$0,$0
	RTN	Z
	SBC	$0,&H09
	JR	NZ,TX2
	ADW	$6,$30
	ADW	$6,$30
	JR	TX1
TX2:	SBC	$0,&H30	;0-9, A-F: whole, from DGT
	JR	C,TX3
	SBC	$0,&H3A
	JR	C,TX4
	SBC	$0,&H41
	JR	C,TX3
	SBC	$0,&H47
	JR	NC,TX3
	SB	$0,&H07
TX4:	SB	$0,&H30		;DGT + 96 r + 6 x digit
	LD	$1,$0
	AD	$0,$0
	AD	$1,$0
	AD	$1,$1
	LD	$0,$1
	LD	$1,$31
	LDW	$2,$16
	ADW	$2,$0
	PRE	iz,$2
	LDM	$10,(iz+$31),6	;this band's 3 columns, then the next band's
	PRE	ix,$6
	LDM	$0,(ix+$31),3
	XRM	$0,$10,3
	STM	$0,(ix+$31),3
	LDM	$0,(ix+$22),3
	XRM	$0,$13,3
	STM	$0,(ix+$22),3
	LD	$2,&H04
	LD	$3,$31
	ADW	$6,$2
	JR	TX1
TX3:	SB	$0,&H20		;FONT + 3 x (character - 32)
	LD	$1,$31
	LDW	$2,$0
	ADW	$2,$0
	ADW	$2,$0
	LDW	$14,FONT
	ADW	$14,$2
	CAL	COLUMN
	CAL	COLUMN
	CAL	COLUMN
	ADW	$6,$30		;the gap
	JR	TX1

; COLUMN: the font column at $14,$15 (bits 4-0: top to bottom) XORed in
; at $6,$7, from SHT ($18,$19): this band's part, then the next band's
COLUMN:	LD	$0,($14)
	ADW	$14,$30
	AD	$0,$0
	LD	$1,$31
	LDW	$2,$18
	ADW	$2,$0
	LDW	$10,($2)	;$11 this band, $10 the next
	PRE	ix,$6
	LD	$0,(ix+$22)
	XR	$0,$10
	ST	$0,(ix+$22)
	LD	$0,(ix+$31)
	XR	$0,$11
	ST	$0,(ix+$31)
	ADW	$6,$30
	RTN

;---------------------------------------------------------------
; The keyboard (as Snowball's VM.S)
;---------------------------------------------------------------
; WAITKEY: the next key pressed ($0), with a repeat for held keys
WAITKEY:CAL	SCANKEY
	LD	$10,$0
	LD	$8,&H40		;a short wait, then the same key again
WK0:	SB	$8,$30
	JR	NZ,WK0
	CAL	SCANKEY
	SBC	$0,$10
	JR	NZ,WAITKEY
	LDW	$2,KLAST
	LD	$5,($2)		;(not $3: that is the pointer's high byte)
	SBC	$10,$5
	JR	Z,WK2
	ST	$10,($2)	;a new key (or none)
	LDW	$4,KCNT
	XRW	$6,$6
	STW	$6,($4)
	ANC	$10,$10
	JR	Z,WAITKEY
	LD	$0,$10
	RTN
WK2:	ANC	$10,$10		;held: repeat after a while
	JR	Z,WAITKEY
	LDW	$4,KCNT
	LDW	$6,($4)
	ADW	$6,$30
	STW	$6,($4)
	LDW	$8,&H00A0	;the first repeat
	SBCW	$6,$8
	JR	C,WAITKEY
	LDW	$8,&H0090	;then every few scans
	STW	$8,($4)
	LD	$0,$10
	RTN

; SCANKEY: $0 = the code of the first key held, 0 if none. KEYTAB: for
; each key line, the line and its number of keys, then for each key its
; bits in KY (low, high) and its code; 0 ends. A line with nothing held is
; skipped whole.
SCANKEY:LDW	$4,KEYTAB
SK1:	LD	$2,($4)		;the key line
	ANC	$2,$2
	JR	Z,SK9
	ADW	$4,$30
	LD	$7,($4)		;its keys
	ADW	$4,$30
	PST	ia,$2
	GRE	ky,$8
	LD	$0,$8
	AN	$0,@KYLO@	;the bits that are keys
	LD	$1,$9
	AN	$1,@KYHI@
	OR	$0,$1
	JR	NZ,SK3
	LD	$0,$7		;none held: skip 3 x keys
	AD	$0,$7
	AD	$0,$7
	LD	$1,$31
	ADW	$4,$0
	JR	SK1
SK3:	LD	$2,($4)
	ADW	$4,$30
	LD	$3,($4)
	ADW	$4,$30
	LD	$0,$8
	AN	$0,$2
	LD	$1,$9
	AN	$1,$3
	OR	$0,$1
	JR	NZ,SK2
	ADW	$4,$30
	SB	$7,$30
	JR	NZ,SK3
	JR	SK1
SK2:	LD	$0,($4)
	RTN
SK9:	LD	$0,$31
	RTN

;---------------------------------------------------------------
; For the tests (test.ts): the operations called directly
;---------------------------------------------------------------
TAPPLY:	LDW	$2,NEWOP	;ACC = ACC (NEWOP) VB
	LD	$0,($2)
	CAL	APPLY
TDONE1:	NOP
TUNARY:	LDW	$2,OA		;VA = (NEWOP) VA, and the flags
	LDW	$4,VA
	CAL	COPY8
	LDW	$2,NEWOP
	LD	$10,($2)
	LDW	$2,FOP
	ST	$10,($2)
	LDW	$2,UOPTAB
	CAL	DISPATCH
	LDW	$2,VA
	CAL	MASK
	CAL	SETF
TDONE2:	NOP
TFMT:	LDW	$2,PADF		;VT as text at LINEBUF
	LD	$0,($2)
	CAL	FMT
	CAL	NUMTEXT
TDONE3:	NOP
TSETW:	CAL	SETW
TDONE4:	NOP

;---------------------------------------------------------------
; Tables (build.ts)
;---------------------------------------------------------------
@KEYTAB@

@FONT@
@SHT@
@DGT@

@HELP@

@THUMB@

ONE:	DB	&H01,&H00,&H00,&H00,&H00,&H00,&H00,&H00

;---------------------------------------------------------------
; The state: kept between runs (the package's last part)
;---------------------------------------------------------------
STATE:	DB	&H50,&H43,&H41,&H4C,&H43,&H04	;"PCALC", version 4
MODE:	DB	M_HEX
TWOS:	DB	0
WIDX:	DB	3		;64 bits
NBYT:	DB	8
NBITS:	DB	&H40
CARRY:	DB	0
FLAGS:	DB	0		;Z N V (SETF)
ENTERING:DB	0
PENDOP:	DB	0
LASTOP:	DB	0
HNEXT:	DB	0
HCOUNT:	DB	0
HELPTOP:DB	0
RULER:	DB	0		;the bit ruler on (P, in BIN)
ACC:	DS	8
EV:	DS	8
LASTB:	DS	8
MEM:	DS	8		;the memory (M+, MR)
HIST:	DS	200		;20 x (operator, word size, 8 bytes)

; for this run only
SAVEIE:	DB	0
SHIFTK:	DB	0
MPSUB:	DB	0		;M+ takes away (S M+)
HIL:	DB	0		;the line being drawn is the value picked
STATB:	DB	0		;the status row's flags (STATUS)
HELPF:	DB	0		;Help is showing
BANNERF:DB	0		;the banner is showing (until the first key)
BASESF:	DB	0		;1: CALC, the number in all bases; 2: MEMO, its bytes
WROWS:	DB	5		;the history's window: 5 lines, 4 under the ruler
SAVEMT:	DB	0,0		;MODE and TWOS while it is drawn
BPTR:	DB	0,0
FOP:	DB	0		;the operation, for the flags
BVAL:	DS	8		;the number it shows
OA:	DS	8		;the operands, for the flags
OB:	DS	8
BLINE:	DS	48
PSIG:	DB	0,0,0,0,0,0,0	;what the panel shows (MODE to CARRY, SHIFTK)
EDSIG:	DB	0,0,0,0,0,0,0,0	;what the history shows (EDQ)
EDCLR:	DB	0		;the edit area is clear
TLINES:	DB	0		;lines in all: the history's and the entry's
SCROLL:	DB	0
ERRMSG:	DW	0
KLAST:	DB	0
KCNT:	DW	0
NEWOP:	DB	0
DIGIT:	DB	0
USRC:	DW	0
NEGQ:	DB	0
NEGR:	DB	0
PADF:	DB	0
NEGF:	DB	0
DIGN:	DB	0
DIGP:	DW	0
LPI:	DB	0
ELINES:	DB	0
VIS:	DB	0
SKIP:	DB	0
ROW0:	DB	0
GLINE:	DB	0
HK:	DB	0
HOP:	DB	0
LINEY:	DB	0
OPBUF:	DB	0,0
VA:	DS	7
VA7:	DS	1
VAZ:	DS	8		;(always 0: VA's 16-byte extension)
VB:	DS	7
VB7:	DS	1
VT:	DS	7
VT7:	DS	1
P:	DS	8
PH:	DS	8
DQ:	DS	8
DQH:	DS	8
K16:	DS	8
K16H:	DS	8
BCDB:	DS	8
BCDB8:	DS	2
DIGBUF:	DS	64
DIGEND:	DS	1
LINEBUF:DS	64
EBUF1:	DS	48
EBUF2:	DS	64
