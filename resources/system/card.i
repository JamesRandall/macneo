; Memory cards: 32 blocks of 64 bytes, on odd addresses. First there's a header, then two
; blocks of what's on it, and two maps of which block comes after which, both the same.

CARDMEM equ     $800001
DIR     equ     CARDMEM+1*128
FAT1    equ     CARDMEM+3*128
FAT2    equ     CARDMEM+4*128
FIRST   equ     5

Card    movem.l d0-d7/a0-a4,-(sp)
        moveq   #0,d0
        move.b  CARDDO,d0
        clr.b   CARDSAY
        move.b  $380000,d1              ; Is there one?
        andi.b  #$30,d1
        bne     .none
        cmpi.b  #7,d0
        bhi     .done
        beq     .ready
        tst.b   d0
        beq     .ready
        bsr     CardOK
        bne     .unknown
.ready  add.w   d0,d0
        move.w  .table(pc,d0.w),d0
        jsr     .table(pc,d0.w)
        bra     .done
.none   move.b  #$80,CARDSAY
        bra     .done
.unknown
        move.b  #$81,CARDSAY
.done   move.b  d0,$3A0015              ; Locked again
        move.b  d0,$3A0007
        movem.l (sp)+,d0-d7/a0-a4
        rts
.table  dc.w    Format-.table,Search-.table,Load-.table,Save-.table,Delete-.table,Titles-.table,SaveName-.table,LoadName-.table

CardOpen
        move.b  d0,$3A0005
        move.b  d0,$3A0017
        rts

; Whether it's got the right thing written on it: zero if so.
CardOK  lea     CARDMEM+$20*2,a0
        lea     CardMark(pc),a1
        moveq   #7,d2
.each   move.b  (a0),d1
        cmp.b   (a1)+,d1
        bne     .no
        addq.l  #4,a0
        dbf     d2,.each
        moveq   #0,d1
.no     rts
CardMark
        dc.b    "NEO-GEO",$80

Format  bsr     CardOpen
        lea     CARDMEM,a0
        move.w  #2047,d1
.wipe   clr.b   (a0)
        addq.l  #2,a0
        dbf     d1,.wipe
        move.b  #$10,CARDMEM+$A*2
        lea     CARDMEM+$20*2,a0
        lea     CardMark(pc),a1
        moveq   #7,d1
.mark   move.b  (a1)+,(a0)
        addq.l  #4,a0
        dbf     d1,.mark
        move.b  COUNTRY,CARDMEM+$30*2
        lea     DIR,a0
        moveq   #127,d1
.dir    move.b  #$FF,(a0)
        addq.l  #2,a0
        dbf     d1,.dir
        lea     FAT1,a0
        moveq   #FIRST-1,d1
.used   move.b  #2,(a0)
        addq.l  #2,a0
        dbf     d1,.used
; The second map from the first, and both their sums.
MapDone lea     FAT1,a0
        lea     FAT2,a1
        moveq   #63,d1
        moveq   #0,d2
.each   move.b  (a0),d3
        move.b  d3,(a1)
        add.b   d3,d2
        addq.l  #2,a0
        addq.l  #2,a1
        dbf     d1,.each
        move.b  d2,CARDMEM+$D*2
        move.b  d2,CARDMEM+$E*2
        rts

; Finds this game's entry with a number of d5: a2, or not equal.
Find    lea     DIR,a2
        moveq   #31,d1
.each   cmp.b   (a2),d5
        bne     .next
        move.b  2(a2),d2
        cmp.b   CARDNGH,d2
        bne     .next
        move.b  4(a2),d2
        cmp.b   CARDNGH+1,d2
        beq     .found
.next   addq.l  #8,a2
        dbf     d1,.each
        moveq   #1,d1
.found  rts

; Which of its sixteen there are.
Search  moveq   #15,d5
        moveq   #0,d6
.each   add.w   d6,d6
        bsr     Find
        bne     .not
        addq.w  #1,d6
.not    dbf     d5,.each
        move.w  d6,CARDSUB
        rts

; CARDSUB can be a byte, or a word that's small enough.
SubOf   move.b  CARDSUB,d5
        bne     .got
        move.b  CARDSUB+1,d5
.got    andi.b  #15,d5
        rts

Load    bsr     SubOf
        bsr     Find
        bne     Missing
        moveq   #0,d4
        move.b  6(a2),d4
        movea.l CARDAT,a1
        move.w  CARDLEN,d7
        beq     .done
.block  bsr     BlockAt
        moveq   #63,d1
.copy   move.b  (a0),(a1)+
        addq.l  #2,a0
        subq.w  #1,d7
        beq     .done
        dbf     d1,.copy
        bsr     NextOf
        cmpi.b  #FIRST,d4
        bhs     .block
        cmpi.b  #1,d4                   ; There's no more of it: less than was asked for
        beq     .done
        move.b  #$83,CARDSAY
.done   rts
Missing move.b  #$82,CARDSAY
        rts

; Where block d4 is, and which one comes after it.
BlockAt move.w  d4,d0
        lsl.w   #7,d0
        lea     CARDMEM,a0
        adda.w  d0,a0
        rts
NextOf  lea     FAT1,a0
        adda.w  d4,a0
        adda.w  d4,a0
        moveq   #0,d4
        move.b  (a0),d4
        rts

Delete  bsr     SubOf
        bsr     Find
        bne     Missing
        bsr     CardOpen
        bsr     Free1
        bra     MapDone
; Gives back everything entry a2 has, and the entry.
Free1   moveq   #0,d4
        move.b  6(a2),d4
        moveq   #31,d1
.each   cmpi.b  #FIRST,d4
        blo     .done
        lea     FAT1,a0
        adda.w  d4,a0
        adda.w  d4,a0
        move.b  (a0),d4
        clr.b   (a0)
        dbf     d1,.each
.done   move.b  #$FF,(a2)
        move.b  #$FF,2(a2)
        move.b  #$FF,4(a2)
        move.b  #$FF,6(a2)
        rts

Save    bsr     SubOf
        move.w  CARDLEN,d7
        bne     .some
        moveq   #64,d7
.some   addi.w  #63,d7
        lsr.w   #6,d7                   ; So many blocks
        move.b  $380000,d0
        btst    #6,d0
        bne     .locked
        ; Is there room, with what this takes the place of?
        moveq   #0,d6
        lea     FAT1+FIRST*2,a0
        moveq   #31-FIRST,d1
.count  tst.b   (a0)
        bne     .taken
        addq.w  #1,d6
.taken  addq.l  #2,a0
        dbf     d1,.count
        bsr     Find
        bne     .new
        moveq   #0,d4
        move.b  6(a2),d4
.old    cmpi.b  #FIRST,d4
        blo     .sum
        addq.w  #1,d6
        bsr     NextOf
        bra     .old
.sum    cmp.w   d7,d6
        blo     .full
        bsr     CardOpen
        bsr     Free1
        bra     .write
.new    cmp.w   d7,d6
        blo     .full
        lea     DIR,a2                  ; A free entry
        moveq   #31,d1
.entry  cmpi.b  #$FF,(a2)
        beq     .write
        addq.l  #8,a2
        dbf     d1,.entry
.full   move.b  #$84,CARDSAY
        rts
.locked move.b  #$85,CARDSAY
        rts
.write  bsr     CardOpen
        move.b  d5,(a2)
        move.b  CARDNGH,2(a2)
        move.b  CARDNGH+1,4(a2)
        lea     6(a2),a3                ; Where the next block's number goes
        movea.l CARDAT,a1
        lea     FAT1+FIRST*2,a4
        moveq   #FIRST,d4
        subq.w  #1,d7
.block  tst.b   (a4)
        beq     .use
        addq.l  #2,a4
        addq.w  #1,d4
        bra     .block
.use    move.b  d4,(a3)
        movea.l a4,a3
        move.b  #1,(a3)
        bsr     BlockAt
        moveq   #63,d1
.copy   move.b  (a1)+,(a0)
        addq.l  #2,a0
        dbf     d1,.copy
        dbf     d7,.block
        bra     MapDone

; What's on it, one at a time: CARDLEN is which.
Titles  move.w  CARDLEN,d5
        lea     DIR,a2
        moveq   #31,d1
.each   cmpi.b  #$FF,(a2)
        beq     .next
        subq.w  #1,d5
        bmi     .this
.next   addq.l  #8,a2
        dbf     d1,.each
        bra     Missing
.this   addq.w  #1,CARDLEN
        clr.b   CARDSUB
        move.b  (a2),CARDSUB+1
        move.b  2(a2),CARDNGH
        move.b  4(a2),CARDNGH+1
        moveq   #0,d4
        move.b  6(a2),d4
        bsr     BlockAt
        movea.l CARDAT,a1
        moveq   #19,d1
.copy   move.b  (a0),(a1)+
        addq.l  #2,a0
        dbf     d1,.copy
        rts

SaveName
        bsr     CardOpen
        movea.l CARDAT,a1
        lea     CARDMEM+$10*2,a0
        moveq   #15,d1
.copy   move.b  (a1)+,(a0)
        addq.l  #2,a0
        dbf     d1,.copy
        move.b  #1,CARDMEM+$F*2
        rts
LoadName
        tst.b   CARDMEM+$F*2
        beq     Missing
        movea.l CARDAT,a1
        lea     CARDMEM+$10*2,a0
        moveq   #15,d1
.copy   move.b  (a0),(a1)+
        addq.l  #2,a0
        dbf     d1,.copy
        rts
