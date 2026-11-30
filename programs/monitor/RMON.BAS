10 ' RMON: PEEK/POKE server driven from the PC by programs/monitor/rmon.py
20 ' Raaaaannn = read nnn bytes at aaaaa, Waaaaabbb.. = write, Q = quit
30 DEFSEG=0:CLS:PRINT "RMON ready":PRINT "BRK quits"
40 OPEN "COM0:6,N,8,1,N,N,N,N,N" AS #1
50 LINE INPUT #1,C$
60 IF C$="" THEN 50
70 IF ASC(C$)<32 THEN C$=MID$(C$,2):GOTO 60
80 K$=LEFT$(C$,1):A=VAL(MID$(C$,2,5))
90 IF K$="R" THEN 200
100 IF K$="W" THEN 300
110 IF K$="Q" THEN CLOSE:PRINT "RMON quit":END
120 PRINT #1,"?":GOTO 50
200 N=VAL(MID$(C$,7,3)):S$=""
210 FOR I=0 TO N-1:S$=S$+RIGHT$(HEX$(PEEK(A+I)),2):NEXT I
220 PRINT #1,"=";S$:GOTO 50
300 FOR I=7 TO LEN(C$)-2 STEP 3:POKE A,VAL(MID$(C$,I,3)):A=A+1:NEXT I
310 PRINT #1,"OK":GOTO 50
