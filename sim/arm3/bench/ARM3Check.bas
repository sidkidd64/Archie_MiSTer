10 DIM block% 511
20 PRINT "Archie ARM3  /  Loop test"
30 PRINT "ADDs    Time (cs)    MIPS"
40 FOR test%=0 TO 2
50 READ adds%,loops%
60 loop%=((block%+31) AND -16)+128*test%
70 entry%=loop%-8
80 ptr%=loop%-12
90 !ptr%=loops%
100 !entry%=&E51F100C
110 entry%!4=&E3A00000
120 FOR i%=0 TO adds%-1
130 loop%!(i%*4)=&E2800001
140 NEXT i%
150 ptr%=loop%+4*adds%
160 !ptr%=&E2511001
170 ptr%!4=&1A000000 OR ((-adds%-3) AND &FFFFFF)
180 ptr%!8=&E1A0F00E
190 start%=TIME
200 result%=USR(entry%)
210 elapsed%=TIME-start%
220 IF result%<>loops%*adds% THEN PRINT "Wrong ADD result":GOTO 290
230 IF elapsed%<=0 THEN PRINT "Clock error":GOTO 290
240 mips=loops%*(adds%+2)/elapsed%/10000
250 PRINT TAB(1);adds%;TAB(10);elapsed%;TAB(20);INT(mips*100+0.5)/100
260 NEXT test%
270 PRINT
280 PRINT "MIPS = million instructions/second"
290 PRINT "Press any key to finish"
300 key%=GET
310 END
320 DATA 2,7000000,8,3500000,24,1500000
