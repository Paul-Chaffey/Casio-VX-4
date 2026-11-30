;---------------------------------------------------------------
; MON.S - VX-4 monitor, driven from the PC over COM0 at 9600 baud
; (HD61700), lives at &HF800-&HFFFF above a lowered RAMTOP.
;
; Started with MODE110(63488), from the P9 launcher (MON.BAS) or typed in
; direct mode. It sets the UART up itself (the hardware part of the ROM's
; RSOPN, at 9600 baud), shows its status on the LCD through the ROM's
; character output, and on exit switches the UART off with the ROM's own
; reset routine before leaving through END's code. See DESIGN.md.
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
;   07 RUN    area (0-9) -> reply, then BASIC runs that program area through
;             its own RUN code. When the program ends, BASIC is back in the
;             mode it was in (S then 9 from CAL mode restarts the monitor)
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
VER:	DB	5		;&HF808 version
BUILD:	DB	0,0		;&HF809 build id, filled in by build.ts
SAVEIE:	DB	0		;&HF80B IE before MODE110 cleared it
LASTCMD:DB	0		;command shown on the LCD
CMDLEN:	DB	0,0,0		;command and length, kept across a display call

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
	CAL	UINIT
	CAL	SCREEN		;title, help and READY on the LCD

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

	CAL	SHOWCMD		;LCD: what is happening (only when it changes)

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
	SBC	$18,&H07
	JP	Z,CRUN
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
EXIT:	LDW	$2,&H8342	;ROM: reset the gate array (UART off), as CLOSE does
	CAL	RCALLIO
	LDW	$2,&H2ADF	;ROM: clear the screen
	CAL	RCALL
	PRE	ix,SAVEIE
	LD	$0,(ix+$31)
	PST	ie,$0		;IE as it was before MODE110
	PRE	us,&H1CD0	;as MODE110's own return path does
	PST	ua,&H54		;takes effect after the next fetch
	JP	&H3523		;END: close files, reset the stacks, Ready

;---------------------------------------------------------------
; 07 RUN area: select the program area as the ROM does (&H3402, &H3428:
; &H16C7 and NOWFL &H16C9 <- its entry in the table at &H18A7, NOWLN
; &H16CB <- 0), leave as QUIT does, then enter BASIC's RUN command after
; its syntax checks (&H3538) with the start line $17,$18 = 0, as RUN
; without a line number has it. RUN itself resets the stacks, clears the
; variables and runs the first line.
;---------------------------------------------------------------
CRUN:	SBC	$20,$30		;one byte: the area
	JP	NZ,BADLEN
	ANC	$21,$21
	JP	NZ,BADLEN
	PRE	ix,BUF
	LD	$22,(ix+$31)
	SBC	$22,&H0A
	JP	NC,BADLEN
	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	CAL	TXIDLE
	LDW	$10,&H0200	;let the reply go out
RN1:	SBW	$10,$30
	JR	NZ,RN1
	LD	$4,$22		;$4,$5 <- &H18A7 + 2 * area
	AD	$4,$4
	LD	$5,$31
	LDW	$2,&H18A7
	ADW	$4,$2
	PRE	ix,&H16C7
	STI	$4,(ix+$31)	;&H16C7
	STI	$5,(ix+$31)
	STI	$4,(ix+$31)	;&H16C9 NOWFL
	STI	$5,(ix+$31)
	STI	$31,(ix+$31)	;&H16CB NOWLN
	ST	$31,(ix+$31)
	LDW	$2,&H8342	;UART off
	CAL	RCALLIO
	LDW	$2,&H2ADF	;clear the screen
	CAL	RCALL
	PRE	ix,SAVEIE
	LD	$0,(ix+$31)
	PST	ie,$0		;IE as it was before MODE110
	PRE	us,&H1CD0
	XRW	$17,$17		;start line 0: the first line
	PST	ua,&H54		;takes effect after the next fetch
	JP	&H3538		;RUN, after its syntax checks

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
	ANC	$2,$2
	RTN	Z
; The error flags are sticky, as on an 8251: they stay set until a
; command with the error-reset bit (&H10) is written to register 3. The
; ROM's receive interrupt does this (&H83AD); without it, one bad byte
; makes every later byte look bad.
ERRCLR:	PHS	$0
	LD	$0,&H37		;TX+RX command, with error reset
	ST	$0,(iz+$30)
	PPS	$0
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
WA2:	ANC	$0,&H38		;a bad byte while idle: clear the error, skip it
	JR	Z,WA3
	LD	$0,(iz+$31)
	CAL	ERRCLR
	JR	WAITA5
WA3:	LD	$0,(iz+$31)
	SBC	$0,&HA5
	JR	NZ,WAITA5
	RTN

;---------------------------------------------------------------
; UINIT: the hardware part of the ROM's RSOPN (&H84EC) for 8N1 with
; transmit and receive, but at 9600 baud, which BASIC can't ask for:
; register 4 = baud, register 5 = &H08, &H0A, 3 ms, &H2A (as &H8328),
; format register = &H6E then &H37, register 4 = &HC0 (TX+RX, 9600).
; Leaves IZ on the data register.
;---------------------------------------------------------------
UINIT:	PRE	iz,&H0004
	ST	$31,(iz+$31)		;register 4: baud bits 0, disabled
	LD	$4,&H08
	ST	$4,(iz+$30)		;register 5
	OR	$4,&H02
	ST	$4,(iz+$30)
	LD	$1,&H98			;3 ms, as the ROM waits
UI1:	SB	$1,$30
	JR	NZ,UI1
	OR	$4,&H20
	ST	$4,(iz+$30)
	PRE	iz,&H0003
	LD	$0,&H6E			;8 data bits, 1 stop bit, no parity
	ST	$0,(iz+$31)
	LD	$0,&H37			;transmit and receive
	ST	$0,(iz+$31)
	LD	$0,&HC0			;register 4: TX+RX enabled, 9600 baud
	ST	$0,(iz+$30)
	PRE	iz,&H0002
	RTN

;---------------------------------------------------------------
; Calling the ROM (bank 0) from here (bank 1): push &H5323, the ROM's
; own way back (&H5324: PST ua,&H55 / RTN), then jump with UA=&H54
; (RCALL) or &HD4 (RCALLIO, IZ in the I/O bank, as the UART code
; expects). $2,$3 = routine. The ROM may use any of $0-$29, IX, IZ.
; Afterwards UA, IE and IZ are put back for the monitor.
;---------------------------------------------------------------
RCALL:	LDW	$0,&H5323
	PHSW	$1
	PST	ua,&H54
	JP	$2
RCALLIO:CAL	RCIO
	PST	ua,&HD5
	PST	ie,&H00
	PRE	iz,&H0002
	RTN
RCIO:	LDW	$0,&H5323
	PHSW	$1
	PST	ua,&HD4
	JP	$2

; ROMCALL: RCALL and then restore the monitor's state
ROMCALL:CAL	RCALL
	PST	ua,&HD5
	PST	ie,&H00
	PRE	iz,&H0002
	RTN

;---------------------------------------------------------------
; LCD. The VX-4 screen is 4 lines of 32 characters; &H1101 holds the
; cursor as line * 32 + column, as LOCATE sets it. Printing costs about
; 3500 cycles a character, so the activity line is only redrawn when the
; command changes: a backup shows READ once, not 256 times.
;---------------------------------------------------------------
; SCREEN: clear, then title, help and READY
SCREEN:	LDW	$2,&H2ADF
	CAL	ROMCALL
	LD	$5,&H00
	LDW	$6,MTITLE
	CAL	PLINE
	LD	$5,&H20
	LDW	$6,MHELP
	CAL	PLINE
	LD	$5,&H60
	LDW	$6,MHINT
	CAL	PLINE
	PRE	ix,LASTCMD
	ST	$31,(ix+$31)
	LD	$5,&H40
	LDW	$6,MREADY
	JR	PLINE

; SHOWCMD: if command $18 differs from the last one shown, put its name
; and the address from the request on line 3. Keeps $18, $20, $21.
SHOWCMD:PRE	ix,LASTCMD
	LD	$0,(ix+$31)
	SBC	$0,$18
	RTN	Z
	ST	$18,(ix+$31)
	PRE	ix,CMDLEN
	STI	$18,(ix+$31)
	STI	$20,(ix+$31)
	ST	$21,(ix+$31)
	LDW	$6,MINFO	;message and where its address is in BUF
	XRW	$8,$8
	SBC	$18,&H01
	JR	Z,SC2
	PRE	ix,&HFE01	;READ: bank, then the address
	LDW	$6,MREAD
	SBC	$18,&H02
	JR	Z,SC1
	PRE	ix,BUF		;WRITE, MOVE, CALL: address first
	LDW	$6,MWRITE
	SBC	$18,&H03
	JR	Z,SC1
	LDW	$6,MMOVE
	SBC	$18,&H04
	JR	Z,SC1
	LDW	$6,MCALL
	SBC	$18,&H05
	JR	Z,SC1
	LDW	$6,MQUIT
	SBC	$18,&H06
	JR	Z,SC2
	LDW	$6,MRUN
	JR	SC2
SC1:	LDI	$8,(ix+$31)
	LDI	$9,(ix+$31)
	LD	$10,$30		;show the address
	JR	SC3
SC2:	LD	$10,$31
SC3:	LD	$5,&H40
	CAL	PLINEA
	PRE	ix,CMDLEN
	LDI	$18,(ix+$31)
	LDI	$20,(ix+$31)
	LD	$21,(ix+$31)
	RTN

; PLINE: print the 0-terminated text at $6,$7 on the line whose cursor
; position is $5, padded with spaces to 31 characters (the last column
; would scroll). PLINEA also appends " &H" and the address $8,$9 when
; $10 is non-zero.
PLINE:	LD	$10,$31
PLINEA:	PRE	ix,&H1101
	ST	$5,(ix+$31)
	LD	$11,&H1F	;characters left on the line
PL1:	PRE	ix,$6
	LDI	$16,(ix+$31)
	GRE	ix,$6
	ANC	$16,$16
	JR	Z,PL2
	CAL	PCHAR
	JR	PL1
PL2:	ANC	$10,$10
	JR	Z,PL3
	LD	$16,&H20
	CAL	PCHAR
	LD	$16,&H26	;&
	CAL	PCHAR
	LD	$16,&H48	;H
	CAL	PCHAR
	LD	$0,$9
	CAL	PHEX
	LD	$0,$8
	CAL	PHEX
PL3:	ANC	$11,$11
	RTN	Z
	LD	$16,&H20
	CAL	PCHAR
	JR	PL3

; PHEX: print $0 as two hex digits
PHEX:	LD	$12,$0
	DIU	$12		;high digit (shift right 4)
	CAL	PDIG
	LD	$12,$0
	AN	$12,&H0F
PDIG:	AD	$12,&H30
	SBC	$12,&H3A
	JR	C,PD1
	AD	$12,&H07
PD1:	LD	$16,$12
; PCHAR: print $16 through the ROM, counting down $11; keeps $0 and
; $5-$12 (the ROM may use the rest)
PCHAR:	ANC	$11,$11
	RTN	Z
	SB	$11,$30
	PHSM	$12,8		;$5-$12
	PHS	$0
	LDW	$2,&H2AF1	;ROM: display character $16
	CAL	ROMCALL
	PPS	$0
	PPSM	$5,8
	RTN

; Texts (0-terminated; plain ASCII)
MTITLE:	DB	&H56,&H58,&H2D,&H34,&H20,&H4D,&H4F,&H4E,&H49,&H54,&H4F,&H52,&H20,&H56
MTVER:	DB	&H3F,&H20,&H20,&H39,&H36,&H30,&H30,&H20,&H42,&H41,&H55,&H44,0
				;"VX-4 MONITOR V?  9600 BAUD", with the ? set
				;to the version digit by build.ts
MHELP:	DB	&H48,&H4F,&H4C,&H44,&H20,&H42,&H52,&H4B,&H20,&H54,&H4F,&H20,&H51,&H55,&H49,&H54,0
				;"HOLD BRK TO QUIT"
MHINT:	DB	&H50,&H43,&H3A,&H20,&H56,&H58,&H34,&H47,&H55,&H49,&H20,&H4F,&H52,&H20,&H56,&H58
	DB	&H34,&H4D,&H4F,&H4E,&H2E,&H50,&H59,0
				;"PC: VX4GUI OR VX4MON.PY"
MREADY:	DB	&H52,&H45,&H41,&H44,&H59,0		;"READY"
MINFO:	DB	&H49,&H4E,&H46,&H4F,0			;"INFO"
MREAD:	DB	&H52,&H45,&H41,&H44,0			;"READ"
MWRITE:	DB	&H57,&H52,&H49,&H54,&H45,0		;"WRITE"
MMOVE:	DB	&H4D,&H4F,&H56,&H45,0			;"MOVE"
MCALL:	DB	&H43,&H41,&H4C,&H4C,0			;"CALL"
MQUIT:	DB	&H51,&H55,&H49,&H54,0			;"QUIT"
MRUN:	DB	&H52,&H55,&H4E,0			;"RUN"
