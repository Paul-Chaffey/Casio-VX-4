;---------------------------------------------------------------
; SCRAMBLE.S - a Scramble-style game for the VX-4 (HD61700), step 7:
; a mountain range that scrolls from right to left without flicker,
; with missile launchers in its valleys that fire missiles straight up,
; enemies that fly in from the right, a ship to fly over it, a laser and
; bombs to destroy them with, a score and lives.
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
; EXE fires the laser: a 6 x 1 dash from the ship's nose, 5 dots a frame
; to the right, up to 3 at once. Shots and the bursts where they hit are
; drawn as the ship is (OVLON before DRAW, OVLOFF after, a record each
; band). A shot meeting a dot stops: a missile it meets is rubbed out, a
; launcher's dots are taken out of the rings (its missile, if one is up,
; flies on), a mountain just stops it.
;
; EXP drops a bomb (3 x 3, 2 in flight at most). It goes forward and
; curves down (BDX, BDY: its path, frame by frame), and is drawn as the
; shots are. When one of its dots meets a dot in the rings, it is gone:
; a missile or launcher there is destroyed as a shot destroys it, and on a
; mountain it bursts.
;
; The enemies (7 x 5 saucers, ETBL) come in at the right-hand edge and
; fly left, EV dots a frame, along a wave (EWAVE) centred on the row the
; ship was on when they came. They are drawn first, before the ship, so
; the ship meeting one is a crash like any other; one meeting the land
; (or a missile) as it is drawn bursts in the next frame. A shot or bomb
; whose box meets an enemy's destroys it: a burst, 200 points. How many
; may fly at once (NEMAX), and how many valleys get a launcher (LTHR),
; go with the game's time (GTIME): 1 and a quarter for the first minute,
; 2 and a half to 3 minutes, then 3 and three quarters.
;
; The pew is played in PACE's loop: each turn may flip the buzzer bits
; of port PD, as a table for this frame of the pew says, so the sound
; costs no time and the frames stay even.
;
; The score (6 digits, top right) and the ships in reserve (top left) are
; ORed into band 0 as DRAW sends it, from HUDR and HUDL: they are never in
; the rings, so nothing meets them. A missile shot is 50, a launcher 100,
; and each screen width flown (191 columns) 10. There are 3 lives, and one
; more at 5000. It starts with a screen of its own (TITLE): the name, the
; best score, the keys and the points; EXE begins. After the last life, GAME OVER with the score and the best
; (HISC, kept from game to game): EXE plays again, BRK leaves.
;
; Keys: A up, Z down, 0 left, . right (the ship), EXE fire, EXP bomb;
; right arrow faster, left arrow slower; BRK back to BASIC.
;
; build.ts fills in @ORG@, the tables (@BANDT@, @LTAB@, @MTAB@,
; @SPDTAB@), numbers (@SPD0@, @NSPDM1@, @HMIN4@, @HMAX4@,
; @NLT@, @MSTART@, the debts @DMD@, @DGN@, @DWT@, @DLV@, @DLC@, @DGL@,
; the ship's @SX0@, @SY0@, @XMAX@, @YMAX@, @CRWAIT@, PACE's @FINE@, the shots'
; and bursts' @NSHOT@, @SHV@, @SHLIM@, @SHDY@, @FIREGAP@, @NBURST@, @BURSTN@,
; the enemies' @NENEMY@, @EV@, @EX0@, @EAMP@, @ECYMAX@, @EWMASK@, @EWM1@,
; @EHM1@, @EGAP@, @EGAPMIN@, @EGAP0@, @T2@, @T3@, @LTH1@-@LTH3@, the debts
; @DEM@, @DEO@, @DED@, @DES@, @DEK@, @DEX@, @DB2N@, the tables @EWAVE@,
; @SPDTICK@, ETEST's box tests @ETESTU@ and ETBL's entries @ETBLD@,
; @BXLIM@, @BYLIM@, the pew's @NPEW1@, the debts @DSL@, @DSO@, @DFI@, @DSH@,
; @DKL@, @DBU@, the sprite tables @SPRT@, the pew's @SNDT@, the score's
; @DPT@, @DDG@, @DLF@, @LIVES0@, the font and texts @FONT@, @GOP0@-@GOP3@,
; the start screen's picture @TPIC@, its best score's place @TDP@ and @TDN@)
; and the keys
; (@SAMPLE@, @KB_xxx@: their bits in $25; @ARROWS@, @KB_LEFT@ and
; @KB_RIGHT@: the arrows, in $11). The bombs: @NBOMB@, @BOMBGAP@,
; @BXEND@, @BYMAXB@, @BDX0@, @BDY0@, @BAGEMAX@, @DBS@, @DBH@, @DBT@, @DFU@, @DSF@, @DLR@, @DDR@, the path
; @BPATH@.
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
	GPO	$0		;the buzzer: PD kept for the exit, then its bits
	LDW	$2,PDSAVE	;7-6 = 01, as MUSIC and SPRTEST have them
	ST	$0,($2)
	AN	$0,&H3F
	OR	$0,&H40
	PST	pd,$0
	LDW	$2,PDV
	ST	$0,($2)
	LD	$25,$31		;no keys gathered yet
	JP	TITLE		;the start screen: EXE goes to NEWGAME
NEWGAME:PRE	ix,SCORE	;a new game: no score, @LIVES0@ lives
	ST	$31,(ix+&H00)
	ST	$31,(ix+&H01)
	ST	$31,(ix+&H02)
	LDW	$2,LIVES
	LD	$0,@LIVES0@
	ST	$0,($2)
	LDW	$2,XTRA
	ST	$31,($2)
	LDW	$2,DIST
	ST	$31,($2)
	LDW	$12,SCORE	;its digits in HUDR
	LDW	$28,HUDR
	CAL	DIGITS
	LDW	$2,GTIME	;the game's time from 0: stage 1
	LDW	$4,&H0000
	STW	$4,($2)
	LDW	$2,NEMAX
	ST	$30,($2)
	LDW	$2,LTHR
	LD	$0,@LTH1@
	ST	$0,($2)
RESTART:CAL	INIT
BEGUN:	CAL	DRAW		;(test.ts: the first screenful is made)
LOOP:	CAL	SCROLL
	CAL	MISS
	CAL	MOVE
	CAL	BURSTS
	CAL	ENEMIES
	CAL	SHOTS
	CAL	BOMBS
	CAL	SOUND
	CAL	PACE		;(here, so it pays this frame's DEBT: frames go out evenly)
	CAL	OVLON
	CAL	DRAW
	CAL	OVLOFF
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
	LD	$0,&H04	;4 flashes
	CAL	CRSET
CR1:	CAL	DRAW		;off (the rings hold no ship)
	CAL	CWAIT
	CAL	OVLON		;on
	CAL	DRAW
	CAL	OVLOFF
	CAL	CWAIT
	CAL	CRDEC
	JR	NZ,CR1
	CAL	DRAW		;gone
	LD	$0,&H05
	CAL	CRSET
CR2:	CAL	CWAIT
	CAL	CRDEC
	JR	NZ,CR2
	LDW	$2,LIVES	;a life gone
	LD	$0,($2)
	SB	$0,$30
	ST	$0,($2)
	ANC	$0,$0
	JP	NZ,RESTART
;	(the last: falls into GAMEOVER)

;---------------------------------------------------------------
; GAMEOVER: the score, and the best (HISC, kept if this one is higher),
; on a screen of their own. After about a second, EXE (let go first) plays
; again; BRK leaves.
;---------------------------------------------------------------
GAMEOVER:PRE	ix,SCORE
	LDM	$0,(ix+$31),3
	PRE	ix,HISC
	LDM	$4,(ix+$31),3
	SBC	$2,$6		;(BCD compares as binary, the high byte first)
	JR	C,GO1
	JR	NZ,GO0
	SBC	$1,$5
	JR	C,GO1
	JR	NZ,GO0
	SBC	$0,$4
	JR	C,GO1
GO0:	STM	$0,(ix+$31),3	;the best
GO1:	LDW	$2,BB		;the rings cleared, and HUDL and HUDR
	LDW	$4,1536
	CAL	CLR
	LDW	$2,HUDL
	LDW	$4,48
	CAL	CLR
	LDW	$2,START
	ST	$31,($2)
	LDW	$26,GOT0	;GAME OVER
	LDW	$0,@GOP0@
	CAL	GOPUT
	LDW	$26,GOT1	;SCORE and its digits
	LDW	$0,@GOP1@
	CAL	GOPUT
	LDW	$12,SCORE
	CAL	DIGITS
	LDW	$26,GOT2	;HIGH and the best
	LDW	$0,@GOP2@
	CAL	GOPUT
	LDW	$12,HISC
	CAL	DIGITS
	LDW	$26,GOT3	;EXE AGAIN  BRK QUIT
	LDW	$0,@GOP3@
	CAL	GOPUT
	CAL	DRAW
GOSHOW:	LD	$0,&H08		;(test.ts: GAME OVER shown) about a second
	CAL	CRSET
GW1:	CAL	CWAIT
	CAL	CRDEC
	JR	NZ,GW1
GOWAIT:	LD	$25,$31		;(test.ts: waiting) EXE let go
	CAL	SAMPLE
	ANC	$25,@KB_BRK@
	JP	NZ,EXIT
	ANC	$25,@KB_EXE@
	JR	NZ,GOWAIT
GW3:	LD	$25,$31		;then pressed
	CAL	SAMPLE
	ANC	$25,@KB_BRK@
	JP	NZ,EXIT
	ANC	$25,@KB_EXE@
	JR	Z,GW3
	LD	$25,$31
	JP	NEWGAME

;---------------------------------------------------------------
; TITLE: the start screen, a picture build.ts makes (TPIC: SCRAMBLE, the
; keys, the points) copied into the rings, and the best score drawn on
; it. The score's digits come out of DIGITS on rows 1-5 of a band; they
; are made in HUDR, then moved down into the two bands they lie across.
; Then EXE (let go first) begins a game, and BRK leaves, as at GAME OVER.
;---------------------------------------------------------------
TITLE:	LDW	$2,HUDL		;no HUD left from the last time
	LDW	$4,48
	CAL	CLR
	LDW	$2,START
	ST	$31,($2)
	LDW	$2,TPIC
	LDW	$6,BB
	LD	$9,&H04
TI1:	LD	$8,192		;a band: 192 columns (START is 0: the copies
TI2:	LD	$0,($2)		;192 on aren't shown)
	ST	$0,($6)
	ADW	$2,$30
	ADW	$6,$30
	SB	$8,$30
	JR	NZ,TI2
	LDW	$4,192
	ADW	$6,$4
	SB	$9,$30
	JR	NZ,TI1
	LDW	$12,HISC	;the best score's digits, in HUDR
	LDW	$28,HUDR
	CAL	DIGITS
	LDW	$2,HUDR		;moved into the rings, and HUDR cleared
	LDW	$6,BB
	LDW	$8,@TDP@
	ADW	$6,$8
	LDW	$8,384
	LD	$10,24
TI3:	LD	$5,($2)
	ST	$31,($2)
	LD	$4,$31
@TDN@
	LD	$0,($6)		;$5: the upper band's dots, $4: the lower's
	OR	$0,$5
	ST	$0,($6)
	ADW	$6,$8
	LD	$0,($6)
	OR	$0,$4
	ST	$0,($6)
	SBW	$6,$8
	ADW	$6,$30
	ADW	$2,$30
	SB	$10,$30
	JR	NZ,TI3
	CAL	DRAW
TISHOW:	JP	GOWAIT		;(test.ts: the start screen shown)

; GOPUT: the text at $26 into the rings, $0,$1 on from BB
GOPUT:	LDW	$28,BB
	ADW	$28,$0
	JR	PUTS
; CLR: $4,$5 bytes from $2 cleared
CLR:	ST	$31,($2)
	ADW	$2,$30
	SBW	$4,$30
	JR	NZ,CLR
	RTN
; CRSET, CRDEC: CRN, the crash's count (in memory: OVLON and DRAW use
; every register there is)
CRSET:	LDW	$2,CRN
	ST	$0,($2)
	RTN
CRDEC:	LDW	$2,CRN
	LD	$0,($2)
	SB	$0,$30
	ST	$0,($2)
	RTN

; CWAIT: about 120 ms, looking at the keys: BRK leaves
CWAIT:	LDW	$12,@CRWAIT@
CW1:	CAL	SAMPLE
	ANC	$25,@KB_BRK@
	JP	NZ,EXIT
	SBW	$12,$30
	JR	NZ,CW1
	RTN

; EXIT: back to BASIC through END
EXIT:	LDW	$2,PDSAVE	;the buzzer's port as it was
	LD	$0,($2)
	PST	pd,$0
	LDW	$2,CLS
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
INIT:	CAL	SHOWLV		;the ships in reserve
	PRE	ix,GST		;the generator: height 8, nowhere to go yet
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
	LDW	$2,SHOT		;no shots, bursts, pew, bombs or enemies
	LD	$0,@CLRN@
IN2:	ST	$31,($2)
	ADW	$2,$30
	SB	$0,$30
	JR	NZ,IN2
	LDW	$2,ECD		;the first enemy a while after the start
	LD	$0,@EGAP0@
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
SCROLL:	LDW	$2,DIST		;a screen width flown: 10 points
	LD	$0,($2)
	AD	$0,$30
	SBC	$0,191
	JR	C,SD1
	ST	$31,($2)
	LD	$16,&H10
	LD	$17,$31
	LD	$18,$31
	CAL	ADDPTS
	JR	SD2
SD1:	ST	$0,($2)
SD2:	LDW	$2,START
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
; idle, 2 a missile up, 4 a missile up whose launcher was shot, &H80
; reserved by GEN), k (its column 0's place),
; its top row, the missile's YY (its rows are YY - 4 to YY - 1) and the
; frames to wait before it fires. A launcher's x on screen is k - START
; (192 added when that is below 0). Each frame:
; - x = 191 (its column 0 has just gone off the left): its missile, if
;   any, is rubbed out and the entry freed, before the place is used
;   again by the next new column;
; - idle: the wait counts down; at 0, once the launcher is all on
;   screen (x <= 186), it fires: the missile starts in its tube;
; - a missile up: it moves up a dot; once it is off the top the
;   launcher is idle again, with a new wait (or, shot, the entry is
;   freed).
;---------------------------------------------------------------
MISS:	LDW	$2,START
	LD	$15,($2)
	LDW	$12,LTBL
	LD	$14,@NLT@
MS1:	PRE	iz,$12
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,MSN		;free
	SBC	$0,&H80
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
	ANC	$0,&H06		;gone off the left: a missile up?
	JR	Z,MS3
	LD	$3,(iz+&H03)
	LD	$4,$31
	CAL	MDRAW		;its missile rubbed out
MS3:	PRE	iz,$12
	ST	$31,(iz+&H00)	;free
	JR	MSN
MS4:	ANC	$0,&H06
	JR	NZ,MS6		;a missile up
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
	LD	$0,(iz+&H00)	;off the top
	SBC	$0,&H04
	JR	NZ,MS7
	ST	$31,(iz+&H00)	;its launcher shot: free
	JR	MSN
MS7:	ST	$30,(iz+&H00)	;idle again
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
; skipped (each byte changed is paid for: DEBT). Only sky is ever under a
; missile (test.ts checks), so nothing else is touched. Keeps $1, $3, $4,
; $12-$15 and $25 (uses $2, $6-$11, $16-$19, $22-$24, $26-$29).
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
	LD	$24,$31		;(the bytes changed: their time, below)
	LD	$8,$1
	CAL	MD1		;column k + 1
	CAL	MD1		;column k + 2
	LD	$26,$24		;the bytes' time, paid back in PACE
	LD	$27,$31
	JP	DEBTADD
MD1:	AD	$8,$30
	SBC	$8,192
	JR	C,MD2
	LD	$8,$31
MD2:	LD	$9,$31
	LDW	$26,BB
	ADW	$26,$8		;band 0's byte at this place
@MDBANDS@
	RTN

; DEBTADD: DEBT += $26,$27 (sixteenths of PACE's loop). Work that only
; some frames do (a missile moved, a slope picked, a wait drawn, a
; launcher looked after) adds its time to DEBT, and PACE waits that
; much less, so every frame takes as long. PACE pays it all each frame.
; (uses $22, $23, $28, $29)
SDEBT:	BIDW	$27		;(32nds to sixteenths)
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
	LD	$0,$1		;(its rows in two bands: more to draw)
	LDW	$10,SHIPYT
;	(falls into BAND2)

; BAND2: a sprite with its top on row $0, from the table at $10,$11: if
; it is in two bands, the second one's drawing and putting back is paid
; for (DEBT). (uses $0, $1, $10, $11, $22, $23, $26-$29)
BAND2:	BIU	$0
	LD	$1,$31
	ADW	$10,$0
	LDW	$26,($10)
	LDW	$0,2
	ADW	$26,$0
	LD	$0,($26)
	SBC	$0,2
	RTN	NZ
B2:	LDW	$26,@DB2@
	JP	DEBTADD
; BAND2N: the same time given back (a sprite charged for, then not drawn)
BAND2N:	BIU	$0
	LD	$1,$31
	ADW	$10,$0
	LDW	$26,($10)
	LDW	$0,2
	ADW	$26,$0
	LD	$0,($26)
	SBC	$0,2
	RTN	NZ
B2N:	LDW	$26,@DB2N@
	JP	DEBTADD

; OVLON: the enemies, the ship, the shots, the bursts and the bombs into
; the bytes DRAW sends next. Each goes in band by band (SPR, OVB): the 8
; ring bytes at START + its x (DRAW reads exactly those) are kept in a
; record on OVSTK, then ORed with its dots. The enemies go first, each
; checked against the land (meeting it: state 2, for ENEMIES to burst it
; next frame); then the ship, checked against all that: HIT = 1 if any of
; its dots meets one.
OVLON:	LDW	$2,OVLP
	LDW	$4,OVSTK
	STW	$4,($2)
	LDW	$2,START	;BB + START: the bytes DRAW sends start there
	LD	$4,($2)
	LD	$5,$31
	LDW	$2,BB
	ADW	$4,$2
	LDW	$2,OVBASE
	STW	$4,($2)
	LDW	$14,ETBL	;the enemies: state, x, y
EO1:	PRE	ix,$14
	LD	$0,(ix+&H00)
	ANC	$0,$0
	JR	Z,EO2
	LD	$8,(ix+&H01)
	LD	$9,(ix+&H02)
	LDW	$10,ENEMYYT
	LD	$24,$31
	CAL	SPR
	ANC	$24,$24
	JR	Z,EO2
	PRE	ix,$14		;it met the land: burst next frame
	LD	$0,&H02
	ST	$0,(ix+&H00)
EO2:	LDW	$0,5
	ADW	$14,$0
	LDW	$0,ECD		;(ETBL ends where ECD starts)
	SBCW	$14,$0
	JR	NZ,EO1
	LD	$24,$31		;nothing hit yet
	LDW	$2,SHIPX
	LD	$8,($2)
	LDW	$2,SHIPY
	LD	$9,($2)
	LDW	$10,SHIPYT
	CAL	SPR
	LDW	$2,HIT
	ST	$24,($2)
	LDW	$14,SHOT	;the shots: state, x, y
ON1:	PRE	ix,$14
	LD	$0,(ix+&H00)
	ANC	$0,$0
	JR	Z,ON2
	LD	$8,(ix+&H01)
	LD	$9,(ix+&H02)
	LDW	$10,SHOTYT
	CAL	SPR
ON2:	LDW	$0,3
	ADW	$14,$0
	LDW	$0,BTBL		;(SHOT ends where BTBL starts)
	SBCW	$14,$0
	JR	NZ,ON1
	LDW	$14,BTBL	;the bursts: frames left, x, y
ON3:	PRE	ix,$14
	LD	$0,(ix+&H00)
	ANC	$0,$0
	JR	Z,ON4
	LD	$8,(ix+&H01)
	LD	$9,(ix+&H02)
	LDW	$10,BURSTYT
	CAL	SPR
ON4:	LDW	$0,3
	ADW	$14,$0
	LDW	$0,FIRECD	;(BTBL ends where FIRECD starts)
	SBCW	$14,$0
	JR	NZ,ON3
	LDW	$14,BOMB	;the bombs: age, x, y
ON5:	PRE	ix,$14
	LD	$0,(ix+&H00)
	ANC	$0,$0
	JR	Z,ON6
	LD	$8,(ix+&H01)
	LD	$9,(ix+&H02)
	LDW	$10,BOMBYT
	CAL	SPR
ON6:	LDW	$0,3
	ADW	$14,$0
	LDW	$0,BOMBCD	;(BOMB ends where BOMBCD starts)
	SBCW	$14,$0
	JR	NZ,ON5
	RTN

; SPR: a sprite with its left-hand column at x $8, its top on row $9,
; from the table at $10,$11 (for each row: where its first band's ring is
; in BB, how many bands it is in (1 or 2), then its 8 bytes in that band
; and its 8 in the next). Keeps $14, $15, $24 ($24 = 1 if any of its dots
; meets one).
SPR:	LD	$0,$9
	BIU	$0
	LD	$1,$31
	ADW	$10,$0
	LDW	$26,($10)	;its dots at this height
	LDW	$28,($26)	;its first band's ring, from BB
	LDW	$2,OVBASE
	LDW	$0,($2)
	ADW	$28,$0
	LD	$0,$8
	LD	$1,$31
	ADW	$28,$0		;the bytes under its column 0
	LDW	$0,2
	ADW	$26,$0
	LD	$0,($26)	;how many bands
	ADW	$26,$30
	SB	$0,$30
	JR	Z,OVB		;one: only the first
	CAL	OVB		;the first band
	LDW	$0,384
	ADW	$28,$0
;	(the next: falls into OVB)
; OVB: one band of a sprite: the 8 ring bytes at $28 kept in a record at
; OVLP (where they are, then the bytes), met by and ORed with its 8 at
; $26 ($24 = 1 if any dots meet); $26 moves on 8, OVLP on 10
OVB:	LDW	$2,OVLP
	LDW	$12,($2)
	STW	$28,($12)
	LDW	$4,2
	ADW	$12,$4
	PRE	ix,$28
	LDM	$16,(ix+$31),8
	PRE	iz,$12
	STM	$16,(iz+$31),8
	LDW	$4,8
	ADW	$12,$4
	STW	$12,($2)
	PRE	iz,$26
	LDM	$0,(iz+$31),8
	ANCM	$16,$0,8	;(Z only if no byte has a dot of both)
	JR	Z,OB1
	LD	$24,$30		;a hit
OB1:	ORM	$16,$0,8
	STM	$16,(ix+$31),8
	LDW	$4,8		;(its dots came in over $4)
	ADW	$26,$4
	RTN

; OVLOFF: the ring bytes under the sprites put back, the last first,
; each record's time paid for (DEBT)
OVLOFF:	LDW	$2,OVLP
	LDW	$12,($2)
	LDW	$14,OVSTK
OF1:	SBCW	$12,$14
	RTN	Z
	LDW	$0,10
	SBW	$12,$0
	LDW	$28,($12)
	LDW	$0,2
	ADW	$0,$12
	PRE	iz,$0
	LDM	$16,(iz+$31),8
	PRE	ix,$28
	STM	$16,(ix+$31),8
ORS:	LDW	$26,@DOR@	;its time, paid back in the next PACE (before
	CAL	DEBTADD		;the next DRAW: in the same frame's time)
	JR	OF1

;---------------------------------------------------------------
; BURSTS: each burst (BTBL: frames left, x, y) moves left with the
; mountains and its time runs down; at 0, or at the left-hand edge, it
; is gone.
;---------------------------------------------------------------
BURSTS:	LDW	$14,BTBL
BU1:	PRE	iz,$14
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,BUN
	SB	$0,$30
	ST	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,BUN		;its time is up
	LD	$1,(iz+&H01)
	ANC	$1,$1
	JR	NZ,BU2
	ST	$31,(iz+&H00)	;at the left-hand edge: gone
	JR	BUN
BU2:	SB	$1,$30		;with the mountains
	ST	$1,(iz+&H01)
BUR:	LDW	$26,@DBU@	;its time (and its drawing's), paid back in PACE
	CAL	DEBTADD
	LD	$0,(iz+&H02)
	LDW	$10,BURSTYT
	CAL	BAND2
BUN:	LDW	$0,3
	ADW	$14,$0
	LDW	$0,FIRECD	;(BTBL ends where FIRECD starts)
	SBCW	$14,$0
	JR	NZ,BU1
	RTN

; NEWBURST: a burst with its top left at x $0, row $1 (kept on the
; screen), if BTBL has room. Keeps $8, $9, $12-$15.
NEWBURST:SBC	$0,@BXLIM@
	JR	C,NB0
	LD	$0,@BXLIM@
	SB	$0,$30
NB0:	SBC	$1,@BYLIM@
	JR	C,NB1
	LD	$1,@BYLIM@
	SB	$1,$30
NB1:	LDW	$2,BTBL
	LD	$4,@NBURST@
	LDW	$6,3
NB2:	LD	$5,($2)
	ANC	$5,$5
	JR	Z,NB3
	ADW	$2,$6
	SB	$4,$30
	JR	NZ,NB2
	RTN			;no room: no burst
NB3:	LD	$5,@BURSTN@
	ST	$5,($2)
	ADW	$2,$30
	ST	$0,($2)
	ADW	$2,$30
	ST	$1,($2)
BURN:	LDW	$26,@DBU@
	CAL	DEBTADD
	LD	$0,$1
	LDW	$10,BURSTYT
	JR	BAND2

;---------------------------------------------------------------
; SHOTS: each shot (SHOT: state, x, y) moves on SHV dots; past the reach
; (x >= SHLIM) it is gone, else SHTEST. Then EXE, gathered last frame
; (MOVEK), fires one from the ship's nose, if one is free and FIREGAP
; frames have gone since the last; the pew starts.
;---------------------------------------------------------------
SHOTS:	LDW	$14,SHOT
SH1:	PRE	iz,$14
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,SHN
SHL:	LDW	$26,@DSL@	;its time, paid back in PACE
	CAL	DEBTADD
	PRE	iz,$14
	LD	$0,(iz+&H01)
	AD	$0,@SHV@
	ST	$0,(iz+&H01)
	SBC	$0,@SHLIM@
	JR	C,SH2
	ST	$31,(iz+&H00)	;out of reach: gone
	JR	SHN
SH2:	CAL	SHTEST
SHN:	LDW	$0,3
	ADW	$14,$0
	LDW	$0,BTBL		;(SHOT ends where BTBL starts)
	SBCW	$14,$0
	JR	NZ,SH1
	LDW	$2,FIRECD	;fire?
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,SF1
	SB	$0,$30		;not yet
	ST	$0,($2)
	RTN
SF1:	LDW	$2,MOVEK
	LD	$0,($2)
	ANC	$0,@KB_EXE@
	RTN	Z
	LDW	$2,SHIPX
	LD	$8,($2)
	AD	$8,8		;from its nose
	SBC	$8,@SHLIM@
	RTN	NC		;(too near the right-hand edge)
	LDW	$14,SHOT	;a free one?
	LD	$24,$31		;(the time looking, in sixteenths)
SF2:	PRE	iz,$14
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,FIR
SFX:	AD	$24,@DSF@
	LDW	$0,3
	ADW	$14,$0
	LDW	$0,BTBL
	SBCW	$14,$0
	JR	NZ,SF2
SFU:	LDW	$26,@DFU@	;all up (the time looking, paid back in PACE)
	AD	$26,$24
	JP	DEBTADD
FIR:	LDW	$26,@DFI@	;its time (and the looking), paid back in PACE
	AD	$26,$24
	CAL	DEBTADD
	PRE	iz,$14
	ST	$30,(iz+&H00)
	ST	$8,(iz+&H01)
	LDW	$2,SHIPY
	LD	$0,($2)
	AD	$0,@SHDY@
	ST	$0,(iz+&H02)
	LDW	$2,FIRECD
	LD	$0,@FIREGAP@
	ST	$0,($2)
	LDW	$2,SNDT		;pew
	ST	$30,($2)
;	(falls into SHTEST)

; SHTEST: does shot IZ (at x, y) meet an enemy (ETEST), or anything in
; the rings, under its 6 columns on its row? Nothing: it is drawn this frame. Something: the
; shot ends, and a missile there is rubbed out, or else a launcher there
; is taken out of the rings, or else it was a mountain. Keeps $14, $15.
SHTEST:	LD	$8,(iz+&H01)	;x
	LD	$9,(iz+&H02)	;y
	LD	$10,5		;an enemy in its box (6 columns, 1 row)?
	LD	$21,$31
	CAL	ETEST
	ANC	$0,$0
	JR	Z,STR
	PRE	iz,$14		;the shot ends on it
	ST	$31,(iz+&H00)
	RTN
STR:	LD	$0,$9		;its band's ring
	BID	$0
	BID	$0
	BID	$0
	BIU	$0
	LD	$1,$31
	LDW	$2,BOFF
	ADW	$2,$0
	LDW	$28,($2)
	LDW	$0,BB
	ADW	$28,$0
	LDW	$2,START
	LD	$20,($2)
	LD	$0,$20
	LD	$1,$31
	ADW	$28,$0
	LD	$0,$8
	ADW	$28,$0		;the bytes under it
	LD	$0,$9		;its dot in them
	AN	$0,&H07
	LDW	$2,BITM
	ADW	$2,$0
	LD	$10,($2)
	PRE	ix,$28
	LDM	$16,(ix+$31),6
	OR	$16,$17
	OR	$16,$18
	OR	$16,$19
	OR	$16,$20
	OR	$16,$21
	AN	$16,$10
	JR	NZ,ST1
SHO:	LDW	$26,@DSO@	;nothing there: drawn (its time paid back in PACE)
	JP	DEBTADD
ST1:	ST	$31,(iz+&H00)	;a hit: the shot ends
	LD	$10,5		;its box: 6 columns, 1 row
	LD	$21,$31
;	(falls into HITAT)

; HITAT: what is in the box at x $8, row $9, $10 + 1 columns wide and $21
; + 1 rows high (where a shot or bomb met a dot)? A missile there is
; rubbed out, or else a launcher there is taken out of the rings (each
; with a burst, its points, and HITK = 1), or else it was a mountain.
; Keeps $14, $15.
HITAT:
SHH:	LDW	$26,@DSH@	;the time to see what it hit, paid back in PACE
	CAL	DEBTADD
	LDW	$2,START
	LD	$20,($2)
	LDW	$26,&H0001	;(the search's time, in 32nds of a loop, rounded:
	LDW	$4,@DSC@	;halved in SDEBT, and paid back in PACE)
	LDW	$16,@DSX@
	LDW	$12,LTBL	;a missile there?
	LD	$11,@NLT@
	LDW	$6,5		;(an entry's size)
SM1:	ADW	$26,$4
	LD	$0,($12)
	ANC	$0,&H06
	JR	Z,SM2		;no missile up
SMX:	ADW	$26,$16	;(one looked at: more time)
	PRE	iz,$12
	LD	$1,(iz+&H01)	;its column 1 on screen: k - START + 1
	SB	$1,$20
	JR	NC,SM3
	AD	$1,192
SM3:	AD	$1,$30
	LD	$2,$1		;x <= its column 2?
	AD	$2,$30
	SBC	$2,$8
	JR	C,SM2
	LD	$2,$8		;its column 1 <= the box's last?
	AD	$2,$10
	SBC	$2,$1
	JR	C,SM2
	LD	$2,$9		;its rows YY - 4 to YY - 1 meet the box's:
	AD	$2,4		;y + 4 + h - 1 - YY < h + 3
	AD	$2,$21
	LD	$3,(iz+&H03)
	SB	$2,$3
	LD	$3,$21
	AD	$3,4
	SBC	$2,$3
	JR	C,SMF
SM2:	ADW	$12,$6
	SB	$11,$30
	JR	NZ,SM1
	JR	SL0
SMF:	CAL	SDEBT		;shot down: the missile at $12
	LDW	$2,HITK
	ST	$30,($2)
	LD	$16,&H50	;50 points
	LD	$17,$31
	LD	$18,$31
	CAL	ADDPTS
	PRE	iz,$12
	LD	$1,(iz+&H01)	;a burst where it was
	SB	$1,$20
	JR	NC,SM4
	AD	$1,192
SM4:	LD	$0,$1
	LD	$1,(iz+&H03)
	SB	$1,5
	JR	NC,SM5
	LD	$1,$31
SM5:	CAL	NEWBURST
	PRE	iz,$12
	LD	$1,(iz+&H01)
	LD	$3,(iz+&H03)
	LD	$4,$31
	CAL	MDRAW		;rubbed out
	PRE	iz,$12
	ST	$31,(iz+&H03)
	LD	$0,(iz+&H00)
	SBC	$0,&H04
	JR	NZ,SM6
	ST	$31,(iz+&H00)	;(its launcher shot before: free)
	RTN
SM6:	ST	$30,(iz+&H00)	;its launcher idle, with a new wait
	JP	WAIT
SL0:	LDW	$12,LTBL	;a launcher there?
	LD	$11,@NLT@
SL1:	ADW	$26,$4
	LD	$0,($12)
	ANC	$0,&H03
	JR	Z,SL2		;no launcher
SLX:	ADW	$26,$16
	PRE	iz,$12
	LD	$1,(iz+&H01)	;its column 0 on screen
	SB	$1,$20
	JR	NC,SL3
	AD	$1,192
SL3:	LD	$2,$1		;x <= its column 4?
	AD	$2,4
	SBC	$2,$8
	JR	C,SL2
	LD	$2,$8		;its column 0 <= the box's last?
	AD	$2,$10
	SBC	$2,$1
	JR	C,SL2
	LD	$2,$9		;its rows top to top + 6 meet the box's:
	AD	$2,$21		;y + h - 1 - top < h + 6
	LD	$3,(iz+&H02)
	SB	$2,$3
	LD	$3,$21
	AD	$3,7
	SBC	$2,$3
	JR	C,SLF
SL2:	ADW	$12,$6
	SB	$11,$30
	JR	NZ,SL1
	JP	SDEBT		;a mountain: nothing more
SLF:	CAL	SDEBT		;shot: the launcher at $12
	LDW	$2,HITK
	ST	$30,($2)
	PRE	iz,$12
	LD	$1,(iz+&H01)	;a burst on it
	SB	$1,$20
	JR	NC,SL4
	AD	$1,192
SL4:	LD	$0,$1
	LD	$1,(iz+&H02)
	AD	$1,$30
	CAL	NEWBURST
KIL:	LDW	$26,@DKL@	;its time, paid back in PACE
	CAL	DEBTADD
	PRE	iz,$12
	LD	$0,(iz+&H00)	;1: free; 2: its missile flies on alone
	SBC	$0,&H02
	JR	Z,KL0
	LD	$0,$31
KL0:	AD	$0,$0
	ST	$0,(iz+&H00)
	LD	$10,(iz+&H01)	;its 5 columns: the bytes of the 2 bands it is
	LD	$4,25		;in, both copies, without its dots (LTAB: on a
	LD	$2,(iz+&H02)	;floor 25 - top high). Only sky and floor are
	SB	$4,$2		;around it, and a missile in its tube is on
	BIU	$4		;none of its dots.
	BIU	$4
	LD	$5,$31
	BID	$2		;its first band: top / 8 (but at most 2: from
	BID	$2		;there, 2 bands)
	BID	$2
	SBC	$2,3
	JR	C,KLB
	LD	$2,2
KLB:	AD	$4,$2		;(LTAB: that band's byte on)
	BIU	$2
	LD	$3,$31
	LDW	$16,BOFF
	ADW	$16,$2
	LDW	$18,($16)	;that band's ring
	LDW	$2,BB
	ADW	$18,$2
	LDW	$6,LTCOL
	LD	$11,5
KL1:	LDW	$26,($6)
	ADW	$26,$4
	LD	$0,$10
	LD	$1,$31
	LD	$28,$18
	LD	$29,$19
	ADW	$28,$0
	LD	$3,2
KL2:	LD	$0,($26)
	ANC	$0,$0
	JR	Z,KL4		;(none of its dots in this band)
	XR	$0,&HFF
	PRE	ix,$28
	LD	$2,(ix+$31)
	AN	$2,$0
	ST	$2,(ix+$31)
	ST	$2,(ix+&HC0)
KL4:	ADW	$26,$30
	LDW	$0,384
	ADW	$28,$0
	SB	$3,$30
	JR	NZ,KL2
	LDW	$0,2
	ADW	$6,$0
	AD	$10,$30
	SBC	$10,192
	JR	C,KL3
	LD	$10,$31
KL3:	SB	$11,$30
	JR	NZ,KL1
	LD	$16,$31		;100 points
	LD	$17,$30
	LD	$18,$31
;	(falls into ADDPTS)

;---------------------------------------------------------------
; ADDPTS: $16-$18 points (BCD, the low byte first) added to SCORE; each
; byte of it that changed is drawn again in HUDR. At 5000, once a game,
; a life more. Its time is paid back in PACE. Keeps $12-$15, $20, $25.
;---------------------------------------------------------------
ADDPTS:	PRE	ix,SCORE
	LDM	$0,(ix+$31),3	;the score was
	ADBM	$16,$0,3	;and is
	STM	$16,(ix+$31),3
	LD	$24,@DPT@	;(its time, and the digits drawn: paid back in PACE)
	LDW	$28,HUDR	;its high byte's 2 digits (PUT2 moves $28 on 8:
	LDW	$26,8		;so does $26 when a byte hasn't changed)
	SBC	$18,$2
	JR	Z,AD0
	LD	$3,$18
	CAL	PUT2
	JR	AD1
AD0:	ADW	$28,$26
AD1:	SBC	$17,$1		;the middle byte's
	JR	Z,AD4
	LD	$3,$17
	CAL	PUT2
	JR	AD2
AD4:	ADW	$28,$26
AD2:	SBC	$16,$0		;the low byte's
	JR	Z,AD3
	LD	$3,$16
	CAL	PUT2
AD3:	LD	$26,$24
	LD	$27,$31
	CAL	DEBTADD
	LDW	$6,XTRA		;the life more: at 5000, once
	LD	$8,($6)
	ANC	$8,$8
	RTN	NZ
	ANC	$18,$18
	JR	NZ,AP1
	SBC	$17,&H50
	RTN	C
AP1:	ST	$30,($6)
LIF:	LDW	$26,@DLF@	;its time, paid back in PACE
	CAL	DEBTADD
	LDW	$6,LIVES
	LD	$8,($6)
	AD	$8,$30
	ST	$8,($6)
;	(falls into SHOWLV)

; SHOWLV: the ships in reserve (LIVES - 1, 3 at most) into HUDL
; (uses $0-$7, $16)
SHOWLV:	LDW	$2,HUDL
	LDW	$4,24
	CAL	CLR
	LDW	$2,LIVES
	LD	$16,($2)
	SBC	$16,5
	JR	C,SV0
	LD	$16,4
SV0:	LDW	$6,HUDL		;(a column clear on the left)
	ADW	$6,$30
SV1:	SB	$16,$30
	RTN	Z
	RTN	C
	PRE	ix,ICON
	LDM	$0,(ix+$31),6
	PRE	ix,$6
	STM	$0,(ix+$31),6
	LDW	$2,6
	ADW	$6,$2
	JR	SV1

; DIGITS: the 6 digits of the BCD number at $12 (3 bytes, the low first)
; at $28 on (uses $3-$11, $24, IZ)
DIGITS:	PRE	iz,$12
	LD	$3,(iz+&H02)
	CAL	PUT2
	LD	$3,(iz+&H01)
	CAL	PUT2
	LD	$3,(iz+&H00)
;	(falls into PUT2)
; PUT2: the 2 digits of $3 at $28 on, $28 8 on; $24 adds their time
PUT2:	AD	$24,@DDG@
	LD	$4,$3
	DID	$4
	CAL	PUTG
	LD	$4,$3
	AN	$4,&H0F
;	(falls into PUTG)
; PUTG: glyph $4 (FONT: 3 columns and a gap, rows 1-5 of a band) at $28
; on, $28 4 on (uses $4-$11)
PUTG:	BIU	$4
	BIU	$4
	LD	$5,$31
	LDW	$6,FONT
	ADW	$6,$4
	PRE	ix,$6
	LDM	$8,(ix+$31),4
	PRE	ix,$28
	STM	$8,(ix+$31),4
	LDW	$6,4
	ADW	$28,$6
	RTN
; PUTS: the glyphs at $26 (to &HFF) at $28 on
PUTS:	LD	$4,($26)
	ADW	$26,$30
	SBC	$4,&HFF
	RTN	Z
	CAL	PUTG
	JR	PUTS

;---------------------------------------------------------------
; BOMBS: each bomb (BOMB: age, x, y) moves on along its path (BDX, BDY
; at its age); past BXEND it is gone, else BTEST. Then EXP, gathered last
; frame (MOVEK), drops one from under the ship, if one is free and
; BOMBGAP frames have gone since the last.
;---------------------------------------------------------------
BOMBS:	LDW	$14,BOMB
BM1:	PRE	iz,$14
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,BMN
	LD	$0,(iz+&H00)	;its path at its age (its time: in BTEST, below)
	LD	$2,$0
	LD	$3,$31
	LDW	$4,BDX
	ADW	$4,$2
	LD	$6,($4)
	LDW	$4,BDY
	ADW	$4,$2
	LD	$7,($4)
	SBC	$0,@BAGEMAX@	;(older: the last step again)
	JR	NC,BM2
	AD	$0,$30
	ST	$0,(iz+&H00)
BM2:	LD	$8,(iz+&H01)
	AD	$8,$6
	ST	$8,(iz+&H01)
	SBC	$8,@BXEND@
	JR	C,BM3
	ST	$31,(iz+&H00)	;off to the right: gone
	LDW	$26,@DBH@	;(its time, about a hit's: paid back in PACE)
	CAL	DEBTADD
	JR	BMN
BM3:	LD	$9,(iz+&H02)
	AD	$9,$7
	SBC	$9,@BYMAXB@
	JR	C,BM4
	LD	$9,@BYMAXB@	;(no lower: the ground is always there)
BM4:	ST	$9,(iz+&H02)
	CAL	BTEST
BMN:	LDW	$0,3
	ADW	$14,$0
	LDW	$0,BOMBCD	;(BOMB ends where BOMBCD starts)
	SBCW	$14,$0
	JR	NZ,BM1
	LDW	$2,BOMBCD	;drop one?
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,BF1
	SB	$0,$30		;not yet
	ST	$0,($2)
	RTN
BF1:	LDW	$2,MOVEK
	LD	$0,($2)
	ANC	$0,@KB_EXP@
	RTN	Z
	LDW	$2,SHIPX
	LD	$8,($2)
	AD	$8,@BDX0@	;from under the ship
	SBC	$8,@BXEND@
	RTN	NC		;(too near the right-hand edge)
	LDW	$14,BOMB	;a free one?
BF2:	PRE	iz,$14
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,DRP
	LDW	$0,3
	ADW	$14,$0
	LDW	$0,BOMBCD
	SBCW	$14,$0
	JR	NZ,BF2
	RTN			;both down
DRP:	LDW	$26,@DDR@	;its time, paid back in PACE
	CAL	DEBTADD
	PRE	iz,$14
	ST	$30,(iz+&H00)	;age 1
	ST	$8,(iz+&H01)
	LDW	$2,SHIPY
	LD	$9,($2)
	AD	$9,@BDY0@
	SBC	$9,@BYMAXB@
	JR	C,DR2
	LD	$9,@BYMAXB@
DR2:	ST	$9,(iz+&H02)
	LDW	$2,BOMBCD
	LD	$0,@BOMBGAP@
	ST	$0,($2)
;	(falls into BTEST)

; BTEST: does bomb IZ (at x $8, row $9) meet an enemy (ETEST), or
; anything in the rings? Its
; dots (BOMBYT, as OVLON draws it) against the ring bytes under it, band
; by band. Nothing: drawn this frame. Something: it is gone, and HITAT
; finds what it met; on a mountain, a burst. Keeps $14, $15.
BTEST:	LD	$10,2		;an enemy in its box (3 x 3)?
	LD	$21,2
	CAL	ETEST
	ANC	$0,$0
	JR	Z,BTR
	PRE	iz,$14		;the bomb ends on it
	ST	$31,(iz+&H00)
	RTN
BTR:	LD	$0,$9
	BIU	$0
	LD	$1,$31
	LDW	$10,BOMBYT
	ADW	$10,$0
	LDW	$26,($10)	;its dots on this row
	LDW	$28,($26)	;its first band's ring, from BB
	LDW	$2,BB
	ADW	$28,$2
	LDW	$2,START
	LD	$0,($2)
	LD	$1,$31
	ADW	$28,$0
	LD	$0,$8
	ADW	$28,$0		;the ring bytes under it
	LDW	$0,2
	ADW	$26,$0
	LD	$10,($26)	;how many bands
	ADW	$26,$30
	PRE	ix,$28
	LDM	$0,(ix+$31),8
	PRE	ix,$26
	LDM	$16,(ix+$31),8
	ANCM	$0,$16,8
	JR	NZ,BT1
	SB	$10,$30
	JR	Z,BTO		;in one band: nothing met
BT2:	LD	$12,$26	;in two: the second looked at (its time, paid
	LD	$13,$27		;back in PACE; DEBTADD's $26-$29 kept)
	LD	$2,$28
	LD	$3,$29
	LDW	$26,@DBT@
	CAL	DEBTADD
	LD	$26,$12
	LD	$27,$13
	LD	$28,$2
	LD	$29,$3
	LDW	$4,384		;the next band
	ADW	$28,$4
	LDW	$4,8
	ADW	$26,$4
	PRE	ix,$28
	LDM	$0,(ix+$31),8
	PRE	ix,$26
	LDM	$16,(ix+$31),8
	ANCM	$0,$16,8
	JR	NZ,BT1
BTO:	LDW	$26,@DBS@	;nothing: drawn (its time, moved, looked at and
	CAL	DEBTADD		;drawn, paid back in PACE, and its second band's)
	LD	$0,$9
	LDW	$10,BOMBYT
	JP	BAND2
BT1:	ST	$31,(iz+&H00)	;it met something: gone
	LDW	$26,@DBH@	;(its time, moved and looked at, paid back in PACE)
	CAL	DEBTADD
	LDW	$2,HITK
	ST	$31,($2)
	LD	$10,2		;its box: 3 columns, 3 rows
	LD	$21,2
	CAL	HITAT
	LDW	$2,HITK		;a missile or launcher: its burst is made
	LD	$0,($2)
	ANC	$0,$0
	RTN	NZ
BMB:	LD	$0,$8		;a mountain: a burst on the bomb
	SB	$0,$30
	JR	NC,BB1
	LD	$0,$31
BB1:	LD	$1,$9
	SB	$1,$30
	JR	NC,BB2
	LD	$1,$31
BB2:	JP	NEWBURST

;---------------------------------------------------------------
; ENEMIES: the game's time (GTIME, 4 ms ticks, the frame's from SPDTICK)
; and its stage (NEMAX, LTHR); then each enemy (ETBL: state, x, y, its
; wave's top row, its place in the wave). Flying: EV dots left (at the
; left-hand edge it is gone) and a step on along its wave (EWAVE). Met
; the land as it was drawn (state 2, from OVLON): a burst, and it is gone.
; Then, once ECD has run down, if fewer than NEMAX fly, a new one comes
; in at the right-hand edge, its wave centred on the ship's row; ECD
; waits EGAP-EGAP+31 frames before the next (EGAPMIN, while all fly).
;---------------------------------------------------------------
ENEMIES:LDW	$2,SPEED	;the time
	LD	$0,($2)
	LD	$1,$31
	LDW	$2,SPDTICK
	ADW	$2,$0
	LD	$0,($2)
	LDW	$2,GTIME
	LDW	$4,($2)
	ADW	$4,$0
	LDW	$6,@T3@
	SBCW	$4,$6
	JR	C,EG1
	LD	$4,$6		;(no further: stage 3 for good)
	LD	$5,$7
EG1:	STW	$4,($2)
	LD	$0,3		;the stage
	LD	$1,@LTH3@
	SBCW	$4,$6
	JR	NC,EG2
	LD	$0,2
	LD	$1,@LTH2@
	LDW	$6,@T2@
	SBCW	$4,$6
	JR	NC,EG2
	LD	$0,1
	LD	$1,@LTH1@
EG2:	LDW	$2,NEMAX
	ST	$0,($2)
	LDW	$2,LTHR
	ST	$1,($2)
	LD	$20,$31		;how many fly
	LDW	$12,&H0000	;a free entry (0: none seen yet)
	LDW	$14,ETBL
EN1:	PRE	iz,$14
	LD	$0,(iz+&H00)
	ANC	$0,$0
	JR	Z,ENF
	SBC	$0,&H02
	JR	NZ,EML
EDL:	LDW	$26,@DED@	;it met the land: a burst on it, and it is gone
	CAL	DEBTADD		;(its time, paid back in PACE)
	PRE	iz,$14
	ST	$31,(iz+&H00)
	LD	$0,(iz+&H01)
	AD	$0,$30
	LD	$1,(iz+&H02)
	CAL	NEWBURST
	JR	ENF
EML:	LD	$0,(iz+&H01)	;EV dots left
	SBC	$0,@EV@
	JR	NC,EM1
EOL:	LDW	$26,@DEO@	;off the left: gone (its time, paid back in PACE)
	CAL	DEBTADD
	PRE	iz,$14
	ST	$31,(iz+&H00)
	JR	ENF
EM1:	SB	$0,@EV@
	ST	$0,(iz+&H01)
	LD	$2,(iz+&H04)	;a step on along its wave
	AD	$2,$30
	AN	$2,@EWMASK@
	ST	$2,(iz+&H04)
	LD	$3,$31
	LDW	$4,EWAVE
	ADW	$4,$2
	LD	$0,($4)
	LD	$1,(iz+&H03)
	AD	$0,$1
	ST	$0,(iz+&H02)
	AD	$20,$30		;one more flying
EMD:	LDW	$26,@DEM@	;its time (moved, drawn, put back), paid back in PACE
	CAL	DEBTADD
	LDW	$10,ENEMYYT	;(and its second band's, if any)
	CAL	BAND2
	JR	ENN
ENF:	ANC	$13,$13		;free: the first one is noted
	JR	NZ,ENN
	LD	$12,$14
	LD	$13,$15
ENN:	LDW	$0,5
	ADW	$14,$0
	LDW	$0,ECD		;(ETBL ends where ECD starts)
	SBCW	$14,$0
	JR	NZ,EN1
	LDW	$2,ECD		;a new one?
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,ES1
	SB	$0,$30		;not yet
	ST	$0,($2)
	RTN
ES1:	LDW	$4,NEMAX
	LD	$1,($4)
	SBC	$20,$1
	JR	C,ESP
	LD	$0,@EGAPMIN@	;all there: a pause before the next, once one goes
	ST	$0,($2)
	RTN
ESP:	LDW	$26,@DES@	;its time, paid back in PACE
	CAL	DEBTADD
	PRE	iz,$12
	ST	$30,(iz+&H00)
	LD	$0,@EX0@	;at the right-hand edge
	ST	$0,(iz+&H01)
	ST	$31,(iz+&H04)	;its wave from the start
	LDW	$2,SHIPY	;centred on the ship's row
	LD	$1,($2)
	SB	$1,@EAMP@
	JR	NC,ES4
	LD	$1,$31
ES4:	SBC	$1,@ECYMAX@
	JR	C,ES5
	LD	$1,@ECYMAX@
ES5:	ST	$1,(iz+&H03)
	LDW	$4,EWAVE
	LD	$0,($4)
	AD	$0,$1
	ST	$0,(iz+&H02)
	CAL	RAND		;(uses $4-$9) the next in EGAP-EGAP+31 frames
	AN	$8,&H1F
	AD	$8,@EGAP@
	LDW	$2,ECD
	ST	$8,($2)
	LDW	$10,ENEMYYT
	JP	BAND2

; ETEST: does the box at x $8, row $9, $10 + 1 columns wide and $21 + 1
; rows high meet a flying enemy's (7 x 5)? Then it is destroyed (a burst
; on it, 200 points) and $0 = 1; else $0 = 0. Keeps $14, $15, IZ, and
; with $0 = 0 also $8, $9, $10, $21. (uses $0-$7, $11, $24, $26-$29, IX)
ETEST:	PRE	ix,ETBL		;(each entry written out: build.ts)
	LD	$24,$31		;(the time looking, in sixteenths)
@ETESTU@
	ANC	$24,$24		;nothing (the time looking, if any, paid back in PACE)
	JR	Z,ET0
	LD	$26,$24
	LD	$27,$31
	CAL	DEBTADD
ET0:	LD	$0,$31
	RTN
ETH:	PRE	ix,$6
	ST	$31,(ix+&H00)	;destroyed
EKL:	LD	$26,$24	;its time, paid back in PACE: the looking, and
	LD	$27,$31		;the rest (less than nothing: now it won't be
	LDW	$2,@DEK@	;drawn, which ENEMIES counted)
	ADW	$26,$2
	CAL	DEBTADD
	LD	$0,(ix+&H02)	;(and its second band's, if any, given back)
	LDW	$10,ENEMYYT
	CAL	BAND2N
	LD	$0,(ix+&H01)	;a burst on it
	AD	$0,$30
	LD	$1,(ix+&H02)
	CAL	NEWBURST
	LD	$16,$31		;200 points
	LD	$17,&H02
	LD	$18,$31
	CAL	ADDPTS
	LD	$0,$30
	RTN

;---------------------------------------------------------------
; SOUND: the pew's table for this frame's PACE (SNDT: 0 silent, else
; the pew's frame 1 on), then the next frame of it
;---------------------------------------------------------------
SOUND:	LDW	$2,SNDT
	LD	$0,($2)
	LD	$4,$0
	ANC	$0,$0
	JR	Z,SN1
	AD	$0,$30
	SBC	$0,@NPEW1@
	JR	C,SN0
	LD	$0,$31		;the end of it
SN0:	ST	$0,($2)
SN1:	BIU	$4
	LD	$5,$31
	LDW	$2,SNDP
	ADW	$2,$4
	LDW	$4,($2)
	LDW	$2,SNDPTR
	STW	$4,($2)
	RTN

;---------------------------------------------------------------
; DRAW: the 191 columns to the LCD, band by band (band 0 with the HUD
; bytes ORed into its first 24 columns and its last 23). Each band is one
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
	LD	$24,$31		;band 0, with HUDL and HUDR ORed in
	PRE	ix,$18
	PRE	iz,HUDL
	LD	$2,&H82
	CAL	CMD
@SEND96H@
	PRE	iz,HUDR
	LD	$2,&H92
	CAL	CMD
@SEND95H@
	LDW	$2,384
	ADW	$18,$2
	AD	$24,$30
DR1:	PRE	ix,$18
	LD	$2,&H82		;the left-hand chip: 96 columns
	CAL	CMD
@SEND96@
	LD	$2,&H92		;the right-hand chip: 95 columns
	CAL	CMD
@SEND95@
	LDW	$2,384		;the next band's ring
	ADW	$18,$2
	AD	$24,$30
	SBC	$24,&H04
	JR	NZ,DR1
	RTN

; CMD: the command for chip $2 (&H82 or &H92), column 0, band $24, then
; on to data. (The data is sent 8 bytes at a time, LDIM then STLM, written
; out in full by build.ts: no loop to go round.)
CMD:	LD	$3,$31
	LD	$4,$24
	PPO	&HFF		;a command
	STLM	$2,3
	PPO	&HFE		;then data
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
; In a valley, a quarter, half or three quarters of the time (LTHR, by
; the stage; while LTBL has room), the flat run is 7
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
	LD	$12,$8		;up, so this is a valley: a launcher, as often as
	AN	$12,&HC0	;the stage has them (RAND's top 2 bits under LTHR)
	LDW	$14,LTHR
	LD	$13,($14)
	SBC	$12,$13
	JR	NC,GNP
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
GL2:	AD	$26,@DLR@	;(and reserving it)
	CAL	DEBTADD
	LD	$15,&H80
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
; KEYS: BRK leaves; a press of right or left makes it faster or slower
; (the arrows are read here, once a frame, into $11; the other keys are
; gathered in $25: there are only 8 bits).
; The keys are looked at all through PACE's wait (SAMPLE), and $25
; gathers what was held, so a short press isn't missed while the frame
; is drawn: any press longer than the drawing (about 20 ms) counts.
;---------------------------------------------------------------
KEYS:	CAL	SAMPLE		;and what is held now
	LDW	$2,MOVEK	;the ship's keys, for MOVE, SHOTS and BOMBS
	ST	$25,($2)
	ANC	$25,@KB_BRK@
	JP	NZ,EXIT
	LD	$25,$31		;gather afresh
	LD	$11,$31		;the arrows, held now (they aren't gathered:
@ARROWS@
	LDW	$2,KLAST	;a press is longer than a frame)
	LD	$10,($2)
	ST	$11,($2)
	XR	$10,&HFF
	AN	$11,$10		;just pressed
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
; (uses $0, $1)
SAMPLE:
@SAMPLE@
	RTN

; PACE: wait out the rest of the frame, looking at the keys all the while
; and playing the sound (SPDTAB: loop counts, less DEBT). The last loop is a short one, of 1-16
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
	JR	NZ,PAS
PA0:	LD	$6,&H0F	;(more owed than the frame has: no wait at all,
	CAL	SAMPLE		;but the keys looked at)
	JR	PAF
PAS:	LDW	$2,SNDPTR	;the sound: this frame's table of flips (IZ),
	LDW	$10,($2)	;where it is in it ($8), the port ($7)
	PRE	iz,$10
	LDW	$2,SNDPH
	LD	$8,($2)
	LDW	$2,PDV
	LD	$7,($2)
PA1:	CAL	SAMPLE
	LD	$9,(iz+$8)	;&HC0: flip the buzzer this turn; 0: not
	XR	$7,$9
	PST	pd,$7
	AD	$8,$30
	AN	$8,&H1F
	SBW	$12,$30
	JR	NZ,PA1
PAE:	LDW	$2,SNDPH
	ST	$8,($2)
	LDW	$2,PDV
	ST	$7,($2)
PAF:	XR	$6,&H0F		;16 - r sixteenths of a loop (1-16)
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
; 0-HMAX of the floor under it, its dots in bands 0-3
@LTAB@
; the missile (build.ts): for each YY, its dots in bands 0-3
@MTAB@
; the sprites (build.ts): the ship, the shot, the burst, the bomb, the enemy: for each row
; its top can be on, where its dots are
@SPRT@
; the pew (build.ts): for each of its frames, 32 bytes, &HC0 on the turns
; of PACE's loop that flip the buzzer; SNDP: where each frame's starts
; (0: silence)
@SNDT@
; the font (build.ts): 4 bytes a glyph, digits first; the texts; the
; ship in reserve
@FONT@
; the start screen: 4 bands of 192 columns
@TPIC@
; the bombs' path (build.ts): BDX, BDY: the columns and rows a bomb moves
; at each age (1 on; the last again after that)
@BPATH@
; the enemies' wave (build.ts): each step's row, from the wave's top
@EWAVE@
; the game's time a frame takes, in 4 ms ticks, at each speed
@SPDTICK@
BOFF:	DW	0		;each band's ring, from BB
	DW	384
	DW	768
	DW	1152
BITM:	DB	&H80,&H40,&H20,&H10,&H08,&H04,&H02,&H01	;each row's dot in its band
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
KLAST:	DB	0		;the arrows held last frame (as $11 in KEYS)
DEBT:	DB	0,0		;PACE's loops owed, in sixteenths (DEBTADD)
SHIPX:	DB	0		;the ship's left-hand column on the screen (0-XMAX)
SHIPY:	DB	0		;its top row (0-YMAX)
MOVEK:	DB	0		;the keys gathered last frame (as $25)
HIT:	DB	0		;1: the ship met something this frame
OVBASE:	DB	0,0		;BB + START, this frame (OVLON)
NCRASH:	DB	0		;crashes since the start (for test.ts)
CRN:	DB	0		;CRASH's count
PDSAVE:	DB	0		;port PD as it was (for the exit)
PDV:	DB	0		;port PD now
SNDPH:	DB	0		;where PACE is in the sound's table (0-31)
SNDPTR:	DB	0,0		;this frame's table of flips
OVLP:	DB	0,0		;the next record on OVSTK
OVSTK:	DS	@OVSZ@		;OVLON's records: a place, 8 bytes kept
SHOT:	DS	@SHOTSZ@	;(INIT clears SHOT to SNDT) the shots: state, x, y
BTBL:	DS	@BTBLSZ@	;the bursts: frames left, x, y
FIRECD:	DB	0		;frames before the next shot may go
SNDT:	DB	0		;the pew's next frame (0: none)
BOMB:	DS	@BOMBSZ@	;(INIT clears it and BOMBCD too) the bombs: age, x, y
BOMBCD:	DB	0		;frames before the next bomb may drop
; (INIT clears ETBL and ECD too) the enemies: state (1 flying, 2 met the
; land), x, y, its wave's top, its step
@ETBLD@
ECD:	DB	0		;frames before the next enemy may come
HITK:	DB	0		;1: HITAT destroyed a missile or launcher
SCORE:	DB	0,0,0		;BCD, the low byte first
HISC:	DB	0,0,0		;the best (kept from game to game)
LIVES:	DB	0		;the ship flying and those in reserve
XTRA:	DB	0		;1: the life more at 5000 given
DIST:	DB	0		;columns flown since the last 10 points (0-190)
GTIME:	DB	0,0		;the game's time, in 4 ms ticks (no more than T3)
NEMAX:	DB	0		;enemies flying at once, at most, at this stage
LTHR:	DB	0		;a valley gets a launcher when RAND's top 2 bits are under this
HUDL:	DS	24		;band 0, columns 0-23: the ships in reserve
HUDR:	DS	24		;band 0, columns 168-190 (and one unsent): the score
LTBL:	DS	@LTBLSZ@	;the launchers: NLT entries of 5 bytes
BUF:	DS	384		;heights, twice over
BB:	DS	1536		;the band bytes: 4 rings of 384, each twice over
