;---------------------------------------------------------------
; MON.S - VX-4 monitor, driven from the PC over COM0 at 9600 baud
; (HD61700), lives at &HF400-&HFFFF (3 KB) above a lowered RAMTOP.
;
; Started with MODE110(62464), from the P9 launcher (MON.BAS) or typed in
; direct mode. It sets the UART up itself (the hardware part of the ROM's
; RSOPN, at 9600 baud), draws a status screen on the LCD (icons, free
; memory, battery, the program areas), and on exit switches the UART off
; with the ROM's own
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
;   08 HELLO  flag (1 byte): 1 = a PC program is attached (PC icon on the
;             status bar), 0 = it is leaving
;   09 SCROLL step, addr(2), count(2): scroll the screen left, bringing
;             in count columns from RAM at addr (4 bytes each, bands 0-3,
;             bit 7 = top) on the right, a frame every step columns. The PC
;             first WRITEs the picture (the start-up logo) into free RAM, so
;             the animation runs at an even pace with no serial traffic, and
;             nothing is kept here; the status screen returns with the next
;             other command
;   0A SHOW   addr(2), offset(2), count(2): copy count bytes from RAM at
;             addr into the dot image at offset (band b, column x is offset
;             192b + x) and show it; the rest of the screen stays as it is
;             (the start-up pictures go in bands 1-2 between the status bar
;             and the P0-P9 dots); the status screen returns as after SCROLL
;   07 RUN    area (0-9) -> reply, then BASIC runs that program area through
;             its own RUN code. When the program ends, BASIC is back in the
;             mode it was in (S then 9 from CAL mode restarts the monitor)
; Status: 00 OK, 01 checksum, 02 timeout, 03 unknown command,
;         04 bad length/bank, 05 UART error (parity/overrun/framing)
;         plus bit 7 set if the screen has changed since the PC last read
;         the dot image (a READ starting at &H123C clears it). The screen
;         only changes when the monitor redraws it or after a CALL, so the
;         PC never needs to poll it.
;
; UART (gate array, I/O bank, reached through IZ with UA=&HD5):
;   (IZ+0) &H0002 data      (IZ+1) &H0003 status: bit 0 TX ready,
;   bit 1 byte received, &H38 errors   (IZ+2) &H0004 enables + baud
;
; Registers: $30=1 and $31=0 stay as the ROM expects. IZ stays on the
; UART. $16/$17 are the checksum sums.
;---------------------------------------------------------------

BUF:	EQU	&HFF00		;request payload, up to 256 bytes (the top of RAM)
TIMEO:	EQU	&H0C00		;byte timeout, roughly 0.1-0.2 s of polling

	ORG	&HF400
	START	MAIN

	JP	MAIN
SIG:	DB	&H56,&H58,&H4D,&H4F,&H4E	;&HF403 "VXMON"
VER:	DB	14		;&HF408 version
BUILD:	DB	0,0		;&HF409 build id, filled in by build.ts
SAVEIE:	DB	0		;&HF40B IE before MODE110 cleared it
LASTCMD:DB	0		;command shown on the LCD
SCRFLAG:DB	0		;1 = the screen changed since the PC last read it
CMDLEN:	DB	0,0,0		;command and length, kept across a display call
DIRTY:	DB	0		;1 = the activity line changed: redraw
; What the status screen shows, gathered by STATE (NEWST) and as last
; drawn (SHOWN, 6 bytes on); a redraw happens when they differ.
NEWST:	DB	0,0		;free bytes
NEWSTA:	DB	0,0,0		;program areas in use (bit 0 = P0), battery ok
PCON:	DB	0		;PC attached (set by HELLO)
SHOWN:	DB	0,0
SAREAS:	DB	0,0
SBATT:	DB	0
SPCON:	DB	0
ACTBUF:	DB	0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0	;the activity line, 0-terminated
	DB	0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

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
	CAL	SCRINIT		;the status screen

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

	SBC	$18,&H09	;SCROLL and SHOW draw the screen themselves:
	JP	Z,CSCROLL	;no status redraw in between
	SBC	$18,&H0A
	JP	Z,CSHOW
	CAL	SHOWCMD		;LCD: what is happening (only when it changes)
	CAL	STATE		;redraw if anything shown has changed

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
	SBC	$18,&H08
	JP	Z,CHELLO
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
RDOK:	SBC	$1,$30		;a RAM read starting at the dot image (&H123C)
	JR	NZ,RD2		;counts as the PC having seen the screen
	LDW	$4,&H123C
	SBCW	$2,$4
	JR	NZ,RD2
	PRE	ix,SCRFLAG
	ST	$31,(ix+$31)
RD2:	AD	$1,$1		;bank into UA bits 5-4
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
	PRE	iz,&HFF02	;source: BUF+2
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
	CAL	STATE		;e.g. new program pointers: redraw before replying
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
	CAL	STATE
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
	CAL	SCRSET		;the code may have drawn on the screen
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
; 08 HELLO flag: a PC program says it is attached (1) or leaving (0)
;---------------------------------------------------------------
CHELLO:	SBC	$20,$30
	JP	NZ,BADLEN
	ANC	$21,$21
	JP	NZ,BADLEN
	PRE	ix,BUF
	LD	$0,(ix+$31)
	PRE	ix,PCON
	ST	$0,(ix+$31)
	CAL	STATE
	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	JP	IDLE

;---------------------------------------------------------------
; 09 SCROLL step, addr, count: per column, shift the whole dot image one
; byte left (BUP, &H123D-&H153B -> &H123C; each band's first column
; slides into the previous band's last, which is then overwritten), put
; the 4 new bytes from addr in the last column of each band, and every
; step columns copy the image to the LCD (DOTDS). The picture is already
; in RAM, so frames come at an even pace.
;---------------------------------------------------------------
CSCROLL:SBC	$20,&H05
	JP	NZ,BADLEN
	ANC	$21,$21
	JP	NZ,BADLEN
	PRE	ix,BUF
	LDI	$15,(ix+$31)	;columns a frame
	LDI	$12,(ix+$31)	;the first column
	LDI	$13,(ix+$31)
	LDI	$24,(ix+$31)	;number of columns
	LD	$25,(ix+$31)
	ANC	$15,$15
	JR	NZ,SCL0
	LD	$15,$30
SCL0:	LD	$0,$24
	OR	$0,$25
	JP	Z,SCL9
	LD	$16,$31		;columns since the last frame
SCL1:	PST	ua,&H55		;IZ in bank 1 for the shift
	PRE	ix,&H123D
	PRE	iz,&H123C
	PRE	iy,&H153B
	BUP
	PRE	ix,$12
	LDI	$0,(ix+$31)
	LDI	$1,(ix+$31)
	LDI	$2,(ix+$31)
	LDI	$3,(ix+$31)
	GRE	ix,$12
	PRE	ix,&H12FB	;the last column of each band
	ST	$0,(ix+$31)
	PRE	ix,&H13BB
	ST	$1,(ix+$31)
	PRE	ix,&H147B
	ST	$2,(ix+$31)
	PRE	ix,&H153B
	ST	$3,(ix+$31)
	PST	ua,&HD5
	PRE	iz,&H0002
	AD	$16,$30
	SBW	$24,$30		;the last column always shows
	JR	Z,SCL2
	SBC	$16,$15
	JR	C,SCL3
SCL2:	LD	$16,$31
	PHSM	$16,5		;$12-$16 (the ROM may use any register)
	PHSW	$25		;and the count
	LDW	$2,DOTDS
	CAL	ROMCALL
	PPSW	$24
	PPSM	$12,5
SCL3:	LD	$0,$24
	OR	$0,$25
	JR	NZ,SCL1
SCL9:	PRE	ix,LASTCMD	;the next other command redraws the status
	LD	$0,&H09
	ST	$0,(ix+$31)
	CAL	SCRSET
	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	JP	IDLE

;---------------------------------------------------------------
; 0A SHOW addr, offset, count: part of the screen from RAM, in one frame
;---------------------------------------------------------------
CSHOW:	SBC	$20,&H06
	JP	NZ,BADLEN
	ANC	$21,$21
	JP	NZ,BADLEN
	PRE	ix,BUF
	LDIW	$2,(ix+$31)	;source
	LDIW	$4,(ix+$31)	;offset in the dot image
	LDIW	$6,(ix+$31)	;bytes
	LDW	$8,$4		;it must end inside the image
	ADW	$8,$6
	LDW	$10,&H0301
	SBCW	$8,$10
	JP	NC,BADLEN
	LD	$0,$6
	OR	$0,$7
	JR	Z,SH2
	LDW	$0,LEDTP
	ADW	$4,$0		;destination
	ADW	$6,$2
	SBW	$6,$30		;the last source byte
	PST	ua,&H55		;IZ in bank 1 for the copy
	PRE	ix,$2
	PRE	iz,$4
	PRE	iy,$6
	BUP
	PST	ua,&HD5
	PRE	iz,&H0002
SH2:	LDW	$2,DOTDS
	CAL	ROMCALL
	JP	SCL9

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
	PHS	$1
	GST	ua,$1		;IX may point into another bank: keep UA
	PRE	iz,SCRFLAG	;the flag lives in bank 1: read it through
	PST	ua,&H55		;IZ with every data bank on 1 for a moment
	LD	$0,(iz+$31)
	PST	ua,$1
	PRE	iz,&H0002
	PPS	$1
	ANC	$0,$0
	LD	$0,$19
	JR	Z,RPS
	OR	$0,&H80		;status bit 7: the screen changed
RPS:	CAL	PUTCK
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
; SCRSET: note that the screen changed
SCRSET:	PRE	ix,SCRFLAG
	ST	$30,(ix+$31)
	RTN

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
; Calling a ROM routine whose own arguments need $2,$3 (CHRPAT's
; destination): the routine address goes in $4,$5 instead.
;---------------------------------------------------------------
ROMC4:	CAL	RC4
	PST	ua,&HD5
	PST	ie,&H00
	PRE	iz,&H0002
	RTN
RC4:	LDW	$0,&H5323
	PHSW	$1
	PST	ua,&H54
	JP	$4

;---------------------------------------------------------------
; LCD status screen. The monitor draws the whole 192 x 32 dot screen
; into the ROM's dot image (LEDTP: one byte per column of an 8-dot band,
; bit 7 = top) and copies it to the LCD with the ROM's DOTDS, as SPRTEST
; does. Characters come from the ROM's font (CHRPAT, 6 columns each);
; the icons and small digits are in glyphs.py.
;   band 0  link + 9600 | PC attached | memory: free bytes + use bar +
;           the monitor's block (M) | battery
;   band 1  VX-4 MONITOR Vn                         BRK=QUIT
;   band 2  the current command and its address
;   band 3  P0-P9: a filled dot for each area holding a program
; STATE gathers what the screen shows and redraws only when that has
; changed, so an idle link stays quiet and transfers aren't slowed.
;---------------------------------------------------------------
LEDTP:	EQU	&H123C
BAND1:	EQU	&H12FC
BAND2:	EQU	&H13BC
DOTDS:	EQU	&H930F		;ROM: copy LEDTP to the LCD
CHRPAT:	EQU	&H0336		;ROM: 6-column dot pattern of $16 at $2,$3

; SCRINIT: the first screen
SCRINIT:PRE	ix,LASTCMD
	ST	$31,(ix+$31)
	LDW	$6,MREADY
	LD	$10,$31
	CAL	SETACT
	JP	STATE

; SHOWCMD: if command $18 differs from the last one shown, set the
; activity line to its name and the address in the request. Keeps $18,
; $20, $21.
SHOWCMD:PRE	ix,LASTCMD
	LD	$0,(ix+$31)
	SBC	$0,$18
	RTN	Z
	ST	$18,(ix+$31)
	LDW	$6,MINFO	;message and where its address is in BUF
	SBC	$18,&H01
	JR	Z,SC2
	PRE	ix,&HFF01	;READ: bank, then the address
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
	SBC	$18,&H07
	JR	Z,SC2
	LDW	$6,MHELLO
	JR	SC2
SC1:	LDI	$8,(ix+$31)
	LDI	$9,(ix+$31)
	LD	$10,$30		;show the address
	JR	SETACT
SC2:	LD	$10,$31

; SETACT: the activity text: message $6,$7, then " &H" and the address
; $8,$9 if $10 is non-zero. Marks the screen for a redraw.
SETACT:	LDW	$12,ACTBUF
SA1:	PRE	ix,$6
	LDI	$0,(ix+$31)
	GRE	ix,$6
	ANC	$0,$0
	JR	Z,SA2
	CAL	PUTC
	JR	SA1
SA2:	ANC	$10,$10
	JR	Z,SA3
	LD	$0,&H20
	CAL	PUTC
	LD	$0,&H26		;&
	CAL	PUTC
	LD	$0,&H48		;H
	CAL	PUTC
	LD	$0,$9
	CAL	PUTHEX
	LD	$0,$8
	CAL	PUTHEX
SA3:	LD	$0,$31
	CAL	PUTC
	PRE	ix,DIRTY
	ST	$30,(ix+$31)
	RTN

; PUTC: append $0 at $12,$13
PUTC:	PRE	ix,$12
	STI	$0,(ix+$31)
	GRE	ix,$12
	RTN

; PUTHEX: append $0 as two hex digits (DID shifts right 4; DIU left)
PUTHEX:	LD	$11,$0
	DID	$0
	CAL	PUTDIG
	LD	$0,$11
	AN	$0,&H0F
PUTDIG:	AD	$0,&H30
	SBC	$0,&H3A
	JR	C,PUTC
	AD	$0,&H07
	JR	PUTC

; STATE: gather free memory, the areas in use, the battery and the PC
; flag; redraw when they or the activity line changed. Keeps $18, $20,
; $21.
STATE:	PRE	ix,CMDLEN
	STI	$18,(ix+$31)
	STI	$20,(ix+$31)
	ST	$21,(ix+$31)
	PRE	ix,&H18CF	;MEMEN, then RAMTOP
	LDIW	$0,(ix+$31)
	LDIW	$2,(ix+$31)
	SBW	$2,$0		;free bytes
	PRE	ix,NEWST
	STI	$2,(ix+$31)
	ST	$3,(ix+$31)
	PRE	ix,&H18A7	;areas: bit i set when P(i+1) - P(i) <> 1
	LDIW	$4,(ix+$31)
	XRW	$8,$8
	LDW	$10,&H0001
	LD	$14,&H0A
ST1:	LDIW	$6,(ix+$31)
	LDW	$0,$6
	SBW	$0,$4
	SBCW	$0,$30		;1 byte: an empty area
	JR	Z,ST2
	OR	$8,$10
	OR	$9,$11
ST2:	LDW	$4,$6
	ADW	$10,$10
	SB	$14,$30
	JR	NZ,ST1
	PRE	ix,NEWSTA
	STI	$8,(ix+$31)
	STI	$9,(ix+$31)
	GPO	$0		;battery: bit 0 = good, as the ROM's check (&H2A3A)
	AN	$0,$30
	ST	$0,(ix+$31)
	PRE	ix,DIRTY
	LD	$0,(ix+$31)
	ANC	$0,$0
	JR	NZ,ST4
	PRE	ix,NEWST	;compare with what is shown (6 bytes on)
	LD	$14,&H06
ST3:	LDI	$0,(ix+$31)
	LD	$1,(ix+&H05)
	SBC	$0,$1
	JR	NZ,ST4
	SB	$14,$30
	JR	NZ,ST3
	JR	ST9		;nothing changed
ST4:	PRE	ix,NEWST	;remember it as shown
	LD	$14,&H06
ST5:	LDI	$0,(ix+$31)
	ST	$0,(ix+&H05)
	SB	$14,$30
	JR	NZ,ST5
	PRE	ix,DIRTY
	ST	$31,(ix+$31)
	CAL	DRAW
	CAL	SCRSET
ST9:	PRE	ix,CMDLEN
	LDI	$18,(ix+$31)
	LDI	$20,(ix+$31)
	LD	$21,(ix+$31)
	RTN

; DRAW: the whole screen from SHOWN and ACTBUF
DRAW:	PRE	ix,LEDTP	;clear the dot image
	LDW	$0,&H0300
DR1:	STI	$31,(ix+$31)
	SBW	$0,$30
	JR	NZ,DR1
	LDW	$8,LEDTP	;band 0: link and the speed
	LDW	$6,ILINK
	LD	$5,&H09
	CAL	BLIT
	ADW	$8,$30
	ADW	$8,$30
	LDW	$2,&H2580	;9600
	CAL	SNUM
	LDW	$8,&H125B	;x = 31: PC attached?
	LDW	$6,IPCOFF
	PRE	ix,SPCON
	LD	$0,(ix+$31)
	ANC	$0,$0
	JR	Z,DR2
	LDW	$6,IPCON
DR2:	LD	$5,&H09
	CAL	BLIT
	LDW	$8,&H1278	;x = 60: memory and free bytes
	LDW	$6,IMEM
	LD	$5,&H09
	CAL	BLIT
	ADW	$8,$30
	ADW	$8,$30
	PRE	ix,SHOWN
	LDI	$2,(ix+$31)
	LD	$3,(ix+$31)
	CAL	SNUM
	LD	$0,&H0A		;B
	CAL	SDIG
	CAL	GAUGE		;x = 102-149
	LDW	$8,&H12D3	;x = 151: the monitor, above RAMTOP
	LDW	$6,IMONB
	LD	$5,&H09
	CAL	BLIT
	LDW	$8,&H12ED	;x = 177: battery
	LDW	$6,IBATLOW
	PRE	ix,SBATT
	LD	$0,(ix+$31)
	ANC	$0,$0
	JR	Z,DR3
	LDW	$6,IBATOK
DR3:	LD	$5,&H0D
	CAL	BLIT
	LDW	$8,BAND1	;band 1: title, and how to leave
	LDW	$6,MTITLE
	CAL	TEXT
	LDW	$8,&H138C	;band 1, x = 144
	LDW	$6,MBRK
	CAL	TEXT
	LDW	$8,BAND2	;band 2: what is happening
	LDW	$6,ACTBUF
	CAL	TEXT
	LDW	$8,&H1483	;band 3, x = 7: P0-P9
	PRE	ix,SAREAS
	LDI	$12,(ix+$31)
	LD	$13,(ix+$31)
	LDW	$10,&H0001
	LD	$14,&H0A
DR4:	LDW	$6,IDOTOFF
	LD	$0,$12
	AN	$0,$10
	LD	$1,$13
	AN	$1,$11
	OR	$0,$1
	JR	Z,DR5
	LDW	$6,IDOTON
DR5:	LD	$5,&H05
	CAL	BLIT
	LDW	$0,&H000E	;19 columns from dot to dot
	ADW	$8,$0
	ADW	$10,$10
	SB	$14,$30
	JR	NZ,DR4
	LDW	$2,DOTDS	;show it
	JP	ROMCALL

; BLIT: copy $5 column bytes from $6,$7 to $8,$9 (both advance)
BLIT:	PRE	ix,$6
	LDI	$0,(ix+$31)
	GRE	ix,$6
	PRE	ix,$8
	STI	$0,(ix+$31)
	GRE	ix,$8
	SB	$5,$30
	JR	NZ,BLIT
	RTN

; SDIG: small digit $0 (0-9; 10 = B) at $8,$9, then a blank column
SDIG:	LD	$6,$0
	AD	$6,$0
	AD	$6,$0		;3 columns a digit
	LD	$7,$31
	LDW	$0,SFONT
	ADW	$6,$0
	LD	$5,&H03
	CAL	BLIT
	ADW	$8,$30
	RTN

; SNUM: $2,$3 in small decimal digits at $8,$9, no leading zeros
SNUM:	LDW	$12,DIVS
	LD	$17,$31		;no digit printed yet
SN1:	PRE	ix,$12
	LDIW	$14,(ix+$31)	;the next power of ten
	GRE	ix,$12
	LD	$16,$31
SN2:	SBCW	$2,$14
	JR	C,SN3
	SBW	$2,$14
	AD	$16,$30
	JR	SN2
SN3:	ANC	$16,$16
	JR	NZ,SN4
	ANC	$17,$17
	JR	NZ,SN4
	SBCW	$14,$30		;the units digit always shows
	JR	NZ,SN5
SN4:	LD	$17,$30
	LD	$0,$16
	CAL	SDIG
SN5:	SBCW	$14,$30
	JR	NZ,SN1
	RTN
DIVS:	DB	&H10,&H27,&HE8,&H03,&H64,&H00,&H0A,&H00,&H01,&H00	;10000 1000 100 10 1

; GAUGE: memory use as a bar at x = 102: 46 steps over the space from
; P0 to RAMTOP (q bytes a step); free / q steps are left empty, the rest
; (the programs and files) filled
GAUGE:	PRE	ix,&H18D1
	LDIW	$0,(ix+$31)	;RAMTOP
	PRE	ix,&H18A7
	LDIW	$2,(ix+$31)	;P0
	SBW	$0,$2		;program and file space
	XRW	$4,$4
	LDW	$6,&H002E
GA1:	SBCW	$0,$6
	JR	C,GA2
	SBW	$0,$6
	ADW	$4,$30
	JR	GA1
GA2:	PRE	ix,SHOWN
	LDIW	$0,(ix+$31)	;free
	LD	$10,$31
	LD	$2,$4
	OR	$2,$5
	JR	NZ,GA3
	LD	$10,&H2E
	JR	GA5
GA3:	SBCW	$0,$4
	JR	C,GA5
	SBW	$0,$4
	AD	$10,$30
	SBC	$10,&H2E
	JR	C,GA3
GA5:	LD	$0,&H2E	;fill the used part: 46 - free steps
	SB	$0,$10
	LD	$10,$0
	PRE	ix,&H12A2	;x = 102
	LD	$0,&H7C
	STI	$0,(ix+$31)
	LD	$11,$31
GA6:	LD	$0,&H44		;outline
	SBC	$11,$10
	JR	NC,GA7
	LD	$0,&H7C		;filled
GA7:	STI	$0,(ix+$31)
	AD	$11,$30
	SBC	$11,&H2E
	JR	C,GA6
	LD	$0,&H7C
	ST	$0,(ix+$31)
	RTN

; TEXT: the 0-terminated text at $6,$7 in the ROM's font at $8,$9
TEXT:	PRE	ix,$6
	LDI	$16,(ix+$31)
	GRE	ix,$6
	ANC	$16,$16
	RTN	Z
	PHSM	$9,4		;$6-$9
	LDW	$2,$8		;CHRPAT: character $16, 6 columns at $2,$3
	LDW	$4,CHRPAT
	CAL	ROMC4
	PPSM	$6,4
	LDW	$0,&H0006
	ADW	$8,$0
	JR	TEXT

; Texts (0-terminated; plain ASCII)
MTITLE:	DB	&H56,&H58,&H2D,&H34,&H20,&H4D,&H4F,&H4E,&H49,&H54,&H4F,&H52,&H20,&H56
MTVER:	DB	&H3F,&H3F,0	;"VX-4 MONITOR V??", the ?? set to the version by build.ts
MBRK:	DB	&H42,&H52,&H4B,&H3D,&H51,&H55,&H49,&H54,0	;"BRK=QUIT"
MREADY:	DB	&H52,&H45,&H41,&H44,&H59,0		;"READY"
MINFO:	DB	&H49,&H4E,&H46,&H4F,0			;"INFO"
MREAD:	DB	&H52,&H45,&H41,&H44,0			;"READ"
MWRITE:	DB	&H57,&H52,&H49,&H54,&H45,0		;"WRITE"
MMOVE:	DB	&H4D,&H4F,&H56,&H45,0			;"MOVE"
MCALL:	DB	&H43,&H41,&H4C,&H4C,0			;"CALL"
MQUIT:	DB	&H51,&H55,&H49,&H54,0			;"QUIT"
MRUN:	DB	&H52,&H55,&H4E,0			;"RUN"
MHELLO:	DB	&H50,&H43,&H20,&H4C,&H49,&H4E,&H4B,0	;"PC LINK"

	INCLUDE	GLYPHS		;icons and small digits, generated by glyphs.py
