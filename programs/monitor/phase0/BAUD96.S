;---------------------------------------------------------------
; BAUD96.S - switch an open COM0 channel to 9600 baud
;
; Run after OPEN "COM0:6,N,8,1,N,N,N,N,N" ... AS #1. The ROM's RSOPN
; (&H84EC) leaves gate-array register 4 = enable bits + baud bits:
; &H80 for FOR OUTPUT, &H40 for FOR INPUT, &HC0 for both (bits 0-2:
; 0 = 9600, 1 = 4800). build.ts makes one copy per mode by replacing
; the &H80 below. BASIC can't ask for
; 9600 (its COM0 parser rejects codes 0 and 7), so this rewrites
; register 4 with the baud bits = 0.
;
; It lives in the user-defined character area at &H153C, put there by
; DEFCHR$(252)..DEFCHR$(254), and is run with MODE110(&H153C), as EXTCLR
; does. Register 4 is at offset &H0004 of the I/O bank: UA=&HD5 selects
; bank 3 for IZ-based data, as the ROM's own UA=&HD4, but keeps code in
; bank 1.
;---------------------------------------------------------------
	ORG	&H153C
	PST	ua,&HD5
	PRE	iz,&H0004
	LD	$0,&H80
	ST	$0,(iz+$31)		;register 4 <- enable bits, 9600 baud
	PST	ua,&H54			;back to BASIC
	RTN
