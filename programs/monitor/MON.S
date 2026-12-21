;---------------------------------------------------------------
; MON.S - VX-4 monitor, driven from the PC over COM0 at 9600 baud
; (HD61700). The entry and main part at &HF400-&HFFFF, its text buffers
; at &HF380-&HF3FF and its low part under them (from &HEE00, build.ts),
; above a lowered RAMTOP; the request buffer is the ROM's INTOP (&H1000).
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
;             status bar), 2 = the same with a low beep (vx4gui connecting),
;             0 = it is leaving
;   09        (SCROLL until version 14; the start-up show uses SHOW)
;   0B SETTIME sec, min, hour, day, month, year(2), weekday (0 = Monday):
;             set the clock; it then counts while the monitor runs
;   0A SHOW   addr(2), offset(2), count(2): copy count bytes from RAM at
;             addr into the dot image at offset (band b, column x is offset
;             192b + x) and show it; the rest of the screen stays as it is
;             (the start-up pictures go in bands 1-2 between the status bar
;             and the P0-P9 dots); the status screen returns with the next
;             other command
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
; Events (calculator -> PC, unasked, only while a PC program is attached
; by HELLO and only between requests): 5B event 00 00 ck_a ck_b, framed
; and summed as a reply, so a PC can tell them from one by the 5B.
;   01 the desk clock is coming on (the PC can draw the same clock
;      itself; it needs nothing from the calculator while it shows)
;   00 a key ended the desk clock: the status screen is back
;   02 BRK: the monitor is leaving
; A request from the PC also ends the desk clock, with no event: it is
; the PC's own doing, and the reply has status bit 7 set. At 1/16 speed
; the request's A5 is lost; a single byte (00) sent first wakes it.
;
; UART (gate array, I/O bank, reached through IZ with UA=&HD5):
;   (IZ+0) &H0002 data      (IZ+1) &H0003 status: bit 0 TX ready,
;   bit 1 byte received, &H38 errors   (IZ+2) &H0004 enables + baud
;
; Registers: $30=1 and $31=0 stay as the ROM expects. IZ stays on the
; UART. $16/$17 are the checksum sums.
;---------------------------------------------------------------

; The request buffer is the ROM's INTOP (&H1000-&H10FF), where BASIC keeps
; the tokenized line it is running. It is idle while the monitor runs: the
; monitor never goes back into the line that started it (MODE110's return
; address is dropped; it leaves through END's or RUN's code, and the ROM
; tokenizes the next line typed afresh), and the ROM routines it calls
; (DOTDS, CHRPAT, the cell update, the gate-array reset) don't use it.
BUF:	EQU	&H1000		;request payload, up to 256 bytes (INTOP)
NAMEBUF:EQU	&HF3C0		;the selected program's name, P9's countdown line, 0-terminated (24)
DTBUF:	EQU	&HF3D8		;the status time / the desk clock's big line ("WEDNESDAY 14:35", 16)
DATEB:	EQU	&HF3E8		;the status date / the desk clock's date ("30 SEPTEMBER 2026", 18)
CHBUF:	EQU	&HF3FA		;a character's 6 columns from CHRPAT
BUF1:	EQU	&H1001
BUF2:	EQU	&H1002
TIMEO:	EQU	&H0C00		;byte timeout, roughly 0.1-0.2 s of polling

;===============================================================
; The clock and the desk clock. This part sits below the work buffers;
; build.ts chooses LOWORG (RAMTOP is one below it) and the padding up to
; &HF400, where the entry, the signature and the rest of the monitor are.
;
; Time comes from the CPU's TM register: seconds 0-59 in bits 0-5,
; counting at 1 Hz (checked on the VX-4). The PC sets the date and time
; (SETTIME); the monitor counts on from there while it runs. Nothing
; counts while it is away (a program, BRK, power off), so a restart
; forgets the time until the PC sets it again.
;===============================================================
	ORG	@LOWORG@

; CLKINIT: at start the time is unknown; nothing idle yet
CLKINIT:CAL	GETTM
	LD	$1,&HFF
	PRE	ix,TVALID
	STI	$31,(ix+$31)	;TVALID
	STI	$0,(ix+$31)	;LASTTM
	STI	$31,(ix+$31)	;IDLES
	STI	$1,(ix+$31)	;QUIET
	STI	$31,(ix+$31)	;CLOCK
	ST	$1,(ix+$31)	;SHOWNM
	PRE	ix,CDM		;no countdown, no chooser (the time chosen is kept)
	STI	$31,(ix+$31)	;CDM
	ST	$31,(ix+$31)	;CDSHOW
	RTN

; PCACT: a request from the PC: not idle, and the desk clock gives way
; to the status screen. Keeps $18, $20, $21.
PCACT:	PRE	ix,IDLES
	STI	$31,(ix+$31)	;IDLES
	STI	$31,(ix+$31)	;QUIET
	LD	$0,(ix+$31)	;CLOCK
	ANC	$0,$0
	RTN	Z
	ST	$31,(ix+$31)
	ST	$30,(ix-&H1E)	;DIRTY (IX on CLOCK): the status screen comes back with this request
	RTN

; STRAY: a byte that isn't a request: noise (pulling the cable out makes
; some), the PC's wake-up byte, or what is left of a request lost at 1/16
; speed. The desk clock stays, but at full speed for 6 s, so a request now
; is caught. (Until v26 this called PCACT, and with no request after it the
; clock stayed on the screen but stopped.)
STRAY:	PRE	ix,CLOCK
	LD	$0,(ix+$31)
	ANC	$0,$0
	RTN	Z
	LD	$0,&H07
	ST	$0,(ix+$31)
	RTN

; KEYACT: keys just pressed ($5). The first press only wakes the desk
; clock; otherwise they work the program menu (KACT).
KEYACT:	FST			;full speed for the menu and the redraw
	PRE	ix,IDLES
	ST	$31,(ix+$31)
	PRE	ix,CLOCK
	LD	$0,(ix+$31)
	ANC	$0,$0
	JP	Z,KACT
	ST	$31,(ix+$31)
	LD	$0,$31		;tell the PC
	CAL	EVENT
	JP	DRAW

; 0B SETTIME sec, min, hour, day, month, year (2), weekday (0 = Monday)
CSETT:	SBC	$20,&H08
	JP	NZ,BADLEN
	ANC	$21,$21
	JP	NZ,BADLEN
	LDW	$10,BUF
	LDW	$12,TSEC
	LD	$14,&H08
CS1:	PRE	ix,$10
	LDI	$0,(ix+$31)
	GRE	ix,$10
	PRE	ix,$12
	STI	$0,(ix+$31)
	GRE	ix,$12
	SB	$14,$30
	JR	NZ,CS1
	STI	$30,(ix+$31)	;TVALID (it follows TWDAY)
	CAL	GETTM		;LASTTM: count from now
	ST	$0,(ix+$31)
	PRE	ix,DIRTY	;the time line is redrawn
	ST	$30,(ix+$31)
	CAL	STATE
	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	JP	IDLE

; GETTM: $0 <- TM's seconds, 0-59. A read can catch the counter at 60
; just before it goes back to 0; that counts as 0. (Kept as LASTTM, a 60
; made the next 0 look like 0 seconds gone by, and the count loop in TICK
; then ran 256 times: the clock jumped 4 min 16 s.)
GETTM:	GST	tm,$0
	AN	$0,&H3F
	SBC	$0,&H3C
	RTN	C
	LD	$0,$31
	RTN

; TICK, from the idle loop: when TM's seconds have moved on, count the
; idle and quiet seconds and (once set) the time. Then the desk clock
; comes on after 60 s idle with the arrow on P9 and is redrawn each
; minute; on the status screen the time line is redrawn each minute once
; the link has been quiet for 2 s, so transfers aren't held up.
TICK:	CAL	GETTM
	PRE	ix,LASTTM
	LD	$1,(ix+$31)
	SBC	$0,$1
	RTN	Z
	ST	$0,(ix+$31)
	SB	$0,$1		;seconds gone by, 1-59
	JR	NC,TK1
	AD	$0,&H3C
TK1:	LD	$20,$0
	PRE	ix,IDLES
	CAL	SATADD
	CAL	SATADD		;QUIET
	LD	$2,(ix+&H04)	;CDM (IX on CLOCK): a countdown? (tested here, not
	ANC	$2,$2		;in CDTK: this path is the idle loop's longest
	CAL	NZ,CDTK		;between UART checks) (keeps $20)
	PRE	ix,TVALID
	LD	$0,(ix+$31)
	ANC	$0,$0
	RTN	Z
TK2:	CAL	ADDSEC
	SB	$20,$30
	JR	NZ,TK2
	PRE	ix,CLOCK
	LD	$0,(ix+$31)
	ANC	$0,$0
	JR	NZ,TK4
	LD	$0,(ix-&H1E)	;DIRTY (IX on CLOCK): a full redraw is due (after SHOW): leave it
	ANC	$0,$0
	RTN	NZ
	LD	$0,(ix-&H11)	;SEL (IX on CLOCK)
	SBC	$0,&H09
	JR	NZ,TK3
	LD	$0,(ix-&H02)	;IDLES (IX on CLOCK)
	SBC	$0,&H3C
	JR	C,TK3
	PRE	ix,CLOCK	;a minute idle on P9: the desk clock
	ST	$30,(ix+$31)
	LD	$0,$30		;tell the PC first
	CAL	EVENT
	JR	CLKDRAW
TK3:	PRE	ix,QUIET
	LD	$0,(ix+$31)
	SBC	$0,&H02
	RTN	C
	CAL	NEWMIN
	RTN	Z
	JR	DTUPD
TK4:	SBC	$0,$30		;after a stray byte: down to 1 again, a second a time
	JR	Z,TK5
	SB	$0,$30
	ST	$0,(ix+$31)
TK5:	CAL	NEWMIN
	RTN	Z
	ANC	$0,$0		;$0 = the minute: on the hour the wipe goes first
	JR	NZ,CLKDRAW
	CAL	WIPE
	JR	CLKDRAW

; NEWMIN: NZ if the minute is not the one on the screen
NEWMIN:	PRE	ix,TMIN
	LD	$0,(ix+$31)
	LD	$1,(ix+&H0C)	;SHOWNM (IX on TMIN)
	SBC	$0,$1
	RTN

; SATADD: (ix) + $20, at most 255; IX steps on
SATADD:	LD	$0,(ix+$31)
	AD	$0,$20
	JR	NC,SAT1
	LD	$0,&HFF
SAT1:	STI	$0,(ix+$31)
	RTN

; ADDSEC: one second on: seconds, minutes, hours, then the date
ADDSEC:	PRE	ix,TSEC
	LD	$3,$31
	LD	$2,&H3C
	CAL	INCF		;seconds
	RTN	Z
	LD	$2,&H3C
	CAL	INCF		;minutes
	RTN	Z
	LD	$2,&H18
	CAL	INCF		;hours
	RTN	Z
	PRE	ix,TWDAY	;a new day
	LD	$2,&H07
	CAL	INCF
	CAL	MDAYS
	PRE	ix,TDAY
	LD	$3,$30
	CAL	INCF		;day of the month
	RTN	Z
	LD	$2,&H0D
	CAL	INCF		;month
	RTN	Z
	PRE	ix,TYEAR
	LDIW	$0,(ix+$31)
	ADW	$0,$30
	PRE	ix,TYEAR
	STI	$0,(ix+$31)
	ST	$1,(ix+$31)
	RTN

; INCF: (ix) + 1; at $2 it goes back to $3 and NZ says carry on. IX steps.
INCF:	LD	$4,$31
	LD	$0,(ix+$31)
	AD	$0,$30
	SBC	$0,$2
	JR	C,IF1
	LD	$0,$3
	LD	$4,$30
IF1:	STI	$0,(ix+$31)
	ANC	$4,$4
	RTN

; MDAYS: $2 <- days in this month + 1 (February 29 days when the year
; divides by 4, right from 1901 to 2099)
MDAYS:	PRE	ix,TMON
	LD	$0,(ix+$31)
	LD	$1,$31
	LDW	$4,MLEN
	ADW	$4,$0
	PRE	ix,$4
	LD	$2,(ix+$31)
	AD	$2,$30
	SBC	$0,&H02
	RTN	NZ
	PRE	ix,TYEAR
	LD	$0,(ix+$31)
	AN	$0,&H03
	RTN	NZ
	AD	$2,$30
	RTN
MLEN:	DB	0,31,28,31,30,31,30,31,31,30,31,30,31

; DTUPD: the status screen's time and date, redrawn on their own
DTUPD:	LDW	$8,&H138C	;band 1, x = 144-191
	LDW	$10,&H0030
	CAL	CLRW
	LDW	$8,&H144C	;band 2, x = 144-191
	LDW	$10,&H0030
	CAL	CLRW
	CAL	DTLINE
	CAL	SCRSET
	LDW	$2,DOTDS
	JP	ROMCALL

; DTLINE: the time at the right of band 1 ("14:35", x = 162) and the
; date under it at the right of band 2 ("01/12/26", x = 144), or dashes
; until the PC sets the clock
DTLINE:	PRE	ix,TVALID
	LD	$0,(ix+$31)
	ANC	$0,$0
	JR	NZ,DL1
	LDW	$12,DTBUF
	LDW	$6,MNOTIM
	CAL	COPYZ
	LDW	$12,DATEB
	LDW	$6,MNODAT
	CAL	COPYZ
	JR	DL3
DL1:	LDW	$12,DTBUF
	CAL	PTIME
	CAL	ZERO
	LDW	$12,DATEB
	PRE	ix,TDAY
	LD	$0,(ix+$31)
	CAL	PUT2
	CAL	SLASH
	PRE	ix,TMON
	LD	$0,(ix+$31)
	CAL	PUT2
	CAL	SLASH
	PRE	ix,TYEAR
	LD	$0,(ix+$31)
	SB	$0,&HD0		;2000 = &H07D0: 00-99 for 2000-2099
	CAL	PUT2
	CAL	ZERO
DL3:	CAL	SEEN
	LDW	$8,&H139E	;band 1, x = 162
	LDW	$6,DTBUF
	CAL	TEXT
	LDW	$8,&H144C	;band 2, x = 144
	LDW	$6,DATEB
	JP	TEXT
SLASH:	LD	$0,&H2F
	JP	PUTC

; CLKDRAW: the desk clock: "TUESDAY 14:35" in double-size letters across
; bands 0-1, "1 DECEMBER 2026" under it in band 3, both centred
CLKDRAW:FST			;draw at full speed; WAITA5 slows down again
	LDW	$12,DTBUF
	CAL	PDAY
	CAL	SPACE
	CAL	PTIME
	CAL	ZERO
	LDW	$12,DATEB
	CAL	PDATE
	CAL	ZERO
	CAL	SEEN
	LDW	$8,LEDTP
	LDW	$10,&H0300
	CAL	CLRW
	LDW	$6,DTBUF
	LD	$1,&H0C
	CAL	CENTX
	LDW	$8,LEDTP
	ADW	$8,$0
	LDW	$6,DTBUF
	CAL	BIGTXT
	LDW	$6,DATEB
	LD	$1,&H06
	CAL	CENTX
	LDW	$8,BAND3
	ADW	$8,$0
	LDW	$6,DATEB
	CAL	TEXT
	CAL	CDLEFT		;a countdown: its minutes at the bottom right,
	ANC	$2,$2		;" 5m" or "12m" (x = 173-190)
	JR	Z,CLK9
	LDW	$12,NAMEBUF
	SBC	$2,&H0A
	JR	NC,CLK8
	CAL	SPACE
CLK8:	CAL	CDNUM
	CAL	ZERO
	LDW	$8,&H1529	;band 3, x = 173
	LDW	$6,NAMEBUF
	CAL	TEXT
CLK9:	LDW	$2,DOTDS	;not flagged: the PC doesn't read the desk clock
	JP	ROMCALL

; SEEN: note the minute now on the screen
SEEN:	PRE	ix,TMIN
	LD	$0,(ix+$31)
	ST	$0,(ix+&H0C)	;SHOWNM (IX on TMIN)
	RTN

; PDAY: the weekday's name; PDATE: "1 DECEMBER
; 2026"; PTIME: "14:35"; SPACE and ZERO: one character. All append at
; $12,$13.
PDAY:	PRE	ix,TWDAY
	LD	$0,(ix+$31)
	LDW	$6,DAYS
	CAL	NTH
	LDW	$6,MDAY
	JR	COPYS
PDATE:	PRE	ix,TDAY
	LD	$2,(ix+$31)
	LD	$3,$31
	CAL	TNUM
	CAL	SPACE
	PRE	ix,TMON
	LD	$0,(ix+$31)
	SB	$0,$30
	LDW	$6,MONTHS
	CAL	NTH
	CAL	SPACE
	PRE	ix,TYEAR
	LDIW	$2,(ix+$31)
	JP	TNUM
PTIME:	PRE	ix,THOUR
	LD	$0,(ix+$31)
	CAL	PUT2
	LD	$0,&H3A
	CAL	PUTC
	PRE	ix,TMIN
	LD	$0,(ix+$31)
PUT2:	LD	$1,$31		;two digits
P21:	SBC	$0,&H0A
	JR	C,P22
	SB	$0,&H0A
	AD	$1,$30
	JR	P21
P22:	LD	$2,$0
	LD	$0,$1
	CAL	PUTDIG
	LD	$0,$2
	JP	PUTDIG

; NTH: append the $0th of the 0-terminated texts from $6,$7 at $12,$13
; (it goes on into COPYS with IX on the text)
NTH:	PRE	ix,$6
NT0:	ANC	$0,$0
	JR	Z,CP1
NT1:	LDI	$1,(ix+$31)
	ANC	$1,$1
	JR	NZ,NT1
	SB	$0,$30
	JR	NT0

; COPYS: append the text at $6,$7 (not its 0) at $12,$13
COPYS:	PRE	ix,$6
CP1:	LDI	$0,(ix+$31)
	ANC	$0,$0
	RTN	Z
	CAL	PUTC
	JR	CP1

; CLRW: clear $10,$11 (at least 2) bytes from $8,$9: a 0 in the first,
; then a block move one byte up spreads it
CLRW:	PST	ua,&H55		;IZ in bank 1 for the move
	PRE	ix,$8
	ST	$31,(ix+$31)
	LDW	$0,$8
	ADW	$0,$30
	PRE	iz,$0
	ADW	$8,$10
	SBW	$8,$30
	SBW	$8,$30
	PRE	iy,$8		;the last source byte
	BUP
	PST	ua,&HD5
	PRE	iz,&H0002
	RTN

; MENUD: the arrow moved: bands 1-3 only
MENUD:	LDW	$8,BAND1
	LDW	$10,&H0240
	CAL	CLRW
	JP	DRMENU

; CENTX: $0,$1 <- the column that centres the text at $6,$7, $1 dots a
; character, on the 192-dot line
CENTX:	PRE	ix,$6
	LD	$2,$31
CX1:	LDI	$0,(ix+$31)
	ANC	$0,$0
	JR	Z,CX2
	AD	$2,$1
	JR	CX1
CX2:	LD	$0,$31
CX3:	SBC	$2,&HC0
	JR	NC,CX4
	AD	$2,&H02
	AD	$0,$30
	JR	CX3
CX4:	LD	$1,$31
	RTN

; BIGTXT: the text at $6,$7 in double-size bold letters (the ROM's font
; with every dot doubled: 12 x 16 dots, then each column also ORed into
; the next, so strokes are 3 dots wide with a 1-dot gap between letters)
; from band 0, column $8,$9, into band 1
BIGTXT:	PRE	ix,$6
	LDI	$16,(ix+$31)
	GRE	ix,$6
	ANC	$16,$16
	RTN	Z
	PHSM	$9,4		;$6-$9
	LDW	$2,CHBUF	;CHRPAT: character $16, 6 columns at $2,$3
	LDW	$4,CHRPAT
	CAL	ROMC4
	PPSM	$6,4
	LDW	$10,CHBUF
	LD	$14,&H06
	LD	$18,$31		;the column before, for the bold
	LD	$19,$31
BG1:	PRE	ix,$10
	LDI	$0,(ix+$31)
	GRE	ix,$10
	LD	$2,$0
	DID	$2		;the top 4 dots
	CAL	DBLN
	LD	$12,$2
	LD	$2,$0
	AN	$2,&H0F		;the bottom 4
	CAL	DBLN
	LD	$13,$2
	PRE	ix,$8
	LD	$0,$12		;bold: the first of the two columns takes in
	OR	$0,$18		;the one before
	STI	$0,(ix+$31)
	ST	$12,(ix+$31)
	LDW	$4,$8
	LDW	$2,&H00C0	;the same columns in band 1
	ADW	$4,$2
	PRE	ix,$4
	LD	$0,$13
	OR	$0,$19
	STI	$0,(ix+$31)
	ST	$13,(ix+$31)
	LD	$18,$12
	LD	$19,$13
	ADW	$8,$30
	ADW	$8,$30
	SB	$14,$30
	JR	NZ,BG1
	JR	BIGTXT

; DBLN: $2 <- the 4 dots in $2 (bit 3 = top), each doubled
DBLN:	LD	$3,$31
	LDW	$4,DBLT
	ADW	$4,$2
	PRE	ix,$4
	LD	$2,(ix+$31)
	RTN
DBLT:	DB	&H00,&H03,&H0C,&H0F,&H30,&H33,&H3C,&H3F,&HC0,&HC3,&HCC,&HCF,&HF0,&HF3,&HFC,&HFF

DAYS:	DB	&H4D,&H4F,&H4E,0	;MON(DAY): PDAY adds the DAY
	DB	&H54,&H55,&H45,&H53,0	;TUES
	DB	&H57,&H45,&H44,&H4E,&H45,&H53,0	;WEDNES
	DB	&H54,&H48,&H55,&H52,&H53,0	;THURS
	DB	&H46,&H52,&H49,0	;FRI
	DB	&H53,&H41,&H54,&H55,&H52,0	;SATUR
	DB	&H53,&H55,&H4E,0	;SUN
MDAY:	DB	&H44,&H41,&H59,0	;DAY
MONTHS:	DB	&H4A,&H41,&H4E,&H55,&H41,&H52,&H59,0	;JANUARY
	DB	&H46,&H45,&H42,&H52,&H55,&H41,&H52,&H59,0	;FEBRUARY
	DB	&H4D,&H41,&H52,&H43,&H48,0	;MARCH
	DB	&H41,&H50,&H52,&H49,&H4C,0	;APRIL
	DB	&H4D,&H41,&H59,0	;MAY
	DB	&H4A,&H55,&H4E,&H45,0	;JUNE
	DB	&H4A,&H55,&H4C,&H59,0	;JULY
	DB	&H41,&H55,&H47,&H55,&H53,&H54,0	;AUGUST
	DB	&H53,&H45,&H50,&H54,&H45,&H4D,&H42,&H45,&H52,0	;SEPTEMBER
	DB	&H4F,&H43,&H54,&H4F,&H42,&H45,&H52,0	;OCTOBER
	DB	&H4E,&H4F,&H56,&H45,&H4D,&H42,&H45,&H52,0	;NOVEMBER
	DB	&H44,&H45,&H43,&H45,&H4D,&H42,&H45,&H52,0	;DECEMBER
;---------------------------------------------------------------
; The countdown. On P9, up shows the chooser on band 2 ("Countdown <
; 10m > EXE"), down puts it away and stops a countdown; while it shows,
; left and right pick the time (CDTAB, then custom: two digits typed)
; and EXE starts it and goes straight to the desk clock, which shows the
; minutes left at the bottom right. It counts with the clock's seconds
; (TICK), on the status screen too ("Countdown 12m" on P9's line); at 0
; three beeps. CDM is the minutes shown (rounded up), CDS the seconds
; until that goes down (1-60). The variables, in order from CDS: CDS,
; CDM, CDSHOW, CDOPT, CDT, CDU, DIGIT.
;---------------------------------------------------------------
; CDKEY (from KACT): the keys just pressed ($5) on P9: bit 4 up, 5
; down, 6 a digit (DIGIT), 0 left, 1 right, 2 EXE. Without the chooser
; up, left, right and EXE go on to the program menu (KA0).
CDKEY:	PRE	ix,SEL
	LD	$0,(ix+$31)
	SBC	$0,&H09
	JR	Z,CK0
	ANC	$5,&H07		;elsewhere only left, right and EXE count (KA0
	RTN	Z		;takes anything else for EXE)
	JP	KA0
CK0:	PRE	ix,CDS
	ANC	$5,&H20		;down: no countdown, no chooser
	JR	Z,CK1
	ST	$31,(ix+$30)	;CDM
	ST	$31,(ix+&H02)	;CDSHOW
	JP	MENUD
CK1:	ANC	$5,&H10		;up: the chooser
	JR	Z,CK2
	ST	$30,(ix+&H02)
	JP	MENUD
CK2:	LD	$1,(ix+&H02)
	ANC	$1,$1
	JP	Z,KA0
	LD	$0,(ix+&H03)	;CDOPT
	ANC	$5,&H01		;left: the time before, round from 1m to custom
	JR	Z,CK3
	SB	$0,$30
	JR	NC,CK4
	LD	$0,&H08
	JR	CK4
CK3:	ANC	$5,&H02		;right: the next
	JR	Z,CK5
	AD	$0,$30
	SBC	$0,&H09
	JR	C,CK4
	LD	$0,$31
CK4:	ST	$0,(ix+&H03)
	JP	MENUD
CK5:	ANC	$5,&H40		;a digit (custom): the units become the tens
	JR	Z,CK6
	LD	$0,(ix+&H05)	;CDU
	ST	$0,(ix+&H04)	;CDT
	LD	$0,(ix+&H06)	;DIGIT
	ST	$0,(ix+&H05)
	JP	MENUD
CK6:	ANC	$5,&H04		;EXE: start it
	RTN	Z
	CAL	CDPICK
	ANC	$0,$0		;(custom 00: nothing)
	RTN	Z
	ST	$0,(ix+$30)	;CDM
	LD	$0,&H3C
	ST	$0,(ix+$31)	;CDS: a minute to the next
	ST	$31,(ix+&H02)	;the chooser goes
	PRE	ix,TVALID	;straight to the desk clock, once it knows the time
	LD	$0,(ix+$31)
	ANC	$0,$0
	JP	Z,MENUD
	PRE	ix,CLOCK
	ST	$30,(ix+$31)
	LD	$0,$30		;tell the PC (the event carries the countdown)
	CAL	EVENT
	JP	CLKDRAW

; CDPICK: $0 <- the minutes the chooser shows: CDTAB's, or custom's
; (CDT x 10 + CDU). IX on CDS.
CDPICK:	LD	$0,(ix+&H03)	;CDOPT
	SBC	$0,&H08
	JR	C,CP2
	LD	$0,(ix+&H04)
	AD	$0,$0
	LD	$1,$0
	AD	$0,$0
	AD	$0,$0
	AD	$0,$1
	LD	$1,(ix+&H05)
	AD	$0,$1
	RTN
CP2:	LD	$1,$31
	LDW	$2,CDTAB
	ADW	$2,$0
	LD	$0,($2)
	RTN
CDTAB:	DB	1,2,5,10,20,30,45,60

; CDTK (TICK, when CDM $2 > 0): the countdown, $20 seconds on (1-59).
; When the minutes go down: at 0 the alarm (telling the PC, event 4),
; then the redraw: the desk clock, or the status screen (flagged for the
; PC). Done here, not tested for in WAITA5's loop: every test there
; makes a key slower to notice at 1/16 speed. Keeps $20.
CDTK:	PRE	ix,CDS
	LD	$0,(ix+$31)	;CDS
	SB	$0,$20
	JR	C,CT1
	JR	NZ,CT3
CT1:	AD	$0,&H3C		;a minute less
	SB	$2,$30
	ST	$2,(ix+$30)
	ST	$0,(ix+$31)
	PHS	$20
	CAL	CT2
	PPS	$20
	RTN
CT3:	ST	$0,(ix+$31)
	RTN
CT2:	ANC	$2,$2
	JR	NZ,CC1
	FST			;(the desk clock waits at 1/16 speed)
	LD	$0,&H04
	CAL	EVENT
	CAL	ALARM
CC1:	PRE	ix,CLOCK
	LD	$0,(ix+$31)
	ANC	$0,$0
	JP	NZ,CLKDRAW
	CAL	SCRSET
	JP	MENUD

; ALARM: three beeps (BEEPLO's), 0.15 s apart
ALARM:	LD	$14,&H03
AL1:	CAL	BEEPLO
	LDW	$10,&H1B00
AL2:	SBW	$10,$30
	JR	NZ,AL2
	SB	$14,$30
	JR	NZ,AL1
	RTN

; CDLINE (DRMENU): band 2's left on P9: the chooser "Countdown < 10m >
; EXE" (custom: "< 07m >", an hour: "< 1h >") while it is up, else
; "Countdown 12m" while one runs
CDLINE:	PRE	ix,SEL
	LD	$0,(ix+$31)
	SBC	$0,&H09
	RTN	NZ
	LDW	$12,NAMEBUF
	LDW	$6,MCOUNT
	CAL	COPYS		;"Countdown "
	CAL	CDLEFT
	LD	$0,(ix+&H02)	;the chooser?
	ANC	$0,$0
	JR	NZ,CL2
	ANC	$2,$2		;a countdown?
	RTN	Z
	LDW	$22,MEND	;nothing after its minutes
	JR	CL5
CL2:	LDW	$22,MCGT	;" > EXE" after the time
	LDW	$6,MCLT
	CAL	COPYS		;"< "
	CAL	CDLEFT		;(IX on CDS)
	CAL	CDPICK
	LD	$2,$0
	LD	$1,(ix+&H03)
	SBC	$1,&H08
	JR	NZ,CL3
	CAL	PUT2		;custom: two digits
	CAL	MCHM
	JR	CL7
CL3:	SBC	$0,&H3C
	JR	NZ,CL5
	LDW	$6,M1H
	CAL	COPYS
	JR	CL7
CL5:	CAL	CDNUM
CL7:	LDW	$6,$22
	CAL	COPYS
	CAL	ZERO
	LDW	$8,BAND2
	LDW	$6,NAMEBUF
	JP	TEXT
MCOUNT:	DB	&H43,&H6F,&H75,&H6E,&H74,&H64,&H6F,&H77,&H6E,&H20,0	;"Countdown "
MCLT:	DB	&H3C,&H20,0		;"< "
M1H:	DB	&H31,&H68,0		;"1h"
MCGT:	DB	&H20,&H3E,&H20,&H45,&H58,&H45	;" > EXE"
MEND:	DB	0

; DIGKEYS (the end of KEYS): with the custom chooser up, a digit key held
; sets bit 6 of $4 and DIGIT. DIGT: each digit's key line and contact.
; A byte waiting from the PC returns at once, as in KEYS.
DIGKEYS:PRE	ix,CDS
	LD	$0,(ix+&H03)	;custom?
	SBC	$0,&H08
	RTN	NZ
	LD	$0,(ix+&H02)	;the chooser up?
	ANC	$0,$0
	RTN	Z
	PRE	ix,DIGT
	LD	$5,$31		;the digit
DK1:	LDI	$2,(ix+$31)
	LDI	$3,(ix+$31)
	CAL	KROW
	RTN	Z
	ANC	$0,$3
	JR	NZ,DK2
	AD	$5,$30
	SBC	$5,&H0A
	JR	C,DK1
	RTN
DK2:	OR	$4,&H40
	PRE	ix,DIGIT
	ST	$5,(ix+$31)
	RTN
DIGT:	DB	9,&H04, 7,&H04, 8,&H02, 8,&H01, 5,&H04	;0-4: key line, contact
	DB	7,&H02, 7,&H01, 3,&H04, 6,&H02, 6,&H01	;5-9

; SHOWX: the character cells holding column $0 (0-190), in all four
; bands, to the LCD through the ROM's own character display (&H026E,
; with IX on the cell's 6 bytes and $4 its position 0-127). That leaves
; the display on, as when a typed character is shown. It loads the
; bytes into $5-$10, so the pointer is kept in $18,$19.
SHOWX:	LD	$12,$31		;the cell: column / 6
	LD	$14,$0
SX1:	SBC	$0,&H06
	JR	C,SX2
	SB	$0,&H06
	AD	$12,$30
	JR	SX1
SX2:	SB	$14,$0		;its first column
	LD	$15,$31
	LDW	$18,LEDTP
	ADW	$18,$14
SX3:	PRE	ix,$18
	LD	$4,$12
	LDW	$2,&H026E
	CAL	ROMCALL
	LDW	$2,&H00C0
	ADW	$18,$2
	AD	$12,&H20	;the same cell a band lower, up to position 127
	SBC	$12,&H80
	JR	C,SX3
	RTN
LOWEND:
	DS	@PAD@		;up to &HF400 (the work buffers sit in here)

	START	MAIN

	JP	MAIN		;&HF400
SIG:	DB	&H56,&H58,&H4D,&H4F,&H4E	;&HF403 "VXMON"
VER:	DB	27		;&HF408 version
BUILD:	DB	0,0		;&HF409 build id, filled in by build.ts
SAVEIE:	DB	0		;&HF40B IE before MODE110 cleared it
SCRFLAG:DB	0		;1 = the screen changed since the PC last read it
CMDLEN:	DB	0,0,0		;command and length, kept across a display call
DIRTY:	DB	0		;1 = redraw the whole status screen with the next STATE
; What the status screen shows, gathered by STATE (NEWST) and as last
; drawn (SHOWN, 6 bytes on); a redraw happens when they differ.
NEWST:	DB	0,0		;free bytes
NEWSTA:	DB	0,0,0		;program areas in use (bit 0 = P0), battery ok
PCON:	DB	0		;PC attached (set by HELLO)
SHOWN:	DB	0,0
SAREAS:	DB	0,0
SBATT:	DB	0
SPCON:	DB	0
; The program menu on the calculator's own keys: <- and -> move the arrow
; under the P0-P9 dots, the title line names the program, EXE runs it.
SEL:	DB	9		;the area the arrow points at (P9: the monitor's title)
RUNOK:	DB	0		;1 = the selected area holds a program EXE can run
; Keys (bit 0 <-, 1 ->, 2 EXE): as last read, the scans left until that
; counts as settled, and the settled state
KRAW:	DB	0
KCNT:	DB	0
KPREV:	DB	0
; The clock (set by SETTIME, in this order), then the idle counters
TSEC:	DB	0
TMIN:	DB	0
THOUR:	DB	0
TDAY:	DB	1
TMON:	DB	1
TYEAR:	DB	0,0
TWDAY:	DB	0		;0 = Monday
TVALID:	DB	0		;1 = the PC has set the time since the start
LASTTM:	DB	0		;TM's seconds when last counted
IDLES:	DB	0		;seconds without keys or the PC (up to 255)
QUIET:	DB	0		;seconds since the PC's last request (up to 255)
CLOCK:	DB	0		;1 = the desk clock is showing; 2-7: and at full speed (STRAY)
SHOWNM:	DB	0		;the minute the screen shows
WIPEX:	DB	0		;the wipe's column
; The countdown (in this order: IX on CDS reaches them all)
CDS:	DB	0		;the seconds until CDM goes down (1-60)
CDM:	DB	0		;the minutes left, rounded up; 0 = no countdown
CDSHOW:	DB	0		;1 = the chooser is on P9's line
CDOPT:	DB	3		;the time chosen: 0-7 from CDTAB (3: 10m), 8 = custom
CDT:	DB	0		;the custom minutes typed: tens
CDU:	DB	0		;and units
DIGIT:	DB	0		;the digit key held (KEYS: bit 6)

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
	PRE	ix,SEL		;the arrow starts at P9
	LD	$0,&H09
	ST	$0,(ix+$31)
	PRE	ix,KRAW		;count every key as held, so one still down
	LD	$0,&H07		;from starting (EXE after MODE110) does nothing
	STI	$0,(ix+$31)
	STI	$31,(ix+$31)
	ST	$0,(ix+$31)
	CAL	CLKINIT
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

	CAL	PCACT		;not idle; the desk clock gives way
	SBC	$18,&H0A	;SHOW draws the screen itself:
	JP	Z,CSHOW		;no status redraw in between
	CAL	STATE		;redraw if anything shown has changed

	SBC	$18,&H01
	JR	Z,CINFO
	SBC	$18,&H02
	JR	Z,CREAD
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
	SBC	$18,&H0B
	JP	Z,CSETT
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
	PRE	iz,BUF2		;source: BUF+2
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
	SBC	$0,&H02
	JR	NZ,HL1
	CAL	BEEPLO
HL1:	CAL	STATE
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
	JR	SHWEND
SHWEND:	PRE	ix,DIRTY	;the next other command redraws the status
	ST	$30,(ix+$31)
	CAL	SCRSET
	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
	JP	IDLE


;---------------------------------------------------------------
; 06 QUIT: reply, let it go out, then leave through END's code
;---------------------------------------------------------------
CQUIT:	LD	$19,$31
	XRW	$26,$26
	CAL	REPLY
BRKX:	FST			;BRK: tell the PC, then leave
	LD	$0,&H02
	CAL	EVENT
EXIT:	FST			;BASIC at full speed
	CAL	LEAVE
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
RUNAREA:LD	$4,$22		;$4,$5 <- &H18A7 + 2 * area (EXE on the menu comes here)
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
	CAL	LEAVE
	PRE	ix,SAVEIE
	LD	$0,(ix+$31)
	PST	ie,$0		;IE as it was before MODE110
	PRE	us,&H1CD0
	XRW	$17,$17		;start line 0: the first line
	PST	ua,&H54		;takes effect after the next fetch
	JP	&H3538		;RUN, after its syntax checks

; LEAVE: let the last reply byte go out, switch the UART off with the
; ROM's gate-array reset (&H8342, as CLOSE does) and clear the screen
LEAVE:	CAL	TXIDLE		;last byte handed to the UART
	LDW	$10,&H0200	;then about 2 byte times for it to go out
LV1:	SBW	$10,$30
	JR	NZ,LV1
	LDW	$2,&H8342
	CAL	RCALLIO
	LDW	$2,&H2ADF
	JP	RCALL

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
; EVENT: send event $0 to the PC unasked (5B, $0, length 2, the
; countdown's CDS and CDM, the checksums), if a PC program is attached
EVENT:	PRE	ix,PCON
	LD	$1,(ix+$31)
	ANC	$1,$1
	RTN	Z
	XR	$16,$16
	XR	$17,$17
	LD	$19,$0
	LD	$0,&H5B
	CAL	PUTB
	LD	$0,$19
	CAL	PUTCK
	LD	$0,&H02
	CAL	PUTCK
	LD	$0,$31
	CAL	PUTCK
	PRE	ix,CDS
	LDI	$0,(ix+$31)
	CAL	PUTCK
	LD	$0,(ix+$31)
	CAL	PUTCK
	LD	$0,$16
	CAL	PUTB
	LD	$0,$17
	JR	PUTB

;---------------------------------------------------------------
; BEEPLO: a low beep, about 440 Hz for 0.2 s: the buzzer bits of port PD
; (7-6, at medium volume) toggled in a timed loop, as MUSIC does. One half
; cycle is about 60 + 21 x &H2E CPU cycles at 921.6 kHz
BEEPLO:	GPO	$17		;PD as it was, for afterwards
	LD	$16,$17
	AN	$16,&H7F
	OR	$16,&H40
	LDW	$4,&H00B0	;176 half cycles
BP1:	XR	$16,&HC0
	PST	pd,$16
	LD	$6,&H2E
BP2:	SB	$6,$30
	JR	NZ,BP2
	SBW	$4,$30
	JR	NZ,BP1
	PST	pd,$17
	RTN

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
; BRK leaves the monitor; <-, -> and EXE work the program menu (KACT).
; From a byte's arrival to its read must stay under a byte time (the
; next one overruns it), so the UART is checked here too, after the key
; scan's end.
WAITA5:	CAL	STAT
	ANC	$0,&H02
	JR	NZ,WA2
	PRE	ix,CLOCK	;the desk clock (CLOCK = 1) waits at 1/16 speed (SLW), the
	LD	$0,(ix+$31)	;rest at full speed, and so does a key being pressed or let go
	SBC	$0,$30
	JR	NZ,WA0
	PRE	ix,KRAW
	LD	$0,(ix+$31)	;KRAW
	LD	$1,(ix+$30)	;KCNT
	OR	$0,$1
	JR	NZ,WA0
	SLW
	JR	WA1
WA0:	FST
WA1:	CAL	STAT
	ANC	$0,&H02
	JR	NZ,WA2
	CAL	TICK		;the clock
	LD	$2,$30		;key line 1, BRK = bit 7 (KROW checks the UART
	CAL	KROW		;first: TICK to KEYS is otherwise too long)
	JR	Z,WA2
	ANC	$0,&H80
	JP	NZ,BRKX
	CAL	KEYS		;$4 <- the menu keys held
	ANC	$15,$15		;a byte came in meanwhile: take it at once
	JR	NZ,WA2		;($0 = the UART status)
	PRE	ix,KRAW
	LD	$5,(ix+$31)
	ST	$4,(ix+$31)
	SBC	$5,$4
	JR	Z,WA4
	LD	$5,&H0A		;changed: it counts after 10 steady scans
	ST	$5,(ix+$30)	;(about 10 ms), so bounce can't step twice
	FST			;(as WAITA5 would: no slow pass first)
	JR	WAITA5
WA4:	LD	$5,(ix+$30)	;KCNT
	ANC	$5,$5
	JR	Z,WAITA5	;settled and dealt with already
	SB	$5,$30
	ST	$5,(ix+$30)
	JR	NZ,WAITA5
	LD	$5,(ix+&H02)	;settled now: the keys newly down
	ST	$4,(ix+&H02)
	XR	$5,&HFF
	AN	$5,$4
	JR	Z,WAITA5
	CAL	KEYACT
	JR	WAITA5
WA2:	FST			;a byte: full speed for the request
	ANC	$0,&H38		;a bad byte while idle: clear the error, skip it
	JR	Z,WA3
	LD	$0,(iz+$31)
	CAL	ERRCLR
	JR	WA5
WA3:	LD	$0,(iz+$31)
	SBC	$0,&HA5
	RTN	Z
WA5:	CAL	STRAY		;a stray byte: full speed for a while (an A5 caught at
	JR	WAITA5		;1/16 speed is lost; the retry works)

;---------------------------------------------------------------
; KEYS: $4 <- the menu keys held: bit 0 <- (line 3, &H10), bit 1 ->
; (line 2, &H08), bit 2 EXE (line 9, KY bit 14), bit 3 ^ (line 6, KY
; bit 15), bit 4 up (line 3, &H20), bit 5 down (line 2, &H10), bit 6 a
; digit (DIGKEYS, only for the countdown's custom time). The UART is checked
; before each line; if a byte is waiting it returns at once with $15 = 1
; and $0 = the UART status ($4 is then not valid): at 9600 baud the next
; byte follows about 1 ms after the A5, so it must be read promptly.
;---------------------------------------------------------------
KEYS:	LD	$15,$31
	LD	$4,$31
	LD	$2,&H03
	CAL	KROW
	RTN	Z		;a byte is waiting
	ANC	$0,&H10
	JR	Z,KS0
	OR	$4,&H01
KS0:	ANC	$0,&H20		;up
	JR	Z,KS1
	OR	$4,&H10
KS1:	LD	$2,&H02
	CAL	KROW
	RTN	Z
	ANC	$0,&H08
	JR	Z,KS1A
	OR	$4,&H02
KS1A:	ANC	$0,&H10		;down
	JR	Z,KS2
	OR	$4,&H20
KS2:	LD	$2,&H09
	CAL	KROW
	RTN	Z
	ANC	$1,&H40
	JR	Z,KS3
	OR	$4,&H04
KS3:	LD	$2,&H06
	CAL	KROW
	RTN	Z
	ANC	$1,&H80
	JR	Z,KS4
	OR	$4,&H08
KS4:	JP	DIGKEYS		;and the digits, for the countdown
; KROW: $0,$1 <- KY with key line $2 driven (NZ), unless a good byte is
; waiting: then Z, $15 = 1 and $0 = the UART status. (A bad byte can wait:
; noise without end must not lock the keys out.)
KROW:	CAL	STAT
	AN	$0,&H3A
	SBC	$0,&H02
	JR	NZ,KR1
	LD	$15,$30
	RTN
KR1:	PST	ia,$2
	GRE	ky,$0
	RTN

; KACT: act on the keys just pressed ($5). ^ asks the PC to say hello
; again (event 3: its logo and credits); <- and -> move the arrow
; (round from P0 to P9 and back) and redraw; EXE runs the selected area
; once the key is let go, if it holds a program (not P9, the launcher).
KACT:	ANC	$5,&H08
	JP	Z,CDKEY		;the countdown's keys on P9, then KA0
	LD	$0,&H03
	JP	EVENT		;(nothing goes out unless a PC said HELLO)
KA0:	PRE	ix,SEL
	LD	$0,(ix+$31)
	ANC	$5,&H01
	JR	Z,KA1
	SB	$0,$30
	JR	NC,KA3
	LD	$0,&H09
	JR	KA3
KA1:	ANC	$5,&H02
	JR	Z,KA4
	AD	$0,$30
	SBC	$0,&H0A
	JR	C,KA3
	LD	$0,$31
KA3:	ST	$0,(ix+$31)
	JP	MENUD		;not through STATE: the arrow and the name aren't
				;flagged as a screen change, so the PC doesn't read them
KA4:	PRE	ix,RUNOK
	LD	$0,(ix+$31)
	ANC	$0,$0
	RTN	Z
	LD	$2,&H09		;wait for EXE to be let go, so the program
KA5:	PST	ia,$2		;doesn't see it
	GRE	ky,$0
	ANC	$1,&H40
	JR	NZ,KA5
	LDW	$10,&H0800	;and for it to stop bouncing (about 45 ms)
KA6:	SBW	$10,$30
	JR	NZ,KA6
	PRE	ix,SEL
	LD	$22,(ix+$31)
	JP	RUNAREA		;leaves for BASIC: never returns

; CDLEFT: $2 <- the countdown's minutes left (0: none); IX on CDS
CDLEFT:	PRE	ix,CDS
	LD	$2,(ix+$30)
	RTN
; CDNUM: $2 minutes and "m", appended at $12,$13
CDNUM:	LD	$3,$31
	CAL	TNUM
MCHM:	LD	$0,&H6D
	JP	PUTC

; SPACE and ZERO (for CLKDRAW and the time line): one character
SPACE:	LD	$0,&H20
	JP	PUTC
ZERO:	LD	$0,$31
	JP	PUTC

;---------------------------------------------------------------
; WIPE: on the hour, before the desk clock is redrawn: a line 6 dots
; wide sweeps from the left edge to the right (its front edge at
; columns 0-190), clearing the screen behind it. CLKDRAW then clears
; the line and draws the clock afresh. Each step sends only the
; character cells it changed (SHOWX), then waits: 191 steps in about
; 3 s. A byte from the PC stops it, so the request isn't held up. The
; ROM may use $0-$29: the column is kept in WIPEX.
; (v22 showed each step with DOTDS: on the VX-4 that keeps the display
; switched off, so the screen only went blank. And a line 1 dot wide
; moving each 16 ms is too quick for the LCD to darken: 6 dots are lit
; for about 95 ms each.)
;---------------------------------------------------------------
WIPE:	FST
	PRE	ix,WIPEX
	ST	$31,(ix+$31)
WP1:	PRE	ix,WIPEX
	LD	$0,(ix+$31)
	LD	$1,$31
	LDW	$8,LEDTP
	ADW	$8,$0		;column x in band 0
	LD	$4,&H04
	LDW	$10,&H00C0
	LD	$5,&H06
WP2:	PRE	ix,$8
	LD	$2,&HFF
	ST	$2,(ix+$31)	;the line's front edge
	SBC	$0,$5
	JR	C,WP3
	ST	$31,(ix-$5)	;6 columns behind: cleared
WP3:	ADW	$8,$10		;the next band
	SB	$4,$30
	JR	NZ,WP2
	CAL	SHOWX		;to the LCD: the cells of column x
	PRE	ix,WIPEX
	LD	$0,(ix+$31)
	SB	$0,&H06
	JR	C,WP4
	CAL	SHOWX		;and of x - 6
WP4:	LDW	$10,&H0100	;the pace
WP5:	SBW	$10,$30
	JR	NZ,WP5
	CAL	STAT
	ANC	$0,&H02
	RTN	NZ		;a byte from the PC: stop
	PRE	ix,WIPEX
	LD	$0,(ix+$31)
	AD	$0,$30
	ST	$0,(ix+$31)
	SBC	$0,&HBF
	JR	C,WP1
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
	JR	RCBACK
RCIO:	LDW	$0,&H5323
	PHSW	$1
	PST	ua,&HD4
	JP	$2

;---------------------------------------------------------------
; ROMC4: calling a ROM routine whose own arguments need $2,$3 (CHRPAT's
; destination): the routine address goes in $4,$5 instead.
;---------------------------------------------------------------
ROMC4:	CAL	RC4
	JR	RCBACK

; ROMCALL: RCALL and then restore the monitor's state (RCALLIO and
; ROMC4 end here too)
ROMCALL:CAL	RCALL
RCBACK:	PST	ua,&HD5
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
;   band 1  VX-4 Monitor vn                            14:35
;           (with the arrow on P0-P8: that program's name)
;   band 2  EXE to run on a program                   01/12/26
;           (the time and date by DTLINE, redrawn each minute)
;   band 3  P0-P9: a filled dot for each area holding a program, and
;           the menu arrow at the selected one
; STATE gathers what the screen shows and redraws only when that has
; changed, so an idle link stays quiet and transfers aren't slowed.
;---------------------------------------------------------------
LEDTP:	EQU	&H123C
LEDTP1:	EQU	&H123D
BAND1:	EQU	&H12FC
BAND2:	EQU	&H13BC
BAND3:	EQU	&H147C
DOTDS:	EQU	&H930F		;ROM: copy LEDTP to the LCD
CHRPAT:	EQU	&H0336		;ROM: 6-column dot pattern of $16 at $2,$3

; SCRINIT: the first screen
SCRINIT:PRE	ix,DIRTY
	ST	$30,(ix+$31)
	JR	STATE

; PUTC: append $0 at $12,$13 (IX is left alone, so text can be copied
; through it)
PUTC:	ST	$0,($12)
	ADW	$12,$30
	RTN

; PUTDIG: append the digit $0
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
	LD	$0,(ix-&H05)	;DIRTY (IX on NEWSTA+2)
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

; DRAW: the whole status screen from SHOWN, the menu and the clock
DRAW:	LDW	$8,LEDTP	;clear the dot image
	LDW	$10,&H0300
	CAL	CLRW
	CAL	ICONS		;band 0's icons (ICTAB)
	LDW	$8,&H1247	;x = 11: the speed
	LDW	$2,&H2580	;9600
	CAL	SNUM
	LDW	$8,&H1283	;x = 71: free bytes
	PRE	ix,SHOWN
	LDI	$2,(ix+$31)
	LD	$3,(ix+$31)
	CAL	SNUM
	LD	$0,&H0A		;B
	CAL	SDIG
	CAL	GAUGE		;x = 114-148
; MENUD comes in here after clearing bands 1-3: the arrow moved
DRMENU:	CAL	DTLINE		;the time and date at the right
	PRE	ix,RUNOK	;band 1: the title, or the selected program
	ST	$31,(ix+$31)
	LDW	$6,MTITLE
	PRE	ix,SEL
	LD	$0,(ix+$31)
	SBC	$0,&H09
	JR	Z,DR6
	CAL	GETNAME
	LDW	$6,NAMEBUF
DR6:	LDW	$8,BAND1
	CAL	TEXT
	PRE	ix,RUNOK
	LD	$0,(ix+$31)
	ANC	$0,$0
	JR	Z,DR7
	LDW	$8,BAND2	;band 2, x = 0: how to run it
	LDW	$6,MEXE
	CAL	TEXT
DR7:	CAL	CDLINE		;on P9: the countdown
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
	LDW	$8,&H147E	;band 3, x = 2 + 19 * SEL: the menu arrow
	PRE	ix,SEL
	LD	$14,(ix+$31)
	LDW	$0,&H0013
DR8:	ANC	$14,$14
	JR	Z,DR9
	ADW	$8,$0
	SB	$14,$30
	JR	DR8
DR9:	LDW	$6,IARROW
	LD	$5,&H03
	CAL	BLIT
	LDW	$2,DOTDS	;show it
	JP	ROMCALL

; BLIT: copy $5 column bytes from $6,$7 to $8,$9 (both advance)
BLIT:	LD	$0,($6)	;(IX is left alone: ICONS walks its table with it)
	ADW	$6,$30
	ST	$0,($8)
	ADW	$8,$30
	SB	$5,$30
	JR	NZ,BLIT
	RTN

; ICONS: band 0's icons from ICTAB: the column (LEDTP's low byte + x; 0
; ends it), the width, the picture and a flag variable (0: none). With
; the flag set, the picture after it (the same width) is drawn instead:
; the PC attached, the battery good.
ICONS:	PRE	ix,ICTAB
IC1:	LDI	$8,(ix+$31)
	ANC	$8,$8
	RTN	Z
	LD	$9,&H12
	LDI	$5,(ix+$31)
	LDIW	$6,(ix+$31)
	LDIW	$0,(ix+$31)
	ANC	$1,$1
	JR	Z,IC2
	LD	$0,($0)
	ANC	$0,$0
	JR	Z,IC2
	LD	$2,$5
	LD	$3,$31
	ADW	$6,$2
IC2:	CAL	BLIT
	JR	IC1
ICTAB:	DB	&H3C,&H09	;x = 0: the link
	DW	ILINK
	DW	0
	DB	&H5B,&H09	;x = 31: the PC attached or not
	DW	IPCOFF
	DW	SPCON
	DB	&H78,&H09	;x = 60: memory
	DW	IMEM
	DW	0
	DB	&HA2,&H0C	;x = 102: the bar's start, S and B
	DW	ISYSB
	DW	0
	DB	&HD1,&H07	;x = 149: the bar's end and M
	DW	IMONB
	DW	0
	DB	&HED,&H0D	;x = 177: the battery, low or good
	DW	IBATLOW
	DW	SBATT
	DB	0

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

; SNUM: $2,$3 in small decimal digits at $8,$9, no leading zeros.
; TNUM: the same as text appended at $12,$13 (for the menu). $14-$16 <-
; $2,$3 in packed BCD as the ROM does it (&H0AB2): 16 times, double the
; BCD number and add the next bit; then the 6 digits from the top.
TNUM:	LD	$25,$30
	JR	SN0
SNUM:	LD	$25,$31
SN0:	SBBM	$14,$14,3	;0
	LD	$0,&H10
SN1:	ADBM	$14,$14,3	;x 2
	BIUW	$2		;+ the next bit
	JR	NC,SN2
	ADBM	$14,&H01,3
SN2:	SB	$0,$30
	JR	NZ,SN1
	LD	$17,$31		;no digit printed yet
	LD	$20,&H06
SN3:	LD	$0,$16		;the top digit
	DID	$0
	DIUM	$14,3
	ANC	$0,$0
	JR	NZ,SN4
	ANC	$17,$17
	JR	NZ,SN4
	SBC	$20,$30		;the units digit always shows
	JR	NZ,SN5
SN4:	LD	$17,$30
	ANC	$25,$25
	JR	Z,SN6
	CAL	PUTDIG
	JR	SN5
SN6:	CAL	SDIG
SN5:	SB	$20,$30
	JR	NZ,SN3
	RTN

; GAUGE: memory use as a bar at x = 102, as the PC's memory bar: 46
; steps over the whole 64 KB; 46 x free / 64 KB steps are left empty, the
; rest (the system, BASIC, programs, files, machine code above RAMTOP and
; the monitor) filled. The division: add free to a 16-bit total 46 times;
; each carry out of it is a step free.
GAUGE:	PRE	ix,SHOWN
	LDIW	$2,(ix+$31)	;free
	XRW	$4,$4
	LD	$10,&H2E	;steps filled
	LD	$11,$10
GA1:	ADW	$4,$2
	JR	NC,GA3
	SB	$10,$30		;one more step free
GA3:	SB	$11,$30
	JR	NZ,GA1
	PRE	ix,&H12AE	;x = 114: steps 11-45 (ICONS draws the ends, S and B)
	LD	$11,&H0B
GA6:	LD	$0,&H82		;outline, 7 dots tall (rows 0-6) as the icons
	SBC	$11,$10
	JR	NC,GA7
	LD	$0,&HFE		;filled
GA7:	STI	$0,(ix+$31)
	AD	$11,$30
	SBC	$11,&H2E
	JR	C,GA6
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

; GETNAME: NAMEBUF <- the name of area SEL (0-8): the text of a REM or '
; that starts its first line (as in 1 REM BLACKJACK; REM is the token
; 04 A9), up to 23 characters; without one "nnn BYTES"; "EMPTY" for an
; empty area. RUNOK <- 1 when the area holds a program.
GETNAME:PRE	ix,SEL
	LD	$4,(ix+$31)
	AD	$4,$4
	LD	$5,$31
	LDW	$2,&H18A7
	ADW	$4,$2
	PRE	ix,$4
	LDIW	$2,(ix+$31)	;where it starts
	LDIW	$6,(ix+$31)	;where the next one starts
	SBW	$6,$2		;its size
	LDW	$12,NAMEBUF
	SBCW	$6,$30		;1 byte: empty
	JR	NZ,GN1
	LDW	$6,MEMPTY
	JR	COPYZ
GN1:	PRE	ix,RUNOK
	ST	$30,(ix+$31)
	PRE	ix,$2
	LDI	$0,(ix+$31)	;the line's length
	LDI	$0,(ix+$31)	;and number
	LDI	$0,(ix+$31)
GN2:	LDI	$0,(ix+$31)	;skip spaces
	SBC	$0,&H20
	JR	Z,GN2
	SBC	$0,&H02		;'
	JR	Z,GN4
	SBC	$0,&H04		;REM
	JR	NZ,GN8
	LDI	$0,(ix+$31)
	SBC	$0,&HA9
	JR	NZ,GN8
GN4:	LD	$14,$31		;characters so far
GN5:	LDI	$0,(ix+$31)	;skip spaces
	SBC	$0,&H20
	JR	Z,GN5
GN6:	SBC	$0,&H20		;stop at the end of the line (00), a colon
	JR	C,GN7		;(01) or any other code
	CAL	PUTC
	AD	$14,$30
	SBC	$14,&H17	;23 characters fit before EXE=RUN
	JR	NC,GN7
	LDI	$0,(ix+$31)
	JR	GN6
GN7:	ANC	$14,$14
	JR	Z,GN8		;an empty comment: use the fallback
	LD	$0,$31
	JR	PUTC
GN8:	LDW	$12,NAMEBUF	;"nnn BYTES" (the arrow shows which area)
	LDW	$2,$6
	CAL	TNUM
	LDW	$6,MBYTES
; COPYZ: append the 0-terminated text at $6,$7 (and its 0) at $12,$13
COPYZ:	PRE	ix,$6
CZ1:	LDI	$0,(ix+$31)
	CAL	PUTC
	ANC	$0,$0
	JR	NZ,CZ1
	RTN

; Texts (0-terminated; plain ASCII)
MTITLE:	DB	&H56,&H58,&H2D,&H34,&H20,&H4D,&H6F,&H6E,&H69,&H74,&H6F,&H72,&H20,&H76
MTVER:	DB	&H3F,&H3F,0	;"VX-4 Monitor v??", the ?? set to the version by build.ts
MEXE:	DB	&H45,&H58,&H45,&H20,&H74,&H6F,&H20,&H72,&H75,&H6E,0	;"EXE to run"
MNOTIM:	DB	&H2D,&H2D,&H3A,&H2D,&H2D,0	;"--:--"
MNODAT:	DB	&H2D,&H2D,&H2F,&H2D,&H2D,&H2F,&H2D,&H2D,0	;"--/--/--"
MEMPTY:	DB	&H45,&H4D,&H50,&H54,&H59,0		;"EMPTY"
MBYTES:	DB	&H20,&H42,&H59,&H54,&H45,&H53,0		;" BYTES"

	INCLUDE	GLYPHS		;icons and small digits, generated by glyphs.py
