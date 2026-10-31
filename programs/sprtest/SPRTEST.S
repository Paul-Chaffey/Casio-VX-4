;---------------------------------------------------------------
; SPRTEST.S - sprite, keyboard and frame-rate test
; Casio VX-4 / FX-870P (HD61700), loaded at &H1CD0, run with MODE110
;
; Draws a sideways playfield every frame: a ship on the left edge,
; a 6x3 block of animated aliens marching up/down and stepping
; left, and a bullet. Each frame clears the 768-byte LCD buffer,
; draws everything with pixel-exact vertical shifting, copies the
; buffer to the LCD through the ROM, then scans the keyboard.
;
; Keys: 8 / up    ship up        SPC / 0  fire
;       2 / down  ship down      BRK      quit
;
; Results for BASIC (PEEK after MODE110 returns):
;   &H1CD3/4  frames drawn (low, high)
;   &H1CD5    TM register at start   (bits 7-6 minutes/4, 5-0 seconds)
;   &H1CD6    TM register at end
;   &H1CD7/8  frame limit, POKEd before the run (0 = run until BRK)
;
; Syntax is kept to the subset shared by HD61 (BLUE) and the
; fx870p-emulator assembler: no expressions, lower-case index and
; status registers. Screen and ROM details follow BLUE's Cosmic Fly
; port for the FX-870P/VX-4.
;---------------------------------------------------------------

LEDTP:	EQU	&H123C		;LCD dot buffer: 4 rows x 192 columns,
ROW1:	EQU	&H12FC		;one byte per column, bit 7 = top pixel
ROW2:	EQU	&H13BC
ROW3:	EQU	&H147C
DOTDS:	EQU	&H930F		;ROM: copy LEDTP to the LCD
CLS:	EQU	&H2ADF		;ROM: clear screen
BIOS2:	EQU	&H5323		;ROM: return path from a bank 0 call
MARCHN:	EQU	4		;frames between formation steps

;Pre-shifted sprite tables, built at start-up (128 bytes each):
;16 bytes per pixel offset 0-7, a (top, spill) byte pair per column.
;They sit above the code, so reserve 1328 bytes or more with EXTCLR.
SHIPT:	EQU	&H2000
ALIENAT:EQU	&H2080
ALIENBT:EQU	&H2100
BULLETT:EQU	&H2180		;tables end at &H21FF

	ORG	&H1CD0
	START	MAIN

	JP	MAIN
FRAMES:	DW	0		;&H1CD3 frames drawn
TM0:	DB	0		;&H1CD5 TM at start
TM1:	DB	0		;&H1CD6 TM at end
LIMIT:	DW	0		;&H1CD7 frame limit (0 = until BRK)

;---------------------------------------------------------------
; Registers kept across the frame ($0-$15 are scratch; the ROM
; display call destroys them, and $30=1 / $31=0 must not change)
;   $16 ship y (0-25)          $22,$23 frame counter
;   $17 formation x            $24 frames until next march step
;   $18 formation y (0-7)      $25 alien animation frame (0/1)
;   $19 march direction 1=down $26 key action bits
;   $20 bullet x (0 = none)    $27-$29 loop temporaries
;   $21 bullet y
;---------------------------------------------------------------
MAIN:	PST	ie,&H00		;interrupts off, as MODE110 does (it restores
				;them on return); the ROM-call bank switch
				;is not interrupt-safe
	LDW	$10,SHIP		;build the pre-shifted tables
	LDW	$12,SHIPT
	LD	$14,8
	CAL	PRESH
	LDW	$10,ALIENA
	LDW	$12,ALIENAT
	LD	$14,6
	CAL	PRESH
	LDW	$10,ALIENB
	LDW	$12,ALIENBT
	LD	$14,6
	CAL	PRESH
	LDW	$10,BULLET
	LDW	$12,BULLETT
	LD	$14,4
	CAL	PRESH
	LDW	$2,CLS
	CAL	RCS
	GPO	$0			;buzzer at medium volume
	AN	$0,&H7F
	OR	$0,&H40
	PST	pd,$0
	LD	$16,12
	LD	$17,110
	LD	$18,$31
	LD	$19,$30
	LD	$20,$31
	XRW	$22,$22
	LD	$24,MARCHN
	LD	$25,$31
	CAL	GETTM
	PRE	ix,FRAMES
	ST	$0,(ix+&H02)		;TM0

FRAME:	CAL	CLEAR
	CAL	DRAWINV
	LDW	$10,SHIPT		;ship at the left edge
	LD	$12,$31
	LD	$13,$16
	LD	$14,8
	CAL	SPRITE
	ANC	$20,$20			;bullet in flight?
	JR	Z,NOBUL
	LDW	$10,BULLETT
	LD	$12,$20
	LD	$13,$21
	LD	$14,4
	CAL	SPRITE
NOBUL:	LDW	$2,DOTDS		;buffer -> LCD
	CAL	RCS
INPUT:	CAL	KEYS
	ANC	$26,&H08		;BRK?
	JR	NZ,QUIT
	CAL	MOVE
	ADW	$22,$30			;frames+1
	LDW	$0,LIMIT
	LDW	$0,($0)
	SBCW	$0,$22
	JR	NZ,FRAME

QUIT:	CAL	GETTM
	PRE	ix,FRAMES
	ST	$22,(ix+$31)
	ST	$23,(ix+$30)
	ST	$0,(ix+&H03)		;TM1
	LDW	$2,CLS
	CAL	RCS
	PST	ua,&H54			;back to BASIC
	RTN

;---------------------------------------------------------------
; Clear the LCD buffer, 8 bytes per store
;---------------------------------------------------------------
CLEAR:	XRM	$0,$0,8
	PRE	ix,LEDTP
	LD	$8,96
CLR1:	STIM	$0,(ix+$31),8
	SB	$8,$30
	JR	NZ,CLR1
	RTN

;---------------------------------------------------------------
; Build a pre-shifted table: for each pixel offset 0-7, each column
; shifted down by that many pixels, as (top, spill) byte pairs
; In:  $10,$11 sprite data (one byte per column, bit 7 = top)
;      $12,$13 table address (16 bytes per offset), $14 width
; Uses $4-$9, $15, ix, iz
;---------------------------------------------------------------
PRESH:	LD	$15,$31			;pixel offset
PS1:	LD	$4,$15
	DIU	$4			;offset * 16
	LD	$5,$31
	ADW	$4,$12
	PRE	ix,$4
	PRE	iz,$10
	LD	$9,$14
PS2:	LDI	$6,(iz+$31)		;next column of the sprite
	LD	$5,$31
	LD	$7,$15
PS3:	SB	$7,$30
	JR	C,PS4
	BIDW	$6			;$6 -> this row, overflow -> $5
	JR	PS3
PS4:	STI	$6,(ix+$31)
	STI	$5,(ix+$31)
	SB	$9,$30
	JR	NZ,PS2
	AD	$15,$30
	SBC	$15,8
	JR	NZ,PS1
	RTN

;---------------------------------------------------------------
; OR a pre-shifted sprite into the buffer at any pixel position
; In:  $10,$11 table built by PRESH
;      $12 x (0-191), $13 y (0-31), $14 width
; Uses $0-$8, $14, ix, iz
;---------------------------------------------------------------
SPRITE:	LD	$0,$13
	AN	$0,&H18
	BID	$0
	BID	$0			;$0 = text row * 2
	PRE	iz,ROWTAB
	LDW	$2,(iz+$0)		;row start address
	LD	$4,$12
	LD	$5,$31
	ADW	$2,$4			;+ x
	PRE	ix,$2
	LD	$4,$13
	AN	$4,7			;pixels below the row top
	DIU	$4			;* 16 = this offset's table
	LD	$5,$31
	ADW	$4,$10
	PRE	iz,$4
SPR1:	LDIW	$6,(iz+$31)		;$6 this row, $7 row below
	ANC	$7,$7
	JR	Z,SPR2
	LD	$8,(ix+&HC0)		;spill into the row below
	OR	$8,$7
	ST	$8,(ix+&HC0)
SPR2:	LD	$8,(ix+$31)
	OR	$8,$6
	STI	$8,(ix+$31)
	SB	$14,$30
	JR	NZ,SPR1
	RTN

;---------------------------------------------------------------
; Draw the 6 x 3 alien formation
;---------------------------------------------------------------
DRAWINV:LD	$28,$18			;y of the first row
	LD	$29,3
INV1:	LD	$27,$17			;x of the first column
	LD	$15,6
INV2:	LDW	$10,ALIENAT
	ANC	$25,$25
	JR	Z,INV3
	LDW	$10,ALIENBT
INV3:	LD	$12,$27
	LD	$13,$28
	LD	$14,6
	CAL	SPRITE
	AD	$27,12
	SB	$15,$30
	JR	NZ,INV2
	AD	$28,9
	SB	$29,$30
	JR	NZ,INV1
	RTN

;---------------------------------------------------------------
; Scan the keys in KEYTAB, return action bits in $26
; (bit 0 up, bit 1 down, bit 2 fire, bit 3 quit)
;---------------------------------------------------------------
KEYS:	LD	$26,$31
	PRE	iz,KEYTAB
KEY1:	LDI	$2,(iz+$31)		;key output line (0 = end)
	ANC	$2,$2
	RTN	Z
	LDI	$3,(iz+$31)		;key input bit
	LDI	$4,(iz+$31)		;action bit
	PST	ia,$2
KEY2:	GRE	ky,$0			;read twice until stable
	GRE	ky,$1
	SBC	$0,$1
	JR	NZ,KEY2
	AN	$0,$3
	JR	Z,KEY1
	OR	$26,$4
	JR	KEY1

;---------------------------------------------------------------
; Move the ship, bullet and formation
;---------------------------------------------------------------
MOVE:	ANC	$26,&H01		;up
	JR	Z,MV1
	ANC	$16,$16
	JR	Z,MV1
	SB	$16,$30
MV1:	ANC	$26,&H02		;down
	JR	Z,MV2
	SBC	$16,25
	JR	NC,MV2
	AD	$16,$30
MV2:	ANC	$26,&H04		;fire, if no bullet in flight
	JR	Z,MV3
	ANC	$20,$20
	JR	NZ,MV3
	LD	$20,9
	LD	$21,$16
	AD	$21,3
	CAL	BLIP
MV3:	ANC	$20,$20			;bullet flight
	JR	Z,MV4
	AD	$20,4
	SBC	$20,188
	JR	C,MV4
	LD	$20,$31
MV4:	SB	$24,$30			;formation step due?
	RTN	NZ
	LD	$24,MARCHN
	XR	$25,$30			;next animation frame
	ANC	$19,$19
	JR	Z,MV6
	SBC	$18,7			;marching down
	JR	Z,MV5
	AD	$18,$30
	RTN
MV5:	LD	$19,$31
	JR	ADV
MV6:	ANC	$18,$18			;marching up
	JR	Z,MV7
	SB	$18,$30
	RTN
MV7:	LD	$19,$30
ADV:	SB	$17,2			;step towards the ship
	SBC	$17,24
	RTN	NC
	LD	$17,110			;reached the ship: start again
	RTN

;---------------------------------------------------------------
; Short buzzer blip (even number of toggles leaves the port as found)
;---------------------------------------------------------------
BLIP:	GPO	$2
	LD	$3,40
BL1:	XR	$2,&HC0
	PST	pd,$2
	LD	$4,6
BL2:	SB	$4,$30
	JR	NZ,BL2
	SB	$3,$30
	JR	NZ,BL1
	RTN

;---------------------------------------------------------------
; Read the TM timer into $0 (read twice: it can change mid-read)
;---------------------------------------------------------------
GETTM:	GST	tm,$0
	GST	tm,$1
	SBC	$0,$1
	JR	NZ,GETTM
	RTN

;---------------------------------------------------------------
; Call a bank 0 ROM routine at $2,$3 and come back to bank 1
;---------------------------------------------------------------
RCS:	LDW	$0,BIOS2
	PHSW	$1
	PST	ua,&H54
	JP	$2

;---------------------------------------------------------------
; Data
;---------------------------------------------------------------
ROWTAB:	DW	LEDTP
	DW	ROW1
	DW	ROW2
	DW	ROW3

;key output line, key input bit, action bit
KEYTAB:	DB	3,&H20,1,6,&H02,1	;up: cursor up, 8
	DB	2,&H10,2,8,&H02,2	;down: cursor down, 2
	DB	8,&H04,4,9,&H04,4	;fire: SPC, 0
	DB	1,&H80,8,0		;quit: BRK

SHIP:	DB	&HFE,&H7C,&H38,&H38,&H38,&H10,&H10,&H00
ALIENA:	DB	&H82,&H44,&HFE,&HD6,&H7C,&H38	;facing left, legs out
ALIENB:	DB	&H44,&H82,&HFE,&HD6,&H7C,&H38	;facing left, legs in
BULLET:	DB	&H80,&H80,&H80,&H80
