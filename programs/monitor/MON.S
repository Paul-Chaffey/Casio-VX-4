;---------------------------------------------------------------
; MON.S - VX-4 monitor, driven from the PC over COM0 at 9600 baud
; (HD61700), lives at &HF800-&HFFFF above a lowered RAMTOP.
;
; Started by the P9 launcher (MON.BAS) after it has opened COM0 with
; BASIC's OPEN, via MODE110(&HF800). See DESIGN.md.
;
; Packets (PC -> calculator, then one reply back):
;   request: A5 cmd    len_lo len_hi payload ck_a ck_b
;   reply:   5A status len_lo len_hi payload ck_a ck_b
; ck_a = sum of cmd/status, length and payload bytes, mod 256
; ck_b = sum of the running ck_a values, mod 256
;
; Commands:
;   01 INFO   -> the 62 bytes at &H1895-&H18D2 (IOBF ... RAMTOP)
;   02 READ   bank, addr(2), count(2 <= 256) -> the bytes. Bank 1 = RAM,
;             0 and 2 = ROM
;   03 WRITE  addr(2), bytes -> (nothing)
;   04 MOVE   src(2), dst(2), count(2) -> (nothing); copy within RAM,
;             safe when the two blocks overlap
;   05 CALL   addr(2) -> $0-$7 as the called code returns them. The code
;             runs with UA=&H55 and must keep $30=1, $31=0 and the stack
;   06 QUIT   -> reply, then back to BASIC through END's code
; Status: 00 OK, 01 checksum, 02 timeout, 03 unknown command,
;         04 bad length/bank, 05 UART error (parity/overrun/framing)
;
; UART (gate array, I/O bank, reached through IZ with UA=&HD5):
;   (IZ+0) &H0002 data      (IZ+1) &H0003 status: bit 0 TX ready,
;   bit 1 byte received, &H38 errors   (IZ+2) &H0004 enables + baud
;
; Registers: $30=1 and $31=0 stay as the ROM expects. IZ stays on the
; UART. $16/$17 are the checksum sums.
;---------------------------------------------------------------

BUF:	EQU	&HFE00		;request payload, up to 256 bytes
TIMEO:	EQU	&H0C00		;byte timeout, roughly 0.1-0.2 s of polling

	ORG	&HF800
	START	MAIN

	JP	MAIN
SIG:	DB	&H56,&H58,&H4D,&H4F,&H4E	;&HF803 "VXMON"
VER:	DB	2		;&HF808 version
BUILD:	DB	0,0		;&HF809 build id, filled in by build.ts
SAVEIE:	DB	0		;&HF80B IE before MODE110 cleared it

;---------------------------------------------------------------
; Entry from MODE110: its stack frame holds the return address and,
; under it, the saved IE and IZ. Keep IE for the exit; the exit goes
; through END's code, not back through MODE110.
;---------------------------------------------------------------
MAIN:	PPSW	$2		;MODE110's return address (not used)
	PPSM	$4,3		;its saved IE -> $4, IZ -> $5,$6
	PRE	ix,SAVEIE
	ST	$4,(ix+$31)
	PST	ie,&H00		;interrupts stay off: we poll the UART
	PST	ua,&HD5		;code, stack, IX in bank 1; IZ in the I/O bank
	PRE	iz,&H0002
	LD	$0,&HC0		;TX and RX enabled, baud bits 0 = 9600
	ST	$0,(iz+&H02)

;---------------------------------------------------------------
; Command loop
;---------------------------------------------------------------
IDLE:	CAL	WAITA5		;returns only on &HA5 (or exits on BRK)
	XR	$16,$16
	XR	$17,$17
	CAL	GETCK		;command
	ANC	$2,$2
	JR	NZ,RXERR
	LD	$18,$0
	CAL	GETCK		;length low
	ANC	$2,$2
	JR	NZ,RXERR
	LD	$20,$0
	CAL	GETCK		;length high
	ANC	$2,$2
	JR	NZ,RXERR
	LD	$21,$0
	SBC	$21,$30		;length <= 256?
	JR	C,LENOK		;high byte 0
	JR	NZ,BADLEN	;high byte > 1
	ANC	$20,$20
	JR	NZ,BADLEN	;256 exactly is the limit
LENOK:	PRE	ix,BUF
	LDW	$22,$20		;bytes still to read
PAY:	LD	$0,$22
	OR	$0,$23
	JR	Z,PAYEND
	CAL	GETCK
	ANC	$2,$2
	JR	NZ,RXERR
	STI	$0,(ix+$31)
	SBW	$22,$30
	JR	PAY
PAYEND:	LD	$24,$16		;the checksum we computed
	LD	$25,$17
	CAL	GETB		;the checksum sent
	ANC	$2,$2
	JR	NZ,RXERR
	SBC	$0,$24
	JR	NZ,BADCK
	CAL	GETB
	ANC	$2,$2
	JR	NZ,RXERR
	SBC	$0,$25
	JR	NZ,BADCK

	SBC	$18,&H01
	JP	Z,CINFO
	SBC	$18,&H02
	JP	Z,CREAD
	SBC	$18,&H03
	JP	Z,CWRITE
	SBC	$18,&H04
	JP	Z,CMOVE
	SBC	$18,&H05
	JP	Z,CCALL
	SBC	$18,&H06
	JP	Z,CQUIT
	LD	$19,&H03	;unknown command
	JR	ERRREP

BADCK:	LD	$19,&H01
	JR	ERRREP
BADLEN:	LD	$19,&H04
	JR	ERRREP
RXERR:	LD	$19,&H02	;timeout ($2 = 1)
	SBC	$2,$30
	JR	Z,ERRREP
	LD	$19,&H05	;UART error bits
ERRREP:	XRW	$26,$26		;no payload
	CAL	REPLY
	JP	IDLE

;---------------------------------------------------------------
; 01 INFO: the system variables from IOBF to RAMTOP
;---------------------------------------------------------------
CINFO:	ANC	$20,$20		;no payload expected
	JR	NZ,BADLEN
	PRE	ix,&H1895
	LDW	$26,&H003E	;62 bytes
	LD	$19,$31
	CAL	REPLY
	JP	IDLE

;---------------------------------------------------------------
; 02 READ bank, addr, count: reply with the bytes
;---------------------------------------------------------------
CREAD:	SBC	$20,&H05
	JR	NZ,BADLEN
	ANC	$21,$21
	JR	NZ,BADLEN
	PRE	ix,BUF
	LDI	$1,(ix+$31)	;bank
	LDI	$2,(ix+$31)	;address
	LDI	$3,(ix+$31)
	LDI	$26,(ix+$31)	;count
	LDI	$27,(ix+$31)
	SBC	$1,&H03		;banks 0-2 only
	JR	NC,BADLEN
	SBC	$27,$30		;count <= 256
	JR	C,RDOK
	JR	NZ,BADLEN
	ANC	$26,$26
	JR	NZ,BADLEN
RDOK:	AD	$1,$1		;bank into UA bits 5-4
	AD	$1,$1
	AD	$1,$1
	AD	$1,$1
	OR	$1,&HC5
	PRE	ix,$2
	LD	$19,$31
	PST	ua,$1		;IX reads from the chosen bank
	CAL	REPLY		;(REPLY sets UA back to &HD5)
	JP	IDLE

;---------------------------------------------------------------
; 03 WRITE addr, bytes: copy BUF+2... to addr
;---------------------------------------------------------------
CWRITE:	SBC	$20,&H02	;at least the address
	JR	NC,WROK
	ANC	$21,$21
	JR	Z,BADLEN
WROK:	PRE	ix,BUF
	LDI	$2,(ix+$31)	;address
	LDI	$3,(ix+$31)
	LDW	$22,$20
	SBW	$22,$30		;byte count = length - 2
	SBW	$22,$30
	PST	ua,&H55		;IZ in bank 1 too, for the copy
	PRE	iz,&HFE02	;source: BUF+2
	PRE	ix,$2		;destination
WR1:	LD	$0,$22
	OR	$0,$23
	JR	Z,WR2
	LDI	$0,(iz+$31)
	STI	$0,(ix+$31)
	SBW	$22,$30
	JR	WR1
WR2:	PST	ua,&HD5		;IZ back on the UART
	PRE	iz,&H0002
	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	JP	IDLE

;---------------------------------------------------------------
; 04 MOVE src, dst, count: copy within RAM with the CPU's block-move
; instructions, downwards when the destination is above the source, so
; overlapping blocks are safe. About 6 cycles per byte.
;---------------------------------------------------------------
CMOVE:	SBC	$20,&H06
	JP	NZ,BADLEN
	ANC	$21,$21
	JP	NZ,BADLEN
	PRE	ix,BUF
	LDI	$2,(ix+$31)	;source
	LDI	$3,(ix+$31)
	LDI	$4,(ix+$31)	;destination
	LDI	$5,(ix+$31)
	LDI	$22,(ix+$31)	;count
	LDI	$23,(ix+$31)
	PST	ua,&H55		;IZ in bank 1 for the copy
	LD	$0,$22
	OR	$0,$23
	JR	Z,MVDONE
	SBCW	$4,$2		;destination below the source?
	JR	C,MVFWD
	JR	Z,MVDONE	;same address: nothing to do
; Destination above the source: copy downwards from the last byte with
; BDN, which copies (IX) -> (IZ), stepping both down until IX = IY. The
; ROM's own block move (&H00F9) does the same when INT1/INT2 are off,
; as they are here.
	SBW	$22,$30		;count - 1
	PRE	iy,$2		;stop at the first source byte
	ADW	$2,$22		;last source byte
	ADW	$4,$22		;last destination byte
	PRE	ix,$2
	PRE	iz,$4
	BDN
	JR	MVDONE
; Destination below the source: copy upwards with BUP.
MVFWD:	PRE	ix,$2
	PRE	iz,$4
	SBW	$22,$30
	ADW	$2,$22
	PRE	iy,$2		;stop at the last source byte
	BUP
MVDONE:	PST	ua,&HD5		;IZ back on the UART
	PRE	iz,&H0002
	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	JP	IDLE

;---------------------------------------------------------------
; 05 CALL addr: run machine code in RAM, reply with its $0-$7.
; RTN returns to the pushed address + 1, so push CRETM, the byte
; before CRET (MODE110 does the same with &H5312).
;---------------------------------------------------------------
CCALL:	SBC	$20,&H02
	JP	NZ,BADLEN
	ANC	$21,$21
	JP	NZ,BADLEN
	PRE	ix,BUF
	LDI	$2,(ix+$31)
	LDI	$3,(ix+$31)
	LDW	$0,CRETM
	PHSW	$1		;return address for the called code's RTN
	PST	ua,&H55		;as MODE110 starts code
	JP	$2
CRETM:	NOP
CRET:	PST	ua,&HD5
	PST	ie,&H00		;in case the code turned interrupts on
	PRE	iz,&H0002
	PRE	ix,BUF
	STI	$0,(ix+$31)
	STI	$1,(ix+$31)
	STI	$2,(ix+$31)
	STI	$3,(ix+$31)
	STI	$4,(ix+$31)
	STI	$5,(ix+$31)
	STI	$6,(ix+$31)
	STI	$7,(ix+$31)
	PRE	ix,BUF
	LDW	$26,&H0008
	LD	$19,$31
	CAL	REPLY
	JP	IDLE

;---------------------------------------------------------------
; 06 QUIT: reply, let it go out, then leave through END's code
;---------------------------------------------------------------
CQUIT:	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	CAL	TXIDLE		;last byte handed to the UART
	LDW	$10,&H0200	;then about 2 byte times for it to go out
QD:	SBW	$10,$30
	JR	NZ,QD
EXIT:	PRE	ix,SAVEIE
	LD	$0,(ix+$31)
	PST	ie,$0		;IE as it was before MODE110
	PRE	us,&H1CD0	;as MODE110's own return path does
	PST	ua,&H54		;takes effect after the next fetch
	JP	&H3523		;END: close files, reset the stacks, Ready

;---------------------------------------------------------------
; REPLY: send 5A, status $19, length $26,$27, then $26,$27 bytes from
; IX (bank as UA selects), then the checksum. Leaves UA = &HD5.
;---------------------------------------------------------------
REPLY:	XR	$16,$16
	XR	$17,$17
	LD	$0,&H5A
	CAL	PUTB
	LD	$0,$19
	CAL	PUTCK
	LD	$0,$26
	CAL	PUTCK
	LD	$0,$27
	CAL	PUTCK
RP1:	LD	$0,$26
	OR	$0,$27
	JR	Z,RP2
	LDI	$0,(ix+$31)
	CAL	PUTCK
	SBW	$26,$30
	JR	RP1
RP2:	PST	ua,&HD5
	LD	$0,$16
	CAL	PUTB
	LD	$0,$17
	JR	PUTB

;---------------------------------------------------------------
; UART helpers. The status register is read twice until two reads
; agree, as the ROM does (&H868A): a single read can glitch.
;---------------------------------------------------------------
; STAT: $0 <- status register
STAT:	LD	$0,(iz+$30)
	LD	$1,(iz+$30)
	SBC	$0,$1
	JR	NZ,STAT
	RTN

; PUTB: send $0 when the transmitter is ready. PUTCK adds it to the
; checksum first. $0 is preserved.
PUTCK:	AD	$16,$0
	AD	$17,$16
PUTB:	LD	$3,$0
PB1:	CAL	STAT
	ANC	$0,$30		;TX ready?
	JR	Z,PB1
	ST	$3,(iz+$31)
	LD	$0,$3
	RTN

; TXIDLE: wait until the transmitter is ready again
TXIDLE:	CAL	STAT
	ANC	$0,$30
	JR	Z,TXIDLE
	RTN

; GETB: $0 <- next byte. $2 = 0 OK, 1 timeout, else UART error bits.
; GETCK adds the byte to the checksum.
GETB:	LDW	$10,TIMEO
GB1:	CAL	STAT
	ANC	$0,&H02		;byte received?
	JR	NZ,GB2
	SBW	$10,$30
	JR	NZ,GB1
	LD	$2,$30		;timeout
	RTN
GB2:	LD	$2,$0
	AN	$2,&H38		;parity, overrun, framing
	LD	$0,(iz+$31)	;the byte (reading clears "received")
	RTN

GETCK:	CAL	GETB
	ANC	$2,$2
	RTN	NZ
	AD	$16,$0
	AD	$17,$16
	RTN

; WAITA5: wait for the start of a request, with no timeout. Holding
; BRK leaves the monitor.
WAITA5:	CAL	STAT
	ANC	$0,&H02
	JR	NZ,WA2
	PST	ia,$30		;key line 1
	GRE	ky,$0		;BRK = bit 7
	ANC	$0,&H80
	JP	NZ,EXIT
	JR	WAITA5
WA2:	LD	$0,(iz+$31)
	SBC	$0,&HA5
	JR	NZ,WAITA5
	RTN
