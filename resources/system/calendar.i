; The date and time, which an arcade machine has a chip for. It takes a bit at a time.

CLOCK   equ     $380051

; Four bits of what to do, from d0.
ClockTell
        moveq   #3,d2
.bit    move.b  d0,d1
        andi.b  #1,d1
        move.b  d1,CLOCK
        ori.b   #2,d1
        move.b  d1,CLOCK
        lsr.b   #1,d0
        dbf     d2,.bit
        move.b  #0,CLOCK
        move.b  #4,CLOCK
        move.b  #0,CLOCK
        rts

ReadCalendar
        movem.l d0-d5/a0,-(sp)
        moveq   #3,d0                   ; Look at the time
        bsr     ClockTell
        moveq   #1,d0                   ; and then have it out
        bsr     ClockTell
        moveq   #0,d4
        moveq   #0,d5
        moveq   #47,d3
.bit    move.b  REPLY+1,d0              ; The lowest first: into the top of d4 and d5
        add.b   d0,d0
        roxr.l  #1,d4
        roxr.l  #1,d5
        move.b  #2,CLOCK
        move.b  #0,CLOCK
        dbf     d3,.bit
        ; d4: year, month and weekday, day, hour. d5: minute, second.
        lea     YEAR,a0
        rol.l   #8,d4
        move.b  d4,(a0)
        rol.l   #8,d4
        move.b  d4,d0
        move.b  d4,d1
        lsr.b   #4,d0
        cmpi.b  #10,d0
        blo     .month
        addq.b  #6,d0
.month  move.b  d0,1(a0)
        andi.b  #15,d1
        move.b  d1,3(a0)
        rol.l   #8,d4
        move.b  d4,2(a0)
        rol.l   #8,d4
        move.b  d4,4(a0)
        rol.l   #8,d5
        move.b  d5,5(a0)
        rol.l   #8,d5
        move.b  d5,6(a0)
        movem.l (sp)+,d0-d5/a0
        rts

SetCalendar
        movem.l d0-d5/a0,-(sp)
        lea     YEAR,a0
        moveq   #1,d0
        bsr     ClockTell
        move.b  6(a0),d0
        bsr     .byte
        move.b  5(a0),d0
        bsr     .byte
        move.b  4(a0),d0
        bsr     .byte
        move.b  2(a0),d0
        bsr     .byte
        move.b  1(a0),d0
        cmpi.b  #$10,d0
        blo     .month
        subq.b  #6,d0
.month  lsl.b   #4,d0
        or.b    3(a0),d0
        bsr     .byte
        move.b  (a0),d0
        bsr     .byte
        moveq   #2,d0
        bsr     ClockTell
        movem.l (sp)+,d0-d5/a0
        rts
.byte   moveq   #7,d2
.bit    move.b  d0,d1
        andi.b  #1,d1
        move.b  d1,CLOCK
        ori.b   #2,d1
        move.b  d1,CLOCK
        lsr.b   #1,d0
        dbf     d2,.bit
        rts
