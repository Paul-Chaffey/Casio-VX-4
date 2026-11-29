;---------------------------------------------------------------
; MUSIC.S - buzzer music player for the Casio VX-4 / FX-870P
; (HD61700), loaded at &H1CD0, run with MODE110
;
; Plays a table of notes by toggling the buzzer bits of port PD
; in timed loops, the way the ROM's BEEP routine does, but at any
; pitch. build.ts writes the note table (SONG) and the gap setting
; (GAP) from the tune and from loop timings it measures in the
; emulator, so they and this code must be assembled together.
;
; Note entry, 4 bytes:
;   D1  delay count for the first half of each cycle (1-254)
;       0 = rest, 255 = end of tune
;   D2  delay count for the second half (1-255). Its loop is a
;       few cycles longer per count than the first half's, so
;       mixing the two gets a cycle length to within a CPU cycle
;       or two of any target.
;   N   cycles to play, low byte then high byte. For a rest, N
;       counts silent delays of length D2 instead.
;
; After every note, the player adds the short silence set in GAP,
; so repeated notes stay separate. Rests get no extra gap.
;
; BRK, checked between notes, stops the tune early.
;
; Syntax is kept to the subset shared by HD61 (BLUE) and the
; fx870p-emulator assembler, as in SPRTEST.S. $30=1 and $31=0
; must not change.
;---------------------------------------------------------------

	ORG	&H1CD0
	START	MAIN

	JP	MAIN
STOPPED:DB	0		;&H1CD3 1 if BRK stopped the tune

MAIN:	PST	ie,&H00		;interrupts off, as MODE110 does (it restores
				;them on return), so timing is not disturbed
	GPO	$16			;$16 = PD value; buzzer bits 7-6 = 01,
	AN	$16,&H7F		;medium volume, as SPRTEST does
	OR	$16,&H40
	PST	pd,$16
	PRE	ix,STOPPED
	ST	$31,(ix+$31)
	PRE	iz,SONG

NOTE:	LDI	$2,(iz+$31)		;D1
	LDI	$3,(iz+$31)		;D2
	LDI	$4,(iz+$31)		;N low
	LDI	$5,(iz+$31)		;N high
	SBC	$2,&HFF			;end of tune?
	JR	Z,DONE
	ANC	$2,$2			;rest?
	JR	Z,REST

; One square-wave cycle per pass. Both halves toggle bits 7 and 6
; together, so after each cycle the port is back where it started.
TONE:	XR	$16,&HC0
	PST	pd,$16
	LD	$6,$2
T1:	SB	$6,$30
	JR	NZ,T1
	XR	$16,&HC0
	PST	pd,$16
	LD	$6,$3
T2:	NOP				;makes this loop longer than T1's
	SB	$6,$30
	JR	NZ,T2
	SBW	$4,$30
	JR	NZ,TONE

	PRE	ix,GAP			;the gap after the note
	LD	$3,(ix+$31)
	LD	$4,(ix+$30)
	LD	$5,(ix+&H02)

; Silence: the same kind of delay loop without touching the port.
REST:	LD	$6,$3
R1:	SB	$6,$30
	JR	NZ,R1
	SBW	$4,$30
	JR	NZ,REST

; Stop if BRK is held (key line 1, input bit 7, as in SPRTEST).
	PST	ia,$30
KEY:	GRE	ky,$0			;read twice until stable
	GRE	ky,$1
	SBC	$0,$1
	JR	NZ,KEY
	ANC	$0,&H80
	JR	Z,NOTE
	PRE	ix,STOPPED
	ST	$30,(ix+$31)

DONE:	PST	ua,&H54			;back to BASIC
	RTN

;---------------------------------------------------------------
; Gap setting and note table, appended by build.ts:
;   GAP:  DB D2 then DW N, a rest played after every note (N >= 1)
;   SONG: the note entries, ending with 255,0,0,0
;---------------------------------------------------------------
