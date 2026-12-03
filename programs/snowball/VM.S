;---------------------------------------------------------------
; VM.S - the Snowball virtual machine for the VX-4 (HD61700)
;
; Runs the image build.py makes (rules.py compiled to bytecode, the
; compressed text, the vocabulary): the same machine vm.py models in
; Python, plus the screen and keyboard. Started with MODE110 from the P8
; launcher; BRK goes back to BASIC and the game carries on next time.
;
; Memory: this code, then the SAVE slot, sit just under the monitor; the
; image sits under them (vmbuild.ts lays it out). While the game runs its
; working buffers borrow BASIC's variable area (IOBF up to P0), from
; BORROW to BORROWEND: checked at the start.
;
; Registers while bytecode runs:
;   IX = the bytecode pointer, IZ = the data stack (grows up, words),
;   $20,$21 = the globals' base, $22,$23 = the frame (slot 0),
;   $30 = 1, $31 = 0 (as the ROM expects). Natives keep these and use
;   $0-$19 and $24-$29. Words are pushed with STIW $n,(iz+$31) and
;   popped with LDDW $n+1,(iz-$30) (LDDW names the high register).
;---------------------------------------------------------------

IMGBASE:EQU	@IMGBASE@	;the image (vmbuild.ts)
BORROW:	EQU	&H1D00		;the borrowed area: data stack
RSTACK:	EQU	&H1F00		;return stack (5 bytes a call)
WORKA:	EQU	&H2000		;the image's working arrays (build.py --work)
LINEB:	EQU	&H21C0		;the line being built
LINEEND:EQU	&H27C0
ARGB:	EQU	&H27C0		;the argument (a message's {placeholder})
ARGEND:	EQU	&H29C0
PREFB:	EQU	&H29C0		;the prefix for the next line ("A lamp: ")
PREFEND:EQU	&H2A00
INB:	EQU	&H2A00		;the input line
INMAX:	EQU	&H003C		;60 characters
DSTK:	EQU	&H2A50		;LETTERS: the code stack
DSTKEND:EQU	&H2B00
ROWS:	EQU	&H2B00		;the transcript: 64 rows of 32
SLOTS:	EQU	&H3300		;RAM, OOPS and BEFORE slots (&H230 each)
PROMPTB:EQU	&H3990		;the prompt's text (32)
WBUF:	EQU	&H39B0		;lookup: the word asked for (32)
CURB:	EQU	&H39D0		;lookup: the entry's word (32)
JTAB:	EQU	&H3A00		;every opcode's handler (256 words), filled by INIT
BORROWEND:EQU	&H3C00

LEDTP:	EQU	&H123C		;the ROM's dot image of the LCD
DOTDS:	EQU	&H930F		;ROM: dot image to the LCD
CHRPAT:	EQU	&H0336		;ROM: 6 columns of character $16 at $2,$3
CLS:	EQU	&H2ADF		;ROM: clear the screen

	ORG	@ORG@
	START	MAIN

	JP	MAIN
VSIG:	DB	&H53,&H4E,&H42,1	;"SNB", version
GSTART:	DB	0		;1 once the game has been started
SAVEIE:	DB	0

; copies of the image header (build.py), in its order
VGLOB:	DS	2
VSTATE:	DS	2
VSTEND:	DS	2
VFTAB:	DS	2
VNFUNC:	DS	2
VFRESTART:DS	2
VFINPUT:DS	2
VFPROMPT:DS	2
VSYMT:	DS	2		;the one-byte symbols' table, less 2
VWIDX:	DS	2		;the dictionary's index
VNVOC:	DS	2		;vocabulary entries (then the text's own words)
VMSGIDX:DS	2
VDTAB:	DS	2		;the dictionary's letter codes
VVOCIDX:DS	2
VPINS:	DS	2
VSTORE:	DS	2
VRNGSLOT:DS	2
VNMSGS:	DS	2
VWORK:	DS	2
VWORKSZ:DS	2
VFRESUME:DS	2

; the interpreter and output state
VRSP:	DS	2		;return stack pointer
LINEP:	DS	2		;end of the line being built
ARGP:	DS	2		;end of the argument
PREFP:	DS	2		;end of the prefix
INLEN:	DS	2		;the input's length
NEXTROW:DS	1		;transcript: the next row to write (0-63)
NROWS:	DS	1		;rows kept (up to 64)
ADDED:	DS	1		;rows added since the command was entered
VIEWTOP:DS	1		;the first row shown
KLAST:	DS	1		;keyboard: the key held at the last scan
KCNT:	DS	2		;and for how many scans

;---------------------------------------------------------------
; Entry from MODE110 (as the monitor's): keep IE for the exit
;---------------------------------------------------------------
MAIN:	PPSW	$2
	PPSM	$4,3
	LDW	$0,SAVEIE
	ST	$4,($0)
	PST	ie,&H00		;no interrupts: the keyboard is polled
	PST	ua,&H55		;IX and IZ in RAM
	LD	$30,&H01	;the constants the ROM keeps (made sure of)
	LD	$31,&H00
	CAL	INIT
	ANC	$0,$0
	JP	Z,BADMEM
	LDW	$2,GSTART
	LD	$0,($2)
	ANC	$0,$0
	JR	NZ,MN1
	LD	$0,$30
	ST	$0,($2)
	LDW	$0,VFRESTART	;a new game
	JR	MN2
MN1:	LDW	$0,VFRESUME	;carry on: describe the room again
MN2:	LDW	$0,($0)
	CAL	VMCALL
	CAL	ENDLINE
	JP	FRONT

; INIT: check the borrowed area, copy the image header, empty the
; buffers and the transcript, forget the RAM and OOPS slots. $0 = 0 if
; BASIC's variable area doesn't hold the borrowed area.
INIT:	LDW	$0,&H1895	;IOBF <= BORROW?
	LDW	$0,($0)
	LDW	$2,BORROW
	SBCW	$2,$0
	JR	C,IN9
	LDW	$0,&H18A7	;P0 >= BORROWEND?
	LDW	$0,($0)
	LDW	$2,BORROWEND
	SBCW	$0,$2
	JR	C,IN9
TINIT:	LDW	$0,IMGBASE	;the header: 21 words from IMGBASE + 2
	ADW	$0,$30
	ADW	$0,$30
	LDW	$2,VGLOB
	LD	$4,&H15
IN1:	LDW	$6,($0)
	STW	$6,($2)
	ADW	$0,$30
	ADW	$0,$30
	ADW	$2,$30
	ADW	$2,$30
	SB	$4,$30
	JR	NZ,IN1
	LDW	$0,LINEB
	LDW	$2,LINEP
	STW	$0,($2)
	LDW	$0,ARGB
	LDW	$2,ARGP
	STW	$0,($2)
	LDW	$0,PREFB
	LDW	$2,PREFP
	STW	$0,($2)
	XRW	$0,$0
	LDW	$2,INLEN
	STW	$0,($2)
	LDW	$2,NEXTROW	;NEXTROW, NROWS, ADDED, VIEWTOP, KLAST
	ST	$0,($2)
	ADW	$2,$30
	ST	$0,($2)
	ADW	$2,$30
	ST	$0,($2)
	ADW	$2,$30
	ST	$0,($2)
	ADW	$2,$30
	ST	$0,($2)
	LDW	$2,SLOTS	;the borrowed slots start empty
	LD	$4,&H03
IN2:	ST	$0,($2)
	LDW	$6,&H0230
	ADW	$2,$6
	SB	$4,$30
	JR	NZ,IN2
	LDW	$0,JTAB		;the jump table: opcodes 0-63 from OPTAB, then
	LDW	$2,OPTAB	;the short forms' ranges
	LD	$4,&H40
IN3:	LDW	$6,($2)
	ADW	$2,$30
	ADW	$2,$30
	CAL	JFILL1
	SB	$4,$30
	JR	NZ,IN3
	LDW	$6,S_LDL
	LD	$4,&H10
	CAL	JFILL
	LDW	$6,S_STL
	LD	$4,&H10
	CAL	JFILL
	LDW	$6,S_LDG
	LD	$4,&H40
	CAL	JFILL
	LDW	$6,S_STG
	LD	$4,&H20
	CAL	JFILL
	LDW	$6,S_PUSHS
	LD	$4,&H20
	CAL	JFILL
	LDW	$6,H_BAD
	LD	$4,&H20
	CAL	JFILL
	LD	$0,$30
	RTN
; JFILL: $4 entries of $6,$7 at $0,$1 (JFILL1: one)
JFILL:	CAL	JFILL1
	SB	$4,$30
	JR	NZ,JFILL
	RTN
JFILL1:	STW	$6,($0)
	ADW	$0,$30
	ADW	$0,$30
	RTN
IN9:	LD	$0,$31
	RTN

;---------------------------------------------------------------
; VMCALL: run bytecode function $0 (no arguments) to its return;
; the result in $0,$1. Uses every register.
;---------------------------------------------------------------
VMCALL:	PRE	iz,BORROW
	LDW	$8,VRSP
	LDW	$14,RSTACK
	STW	$14,($8)
	LDW	$20,VGLOB
	LDW	$20,($20)
	XRW	$22,$22
	LD	$10,$31
	XRW	$12,$12		;return address 0: back here
	JP	CALLF

;---------------------------------------------------------------
; The interpreter
;---------------------------------------------------------------
; NEXT: the next opcode ($2) through JTAB (at &H3A00: &H3A + its high bit,
; twice its low bits; JTAB's page is written here by hand: keep them together)
NEXT:	LDI	$2,(ix+$31)
	LD	$0,$2
	LD	$1,$31
	ADW	$0,$0
	AD	$1,&H3A
	LDW	$0,($0)
	JP	$0
S_LDL:	LD	$0,$2		;the short forms: the number is in the opcode
	SB	$0,&H40
	JR	LDLK
S_STL:	LD	$0,$2
	SB	$0,&H50
	JR	STLK
S_LDG:	LD	$0,$2
	SB	$0,&H60
	JR	LDGK
S_STG:	LD	$0,$2
	SB	$0,&HA0
	JR	STGK
S_PUSHS:LD	$0,$2		;PUSHS 0-31
	SB	$0,&HC0
	LD	$1,$31
	STIW	$0,(iz+$31)
	JP	NEXT

H_PUSHB:LDI	$0,(ix+$31)
	LD	$1,$31
	STIW	$0,(iz+$31)
	JP	NEXT
H_PUSHW:LDIW	$0,(ix+$31)
	STIW	$0,(iz+$31)
	JP	NEXT
H_LDL:	LDI	$0,(ix+$31)
LDLK:	LD	$1,$31
	ADW	$0,$0
	ADW	$0,$22
	LDW	$2,($0)
	STIW	$2,(iz+$31)
	JP	NEXT
H_STL:	LDI	$0,(ix+$31)
STLK:	LD	$1,$31
	ADW	$0,$0
	ADW	$0,$22
	LDDW	$3,(iz-$30)
	STW	$2,($0)
	JP	NEXT
H_LDG:	LDI	$0,(ix+$31)
LDGK:	LD	$1,$31
	ADW	$0,$0
	ADW	$0,$20
	LDW	$2,($0)
	STIW	$2,(iz+$31)
	JP	NEXT
H_STG:	LDI	$0,(ix+$31)
STGK:	LD	$1,$31
	ADW	$0,$0
	ADW	$0,$20
	LDDW	$3,(iz-$30)
	STW	$2,($0)
	JP	NEXT
H_LDAB:	LDIW	$4,(ix+$31)	;the adjusted base
	LDDW	$1,(iz-$30)	;the index
	ADW	$4,$0
	LD	$2,($4)
	LD	$3,$31
	STIW	$2,(iz+$31)
	JP	NEXT
H_LDAW:	LDIW	$4,(ix+$31)
	LDDW	$1,(iz-$30)
	ADW	$0,$0
	ADW	$4,$0
	LDW	$2,($4)
	STIW	$2,(iz+$31)
	JP	NEXT
H_STAB:	LDIW	$4,(ix+$31)
	LDDW	$3,(iz-$30)	;the value
	LDDW	$1,(iz-$30)	;the index
	ADW	$4,$0
	ST	$2,($4)
	JP	NEXT
H_STAW:	LDIW	$4,(ix+$31)
	LDDW	$3,(iz-$30)
	LDDW	$1,(iz-$30)
	ADW	$0,$0
	ADW	$4,$0
	STW	$2,($4)
	JP	NEXT
H_LDRB:	LDDW	$3,(iz-$30)	;the index
	LDDW	$1,(iz-$30)	;the address
	ADW	$0,$2
	LD	$4,($0)
	LD	$5,$31
	STIW	$4,(iz+$31)
	JP	NEXT

H_ADD:	LDDW	$3,(iz-$30)
	LDDW	$1,(iz-$30)
	ADW	$0,$2
	STIW	$0,(iz+$31)
	JP	NEXT
H_SUB:	LDDW	$3,(iz-$30)
	LDDW	$1,(iz-$30)
	SBW	$0,$2
	STIW	$0,(iz+$31)
	JP	NEXT
H_MUL:	LDDW	$3,(iz-$30)	;b
	LDDW	$1,(iz-$30)	;a
	XRW	$4,$4
ML1:	LD	$6,$2
	OR	$6,$3
	JR	Z,ML3
	ANC	$2,$30
	JR	Z,ML2
	ADW	$4,$0
ML2:	BIUW	$0
	BIDW	$3
	JR	ML1
ML3:	STIW	$4,(iz+$31)
	JP	NEXT
; DIV and MOD: unsigned (the rules only divide numbers >= 0)
H_DIV:	CAL	DIVMOD
	STIW	$4,(iz+$31)
	JP	NEXT
H_MOD:	CAL	DIVMOD
	STIW	$6,(iz+$31)
	JP	NEXT
DIVMOD:	LDDW	$3,(iz-$30)	;b
	LDDW	$1,(iz-$30)	;a
	XRW	$4,$4		;quotient
	XRW	$6,$6		;remainder
	LD	$8,&H10
DV1:	BIUW	$6
	ANC	$1,&H80
	JR	Z,DV2
	OR	$6,$30
DV2:	BIUW	$0
	BIUW	$4
	SBCW	$6,$2
	JR	C,DV3
	SBW	$6,$2
	OR	$4,$30
DV3:	SB	$8,$30
	JR	NZ,DV1
	RTN
H_SHR:	LDI	$2,(ix+$31)	;// 2^k: k shifts
	LDDW	$1,(iz-$30)
SH1:	ANC	$2,$2
	JR	Z,SH2
	BIDW	$1
	SB	$2,$30
	JR	SH1
SH2:	STIW	$0,(iz+$31)
	JP	NEXT
H_ANDB:	LDI	$2,(ix+$31)	;% 2^k: the low bits
	LDDW	$1,(iz-$30)
	AN	$0,$2
	LD	$1,$31
	STIW	$0,(iz+$31)
	JP	NEXT
H_NEG:	LDDW	$1,(iz-$30)
	XRW	$2,$2
	SBW	$2,$0
	STIW	$2,(iz+$31)
	JP	NEXT
H_NOT:	LDDW	$1,(iz-$30)
	OR	$0,$1
	JR	Z,PUSHT
	JR	PUSHF

; comparisons, signed: CMPAB pops b and a and compares them
CMPAB:	LDDW	$3,(iz-$30)
	LDDW	$1,(iz-$30)
	XR	$1,&H80
	XR	$3,&H80
	SBCW	$0,$2
	RTN
H_EQ:	CAL	CMPAB
	JR	Z,PUSHT
	JR	PUSHF
H_NE:	CAL	CMPAB
	JR	Z,PUSHF
	JR	PUSHT
H_LT:	CAL	CMPAB
	JR	C,PUSHT
	JR	PUSHF
H_LE:	CAL	CMPAB
	JR	C,PUSHT
	JR	Z,PUSHT
	JR	PUSHF
H_GT:	CAL	CMPAB
	JR	C,PUSHF
	JR	Z,PUSHF
	JR	PUSHT
H_GE:	CAL	CMPAB
	JR	C,PUSHF
PUSHT:	LD	$0,$30
	LD	$1,$31
	STIW	$0,(iz+$31)
	JP	NEXT
PUSHF:	XRW	$0,$0
	STIW	$0,(iz+$31)
	JP	NEXT

; jumps: the long forms take an address, the S forms an offset
H_JMP:	LDIW	$4,(ix+$31)
	PRE	ix,$4
	JP	NEXT
SKIPW:	LDIW	$4,(ix+$31)
	JP	NEXT
H_JMPS:	LDI	$4,(ix+$31)
	LD	$5,$31
	ANC	$4,&H80
	JR	Z,JS1
	LD	$5,&HFF
JS1:	GRE	ix,$6
	ADW	$6,$4
	PRE	ix,$6
	JP	NEXT
SKIPB:	LDI	$4,(ix+$31)
	JP	NEXT
H_JZ:	LDDW	$1,(iz-$30)
	OR	$0,$1
	JR	Z,H_JMP
	JR	SKIPW
H_JNZ:	LDDW	$1,(iz-$30)
	OR	$0,$1
	JR	NZ,H_JMP
	JR	SKIPW
H_JZS:	LDDW	$1,(iz-$30)
	OR	$0,$1
	JR	Z,H_JMPS
	JR	SKIPB
H_JNZS:	LDDW	$1,(iz-$30)
	OR	$0,$1
	JR	NZ,H_JMPS
	JR	SKIPB
H_JEQ:	CAL	CMPAB
	JR	Z,H_JMP
	JR	SKIPW
H_JNE:	CAL	CMPAB
	JR	NZ,H_JMP
	JR	SKIPW
H_JLT:	CAL	CMPAB
	JR	C,H_JMP
	JR	SKIPW
H_JLE:	CAL	CMPAB
	JR	C,H_JMP
	JR	Z,H_JMP
	JR	SKIPW
H_JGT:	CAL	CMPAB
	JR	C,SKIPW
	JR	Z,SKIPW
	JR	H_JMP
H_JGE:	CAL	CMPAB
	JR	C,SKIPW
	JR	H_JMP
H_JEQS:	CAL	CMPAB
	JR	Z,H_JMPS
	JR	SKIPB
H_JNES:	CAL	CMPAB
	JR	NZ,H_JMPS
	JR	SKIPB
H_JLTS:	CAL	CMPAB
	JR	C,H_JMPS
	JR	SKIPB
H_JLES:	CAL	CMPAB
	JR	C,H_JMPS
	JR	Z,H_JMPS
	JR	SKIPB
H_JGTS:	CAL	CMPAB
	JR	C,SKIPB
	JR	Z,SKIPB
	JR	H_JMPS
H_JGES:	CAL	CMPAB
	JR	C,SKIPB
	JR	H_JMPS
; compare with a byte operand: CMPB pops a, reads the byte; Z if equal
CMPB:	LDDW	$1,(iz-$30)
	LDI	$2,(ix+$31)
	SBC	$0,$2
	RTN	NZ
	ANC	$1,$1
	RTN
H_JEQB:	CAL	CMPB
	JR	Z,H_JMP
	JR	SKIPW
H_JNEB:	CAL	CMPB
	JR	NZ,H_JMP
	JR	SKIPW
H_JEQBS:CAL	CMPB
	JR	Z,H_JMPS
	JR	SKIPB
H_JNEBS:CAL	CMPB
	JR	NZ,H_JMPS
	JR	SKIPB

H_DUP:	LDDW	$1,(iz-$30)
	STIW	$0,(iz+$31)
	STIW	$0,(iz+$31)
	JP	NEXT
H_DROP:	LDDW	$1,(iz-$30)
	JP	NEXT
H_INCL:	LDI	$0,(ix+$31)
	LD	$1,$31
	ADW	$0,$0
	ADW	$0,$22
	LDW	$2,($0)
	ADW	$2,$30
	STW	$2,($0)
	JP	NEXT
H_DECL:	LDI	$0,(ix+$31)
	LD	$1,$31
	ADW	$0,$0
	ADW	$0,$22
	LDW	$2,($0)
	SBW	$2,$30
	STW	$2,($0)
	JP	NEXT

; calls. A call pushes on the return stack: the return address, the
; caller's frame and whether the result is dropped; the arguments, already
; on the data stack, become the first slots of the new frame.
H_CALLV:LD	$10,$30
	JR	CL0
H_CALL:	LD	$10,$31
CL0:	LDI	$0,(ix+$31)
	GRE	ix,$12
CALLF:	LD	$1,$31		;$0 = function, $10 = drop, $12,$13 = return
	ADW	$0,$0
	ADW	$0,$0
	LDW	$2,VFTAB
	LDW	$2,($2)
	ADW	$0,$2
	LDW	$4,($0)		;its code
	ADW	$0,$30
	ADW	$0,$30
	LD	$6,($0)		;parameters
	ADW	$0,$30
	LD	$7,($0)		;slots
	LDW	$8,VRSP
	LDW	$14,($8)
	STW	$12,($14)
	ADW	$14,$30
	ADW	$14,$30
	STW	$22,($14)
	ADW	$14,$30
	ADW	$14,$30
	ST	$10,($14)
	ADW	$14,$30
	STW	$14,($8)
	GRE	iz,$22		;the frame: the arguments on the stack
	LD	$8,$6
	LD	$9,$31
	ADW	$8,$8
	SBW	$22,$8
	SB	$7,$6		;the other slots start at 0
	JR	Z,CL2
	XRW	$8,$8
CL1:	STIW	$8,(iz+$31)
	SB	$7,$30
	JR	NZ,CL1
CL2:	PRE	ix,$4
	JP	NEXT
H_RET0:	XRW	$0,$0
	JR	RT1
H_RET:	LDDW	$1,(iz-$30)
RT1:	PRE	iz,$22		;drop the frame
	LDW	$8,VRSP
	LDW	$14,($8)
	SBW	$14,$30
	LD	$10,($14)
	SBW	$14,$30
	SBW	$14,$30
	LDW	$22,($14)
	SBW	$14,$30
	SBW	$14,$30
	LDW	$12,($14)
	STW	$14,($8)
	LD	$2,$12
	OR	$2,$13
	JR	Z,RT9
	PRE	ix,$12
	ANC	$10,$10
	JP	NZ,NEXT
	STIW	$0,(iz+$31)
	JP	NEXT
RT9:	RTN			;the end of VMCALL's function

; natives: NATTAB holds the routines; each pops its arguments and
; returns its result in $0,$1
H_NATV:	LD	$10,$30
	JR	NT0
H_NAT:	LD	$10,$31
NT0:	LDI	$0,(ix+$31)
	LD	$1,$31
	ADW	$0,$0
	LDW	$2,NATTAB
	ADW	$2,$0
	LDW	$2,($2)
	PHS	$10
	CAL	NTJ
	PPS	$10
	ANC	$10,$10
	JP	NZ,NEXT
	STIW	$0,(iz+$31)
	JP	NEXT
NTJ:	JP	$2
H_SAY:	LDIW	$0,(ix+$31)
	CAL	SAY1
	JP	NEXT
H_SAYF:	LDIW	$0,(ix+$31)
	CAL	SAY1
	JP	NEXT
H_ADDM:	LDIW	$0,(ix+$31)
	CAL	ADD1
	JP	NEXT
H_ARGT:	LDIW	$0,(ix+$31)
	CAL	ARGT1
	JP	NEXT

;---------------------------------------------------------------
; Text: DECODE appends message $0,$1 to the sink ($16,$17 = where,
; $18,$19 = its end). build.py (message_symbols, encode_messages) has the
; format: a message is codes ending in 0. 1-&HBF: a symbol from the table
; (VSYMT); &HC0-&HEF and the next byte: the symbol (code-&HC0)*256+byte;
; &HF0-&HFF: a phrase, the (code-&HEE) symbols at the address in the next
; two bytes. A symbol below &H100 is a character (1 the placeholder, 2 no
; space before the next word); otherwise its bits 0-11 are a word's number
; + &H100 in the dictionary and bits 12-13 its case. A space goes before a
; word or the placeholder when the symbol before was one, or . , ; : ! ?
; Keeps $4-$7 (where), $24 (symbols left of a phrase), $25 (a space due).
; Uses $0-$15 and $24-$29.
;---------------------------------------------------------------
DECODE:	LD	$2,$0
	AN	$2,&H07		;which of its group of 8
	BIDW	$1
	BIDW	$1
	BIDW	$1
	ADW	$0,$0
	LDW	$4,VMSGIDX
	LDW	$4,($4)
	ADW	$4,$0
	LDW	$4,($4)
DC1:	ANC	$2,$2
	JR	Z,DC3
DC2:	LD	$0,($4)		;past a message
	ADW	$4,$30
	ANC	$0,$0
	JR	Z,DC2E
	SBC	$0,&HC0
	JR	C,DC2
	ADW	$4,$30
	SBC	$0,&HF0
	JR	C,DC2
	ADW	$4,$30
	JR	DC2
DC2E:	SB	$2,$30
	JR	DC1
DC3:	LD	$24,$31		;not in a phrase
	LD	$25,$31		;no space before the first word
DC4:	LD	$0,($4)
	ADW	$4,$30
	ANC	$0,$0
	RTN	Z
	SBC	$0,&HF0
	JR	C,DC5
	SB	$0,&HEE		;a phrase
	LD	$24,$0
	LDW	$0,($4)
	ADW	$4,$30
	ADW	$4,$30
	LDW	$6,$4
	LDW	$4,$0
	JR	DC4
DC5:	SBC	$0,&HC0
	JR	C,DC6
	SB	$0,&HC0		;a symbol in two bytes
	LD	$1,$0
	LD	$0,($4)
	ADW	$4,$30
	JR	DC7
DC6:	LD	$1,$31		;in one: from the table
	ADW	$0,$0
	LDW	$2,VSYMT
	LDW	$2,($2)
	ADW	$0,$2
	LDW	$0,($0)
DC7:	CAL	SYMOUT
	ANC	$24,$24
	JR	Z,DC4
	SB	$24,$30
	JR	NZ,DC4
	LDW	$4,$6		;the phrase done
	JR	DC4

; SYMOUT: symbol $0,$1 to the sink
SYMOUT:	ANC	$1,$1
	JR	NZ,SO4
	SBC	$0,$30
	JR	Z,SO3
	SBC	$0,&H02
	JR	Z,SO2
	CAL	PUTC		;a character
	LDW	$2,SPACERS
SO1:	LD	$1,($2)
	ADW	$2,$30
	ANC	$1,$1
	JR	Z,SO2
	SBC	$1,$0
	JR	NZ,SO1
	LD	$25,$30
	RTN
SO2:	LD	$25,$31
	RTN
SPACERS:DB	&H2E,&H2C,&H3B,&H3A,&H21,&H3F,0	;. , ; : ! ?
SO3:	CAL	SPC		;the placeholder: the argument
	LDW	$0,ARGP
	LDW	$0,($0)
	LDW	$2,ARGB
SO3A:	SBCW	$2,$0
	JR	NC,SOA
	LD	$14,($2)
	ADW	$2,$30
	SBCW	$16,$18
	JR	NC,SO3A
	ST	$14,($16)
	ADW	$16,$30
	JR	SO3A
SO4:	LD	$15,$1		;a word: its case
	BID	$15
	BID	$15
	BID	$15
	BID	$15
	AN	$1,&H0F
	SB	$1,$30
	LDW	$10,$0		;its number
	CAL	SPC
	LD	$14,$10
	AN	$14,&H07	;its place in its group of 8
	AN	$10,&HF8
	LDW	$8,$10		;the group's index entry
	BIDW	$9
	BIDW	$9
	LDW	$0,VWIDX
	LDW	$0,($0)
	ADW	$8,$0
	LDW	$8,($8)
	LDW	$12,WBUF	;note each entry up to the word: shared, where
SO6:	LD	$0,($8)
	ADW	$8,$30
	LD	$1,$0
	AN	$0,&H07
	ST	$0,($12)
	ADW	$12,$30
	STW	$8,($12)
	ADW	$12,$30
	ADW	$12,$30
	ANC	$14,$14
	JR	Z,SO7B
SO6A:	LD	$0,($8)		;past its codes
	ADW	$8,$30
	ANC	$0,&H80
	JR	Z,SO6A
	LDW	$2,VNVOC	;and its meanings, if any
	LDW	$2,($2)
	SBCW	$10,$2
	JR	NC,SO7
	LD	$0,$1
	BID	$0
	BID	$0
	BID	$0
	BID	$0
	BID	$0
	BID	$0
	AD	$0,$30
	CAL	SKIPM
SO7:	ADW	$10,$30
	SB	$14,$30
	JR	SO6
SO7B:	LD	$0,&H20		;back: mark (bit 7) each entry that shares fewer
	LDW	$2,$12		;letters than all after it
SO7C:	SBW	$2,$30
	SBW	$2,$30
	SBW	$2,$30
	LD	$1,($2)
	SBC	$1,$0
	JR	NC,SO7D
	LD	$0,$1
	OR	$1,&H80
	ST	$1,($2)
SO7D:	ANC	$0,$0
	JR	NZ,SO7C
	LDW	$10,WBUF	;forward: expand the marked ones
SO7E:	SBCW	$10,$12
	JR	NC,SO8
	LD	$0,($10)
	ADW	$10,$30
	LDW	$8,($10)
	ADW	$10,$30
	ADW	$10,$30
	ANC	$0,&H80
	JR	Z,SO7E
	AN	$0,&H7F
	LD	$1,$31
	LDW	$2,CURB
	ADW	$2,$0
	CAL	LETTERS
	JR	SO7E
SO8:	LDW	$12,CURB	;the word, in its case
SO9:	SBCW	$12,$2
	JR	NC,SOA
	LD	$0,($12)
	ADW	$12,$30
	ANC	$15,$15
	JR	Z,SOB
	SBC	$0,&H61
	JR	C,SO9A
	SBC	$0,&H7B
	JR	NC,SO9A
	AN	$0,&HDF
SO9A:	SBC	$15,$30
	JR	NZ,SOB
	LD	$15,$31		;a capital: only the first letter
SOB:	CAL	PUTC
	JR	SO9
SOA:	LD	$25,$30		;a space before the next word
	RTN
; SPC: a space to the sink if one is due; PUTC: character $0
SPC:	ANC	$25,$25
	RTN	Z
	LD	$0,&H20
PUTC:	SBCW	$16,$18
	RTN	NC
	ST	$0,($16)
	ADW	$16,$30
	RTN

;LETTERS: the codes of a word from $8,$9 (up to the one with bit 7) as
; letters to $2,$3: each code's DTAB entry is a character and 0, or a pair
; of codes; a pair's second code waits on a stack (0 at its bottom) while
; its first is expanded. Uses $0,$1 and $26-$29.
LETTERS:LDW	$28,VDTAB
	LDW	$28,($28)
	LDW	$26,DSTK
LT0:	LD	$0,($8)
	ADW	$8,$30
	ST	$31,($26)	;the stack's bottom
	ADW	$26,$30
	AN	$0,&H7F
LT1:	LD	$1,$31
	ADW	$0,$0
	ADW	$0,$28
	LDW	$0,($0)
	ANC	$1,$1
	JR	Z,LT2
	ST	$1,($26)	;a pair: its second code waits
	ADW	$26,$30
	JR	LT1
LT2:	ST	$0,($2)		;a character
	ADW	$2,$30
	SBW	$26,$30
	LD	$0,($26)
	ANC	$0,$0
	JR	NZ,LT1
	SBW	$8,$30		;was that the last code?
	LD	$0,($8)
	ADW	$8,$30
	ANC	$0,&H80
	JR	Z,LT0
	RTN

; SKIPM: $8,$9 past $0 meanings (build.py, encode_meanings). Uses $1,
; $26, $27.
SKIPM:	LD	$1,($8)
	ADW	$8,$30
	SBC	$1,&HF5
	JR	NZ,SM1
	LD	$26,($8)	;scenery: its count and rooms
	LD	$27,$31
	ADW	$8,$26
	ADW	$8,$30
	JR	SM2
SM1:	SBC	$1,&HF6
	JR	NZ,SM2
	ADW	$8,$30
SM2:	SB	$0,$30
	JR	NZ,SKIPM
	RTN

; sinks: the line, the argument, the prefix
SINKL:	LDW	$16,LINEP
	LDW	$16,($16)
	LDW	$18,LINEEND
	RTN
SINKLE:	LDW	$14,LINEP
	STW	$16,($14)
	RTN

; SAY1: message $0,$1 on a line of its own (say, sayf)
SAY1:	LDW	$24,$0
	CAL	ENDLINE
	CAL	PREFLINE
	LDW	$0,$24
	CAL	SINKL
	CAL	DECODE
	CAL	SINKLE
	JP	ENDLINE
; ADD1: message $0,$1 appended to the line (add, addf)
ADD1:	LDW	$24,$0
	CAL	LINESTART
	LDW	$0,$24
	CAL	SINKL
	CAL	DECODE
	JR	SINKLE
; LINESTART: an empty line starts with the prefix
LINESTART:LDW	$0,LINEP
	LDW	$0,($0)
	LDW	$2,LINEB
	SBCW	$0,$2
	RTN	NZ
; PREFLINE: the line becomes the prefix; the prefix empties
PREFLINE:LDW	$16,LINEB
	LDW	$18,LINEEND
	LDW	$0,PREFP
	LDW	$0,($0)
	LDW	$2,PREFB
PL1:	SBCW	$2,$0
	JR	NC,PL2
	LD	$4,($2)
	ADW	$2,$30
	ST	$4,($16)
	ADW	$16,$30
	JR	PL1
PL2:	CAL	SINKLE
	LDW	$0,PREFB
	LDW	$2,PREFP
	STW	$0,($2)
	RTN
; ARGT1: message $0,$1 appended to the argument (arg_text)
ARGT1:	LDW	$16,ARGP
	LDW	$16,($16)
	LDW	$18,ARGEND
	CAL	DECODE
	LDW	$14,ARGP
	STW	$16,($14)
	RTN

; ENDLINE: the line, split at its newlines, each part without its
; trailing spaces, capitalised (spec 3) and, if not empty, out (EMIT)
ENDLINE:LDW	$4,LINEB
	LDW	$6,LINEP
	LDW	$6,($6)
	SBCW	$6,$4
	RTN	Z
	LDW	$8,$4		;the start of this part
EL1:	SBCW	$4,$6
	JR	Z,EL3
	LD	$0,($4)
	SBC	$0,&H0A
	JR	Z,EL2
	ADW	$4,$30
	JR	EL1
EL2:	CAL	PART
	ADW	$4,$30
	LDW	$8,$4
	JR	EL1
EL3:	CAL	PART
	LDW	$0,LINEB
	LDW	$2,LINEP
	STW	$0,($2)
	RTN
; PART: $8 .. $4 (keeps $4, $6)
PART:	LDW	$10,$4
PT1:	SBCW	$10,$8
	RTN	Z		;nothing left
	SBW	$10,$30
	LD	$0,($10)
	SBC	$0,&H20
	JR	Z,PT1
	ADW	$10,$30		;$8 .. $10: the text
	LDW	$12,$8		;capitalise
	LD	$2,$30		;at the start of a sentence
PT2:	SBCW	$12,$10
	JR	Z,PT6
	LD	$0,($12)
	ANC	$2,$2
	JR	Z,PT4
	CAL	ISALPHA
	JR	Z,PT4
	AN	$0,&HDF		;upper case
	ST	$0,($12)
	LD	$2,$31
	JR	PT5
PT4:	LD	$0,($12)
	SBC	$0,&H2E		;. ! ?
	JR	Z,PT4A
	SBC	$0,&H21
	JR	Z,PT4A
	SBC	$0,&H3F
	JR	Z,PT4A
	CAL	ISALNUM
	JR	Z,PT5
	LD	$2,$31
	JR	PT5
PT4A:	LD	$2,$30
PT5:	ADW	$12,$30
	JR	PT2
PT6:	PHSW	$5
	PHSW	$7
	LDW	$12,$8
	LDW	$14,$10
	CAL	EMITP
	PPSW	$6
	PPSW	$4
	RTN
; ISALPHA, ISALNUM: NZ if $0 is a letter (a letter or digit); keep $0
ISALNUM:SBC	$0,&H30
	JR	C,IA9
	SBC	$0,&H3A
	JR	C,IA8
ISALPHA:SBC	$0,&H41
	JR	C,IA9
	SBC	$0,&H5B
	JR	C,IA8
	SBC	$0,&H61
	JR	C,IA9
	SBC	$0,&H7B
	JR	C,IA8
IA9:	ANC	$31,$31		;Z
	RTN
IA8:	ANC	$30,$30		;NZ
	RTN

; EMITP: a finished line of the game's output, $12 .. $14 (tests stop
; here to read it); EMIT: text into the transcript, wrapped at 31 columns
EMITP:	NOP
EMIT:	SBCW	$12,$14
	RTN	Z
	LDW	$0,$14
	SBW	$0,$12
	LDW	$2,&H0020
	SBCW	$0,$2
	JR	NC,EM1		;32 or more: break it
	LD	$4,$0		;the rest fits
	JP	ADDROW
EM1:	LDW	$0,$12		;break at the last space in the first 32
	LDW	$2,&H001F
	ADW	$0,$2
EM2:	LD	$4,($0)
	SBC	$4,&H20
	JR	Z,EM3
	SBW	$0,$30
	SBCW	$0,$12
	JR	NZ,EM2
	LD	$4,&H1F		;no space: break the word
	CAL	ADDROW
	LDW	$2,&H001F
	ADW	$12,$2
	JR	EMIT
EM3:	LDW	$4,$0
	SBW	$4,$12		;the length up to the space
	PHSW	$1
	CAL	ADDROW
	PPSW	$0
	LDW	$12,$0
	ADW	$12,$30		;after the space
	JR	EMIT

; ADDROW: $4 characters from $12 as the next transcript row (keeps
; $12-$15)
ADDROW:	LDW	$0,NEXTROW
	LD	$2,($0)
	LD	$3,$31
	BIUW	$2		;row * 32
	BIUW	$2
	BIUW	$2
	BIUW	$2
	BIUW	$2
	LDW	$6,ROWS
	ADW	$6,$2
	LDW	$8,$12
	LD	$5,&H20
AR1:	LD	$10,&H20	;spaces after the text
	ANC	$4,$4
	JR	Z,AR2
	LD	$10,($8)
	ADW	$8,$30
	SB	$4,$30
AR2:	ST	$10,($6)
	ADW	$6,$30
	SB	$5,$30
	JR	NZ,AR1
	LD	$2,($0)		;NEXTROW = NEXTROW + 1 (mod 64)
	AD	$2,$30
	AN	$2,&H3F
	ST	$2,($0)
	ADW	$0,$30		;NROWS up to 64
	LD	$2,($0)
	SBC	$2,&H40
	JR	NC,AR3
	AD	$2,$30
	ST	$2,($0)
AR3:	ADW	$0,$30		;ADDED
	LD	$2,($0)
	AD	$2,$30
	ST	$2,($0)
	RTN

;---------------------------------------------------------------
; The natives (NATTAB, in build.py's HARD order)
;---------------------------------------------------------------
N_SAY:	LDDW	$1,(iz-$30)
	JP	SAY1
N_ADD:	LDDW	$1,(iz-$30)
	JP	ADD1
N_ADDARG:CAL	LINESTART
	CAL	SINKL
	LDW	$0,ARGP
	LDW	$0,($0)
	LDW	$2,ARGB
NA1:	SBCW	$2,$0
	JR	NC,NA2
	LD	$4,($2)
	ADW	$2,$30
	SBCW	$16,$18
	JR	NC,NA1
	ST	$4,($16)
	ADW	$16,$30
	JR	NA1
NA2:	JP	SINKLE
N_TRIM:	LDDW	$1,(iz-$30)
	CAL	ADD1
	LDW	$0,LINEP	;without its final full stop
	LDW	$2,($0)
	LDW	$4,LINEB
	SBCW	$2,$4
	RTN	Z
	SBW	$2,$30
	LD	$4,($2)
	SBC	$4,&H2E
	RTN	NZ
	STW	$2,($0)
	RTN
N_PREF:	LDDW	$1,(iz-$30)
	LDW	$16,PREFB
	LDW	$18,PREFEND
	CAL	DECODE
	LDW	$14,PREFP
	STW	$16,($14)
	RTN
N_ENDL:	JP	ENDLINE
N_ARGCLR:LDW	$0,ARGB
	LDW	$2,ARGP
	STW	$0,($2)
	RTN
N_ARGT:	LDDW	$1,(iz-$30)
	JP	ARGT1
N_ARGCH:LDDW	$1,(iz-$30)
	LDW	$2,ARGP
	LDW	$4,($2)
	LDW	$6,ARGEND
	SBCW	$4,$6
	RTN	NC
	ST	$0,($4)
	ADW	$4,$30
	STW	$4,($2)
	RTN
N_CH:	LDDW	$1,(iz-$30)	;i
	LDW	$2,INLEN
	LDW	$2,($2)
	ANC	$1,&H80		;negative
	JR	NZ,CH0
	SBCW	$0,$2
	JR	NC,CH0
	LDW	$2,INB
	ADW	$2,$0
	LD	$0,($2)
	LD	$1,$31
	RTN
CH0:	XRW	$0,$0
	RTN
N_LINELEN:LDW	$0,INLEN
	LDW	$0,($0)
	RTN
N_PIN:	LDDW	$1,(iz-$30)
	ADW	$0,$0
	LDW	$2,VPINS
	LDW	$2,($2)
	ADW	$0,$2
	LDW	$0,($0)
	RTN
N_STORE:LDW	$0,VSTORE
	LDW	$0,($0)
	RTN
N_PEEK:	LDDW	$1,(iz-$30)
	LD	$0,($0)
	LD	$1,$31
	RTN
; nmean(e), mkind(e, i), mval(e, i): a vocabulary entry's meanings
; (build.py, encode_meanings; natives.py has the same in bytecode)
N_NMEAN:LDDW	$1,(iz-$30)
	LD	$0,($0)
	BID	$0
	BID	$0
	BID	$0
	BID	$0
	BID	$0
	BID	$0
	AD	$0,$30
	LD	$1,$31
	RTN
; MPTR: pop i and e; $4,$5 = meaning i's byte, $0 = the byte
MPTR:	LDDW	$3,(iz-$30)	;i
	LDDW	$9,(iz-$30)	;e
	ADW	$8,$30
MP1:	LD	$0,($8)		;the letters' codes, the last with bit 7
	ADW	$8,$30
	ANC	$0,&H80
	JR	Z,MP1
	LD	$0,$2
	ANC	$0,$0
	JR	Z,MP2
	CAL	SKIPM
MP2:	LDW	$4,$8
	LD	$0,($8)
	RTN
N_MKIND:CAL	MPTR
	LD	$1,$31
	SBC	$0,&H48
	JR	C,MK0
	SBC	$0,&HE1
	JR	C,MK1
	SBC	$0,&HF0
	JR	C,MK2
	SBC	$0,&HF2
	JR	Z,MK3
	SBC	$0,&HF3
	JR	Z,MK4
	SBC	$0,&HF4
	JR	Z,MK6
	SBC	$0,&HF7
	JR	C,MK5
MK1:	LD	$0,$30		;a noun
	RTN
MK0:	LD	$0,$31		;a verb
	RTN
MK2:	LD	$0,&H02
	RTN
MK3:	LD	$0,&H03
	RTN
MK4:	LD	$0,&H04
	RTN
MK5:	LD	$0,&H05
	RTN
MK6:	LD	$0,&H06
	RTN
N_MVAL:	CAL	MPTR
	LD	$1,$31
	SBC	$0,&HE1
	RTN	C		;a verb or a noun: itself
	SBC	$0,&HF0
	JR	NC,MV1
	SB	$0,&HE0		;a preposition
	RTN
MV1:	SBC	$0,&HF7
	RTN	NC		;a noun
	LD	$0,$31
	RTN
N_ISWORD:LDDW	$1,(iz-$30)	;letters, digits, ' and -
	ANC	$1,$1
	JR	NZ,IW0
	CAL	ISALNUM
	JR	NZ,IW1
	SBC	$0,&H27
	JR	Z,IW1
	SBC	$0,&H2D
	JR	Z,IW1
IW0:	XRW	$0,$0
	RTN
IW1:	LD	$0,$30
	LD	$1,$31
	RTN
N_CLEAR:LDW	$0,VSTATE	;all but the random generator's 4 bytes
	LDW	$0,($0)
	ADW	$0,$30
	ADW	$0,$30
	ADW	$0,$30
	ADW	$0,$30
	LDW	$2,VSTEND
	LDW	$2,($2)
CS1:	SBCW	$0,$2
	JR	NC,CS2
	ST	$31,($0)
	ADW	$0,$30
	JR	CS1
CS2:	XRW	$0,$0
	RTN

; random: the remake's generator, r = r * 1664525 + 1013904223 (32 bits),
; the top byte. r is the state block's first 4 bytes.
N_RANDOM:LDW	$16,VSTATE
	LDW	$16,($16)
	LDW	$0,($16)	;r low
	LDW	$2,&H660D	;M low
	CAL	MUL32		;$4..$7 = l * Ml
	LDW	$8,$4
	LDW	$10,$6
	LDW	$0,($16)	;l * Mh (low word)
	LDW	$2,&H0019
	CAL	MUL32
	ADW	$10,$4
	ADW	$16,$30
	ADW	$16,$30
	LDW	$0,($16)	;h * Ml (low word)
	SBW	$16,$30
	SBW	$16,$30
	LDW	$2,&H660D
	CAL	MUL32
	ADW	$10,$4
	LDW	$0,&HF35F	;+ 1013904223 (&H3C6EF35F)
	ADW	$8,$0
	JR	NC,RN1
	ADW	$10,$30
RN1:	LDW	$0,&H3C6E
	ADW	$10,$0
	STW	$8,($16)
	ADW	$16,$30
	ADW	$16,$30
	STW	$10,($16)
	LD	$0,$11
	LD	$1,$31
	RTN
; MUL32: $4..$7 = $0,$1 * $2,$3 (keeps $8-$19)
MUL32:	XRW	$4,$4
	XRW	$6,$6
	LDW	$24,$0		;the multiplicand, shifted: $24..$27
	XRW	$26,$26
MU1:	LD	$28,$2
	OR	$28,$3
	RTN	Z
	BIDW	$3
	JR	NC,MU3
	ADW	$4,$24
	JR	NC,MU2
	ADW	$6,$30
MU2:	ADW	$6,$26
MU3:	BIUW	$26
	BIUW	$24
	JR	NC,MU1
	OR	$26,$30
	JR	MU1

; save slots: 0 the SAVE slot (kept), 1 RAM, 2 OOPS, 3 BEFORE (borrowed).
; A slot is a byte (1 = holds a game) and the state block.
SLOTADR:LDDW	$1,(iz-$30)	;$2 = the slot popped
SLOTA0:	LDW	$2,SAVESLOT
	ANC	$0,$0
	RTN	Z
	LDW	$2,SLOTS
	LDW	$4,&H0230
SA1:	SB	$0,$30
	RTN	Z
	ADW	$2,$4
	JR	SA1
N_SAVE:	CAL	SLOTADR
	ST	$30,($2)
	ADW	$2,$30
	LDW	$0,VSTATE
	LDW	$0,($0)
	CAL	STATELEN
	CAL	BLKCOPY
	XRW	$0,$0
	RTN
N_LOAD:	CAL	SLOTADR
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,LD9
	ADW	$2,$30
	LDW	$0,$2		;from the slot to the state
	LDW	$2,VSTATE
	LDW	$2,($2)
	CAL	STATELEN
	CAL	BLKCOPY
	LD	$0,$30
	LD	$1,$31
	RTN
LD9:	XRW	$0,$0
	RTN
N_COPY:	CAL	SLOTADR		;dst
	LDW	$10,$2
	CAL	SLOTADR		;src
	LD	$0,($2)
	ANC	$0,$0
	RTN	Z
	LDW	$0,$2
	LDW	$2,$10
	CAL	STATELEN
	ADW	$6,$30		;and the flag
	CAL	BLKCOPY
	XRW	$0,$0
	RTN
; BLKCOPY: $6,$7 bytes from $0,$1 to $2,$3 with the block move (BUP
; copies (IX) to (IZ) up to IX = IY); keeps IX and IZ
BLKCOPY:GRE	ix,$24
	GRE	iz,$26
	PRE	ix,$0
	PRE	iz,$2
	ADW	$0,$6
	SBW	$0,$30
	PRE	iy,$0
	BUP
	PRE	ix,$24
	PRE	iz,$26
	RTN
; STATELEN: $6,$7 = the state block's length
STATELEN:LDW	$6,VSTEND
	LDW	$6,($6)
	LDW	$8,VSTATE
	LDW	$8,($8)
	SBW	$6,$8
	RTN

; lookup(start, length): the vocabulary entry for the word (lower case),
; or 0 (build.py, encode_vocab; vm.py, lookup)
N_LOOKUP:LDDW	$3,(iz-$30)	;length
	LDDW	$1,(iz-$30)	;start
	ANC	$3,$3
	JR	NZ,LK0
	ANC	$2,$2
	JR	Z,LK0
	SBC	$2,&H20
	JR	NC,LK0		;longer than any word
	LD	$14,$2		;n
	LDW	$4,INB		;the word, lower case, to WBUF
	ADW	$4,$0
	LDW	$6,WBUF
LK1:	LD	$0,($4)
	ADW	$4,$30
	SBC	$0,&H41
	JR	C,LK2
	SBC	$0,&H5B
	JR	NC,LK2
	OR	$0,&H20
LK2:	ST	$0,($6)
	ADW	$6,$30
	SB	$2,$30
	JR	NZ,LK1
	LDW	$4,WBUF		;its group
	LD	$15,($4)
	LDW	$4,VVOCIDX
	LDW	$4,($4)
	LD	$6,($4)
	ADW	$4,$30
LK3:	ANC	$6,$6
	JR	Z,LK0
	LD	$0,($4)
	SBC	$0,$15
	JR	Z,LK4
	ADW	$4,$30
	ADW	$4,$30
	ADW	$4,$30
	SB	$6,$30
	JR	LK3
LK4:	ADW	$4,$30
	LDW	$8,($4)		;the group's entries ...
	ADW	$4,$30
	ADW	$4,$30
	ADW	$4,$30
	LDW	$10,($4)	;... up to here
	LD	$17,$31		;m: the word's letters the last entry expanded starts with
LK5:	SBCW	$8,$10
	JR	NC,LK0
	LDW	$24,$8		;the entry
	LD	$0,($8)
	ADW	$8,$30
	LD	$12,$0		;shared letters
	AN	$12,&H07
	LD	$13,$0		;letters that may be left off
	BID	$13
	BID	$13
	BID	$13
	AN	$13,&H07
	LD	$16,$0		;meanings
	BID	$16
	BID	$16
	BID	$16
	BID	$16
	BID	$16
	BID	$16
	AD	$16,$30
	SBC	$17,$14		;(the entries are in order) the whole word matched: expand
	JR	Z,LK6
	ANC	$12,$12		;none shared: expand
	JR	Z,LK6
	SBC	$12,$17
	JR	Z,LK6
	JR	NC,LKS		;shares more: it differs where the last did
	SBC	$12,&H07	;shares fewer: past the word (unless 7 = 7 or more)
	JR	NZ,LK0
LK6:	LDW	$2,CURB		;the rest of the word after the shared letters
	LD	$0,$12
	LD	$1,$31
	ADW	$2,$0
	CAL	LETTERS
	LDW	$0,CURB		;the entry's length
	SBW	$2,$0
	LD	$12,$2
	LD	$17,$31		;m
	LDW	$4,WBUF
	LDW	$6,CURB
LK7:	SBC	$17,$14
	JR	Z,LK8
	SBC	$17,$12
	JR	Z,LK9		;the entry is shorter than the word
	LD	$0,($4)
	LD	$1,($6)
	SBC	$0,$1
	JR	C,LK0		;the entry is past the word
	JR	NZ,LK9
	ADW	$4,$30
	ADW	$6,$30
	AD	$17,$30
	JR	LK7
LK8:	LD	$0,$12		;all the word's letters: n >= the length - left off?
	SB	$0,$13
	SBC	$14,$0
	JR	C,LK9
	LDW	$0,$24		;found
	RTN
LKS:	LD	$0,($8)		;past its letters' codes
	ADW	$8,$30
	ANC	$0,&H80
	JR	Z,LKS
LK9:	LD	$0,$16		;past the meanings
	CAL	SKIPM
	JR	LK5
LK0:	XRW	$0,$0
	RTN

;---------------------------------------------------------------
; The front end: the transcript on the 4 rows, the keyboard
;---------------------------------------------------------------
; KEYS returns these codes for the special keys; others are their ASCII
K_EXE:	EQU	1
K_BS:	EQU	2
K_BRK:	EQU	3
K_UP:	EQU	4
K_DOWN:	EQU	5

FRONT:	CAL	PROMPT
FR1:	CAL	DRAW
	CAL	WAITKEY
FR1B:	SBC	$0,K_BRK
	JP	Z,EXIT
	SBC	$0,K_UP
	JR	NZ,FR2
	LDW	$2,VIEWTOP
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,FRW
	SB	$0,$30
	ST	$0,($2)
	CAL	SCRUP
	JR	FRW
FR2:	SBC	$0,K_DOWN
	JR	NZ,FR3
	CAL	MAXTOP
	LDW	$2,VIEWTOP
	LD	$1,($2)
	SBC	$1,$0
	JR	NC,FRW
	AD	$1,$30
	ST	$1,($2)
	CAL	SCRDN
	JR	FRW
FR3:	SBC	$0,K_EXE
	JR	Z,FR5
	LD	$10,$0		;typing: the view goes to the prompt
	CAL	MAXTOP
	LDW	$2,VIEWTOP
	LD	$11,($2)	;$11 = 0 if it was there already
	SB	$11,$0
	ST	$0,($2)
	LD	$0,$10
	LDW	$2,INLEN
	LDW	$4,($2)
	SBC	$0,K_BS
	JR	NZ,FR4
	LD	$0,$4
	OR	$0,$5
	JR	Z,FRW
	SBW	$4,$30
	STW	$4,($2)
	JR	FRP
FR4:	LDW	$6,INMAX
	SBCW	$4,$6
	JR	NC,FRW
	LDW	$6,INB
	ADW	$6,$4
	ST	$0,($6)
	ADW	$4,$30
	STW	$4,($2)
FRP:	ANC	$11,$11		;only the prompt's row changed
	JR	NZ,FR1
	CAL	DRAWP
FRW:	CAL	WAITKEY
	JR	FR1B
FR5:	LDW	$2,ADDED	;EXE: the prompt and the command into the transcript
	ST	$31,($2)
	LDW	$12,PROMPTB	;(the prompt's length is in PROMPTL)
	LDW	$0,PROMPTL
	LD	$4,($0)
	LDW	$14,LINEB	;prompt + command, as typed, wrapped
	LDW	$16,LINEB
	ANC	$4,$4
	JR	Z,FR7
FR6:	LD	$0,($12)
	ADW	$12,$30
	ST	$0,($16)
	ADW	$16,$30
	SB	$4,$30
	JR	NZ,FR6
FR7:	LDW	$0,INLEN
	LDW	$0,($0)
	LDW	$12,INB
FR8:	LD	$2,$0
	OR	$2,$1
	JR	Z,FR9
	LD	$2,($12)
	ADW	$12,$30
	ST	$2,($16)
	ADW	$16,$30
	SBW	$0,$30
	JR	FR8
FR9:	LDW	$12,LINEB
	LDW	$14,$16
	CAL	EMIT
	LDW	$0,VFINPUT	;run it
	LDW	$0,($0)
	CAL	VMCALL
	CAL	ENDLINE
	XRW	$0,$0
	LDW	$2,INLEN
	STW	$0,($2)
	LDW	$2,NROWS	;show it from the command: NROWS - ADDED
	LD	$0,($2)
	ADW	$2,$30
	LD	$1,($2)
	SB	$0,$1
	JR	NC,FRA
	LD	$0,$31
FRA:	PHS	$0
	CAL	MAXTOP
	PPS	$1
	SBC	$1,$0
	JR	NC,FRB
	LD	$0,$1
FRB:	LDW	$2,VIEWTOP
	ST	$0,($2)
	JP	FRONT

; MAXTOP: $0 = the last row the view may start at (rows + the prompt - 4)
MAXTOP:	LDW	$0,NROWS
	LD	$0,($0)
	AD	$0,$30
	SB	$0,&H04
	RTN	NC
	LD	$0,$31
	RTN

; PROMPT: the prompt's text to PROMPTB (none while a question waits)
PROMPTL:DB	0
PROMPT:	LDW	$0,VFPROMPT
	LDW	$0,($0)
	CAL	VMCALL
	LDW	$16,PROMPTB
	LDW	$18,BORROWEND
	LD	$2,$0
	OR	$2,$1
	JR	Z,PR1
	CAL	DECODE
PR1:	LDW	$14,PROMPTB
	SBW	$16,$14
	LDW	$14,PROMPTL
	ST	$16,($14)
	RTN

; DRAW: rows VIEWTOP .. VIEWTOP+3: transcript rows, the prompt row
; (prompt + input + cursor, its end if too long), blank below; the
; markers at the right when there is more above or below
DRAW:	CAL	CLRLCD
	LD	$28,$31		;the screen row 0-3
DW2:	CAL	DROW
	AD	$28,$30
	SBC	$28,&H04
	JR	NZ,DW2
	JR	DMARK
; DRAWP: only the prompt's row (the view is at the end: it is row
; NROWS - VIEWTOP)
DRAWP:	LDW	$2,NROWS
	LD	$28,($2)
	LDW	$2,VIEWTOP
	LD	$0,($2)
	SB	$28,$0
	CAL	BANDADR		;clear its band
	LDW	$2,&H00C0
	CAL	CLRBLK
	CAL	DROW
DMARK:	LDW	$2,VIEWTOP	;markers
	LD	$0,($2)
	ANC	$0,$0
	JR	Z,DW5
	LDW	$8,&H13B6	;row 1 (level with the log key), x = 186
	LDW	$6,IUP
	CAL	BLIT5
DW5:	CAL	MAXTOP
	LDW	$2,VIEWTOP
	LD	$1,($2)
	SBC	$1,$0
	JR	NC,DW6
	LDW	$8,&H1536	;row 3, x = 186
	LDW	$6,IDOWN
	CAL	BLIT5
DW6:	LDW	$2,DOTDS
	JP	ROMCALL
; DROW: screen row $28: a transcript row, the prompt row, or nothing
DROW:	LDW	$0,VIEWTOP
	LD	$0,($0)
	AD	$0,$28		;the transcript row
	LDW	$2,NROWS
	LD	$1,($2)
	SBC	$0,$1
	JR	NC,DW3
	LDW	$2,NEXTROW	;physical row (NEXTROW - NROWS + i) mod 64
	LD	$2,($2)
	SB	$2,$1
	AD	$2,$0
	AN	$2,&H3F
	LD	$3,$31
	BIUW	$2
	BIUW	$2
	BIUW	$2
	BIUW	$2
	BIUW	$2
	LDW	$6,ROWS
	ADW	$6,$2
	LD	$29,&H1F	;31 characters
	JP	ROWTEXT
DW3:	RTN	NZ		;below the prompt: blank
	JP	PROMPTROW
; SCRDN, SCRUP: the view moved one row: move the dot image's bands (a
; block move), draw the row that comes in, then the markers again
SCRDN:	PRE	ix,&H12FC	;bands 1-3 up to 0-2
	PRE	iz,LEDTP
	PRE	iy,&H153B
	BUP
	LD	$28,&H03
	JR	SCR1
SCRUP:	PRE	ix,&H147B	;bands 0-2 down to 1-3, from the end
	PRE	iz,&H153B
	PRE	iy,LEDTP
	BDN
	LD	$28,$31
SCR1:	CAL	BANDADR
	LDW	$2,&H00C0
	CAL	CLRBLK
	CAL	DROW
	LDW	$8,&H12F6	;clear the marker columns (x = 186-190) of every band
	LD	$4,&H04
SC2:	LD	$5,&H05
	LDW	$6,$8
SC3:	ST	$31,($6)
	ADW	$6,$30
	SB	$5,$30
	JR	NZ,SC3
	LDW	$2,&H00C0
	ADW	$8,$2
	SB	$4,$30
	JR	NZ,SC2
	JP	DMARK
; CLRLCD: clear the dot image; CLRBLK: $2,$3 bytes (2 or more) from
; $8,$9: a 0 in the first, then a block move one byte up spreads it
CLRLCD:	LDW	$8,LEDTP
	LDW	$2,&H0300
CLRBLK:	PRE	ix,$8
	ST	$31,(ix+$31)
	LDW	$0,$8
	ADW	$0,$30
	PRE	iz,$0
	ADW	$8,$2
	SBW	$8,$30
	SBW	$8,$30
	PRE	iy,$8
	BUP
	RTN
; BANDADR: $8,$9 = the dot image of screen row $28
BANDADR:LD	$0,$28
	LDW	$8,LEDTP
	LDW	$2,&H00C0
BA1:	ANC	$0,$0
	RTN	Z
	ADW	$8,$2
	SB	$0,$30
	JR	BA1
; PROMPTROW: prompt + input + "_" on screen row $28
PROMPTROW:LDW	$16,LINEB	;build it in the line buffer (empty here)
	LDW	$12,PROMPTB
	LDW	$0,PROMPTL
	LD	$4,($0)
	ANC	$4,$4
	JR	Z,PW2
PW1:	LD	$0,($12)
	ADW	$12,$30
	ST	$0,($16)
	ADW	$16,$30
	SB	$4,$30
	JR	NZ,PW1
PW2:	LDW	$0,INLEN
	LDW	$0,($0)
	LDW	$12,INB
PW3:	LD	$2,$0
	OR	$2,$1
	JR	Z,PW4
	LD	$2,($12)
	ADW	$12,$30
	ST	$2,($16)
	ADW	$16,$30
	SBW	$0,$30
	JR	PW3
PW4:	LD	$2,&H5F		;the cursor
	ST	$2,($16)
	ADW	$16,$30
	LDW	$6,LINEB	;the last 31 characters
	LDW	$0,$16
	SBW	$0,$6
	LDW	$2,&H001F
	SBCW	$0,$2
	JR	C,PW5
	LDW	$6,$16
	SBW	$6,$2
	LD	$0,$2
PW5:	LD	$29,$0
; ROWTEXT: $29 characters from $6,$7 on screen row $28 (ROM font, 6 dots
; each)
ROWTEXT:CAL	BANDADR
RT2A:	ANC	$29,$29
	RTN	Z
	LD	$16,($6)
	ADW	$6,$30
	PHSM	$9,4		;$6-$9
	PHSM	$29,2		;$28, $29
	LDW	$2,$8		;CHRPAT: character $16, 6 columns at $2,$3
	LDW	$4,CHRPAT
	CAL	ROMC4
	PPSM	$28,2
	PPSM	$6,4
	LDW	$0,&H0006
	ADW	$8,$0
	SB	$29,$30
	JR	RT2A
; BLIT5: 5 columns from $6 to $8
BLIT5:	LD	$5,&H05
BL1:	LD	$0,($6)
	ADW	$6,$30
	ST	$0,($8)
	ADW	$8,$30
	SB	$5,$30
	JR	NZ,BL1
	RTN
IUP:	DB	&H04,&H0C,&H1C,&H0C,&H04	;a small triangle up (dots 11-13: beside log)
IDOWN:	DB	&H10,&H18,&H1C,&H18,&H10	;and down (dots 27-29: beside MR)

; calling the ROM (as the monitor does): it returns through &H5324
; (PST ua,&H55 / RTN). ROMC4: the routine in $4,$5 (CHRPAT takes $2).
ROMCALL:LDW	$0,&H5323
	PHSW	$1
	PST	ua,&H54
	JP	$2
ROMC4:	LDW	$0,&H5323
	PHSW	$1
	PST	ua,&H54
	JP	$4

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

; SCANKEY: $0 = the code of the first key held (KEYTAB, sorted by key
; line: each line is read once), 0 if none
SCANKEY:LDW	$4,KEYTAB
	LD	$6,$31		;the line read last
SK1:	LD	$2,($4)		;key line (0 = the end)
	ANC	$2,$2
	JR	Z,SK9
	SBC	$2,$6
	JR	Z,SK3
	LD	$6,$2
	PST	ia,$2
	GRE	ky,$8
SK3:	ADW	$4,$30
	LD	$2,($4)		;bits in KY low, KY high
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
	JR	SK1
SK2:	LD	$0,($4)
	RTN
SK9:	LD	$0,$31
	RTN

; EXIT: back to BASIC through END (as the monitor)
EXIT:	LDW	$2,CLS
	CAL	ROMCALL
	LDW	$0,SAVEIE
	LD	$0,($0)
	PST	ie,$0
	PRE	us,&H1CD0
	PST	ua,&H54
	JP	&H3523
; BADMEM: BASIC's variable area doesn't hold the borrowed area
BADMEM:	CAL	CLRLCD
	LD	$28,$31
	LDW	$6,MBADMEM
	LD	$29,&H1F
	CAL	ROWTEXT
	LDW	$2,DOTDS
	CAL	ROMCALL
BM2:	CAL	SCANKEY
	SBC	$0,K_BRK
	JR	NZ,BM2
	JP	EXIT
MBADMEM:DB	&H56,&H41,&H52,&H49,&H41,&H42,&H4C,&H45,&H20,&H41,&H52,&H45,&H41,&H20,&H54,&H4F
	DB	&H4F,&H20,&H53,&H4D,&H41,&H4C,&H4C,&H20,&H28,&H42,&H52,&H4B,&H29,&H20,&H20	;VARIABLE AREA TOO SMALL (BRK)

	INCLUDE	TABLES		;OPTAB, NATTAB, KEYTAB (vmbuild.ts)

SAVESLOT:DS	@SAVESIZE@	;the SAVE slot: kept while the game is away
VMEND:
