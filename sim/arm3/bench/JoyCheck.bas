10 REM TEST10 only. Use with no printer or joystick driver active.
20 DIM block% 255,buf% 20
25 code%=(block%+3) AND -4
30 FOR pass%=0 TO 2 STEP 2
40 P%=code%
50 [ OPT pass%
55 ; Abort if a driver has enabled either printer IRQ
60 SWI "OS_EnterOS"
70 MOV R7,R15
80 LDRB R4,[R3,#24]
90 BICS R4,R4,#250
100 STRB R4,[R0],#1
110 BNE done
120 LDRB R4,[R1,#4]
130 STRB R4,[R0],#1
140 LDRB R4,[R1,#8]
150 STRB R4,[R0],#1
160 LDRB R4,[R2,#&78]
170 STRB R4,[R0],#1
180 LDRB R4,[R2,#&7C]
190 STRB R4,[R0],#1
195 ; Preserve pending ACK and scan all seven active-low lines
200 LDRB R6,[R3,#16]
210 MOV R4,#1
220 .scan
230 MVN R5,R4
240 STRB R5,[R2,#16]
250 LDRB R5,[R3,#16]
260 STRB R5,[R0],#1
270 LDRB R5,[R3]
280 STRB R5,[R0],#1
290 MOV R4,R4,LSL #1
300 CMP R4,#128
310 BNE scan
315 ; Release lines before returning to BASIC
320 MOV R5,#255
330 STRB R5,[R2,#16]
332 LDRB R5,[R3,#16]
334 STRB R5,[R0],#1
336 LDRB R5,[R3]
338 STRB R5,[R0]
340 TST R6,#4
350 MOV R5,#4
360 STREQB R5,[R3,#20]
370 .done
380 TEQP R7,#3
390 MOV R0,R0
400 MOV R15,R14
410 ]
420 NEXT pass%
430 A%=buf%:B%=&33A0000:C%=&3350000:D%=&3200000
440 CLS
450 PRINT "TEST10  /  Joystick monitor"
460 PRINT "           Pad 1     Pad 2"
470 PRINT "           UDLR12    UDLR12"
480 PRINT TAB(0,4);"RTFM"
490 PRINT "Serial Pt"
500 PRINT "Acorn"
510 PRINT TAB(0,10);"1/2 = fire buttons. Q to quit."
520 REPEAT
530 CALL code%
540 IF ?buf% THEN PRINT TAB(0,8);"Printer IRQ enabled. Stopped.":END
550 x%=0:y%=0
560 FOR i%=0 TO 6
570 IF buf%?(5+2*i%) AND 1 THEN x%=x% OR (1<<i%)
580 IF (buf%?(6+2*i%) AND 64)=0 THEN y%=y% OR (1<<i%)
590 NEXT i%
600 PROCrow(4,FNrtfm(buf%?1,8,4,2,1),FNrtfm(buf%?2,128,64,32,8))
610 PROCrow(5,(x% AND 31)+((x% AND 64)>>1),(y% AND 31)+((y% AND 64)>>1))
620 PROCrow(6,31-(buf%?3 AND 31),31-(buf%?4 AND 31))
630 PRINT TAB(0,8);"Serial Port probe: ";
640 IF ((x% AND y% AND 32)<>0) AND ((buf%?19 AND 1)=0) AND ((buf%?20 AND 64)<>0) THEN PRINT "OK  "; ELSE PRINT "FAIL";
650 UNTIL (INKEY(4) OR 32)=113
660 PRINT TAB(0,12);"Done"
670 END
680 DEF FNrtfm(v%,u%,d%,l%,r%)
682 LOCAL m%:m%=v% AND 16
684 IF v% AND u% THEN m%=m%+1
686 IF v% AND d% THEN m%=m%+2
688 IF v% AND l% THEN m%=m%+4
690 IF v% AND r% THEN m%=m%+8
692 =m%
700 DEF PROCrow(n%,a%,b%)
710 PRINT TAB(11,n%);FNpad$(a%);TAB(21,n%);FNpad$(b%);
720 ENDPROC
730 DEF FNpad$(v%)
740 LOCAL j%,s$:s$=""
750 FOR j%=1 TO 6
760 IF v% AND 1 THEN s$=s$+MID$("UDLR12",j%,1) ELSE s$=s$+"-"
770 v%=v%>>1
780 NEXT j%
790 =s$
