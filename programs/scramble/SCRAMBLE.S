;---------------------------------------------------------------
; SCRAMBLE.S - step 2 of a Scramble-style game for the VX-4 (HD61700):
; a mountain range that scrolls from right to left without flicker,
; with missile launchers in its valleys that fire missiles straight up.
;
; The screen is never cleared and never drawn in two steps. Each frame
; every column's final bytes go straight to the LCD controller, in its
; replace mode, so each dot changes at most once a frame, straight from
; its old state to its new one. The commands are the ones the ROM's
; character display (&H026E) uses, which leave the display on. DOTDS,
; which blanks the VX-4's screen while it is called over and over (seen
; with monitor v22), also ends with the display on command (&H14):
; nothing here sends that, or display off, and LEDTP isn't used.
;
; The mountains are solid, so as they move only the dots along their
; edge change: the inside stays dark from one frame to the next.
;
; Each column is kept as its height (1-16 dots from the bottom, in BUF)
; and as its four band bytes, each band in its own ring (BB + 384 x
; band). Everything is kept twice, at i and i + 192, so the 191 columns
; on screen always lie in one run from START. Scrolling moves START on
; by one and puts the new right-hand column in: nothing is copied, and
; drawing a band is only LDIM and STLM, 8 bytes at a time.
;
; A launcher (5 x 7) stands in some valleys, on a flat floor. Its dots
; go into the band bytes as its columns are made, so it scrolls with the
; mountains like they do. Its missile (2 x 4) is drawn into the rings
; too, in the launcher's columns 1 and 2: rubbed out where it was and
; put where it is, before the frame is sent. So it rises straight up
; while it scrolls with the mountains, and the LCD still only ever gets
; each frame's final bytes. LTBL has an entry for each launcher on
; screen, and an entry holds one missile at most.
;
; The player's ship (8 x 5) flies where it is steered, on the screen
; rather than on the ground. Just before DRAW the ring bytes under it are
; kept and the ship is ORed in, at the very bytes DRAW sends; just after
; DRAW they are put back. So the LCD gets it in the finished frame, and
; the rings hold only the landscape again (the missiles' XOR stays
; exact). The same bytes tell whether any of its dots lands on a dot of
; mountain, launcher or missile: a crash. Then everything stops, the
; ship flashes, and after a pause a new range begins.
;
; Keys: A up, Z down, 0 left, . right (the ship); right arrow faster,
; left arrow slower; BRK back to BASIC.
;
; build.ts fills in @ORG@, the tables (@BANDT@, @LTAB@, @MTAB@,
; @SPDTAB@), numbers (@SPD0@, @NSPDM1@, @HMIN4@, @HMAX4@,
; @NLT@, @MSTART@, the debts @DMD@, @DGN@, @DWT@, @DLV@, @DLC@, @DGL@,
; the ship's @SX0@, @SY0@, @XMAX@, @YMAX@, @CRWAIT@, PACE's @FINE@) and the keys
; (@SAMPLE@, @KB_xxx@: their bits in $25).
; $30 = 1 and $31 = 0 throughout, as the ROM has them; $25 gathers the
; keys from one KEYS to the next, so nothing else may use it.
;---------------------------------------------------------------

CLS:	EQU	&H2ADF		;ROM: clear the screen
DOTDS:	EQU	&H930F		;ROM: LEDTP to the LCD (only for the test)

	ORG	@ORG@
	START	MAIN

	JP	MAIN

;---------------------------------------------------------------
; Entry from MODE110 (as PCALC's): keep IE for the exit
;---------------------------------------------------------------
MAIN:	PPSW	$2
	PPSM	$4,3
	LDW	$0,SAVEIE
	ST	$4,($0)
	PST	ie,&H00		;no interrupts: the keys are polled
	PST	ua,&H55		;IX and IZ in RAM
	LD	$30,&H01
	LD	$31,&H00
	LDW	$0,&HACE1	;once: the random seed, a little different each time,
	GST	tm,$2
	XR	$0,$2
	LDW	$2,RND
	STW	$0,($2)
	LDW	$2,SPEED	;the speed, the keys, the crashes
	LD	$0,@SPD0@
	ST	$0,($2)
	LDW	$2,KLAST
	ST	$31,($2)
	LDW	$2,NCRASH
	ST	$31,($2)
	LD	$25,$31		;no keys gathered yet
RESTART:CAL	INIT
BEGUN:	CAL	DRAW		;(test.ts: the first screenful is made)
LOOP:	CAL	SCROLL
	CAL	MISS
	CAL	MOVE
	CAL	PACE		;(here, so it pays this frame's DEBT: frames go out evenly)
	CAL	SHIPON
	CAL	DRAW
	CAL	SHIPOFF
FRAME:	NOP			;(test.ts: a frame is on the LCD)
	CAL	KEYS
	LDW	$2,HIT
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,LOOP
;	(a crash: falls into CRASH)

;---------------------------------------------------------------
; CRASH: the ship has hit something (and is shown where it hit).
; Everything stops; the ship flashes off and on, goes, and after a
; pause a new range begins. BRK still leaves.
;---------------------------------------------------------------
CRASH:	LDW	$2,NCRASH
	LD	$0,($2)
	AD	$0,$30
	ST	$0,($2)
	LD	$15,&H04	;4 flashes
CR1:	CAL	DRAW		;off (the rings hold no ship)
	CAL	CWAIT
	CAL	SHIPON		;on
	CAL	DRAW
	CAL	SHIPOFF
	CAL	CWAIT
	SB	$15,$30
	JR	NZ,CR1
	CAL	DRAW		;gone
	LD	$15,&H05
CR2:	CAL	CWAIT
	SB	$15,$30
	JR	NZ,CR2
	JP	RESTART

; CWAIT: about 120 ms, looking at the keys: BRK leaves
CWAIT:	LDW	$12,@CRWAIT@
CW1:	CAL	SAMPLE
	ANC	$25,@KB_BRK@
	JP	NZ,EXIT
	SBW	$12,$30
	JR	NZ,CW1
	RTN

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

;---------------------------------------------------------------
; INIT: a new range, the first screenful of it, the ship at its start
;---------------------------------------------------------------
INIT:	PRE	ix,GST		;the generator: height 8, nowhere to go yet
	LD	$0,32
	ST	$0,(ix+&H00)	;H4
	ST	$0,(ix+&H01)	;TGT4
	LD	$0,&H04
	ST	$0,(ix+&H02)	;STEP
	ST	$31,(ix+&H03)	;FLAT
	ST	$31,(ix+&H04)	;UP
	ST	$31,(ix+&H05)	;LAUNCH
	LDW	$2,LTBL		;no launchers
	LD	$0,@LTBLSZ@
IN0:	ST	$31,($2)
	ADW	$2,$30
	SB	$0,$30
	JR	NZ,IN0
	LDW	$2,START
	ST	$31,($2)
	LDW	$2,DEBT
	LDW	$4,&H0000
	STW	$4,($2)
	LDW	$2,HIT
	ST	$31,($2)
	LDW	$2,MOVEK
	ST	$31,($2)
	LDW	$2,SHIPX	;the ship where it starts
	LD	$0,@SX0@
	ST	$0,($2)
	LDW	$2,SHIPY
	LD	$0,@SY0@
	ST	$0,($2)
	LDW	$10,&H0000	;columns 0-190
IN1:	CAL	GEN
	CAL	PUTCOL
	ADW	$10,$30
	SBC	$10,191
	JR	C,IN1
	RTN

;---------------------------------------------------------------
; SCROLL: one column on. START moves on, and the new column (the one
; START + 190 shows) goes at place k: START + 190, less 192 when that
; is past 191.
;---------------------------------------------------------------
SCROLL:	LDW	$2,START
	LD	$10,($2)
	AD	$10,$30
	SBC	$10,192
	JR	C,SC1
	LD	$10,$31
SC1:	ST	$10,($2)
	LD	$11,$31
	LDW	$2,190
	ADW	$10,$2
	LDW	$2,192
	SBCW	$10,$2
	JR	C,SC2
	SBW	$10,$2
SC2:	CAL	GEN
;	(falls into PUTCOL)

; PUTCOL: a column of height $0 at place $10,$11 (0-191), with column
; $7 of a launcher (0-4; &HFF: none): its height in BUF, its band bytes
; in the rings, each twice (at the place and 192 on). A launcher's
; column 0 also fills in its LTBL entry (reserved by GEN). Keeps $0,
; $7, $10, $11.
PUTCOL:	LDW	$12,BUF
	ADW	$12,$10
	LD	$14,$0
	LD	$15,$31
	LDW	$16,BANDT
	ADW	$16,$14		;the band tables at height $0
	LDW	$26,ZERO4	;no launcher: nothing to add
	SBC	$7,&HFF
	JR	Z,PU3
PUL:	LDW	$26,@DLC@	;its time, paid back in PACE
	CAL	DEBTADD
	LDW	$2,LTCOL	;its column's dots: LTCOL's entry for the column
	LD	$4,$7
	BIU	$4
	LD	$5,$31
	ADW	$2,$4
	LDW	$26,($2)
	LD	$2,$0		;+ height x 4
	BIU	$2
	BIU	$2
	LD	$3,$31
	ADW	$26,$2
PU3:	LD	$1,$0		;first the height
	LD	$20,&H05	;BUF, then the 4 rings
PC1:	PRE	ix,$12
	ST	$1,(ix+$31)
	ST	$1,(ix+&HC0)
	LDW	$2,384
	ADW	$12,$2		;the next ring
	PRE	iz,$16
	LD	$1,(iz+$31)	;the next band's byte
	LD	$3,($26)
	OR	$1,$3		;and the launcher's
	ADW	$26,$30
	LDW	$2,33
	ADW	$16,$2
	SB	$20,$30
	JR	NZ,PC1
	ANC	$7,$7		;a launcher's column 0?
	RTN	NZ
	LDW	$2,LENT		;its entry: place, top row, a wait, idle
	LDW	$12,($2)
	PRE	iz,$12
	ST	$10,(iz+&H01)	;k: its column 0's place
	LD	$2,25		;its top row: 32 - 7 - height
	SB	$2,$0
	ST	$2,(iz+&H02)
	CAL	WAIT
	ST	$30,(iz+&H00)	;idle
	RTN

; WAIT: a new wait before entry IZ's next missile, 8-71 frames
; (uses $4-$9, $22, $23, $26-$29)
WAIT:	LDW	$26,@DWT@	;its time, paid back in PACE
	CAL	DEBTADD
	CAL	RAND
	AN	$8,&H3F
	AD	$8,&H08
	ST	$8,(iz+&H04)
	RTN

;---------------------------------------------------------------
; MISS: the launchers and their missiles. LTBL entry: state (0 free, 1
; idle, 2 a missile up, 3 reserved by GEN), k (its column 0's place),
; its top row, the missile's YY (its rows are YY - 4 to YY - 1) and the
; frames to wait before it fires. A launcher's x on screen is k - START
; (192 added when that is below 0). Each frame:
; - x = 191 (its column 0 has just gone off the left): its missile, if
;   any, is rubbed out and the entry freed, before the place is used
;   again by the next new column;
; - idle: the wait counts down; at 0, once the launcher is all on
;   screen (x <= 186), it fires: the missile starts in its tube;
; - a missile up: it moves up a dot; once it is off the top the
;   launcher is idle again, with a new wait.
;---------------------------------------------------------------
MISS:	LDW	$2,START
	LD	$15,($2)
	LDW	$12,LTBL
	LD	$14,@NLT@
MS1:	PRE	iz,$12
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,MSN		;free
	SBC	$0,&H03
	JR	Z,MSN		;reserved: not made yet
MSL:	LDW	$26,@DLV@	;a launcher's time, paid back in PACE
	CAL	DEBTADD
	LD	$1,(iz+&H01)
	LD	$2,$1
	SB	$2,$15		;x
	JR	NC,MS2
	AD	$2,192
MS2:	SBC	$2,191
	JR	NZ,MS4
	SBC	$0,&H02		;gone off the left
	JR	NZ,MS3
	LD	$3,(iz+&H03)
	LD	$4,$31
	CAL	MDRAW		;its missile rubbed out
MS3:	PRE	iz,$12
	ST	$31,(iz+&H00)	;free
	JR	MSN
MS4:	SBC	$0,&H02
	JR	Z,MS6
	LD	$3,(iz+&H04)	;idle: wait
	ANC	$3,$3
	JR	Z,MS5
	SB	$3,$30
	ST	$3,(iz+&H04)
	JR	MSN
MS5:	SBC	$2,187
	JR	NC,MSN		;not all on screen yet
	LD	$0,&H02		;fire
	ST	$0,(iz+&H00)
	LD	$4,(iz+&H02)
	AD	$4,@MSTART@	;in the tube
	ST	$4,(iz+&H03)
	LD	$3,$31		;(nothing to rub out)
	CAL	MDRAW
	JR	MSN
MS6:	LD	$3,(iz+&H03)	;a missile up: up a dot
	LD	$4,$3
	SB	$4,$30
	ST	$4,(iz+&H03)
	CAL	MDRAW
	PRE	iz,$12
	LD	$4,(iz+&H03)
	ANC	$4,$4
	JR	NZ,MSN
	ST	$30,(iz+&H00)	;off the top: idle again
	CAL	WAIT
MSN:	LDW	$2,5
	ADW	$12,$2
	SB	$14,$30
	JR	NZ,MS1
	RTN

; MDRAW: the missile of the launcher at place $1 moves from YY $3 to YY
; $4 (0: none) in the rings. Its dots before and after are XORed
; together, and in its columns (places k + 1 and k + 2, less 192 past
; 191) each band's byte is XORed with them, in both copies: the old
; missile goes, the new one comes. Bands with nothing changing are
; skipped. Only sky is ever under a missile (test.ts checks), so
; nothing else is touched. Keeps $1, $3, $4, $12-$15 and $25 (uses $2,
; $6-$11, $16-$19, $26-$29).
MDRAW:	LDW	$26,@DMD@	;its time, paid back in PACE
	CAL	DEBTADD
	LDW	$6,MTAB		;the old missile's dots: $16-$19
	LD	$10,$3
	BIU	$10
	BIU	$10
	LD	$11,$31
	ADW	$6,$10
	PRE	ix,$6
	LDM	$16,(ix+$31),4
	LDW	$6,MTAB		;XOR the new one's
	LD	$10,$4
	BIU	$10
	BIU	$10
	ADW	$6,$10
	PRE	ix,$6
	LDM	$6,(ix+$31),4
	XR	$16,$6
	XR	$17,$7
	XR	$18,$8
	XR	$19,$9
	LDW	$28,384
	LD	$8,$1
	CAL	MD1		;column k + 1
;	(then k + 2: falls into MD1)
MD1:	AD	$8,$30
	SBC	$8,192
	JR	C,MD2
	LD	$8,$31
MD2:	LD	$9,$31
	LDW	$26,BB
	ADW	$26,$8		;band 0's byte at this place
	LD	$10,$16
	CAL	MDB
	LD	$10,$17
	CAL	MDB
	LD	$10,$18
	CAL	MDB
	LD	$10,$19
;	(falls into MDB)
; MDB: XOR $10 into the byte at $26,$27 and its copy, then $26 a band on
MDB:	ANC	$10,$10
	JR	Z,MB1
	PRE	ix,$26
	LD	$2,(ix+$31)
	XR	$2,$10
	ST	$2,(ix+$31)
	ST	$2,(ix+&HC0)
MB1:	ADW	$26,$28
	RTN

; DEBTADD: DEBT += $26,$27 (sixteenths of PACE's loop). Work that only
; some frames do (a missile moved, a slope picked, a wait drawn, a
; launcher looked after) adds its time to DEBT, and PACE waits that
; much less, so every frame takes as long. PACE pays it all each frame.
; (uses $22, $23, $28, $29)
DEBTADD:LDW	$28,DEBT
	LDW	$22,($28)
	ADW	$22,$26
	STW	$22,($28)
	RTN

;---------------------------------------------------------------
; MOVE: the ship a dot each way its keys were held last frame (MOVEK,
; from KEYS: A up, Z down, 0 left, . right), not off the screen
;---------------------------------------------------------------
MOVE:	LDW	$2,MOVEK
	LD	$10,($2)
	LDW	$2,SHIPX
	LD	$0,($2)
	LDW	$4,SHIPY
	LD	$1,($4)
	ANC	$10,@KB_A@	;up
	JR	Z,MV1
	ANC	$1,$1
	JR	Z,MV1
	SB	$1,$30
MV1:	ANC	$10,@KB_Z@	;down
	JR	Z,MV2
	SBC	$1,@YMAX@
	JR	NC,MV2
	AD	$1,$30
MV2:	ANC	$10,@KB_ZERO@	;left
	JR	Z,MV3
	ANC	$0,$0
	JR	Z,MV3
	SB	$0,$30
MV3:	ANC	$10,@KB_DOT@	;right
	JR	Z,MV4
	SBC	$0,@XMAX@
	JR	NC,MV4
	AD	$0,$30
MV4:	ST	$0,($2)
	ST	$1,($4)
	RTN

; SHIPON: the ship into the bytes DRAW sends next: for its 8 columns,
; in the two bands it is in, the ring bytes at START + its x (DRAW
; reads exactly those) are kept in SAVE, checked against the ship's
; dots (HIT = 1 if any meet), and ORed with them. SHIPT has, for each
; row the ship's top can be on, where its first band's ring is in BB
; (band 0-2 times 384), then its 8 bytes in that band and its 8 in the
; next.
SHIPON:	LDW	$2,SHIPY
	LD	$0,($2)
	BIU	$0
	LD	$1,$31
	LDW	$2,SHIPYT
	ADW	$2,$0
	LDW	$26,($2)	;its dots at this height
	LDW	$0,($26)	;its first band's ring, from BB
	LDW	$28,BB
	ADW	$28,$0
	LDW	$0,2
	ADW	$26,$0
	LDW	$10,384
	LDW	$2,START
	LD	$0,($2)
	LD	$1,$31
	ADW	$28,$0
	LDW	$2,SHIPX
	LD	$0,($2)
	ADW	$28,$0		;the bytes under its column 0
	LDW	$2,SHIPP
	STW	$28,($2)	;(for SHIPOFF)
	LD	$24,$31		;nothing hit yet
	LDW	$12,SAVE
	CAL	SOB		;the first band
	ADW	$28,$10
	CAL	SOB		;the next
	LDW	$2,HIT
	ST	$24,($2)
	RTN
; SOB: 8 ring bytes at $28 kept at $12, met by and ORed with the ship's
; 8 at $26 ($12 and $26 move on 8; $24 = 1 if any dots meet)
SOB:	PRE	ix,$28
	LDM	$16,(ix+$31),8
	PRE	iz,$12
	STM	$16,(iz+$31),8
	PRE	iz,$26
	LDM	$0,(iz+$31),8
	ANCM	$16,$0,8	;(Z only if no byte has a dot of both)
	JR	Z,SB1
	LD	$24,$30		;a hit
SB1:	ORM	$16,$0,8
	STM	$16,(ix+$31),8
	LDW	$2,8
	ADW	$12,$2
	ADW	$26,$2
	RTN

; SHIPOFF: the ring bytes under the ship put back (from SAVE)
SHIPOFF:LDW	$2,SHIPP
	LDW	$28,($2)
	LDW	$2,SAVE
	PRE	iz,$2
	LDM	$16,(iz+$31),8
	PRE	ix,$28
	STM	$16,(ix+$31),8
	LDW	$10,384
	ADW	$28,$10
	LDW	$2,SAVE2
	PRE	iz,$2
	LDM	$16,(iz+$31),8
	PRE	ix,$28
	STM	$16,(ix+$31),8
	RTN

;---------------------------------------------------------------
; DRAW: the 191 columns to the LCD, band by band. Each band is one
; command and 96 bytes to the left-hand chip (columns 0-95), then one
; command and 95 bytes to the right-hand one (columns 96-190), as DOTDS
; sends them. A byte is the band's 8 dots of one column, bit 7 at the
; top, straight from the band's ring.
;---------------------------------------------------------------
DRAW:	LDW	$2,START
	LD	$18,($2)
	LD	$19,$31
	LDW	$2,BB
	ADW	$18,$2		;$18,$19: band 0's left-hand column
	LD	$24,$31		;band 0
DR1:	PRE	ix,$18
	LD	$2,&H82		;the left-hand chip
	LD	$16,12		;96 columns
	CAL	SEND
	LD	$2,&H92		;the right-hand chip
	LD	$16,11		;88 columns, then 7
	CAL	SEND
	LDIM	$0,(ix+$31),7
	STLM	$0,7
	LDW	$2,384		;the next band's ring
	ADW	$18,$2
	AD	$24,$30
	SBC	$24,&H04
	JR	NZ,DR1
	RTN

; SEND: the command for chip $2 (&H82 or &H92), column 0, band $24, then
; $16 x 8 columns from IX on (IX moves on)
SEND:	LD	$3,$31
	LD	$4,$24
	PPO	&HFF		;a command
	STLM	$2,3
	PPO	&HFE		;then data
SE1:	LDIM	$0,(ix+$31),8
	STLM	$0,8
	SB	$16,$30
	JR	NZ,SE1
	RTN

;---------------------------------------------------------------
; GEN: $0 = the next column's height in dots, $7 = its column of a
; launcher (0-4), or &HFF. The range is a chain of slopes: up to a
; peak, down to a valley, up again. Each slope has its own steepness
; (1/2 to 3 dots a column) and length, and a short flat run may come
; first. Heights are kept in quarter dots (H4). Keeps $10, $11, $25.
; GST: H4, TGT4 (where the slope ends), STEP (quarter dots a column),
; FLAT (flat columns still to come), UP (1: this slope goes up),
; LAUNCH (1: this flat run has a launcher), then LENT (its LTBL entry).
;
; In a valley, half the time (while LTBL has room), the flat run is 7
; columns with a launcher on columns 2-6 of the floor: the floor is the
; column that reached the valley, then the 7, so the launcher has 2
; flat columns on its left and 1 on its right.
;---------------------------------------------------------------
GEN:	PRE	ix,GST
	LD	$7,&HFF		;not a launcher
	LD	$0,(ix+&H00)	;H4
	LD	$1,(ix+&H01)	;TGT4
	LD	$2,(ix+&H02)	;STEP
	LD	$3,(ix+&H03)	;FLAT
	ANC	$3,$3
	JR	Z,GN1
	SB	$3,$30		;a flat column
	ST	$3,(ix+&H03)
	LD	$4,(ix+&H05)
	ANC	$4,$4
	JR	Z,GN9		;no launcher here
	SBC	$3,&H06
	JR	NC,GN9		;FLAT 6: the floor before it
	ANC	$3,$3
	JR	NZ,GNL
	ST	$31,(ix+&H05)	;FLAT 0: the floor after it, the end
	JR	GN9
GNL:	LD	$7,&H05		;FLAT 5-1: its columns 0-4
	SB	$7,$3
	JR	GN9
GN1:	SBC	$0,$1
	JR	Z,GN5		;at the end of the slope: the next one
	JR	C,GN2
	SB	$0,$2		;down
	JR	C,GN3
	SBC	$0,$1
	JR	NC,GN4
GN3:	LD	$0,$1		;not past the valley
	JR	GN4
GN2:	AD	$0,$2		;up
	SBC	$0,$1
	JR	C,GN4
	LD	$0,$1		;not past the peak
GN4:	ST	$0,(ix+&H00)
GN9:	BID	$0		;quarter dots to dots
	BID	$0
	RTN
; the next slope: the other way, 2-9 dots long, its steepness and the
; flat run before it picked at random. A peak that would pass HMAX ends
; 0-3 dots under it instead (and a valley past HMIN as far over it), so
; the tops aren't all cut flat at the same height.
GN5:	LDW	$26,@DGN@	;its time, paid back in PACE
	CAL	DEBTADD
	CAL	RAND
	LD	$4,$8
	AN	$4,&H07
	LD	$5,$31
	LDW	$6,TFLAT
	ADW	$6,$4
	LD	$4,($6)
	ST	$4,(ix+&H03)	;FLAT
	LD	$4,$8
	DID	$4
	AN	$4,&H07
	LD	$5,$31
	LDW	$6,TSTEP
	ADW	$6,$4
	LD	$4,($6)
	ST	$4,(ix+&H02)	;STEP
	CAL	RAND
	LD	$4,$8
	AN	$4,&H07
	AD	$4,&H02		;2-9 dots
	BIU	$4
	BIU	$4		;in quarter dots
	LD	$5,$8
	AN	$5,&H30
	BID	$5
	BID	$5		;0-3 dots, in quarter dots
	LD	$1,(ix+&H04)
	XR	$1,$30		;the other way
	ST	$1,(ix+&H04)
	JR	Z,GN6
	ANC	$8,&H80		;up, so this is a valley: a launcher, half the time
	JR	Z,GNP
	LDW	$12,LTBL	;a free entry?
	LD	$14,@NLT@
	LDW	$16,5
	LDW	$26,&H0000	;(the search's time, paid back in PACE)
GL1:	AD	$26,@DGL@
	LD	$15,($12)
	ANC	$15,$15
	JR	Z,GL2
	ADW	$12,$16
	SB	$14,$30
	JR	NZ,GL1
	CAL	DEBTADD
	JR	GNP		;none: no launcher
GL2:	CAL	DEBTADD
	LD	$15,&H03
	ST	$15,($12)	;reserved
	ST	$12,(ix+&H06)	;LENT
	ST	$13,(ix+&H07)
	LD	$15,&H07
	ST	$15,(ix+&H03)	;FLAT: the floor
	ST	$30,(ix+&H05)	;LAUNCH
GNP:	LD	$1,$0		;up: to a peak
	AD	$1,$4
	SBC	$1,@HMAX4@
	JR	C,GN7
	JR	Z,GN7
	LD	$1,@HMAX4@	;past the top: under it
	SB	$1,$5
	SBC	$0,$1
	JR	C,GN7
	LD	$1,@HMAX4@	;(and still over where it is now)
	JR	GN7
GN6:	LD	$1,$0		;down: to a valley
	SB	$1,$4
	JR	C,GN8
	SBC	$1,@HMIN4@
	JR	NC,GN7
GN8:	LD	$1,@HMIN4@	;past the bottom: over it
	AD	$1,$5
	SBC	$1,$0
	JR	C,GN7
	LD	$1,@HMIN4@	;(and still under where it is now)
GN7:	ST	$1,(ix+&H01)	;TGT4
	JR	GEN

; RAND: $8 = a random byte: 8 steps of a 16-bit Galois LFSR (taps &HB400)
; (uses $4-$9)
RAND:	LDW	$6,RND
	LDW	$4,($6)
	LD	$9,&H08
RA1:	BIDW	$5		;$4,$5 down one bit (BIDW names the high byte)
	JR	NC,RA2
	XR	$5,&HB4
RA2:	SB	$9,$30
	JR	NZ,RA1
	STW	$4,($6)
	LD	$8,$4
	RTN

;---------------------------------------------------------------
; KEYS: BRK leaves; a press of right or left makes it faster or slower.
; The keys are looked at all through PACE's wait (SAMPLE), and $25
; gathers what was held, so a short press isn't missed while the frame
; is drawn: any press longer than the drawing (about 20 ms) counts.
;---------------------------------------------------------------
KEYS:	CAL	SAMPLE		;and what is held now
	LDW	$2,MOVEK	;the ship's keys, for MOVE
	ST	$25,($2)
	ANC	$25,@KB_BRK@
	JP	NZ,EXIT
	LDW	$2,KLAST
	LD	$11,($2)
	ST	$25,($2)
	XR	$11,&HFF
	AN	$11,$25		;just pressed
	LD	$25,$31		;gather afresh
	LDW	$2,SPEED
	LD	$0,($2)
	ANC	$11,@KB_RIGHT@
	JR	Z,KY3
	SBC	$0,@NSPDM1@
	JR	NC,KY3
	AD	$0,$30		;faster
KY3:	ANC	$11,@KB_LEFT@
	JR	Z,KY4
	ANC	$0,$0
	JR	Z,KY4
	SB	$0,$30		;slower
KY4:	ST	$0,($2)
	RTN

; SAMPLE: the keys held now, ORed into $25, each its own bit (@KB_xxx@,
; from build.ts): a key line read, masked, shifted to its bits, ORed in.
; No jumps: as long whatever is held, so PACE's loop is always as long.
; (uses $0)
SAMPLE:
@SAMPLE@
	RTN

; PACE: wait out the rest of the frame, looking at the keys all the while
; (SPDTAB: loop counts, less DEBT). The last loop is a short one, of 1-16
; sixteenths, so the whole of DEBT is paid each frame, to the sixteenth.
PACE:	LDW	$2,SPEED
	LD	$0,($2)
	BIU	$0
	LD	$1,$31
	LDW	$2,SPDTAB
	ADW	$2,$0
	LDW	$12,($2)
	LDW	$2,DEBT		;less the time owed
	LDW	$4,($2)
	LDW	$6,&H0000
	STW	$6,($2)		;(all of it paid now)
	LD	$6,$4
	AN	$6,&H0F		;r: the sixteenths
	BIDW	$5		;sixteenths to loops (BIDW names the high byte)
	BIDW	$5
	BIDW	$5
	BIDW	$5
	ADW	$4,$30		;and one more: paid in sixteenths, below
	SBW	$12,$4
	JR	C,PA0
	JR	NZ,PA1
PA0:	LDW	$12,&H0001	;(more owed than the frame has: as short as can be)
	LD	$6,&H0F
PA1:	CAL	SAMPLE
	SBW	$12,$30
	JR	NZ,PA1
	XR	$6,&H0F		;16 - r sixteenths of a loop (1-16)
	AD	$6,$30
PA2:	@FINE@			;(a sixteenth of a loop: build.ts)
	SB	$6,$30
	JR	NZ,PA2
	RTN

;---------------------------------------------------------------
; For test.ts: the ROM's DOTDS on whatever is in LEDTP
;---------------------------------------------------------------
TDOTDS:	LDW	$2,DOTDS
	CAL	ROMCALL
TDONE:	NOP

;---------------------------------------------------------------
; Tables
;---------------------------------------------------------------
; the band tables (build.ts): for each band 0-3, 33 bytes, the band's
; byte for a height of 0-32 dots
@BANDT@
; the launcher (build.ts): for each of its columns 0-4, for each height
; 0-HMAX of the floor under it, its dots in bands 0-3 (LSTRIDE bytes a
; column)
@LTAB@
; the missile (build.ts): for each YY, its dots in bands 0-3
@MTAB@
; the ship (build.ts): for each row its top can be on, where its dots are
@SHIPT@
LTCOL:	DW	LTAB0		;where each column's dots start (one DW a line:
	DW	LTAB1		;the assembler only takes a DW's first value)
	DW	LTAB2
	DW	LTAB3
	DW	LTAB4
ZERO4:	DB	0,0,0,0,0
; the frame times: loop counts for PACE, slowest first
@SPDTAB@
TFLAT:	DB	0,0,0,0,1,2,4,8		;flat columns before a slope
TSTEP:	DB	2,3,4,4,6,6,8,12	;quarter dots a column

;---------------------------------------------------------------
; Variables
;---------------------------------------------------------------
SAVEIE:	DB	0
RND:	DB	0,0
GST:	DB	0,0,0,0,0,0	;H4, TGT4, STEP, FLAT, UP, LAUNCH
LENT:	DB	0,0		;(GST + 6) the LTBL entry of the launcher to come
START:	DB	0		;the left-hand column's place in BUF (0-191)
SPEED:	DB	0		;0 (slowest) to NSPD - 1
KLAST:	DB	0		;the keys held last frame (as $25)
DEBT:	DB	0,0		;PACE's loops owed, in sixteenths (DEBTADD)
SHIPX:	DB	0		;the ship's left-hand column on the screen (0-XMAX)
SHIPY:	DB	0		;its top row (0-YMAX)
MOVEK:	DB	0		;the keys gathered last frame (as $25)
SHIPP:	DB	0,0		;the ring bytes under its column 0, first band
HIT:	DB	0		;1: the ship met something this frame
NCRASH:	DB	0		;crashes since the start (for test.ts)
SAVE:	DB	0,0,0,0,0,0,0,0	;the ring bytes under the ship: first band
SAVE2:	DB	0,0,0,0,0,0,0,0	;and the next
LTBL:	DS	@LTBLSZ@	;the launchers: NLT entries of 5 bytes
BUF:	DS	384		;heights, twice over
BB:	DS	1536		;the band bytes: 4 rings of 384, each twice over
