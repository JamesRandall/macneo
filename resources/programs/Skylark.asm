; Skylark: a game for one or two. Fly through the rings, and round the storms.
;
; Up, down, left and right to fly, and A to do it faster. Rings are worth more the longer
; it is since either of you missed one; and everything gets quicker. In an arcade it wants
; a coin, and what it's like is up to the switches; and it remembers the best score.

        title   "Skylark","MacNeo",2026
GAME    equ     1
NUMBER  equ     $9003
SAVEDSIZE equ   8
LINES   equ     2

        include "lib/start.i"
        include "lib/sound.i"
        include "lib/wing.i"

HORIZON equ     88              ; the line the sea meets the sky on
SEA     equ     136             ; how far down it is
NEAR    equ     256             ; how far away things are full size, which is where the birds are
FARAWAY equ     4095
THINGS  equ     14

; Something out there. They're all going at the same speed, so whatever came last is always furthest away.
        rsreset
T_KIND  rs.w    1               ; 0 nothing, then as in Kinds
T_X     rs.w    1
T_Y     rs.w    1
T_Z     rs.w    1
T_SIZEOF rs.w   0
; A bird.
        rsreset
B_ON    rs.w    1
B_X     rs.w    1
B_Y     rs.w    1
B_LIVES rs.w    1
B_HURT  rs.w    1               ; Frames until it can be hurt again
B_FLAP  rs.w    1
B_SCORE rs.l    1
B_GLOW  rs.w    1               ; Frames since a ring
B_SIZEOF rs.w   0

; What the switches inside the cabinet are for: how many lives, and how fast it starts.
Settings
        dc.b    "SKYLARK         "
        dc.w    $FFFF,$FFFF
        dc.b    $FF,$FF
        dc.b    $13,$13,0,0,0,0,0,0,0,0
        dc.b    "LIVES       ","2           ","3           ","5           "
        dc.b    "SPEED       ","GENTLE      ","NORMAL      ","QUICK       "
        even
LivesOf dc.w    2,3,5
SpeedOf dc.w    20,28,38

; The first time, there's nothing saved.
FirstTime
        move.l  #$5000,Best
        move.l  #'SKYL',Mark
        rts
; Someone's paid and pressed Start, in an arcade: bit 0 or 1 of FLAG says who.
PlayerStart
        move.b  FLAG,d0
        or.b    d0,Joining
        btst    #0,d0
        beq     .two
        move.b  #1,STATE1
.two    btst    #1,d0
        beq     .done
        move.b  #1,STATE2
.done   move.b  #2,DOING
        rts
; The picture's been up long enough to show it off: we just go on.
DemoEnd rts
CoinIn  moveq   #COINS,d0
        jmp     Tell

Main    clr.b   Joining
        jsr     Scenery
        moveq   #2,d0
        jsr     Keep

; -- Waiting for somebody
Title   clr.w   Playing
        clr.l   Speed
        lea     Birds,a0
        clr.w   B_ON(a0)
        clr.w   B_SIZEOF+B_ON(a0)
        jsr     Nobody
        move.w  #24,Speed
        moveq   #QUIET+2,d0
        jsr     Tell
        clr.w   Waited
.each   jsr     Frames
        addq.w  #1,Waited
        lea     .press(pc),a0
        btst    #5,Waited+1
        beq     .shown
        lea     .blank(pc),a0
.shown  moveq   #14,d0
        moveq   #17,d1
        moveq   #1,d2
        jsr     Say
        lea     .rings(pc),a0
        moveq   #7,d0
        moveq   #21,d1
        moveq   #0,d2
        jsr     Say
        jsr     Credits
        jsr     Show
        jsr     Logo
        tst.b   ARCADE
        bne     .paid
        move.b  NEWSTART,d0             ; At home there's only Start: bits 0 and 2
        move.b  d0,d1
        andi.b  #1,d0
        lsr.b   #1,d1
        andi.b  #2,d1
        or.b    d1,d0
        or.b    d0,Joining
.paid   tst.b   Joining
        beq     .each
        jmp     Play
.press  dc.b    "PRESS  START",0
.blank  dc.b    "            ",0
.rings  dc.b    "FLY THROUGH ALL THE RINGS",0
        even

; -- Playing
Play    jsr     $C004C2
        jsr     Nobody
        moveq   #0,d0
        move.b  DIPS+7,d0
        tst.b   ARCADE
        bne     .speed
        moveq   #1,d0
.speed  add.w   d0,d0
        lea     SpeedOf,a0
        move.w  (a0,d0.w),Speed
        move.w  #1,Playing
        clr.w   Streak
        clr.w   Passed
        moveq   #QUIET+1,d0
        jsr     Tell
        bra     .join

.each   jsr     Frames
        tst.b   ARCADE
        bne     .join
        lea     Birds,a0                ; Somebody else can still join in
        move.b  NEWSTART,d0
        btst    #0,d0
        beq     .not1
        tst.w   B_ON(a0)
        bne     .not1
        bset    #0,Joining
.not1   btst    #2,d0
        beq     .join
        tst.w   B_SIZEOF+B_ON(a0)
        bne     .join
        bset    #1,Joining
.join   lea     Birds,a4
        bclr    #0,Joining
        beq     .no1
        move.w  #-50,d0
        jsr     Hatch
.no1    lea     Birds+B_SIZEOF,a4
        bclr    #1,Joining
        beq     .no2
        move.w  #50,d0
        jsr     Hatch
.no2
        lea     Birds,a4
        move.b  PAD1,d6
        move.b  NEW1,d5
        jsr     Fly
        lea     Birds+B_SIZEOF,a4
        move.b  PAD2,d6
        move.b  NEW2,d5
        jsr     Fly
        jsr     Show
        lea     Birds,a0
        move.w  B_ON(a0),d0
        or.w    B_SIZEOF+B_ON(a0),d0
        bne     .each

; Nobody's left.
        clr.b   STATE1
        clr.b   STATE2
        lea     .over(pc),a0
        moveq   #15,d0
        moveq   #12,d1
        moveq   #1,d2
        jsr     Say
        moveq   #QUIET,d0
        jsr     Tell
        moveq   #GONG,d0
        jsr     Tell
        tst.w   Record
        beq     .wait
        lea     .record(pc),a0
        moveq   #11,d0
        moveq   #15,d1
        moveq   #0,d2
        jsr     Say
        moveq   #3,d0
        jsr     Keep
.wait   clr.w   Record
        clr.w   Playing
        clr.w   Waited
.still  jsr     Frames
        jsr     Show
        addq.w  #1,Waited
        cmpi.w  #240,Waited
        bne     .still
        jsr     $C004C2
        tst.b   ARCADE
        beq     Title
        jmp     $C00444                 ; The cabinet decides what's next
.over   dc.b    "GAME  OVER",0
.record dc.b    "THE BEST SCORE YET",0
        even

; Bird a4 comes in, at d0 across.
Hatch   tst.w   B_ON(a4)
        bne     .already
        move.w  #1,B_ON(a4)
        move.w  d0,B_X(a4)
        move.w  #40,B_Y(a4)
        clr.l   B_SCORE(a4)
        move.w  #120,B_HURT(a4)
        clr.w   B_GLOW(a4)
        moveq   #1,d0
        tst.b   ARCADE
        beq     .home
        move.b  DIPS+6,d0
.home   add.w   d0,d0
        lea     LivesOf,a0
        move.w  (a0,d0.w),B_LIVES(a4)
.already
        rts

; Moves bird a4 as d6 says is held, and d5 has just been.
Fly     tst.w   B_ON(a4)
        beq     .out
        moveq   #3,d2
        btst    #A_,d6
        beq     .slow
        moveq   #5,d2
.slow   btst    #A_,d5
        beq     .quiet
        moveq   #WHOOSH,d0
        jsr     Tell
.quiet  movem.w B_X(a4),d0-d1
        btst    #LEFT,d6
        beq     .left
        sub.w   d2,d0
.left   btst    #RIGHT,d6
        beq     .right
        add.w   d2,d0
.right  btst    #UP,d6
        beq     .up
        sub.w   d2,d1
.up     btst    #DOWN,d6
        beq     .down
        add.w   d2,d1
.down   cmpi.w  #-150,d0
        bge     .l
        move.w  #-150,d0
.l      cmpi.w  #150,d0
        ble     .r
        move.w  #150,d0
.r      cmpi.w  #-56,d1
        bge     .t
        move.w  #-56,d1
.t      cmpi.w  #108,d1
        ble     .b
        move.w  #108,d1
.b      movem.w d0-d1,B_X(a4)
        add.w   d2,B_FLAP(a4)
        tst.w   B_HURT(a4)
        beq     .out
        subq.w  #1,B_HURT(a4)
.out    rts

; -- What's out there

; One frame of everything that isn't somebody's: on by the speed, with new things coming.
Frames  jsr     Wait
        moveq   #0,d0
        move.w  Speed,d0
        add.l   d0,Travel
        ; Where we're looking from follows the birds, halfway.
        lea     Birds,a0
        moveq   #0,d0
        moveq   #0,d1
        tst.w   B_ON(a0)
        beq     .no1
        add.w   B_X(a0),d0
        addq.w  #1,d1
.no1    tst.w   B_SIZEOF+B_ON(a0)
        beq     .no2
        add.w   B_SIZEOF+B_X(a0),d0
        addq.w  #1,d1
.no2    cmpi.w  #1,d1
        beq     .halve
        asr.w   #1,d0
.halve  asr.w   #1,d0
        tst.w   d1
        bne     .look
        move.w  Frame,d0                ; Nobody: look about a bit
        lsr.w   #1,d0
        jsr     Sin
        asr.w   #2,d0
.look   sub.w   Look,d0
        asr.w   #3,d0
        add.w   d0,Look

        jsr     Waves
        ; Everything's nearer.
        lea     Things,a4
        moveq   #THINGS-1,d7
.each   tst.w   T_KIND(a4)
        beq     .next
        move.w  T_Z(a4),d0
        sub.w   Speed,d0
        move.w  d0,T_Z(a4)
        cmpi.w  #NEAR,d0
        bgt     .next
        move.w  d7,-(sp)
        jsr     Arrive
        move.w  (sp)+,d7
        clr.w   T_KIND(a4)
.next   lea     T_SIZEOF(a4),a4
        dbf     d7,.each
        ; And there's a new one every so often.
        move.w  Speed,d0
        sub.w   d0,Until
        bpl     .out
        move.w  #430,Until
        jsr     New
.out    rts

; Something a4 has got to where the birds are.
Arrive  move.w  T_KIND(a4),d0
        subq.w  #1,d0
        beq     .ring
        subq.w  #1,d0
        beq     .storm
        rts                             ; (Rocks never get in the way.)
.ring   tst.w   Playing
        beq     .out
        clr.w   d6                      ; How many went through
        lea     Birds,a5
        moveq   #1,d7
.each   tst.w   B_ON(a5)
        beq     .next
        move.w  #46,d2
        move.w  #46,d3
        jsr     Close
        bne     .next
        addq.w  #1,d6
        move.w  #24,B_GLOW(a5)
        ; A hundred, and as much again for every four in a row, up to nine.
        move.w  Streak,d0
        lsr.w   #2,d0
        addq.w  #1,d0
        cmpi.w  #9,d0
        bls     .most
        moveq   #9,d0
.most   lsl.w   #8,d0
        jsr     Score
.next   lea     B_SIZEOF(a5),a5
        dbf     d7,.each
        tst.w   d6
        beq     .missed
        addq.w  #1,Streak
        addq.w  #1,Passed
        moveq   #CHIME,d0
        jsr     Tell
        move.w  Passed,d0               ; Quicker, every six
        divu    #6,d0
        swap    d0
        tst.w   d0
        bne     .out
        cmpi.w  #72,Speed
        bhs     .out
        addq.w  #3,Speed
        rts
.missed clr.w   Streak
        rts
.storm  tst.w   Playing
        beq     .out
        lea     Birds,a5
        moveq   #1,d7
.each2  tst.w   B_ON(a5)
        beq     .next2
        tst.w   B_HURT(a5)
        bne     .next2
        move.w  #50,d2
        move.w  #32,d3
        jsr     Close
        bne     .next2
        clr.w   Streak
        move.w  #110,B_HURT(a5)
        moveq   #BLAST,d0
        jsr     Tell
        move.w  #6,Flash
        subq.w  #1,B_LIVES(a5)
        bne     .next2
        clr.w   B_ON(a5)
.next2  lea     B_SIZEOF(a5),a5
        dbf     d7,.each2
.out    rts

; Whether bird a5 is within d2 and d3 of thing a4: zero if so.
Close   move.w  T_X(a4),d0
        sub.w   B_X(a5),d0
        bpl     .x
        neg.w   d0
.x      cmp.w   d2,d0
        bhi     .no
        move.w  T_Y(a4),d0
        sub.w   B_Y(a5),d0
        bpl     .y
        neg.w   d0
.y      cmp.w   d3,d0
        bhi     .no
        moveq   #0,d0
        rts
.no     moveq   #1,d0
        rts

; Gives bird a5 d0 more, which is binary-coded decimal; and perhaps it's the best ever.
Score   move.l  d0,-(sp)
        clr.w   (sp)
        move.w  d0,2(sp)
        lea     4(sp),a0
        lea     B_SCORE+4(a5),a1
        move    #4,ccr
        abcd    -(a0),-(a1)
        abcd    -(a0),-(a1)
        abcd    -(a0),-(a1)
        abcd    -(a0),-(a1)
        addq.l  #4,sp
        move.l  B_SCORE(a5),d0
        cmp.l   Best,d0
        bls     .no
        move.l  d0,Best
        move.w  #1,Record
.no     rts

; Something new, far away: in the first empty place, which is where the last to arrive was.
New     move.w  Newest,d0
        addq.w  #1,d0
        cmpi.w  #THINGS,d0
        blo     .in
        moveq   #0,d0
.in     move.w  d0,d1
        mulu    #T_SIZEOF,d1
        lea     Things,a4
        adda.w  d1,a4
        tst.w   T_KIND(a4)
        bne     .out
        move.w  d0,Newest
        move.w  #FARAWAY,T_Z(a4)
        addq.w  #1,Turn
        move.w  Turn,d1
        andi.w  #1,d1
        bne     .rock
        ; Rings wander from one to the next, so that there's a way through them; storms go wherever.
        jsr     Random
        andi.w  #127,d0
        subi.w  #64,d0
        add.w   PathX,d0
        cmpi.w  #130,d0
        ble     .r
        subi.w  #100,d0
.r      cmpi.w  #-130,d0
        bge     .l
        addi.w  #100,d0
.l      move.w  d0,PathX
        move.w  d0,T_X(a4)
        jsr     Random
        andi.w  #63,d0
        subi.w  #32,d0
        add.w   PathY,d0
        cmpi.w  #70,d0
        ble     .b
        subi.w  #50,d0
.b      cmpi.w  #-36,d0
        bge     .t
        addi.w  #50,d0
.t      move.w  d0,PathY
        move.w  d0,T_Y(a4)
        move.w  #1,T_KIND(a4)
        jsr     Random
        cmpi.w  #22000,d0               ; A third of the time, it's a storm
        bhi     .out
        move.w  #2,T_KIND(a4)
        jsr     Random
        mulu    #260,d0
        swap    d0
        subi.w  #130,d0
        move.w  d0,T_X(a4)
.out    rts
.rock   move.w  #3,T_KIND(a4)           ; Off to one side or the other
        jsr     Random
        andi.w  #255,d0
        addi.w  #230,d0
        btst    #1,Turn+1
        beq     .left
        neg.w   d0
.left   move.w  d0,T_X(a4)
        move.w  #SEA-56,T_Y(a4)
        rts

; Nothing out there.
Nobody  lea     Things,a0
        moveq   #THINGS*T_SIZEOF/2-1,d0
.each   clr.w   (a0)+
        dbf     d0,.each
        clr.w   Until
        rts

; -- The picture

; The sky and what's in it that doesn't change, and how far away each line of the sea is.
Scenery lea     Clouds,a0
        move.w  #HORIZON-46,d0
        jsr     Strip
        move.w  d0,CloudsAt
        move.w  Used,Still
        lea     Sky,a0
        lea     Raster,a1
        moveq   #HORIZON/LINES,d0
.sky    move.w  (a0)+,(a1)+
        dbf     d0,.sky
        lea     Depth,a0
        moveq   #1,d1
.line   move.l  #NEAR*SEA,d0
        move.w  d1,d2
        add.w   d2,d2
        divu    d2,d0
        move.w  d0,(a0)+
        addq.w  #1,d1
        cmpi.w  #STEPS-HORIZON/LINES+1,d1
        bne     .line
        rts

; The sea's stripes, which are what makes it look as though we're moving; and lightning.
Waves   lea     Depth,a0
        lea     Raster+HORIZON/LINES*2+2,a1
        lea     Greens,a2
        move.w  Travel+2,d2
        moveq   #STEPS-HORIZON/LINES-1,d1
.line   move.w  (a0)+,d0
        cmpi.w  #2000,d0
        bhi     .far
        add.w   d2,d0
        btst    #7,d0
        beq     .far
        move.w  2(a2),(a1)+
        bra     .next
.far    move.w  (a2),(a1)+
.next   addq.l  #4,a2
        dbf     d1,.line
        move.w  Sky,Raster
        tst.w   Flash
        beq     .out
        subq.w  #1,Flash
        lea     Raster,a1
        moveq   #HORIZON/LINES,d1
.flash  move.w  #$7FFF,(a1)+
        dbf     d1,.flash
        tst.w   Flash
        bne     .out
        lea     Sky,a0
        lea     Raster,a1
        moveq   #HORIZON/LINES,d1
.sky    move.w  (a0)+,(a1)+
        dbf     d1,.sky
.out    rts

; Puts everything into the tables of sprites, from the furthest.
Show    move.w  Still,d0
        jsr     Begin
        move.w  CloudsAt,d0
        move.w  Look,d1
        asr.w   #2,d1
        neg.w   d1
        jsr     Slide
        lea     Sun,a0
        move.w  Look,d0
        asr.w   #3,d0
        neg.w   d0
        addi.w  #210,d0
        moveq   #44,d1
        move.w  #256,d2
        jsr     Draw

        move.w  Newest,d6
        moveq   #THINGS-1,d7
.each   move.w  d6,d0
        mulu    #T_SIZEOF,d0
        lea     Things,a4
        adda.w  d0,a4
        move.w  T_KIND(a4),d4
        beq     .next
        movem.w d6-d7,-(sp)
        move.l  #NEAR*256,d2
        move.w  T_Z(a4),d3
        divu    d3,d2                   ; How big
        move.w  T_X(a4),d0
        sub.w   Look,d0
        muls    d2,d0
        asr.l   #8,d0
        addi.w  #160,d0
        move.w  T_Y(a4),d1
        muls    d2,d1
        asr.l   #8,d1
        addi.w  #HORIZON,d1
        lsl.w   #3,d4
        lea     Kinds-8,a0
        adda.w  d4,a0
        cmpi.w  #3*8,d4
        beq     .draw
        cmpi.w  #1*8,d4
        bne     .draw
        cmpi.w  #1800,d3                ; Rings are paler when they're a long way off
        bls     .draw
        lea     FarRing,a0
.draw   jsr     Draw
        movem.w (sp)+,d6-d7
.next   subq.w  #1,d6
        bpl     .more
        moveq   #THINGS-1,d6
.more   dbf     d7,.each

        lea     Birds,a4
        move.w  #$0600,d5
        jsr     .bird
        lea     Birds+B_SIZEOF,a4
        move.w  #$0700,d5
        jsr     .bird
        ; Scores
        lea     Birds,a4
        moveq   #1,d5
        lea     .one(pc),a0
        jsr     .score
        lea     Birds+B_SIZEOF,a4
        moveq   #29,d5
        lea     .two(pc),a0
        jsr     .score
        lea     .top(pc),a0
        moveq   #17,d0
        moveq   #1,d1
        moveq   #0,d2
        jsr     Say
        move.l  Best,d3
        moveq   #16,d0
        moveq   #2,d1
        moveq   #1,d2
        moveq   #7,d4
        jmp     Number
.one    dc.b    "1UP",0
.two    dc.b    "2UP",0
.top    dc.b    "BEST",0
.none   dc.b    "       ",0
        even

; Bird a4, in palette d5: three pictures of its wings, up, level, down, and level again. It flickers when it's been hurt.
.bird   tst.w   B_ON(a4)
        beq     .out
        btst    #2,B_HURT+1(a4)
        bne     .out
        move.w  B_FLAP(a4),d0
        lsr.w   #4,d0
        andi.w  #3,d0
        cmpi.w  #3,d0
        bne     .wing
        moveq   #1,d0
.wing   mulu    #12,d0
        addi.w  #BirdTiles,d0
        lea     Shape,a0
        move.w  #4,(a0)
        move.w  #3,2(a0)
        move.w  d0,4(a0)
        move.w  d5,6(a0)
        move.w  B_X(a4),d0
        sub.w   Look,d0
        addi.w  #160,d0
        move.w  B_Y(a4),d1
        addi.w  #HORIZON,d1
        move.w  #256,d2
        movem.w d0-d1,-(sp)
        jsr     Draw
        movem.w (sp)+,d0-d1
        tst.w   B_GLOW(a4)              ; Sparks from the ring it's been through, going outwards
        beq     .out
        subq.w  #1,B_GLOW(a4)
        moveq   #5,d7
.spark  movem.w d0-d1/d7,-(sp)
        move.w  d7,d4
        mulu    #43,d4
        move.w  #30,d3
        sub.w   B_GLOW(a4),d3
        lsl.w   #1,d3
        movem.w d0-d1,-(sp)
        move.w  d4,d0
        jsr     Sin
        muls    d3,d0
        asr.l   #8,d0
        move.w  d0,d6
        move.w  d4,d0
        jsr     Cos
        muls    d3,d0
        asr.l   #8,d0
        move.w  d0,d5
        movem.w (sp)+,d0-d1
        add.w   d6,d0
        add.w   d5,d1
        lea     Spark,a0
        move.w  B_GLOW(a4),d2
        lsl.w   #3,d2
        addi.w  #60,d2
        jsr     Draw
        movem.w (sp)+,d0-d1/d7
        dbf     d7,.spark
.out    rts

; Bird a4's score and lives, from column d5, under a0.
.score  move.w  d5,d0
        moveq   #1,d1
        moveq   #0,d2
        jsr     Say
        move.l  B_SCORE(a4),d3
        move.w  d5,d0
        moveq   #2,d1
        moveq   #1,d2
        moveq   #7,d4
        jsr     Number
        lea     .none(pc),a0
        move.w  d5,d0
        moveq   #3,d1
        moveq   #0,d2
        jsr     Say
        tst.w   B_ON(a4)
        beq     .out
        move.w  B_LIVES(a4),d4
        ble     .out
        move.w  d5,d0
        lsl.w   #5,d0
        addi.w  #$7005,d0
        move.w  #$20,VSTEP
        move.w  d0,VADDR
        subq.w  #1,d4
.life   move.w  #$1000+HeartTile,VDATA
        dbf     d4,.life
        rts

; The name, a letter at a time, each bobbing after the last.
Logo    moveq   #0,d6
.letter move.w  d6,-(sp)
        move.w  Frame,d0
        add.w   d0,d0
        move.w  d6,d1
        mulu    #24,d1
        sub.w   d1,d0
        jsr     Sin
        asr.w   #5,d0
        addi.w  #92,d0
        move.w  d0,d1
        ; They come in from nowhere, one after another.
        move.w  Waited,d2
        move.w  d6,d0
        mulu    #6,d0
        sub.w   d0,d2
        ble     .none
        lsl.w   #3,d2
        cmpi.w  #256,d2
        bls     .size
        move.w  #256,d2
.size   move.w  d6,d0
        mulu    #42,d0
        addi.w  #34,d0
        lea     Shape,a0
        move.w  #3,(a0)
        move.w  #3,2(a0)
        lea     Order(pc),a1
        moveq   #0,d3
        move.b  (a1,d6.w),d3
        mulu    #9,d3
        addi.w  #LogoTiles,d3
        move.w  d3,4(a0)
        move.w  #$0300,6(a0)
        jsr     Draw
.none   move.w  (sp)+,d6
        addq.w  #1,d6
        cmpi.w  #7,d6
        bne     .letter
        rts
Order   dc.b    0,1,2,3,4,5,1           ; S K Y L A R K
        even

; How much there is in the machine to play with.
Credits tst.b   ARCADE
        beq     .out
        lea     .words(pc),a0
        moveq   #14,d0
        moveq   #26,d1
        moveq   #0,d2
        jsr     Say
        moveq   #0,d3
        move.b  $D00034,d3
        moveq   #23,d0
        moveq   #26,d1
        moveq   #1,d2
        moveq   #2,d4
        jmp     Number
.out    rts
.words  dc.b    "CREDITS",0
        even

; At home, reads the best score from a memory card (d0 is 2), or puts it on one (3), if there's a card for it.
Keep    tst.b   ARCADE
        bne     .out
        move.b  d0,$10FDC4
        move.l  #Saved,$10FDC8
        move.w  #64,$10FDCC
        move.w  #NUMBER,$10FDCE
        move.w  #0,$10FDD0
        jsr     $C00468
.out    rts

; Columns, rows, tile, palette.
Kinds   dc.w    8,8,RingTiles,$0400
        dc.w    6,4,StormTiles,$0800
        dc.w    4,7,RockTiles,$0900
FarRing dc.w    8,8,RingTiles,$0A00
Sun     dc.w    4,4,SunTiles,$0500
Spark   dc.w    1,1,SparkTiles,$0500
Clouds  dc.w    16,3,CloudTiles,$0B00

; The evening sky, and the sea's two sorts of stripe from the horizon down.
Sky
N       set     0
        rept    HORIZON/LINES+1
        rgb     (min(255,40+N*N/9)<<16)|((70+N*3)<<8)|max(110,170-N)
N       set     N+1
        endr
Greens
N       set     0
        rept    STEPS-HORIZON/LINES
        rgb     (max(8,130-N*8)<<16)|(max(84,150-N*3)<<8)|max(104,160-N*2),(max(16,140-N*7)<<16)|(max(104,166-N*2)<<8)|max(124,176-N*2)
N       set     N+1
        endr

Colours rgb     0,$FFD766,$2A1400,0,0,0,0,0,0,0,0,0,0,0,0,0
        rgb     0,$FFFFFF,$402010,$FF5060,$C02040,0,0,0,0,0,0,0,0,0,0,0
        dcb.w   16,0
        rgb     0,$5A2E00,$FFF7D0,$FFF0A0,$FFE680,$FFDA5C,$FFCC40,$FFBC2C,$F6AA20,$EA9818,$DC8612,$CC740C,$BA6208,$A65206,$904404,$FFFFFF
        rgb     0,$FFF8C8,$FFE888,$FFD040,$F0B020,$D08810,$A06008,$704004,$FFFFFF,0,0,0,0,0,0,0
        rgb     0,$FFFCE0,$FFF4B8,$FFE890,$FFD870,$FFC458,0,0,0,0,0,0,0,0,0,0
        rgb     0,$FFF0C0,$FFD060,$F0A828,$C87810,$885008,$FFFFFF,$503008,$301800,0,0,0,0,0,0,0
        rgb     0,$E0F0FF,$90C8FF,$5098F0,$2868C8,$184088,$FFFFFF,$102858,$081430,0,0,0,0,0,0,0
        rgb     0,$8088A0,$687088,$545A74,$424860,$32364C,$24273A,$FFFFA0,$FFFFFF,0,0,0,0,0,0,0
        rgb     0,$E8B080,$C88C68,$A87058,$885848,$68443C,$4C3434,$58A048,$387830,0,0,0,0,0,0,0
        rgb     0,$F8E0B0,$F0D090,$E8C070,$D8AC60,$C09458,$A88058,$886850,$FFF0D0,0,0,0,0,0,0,0
        rgb     0,$FFE8D0,$F8D4C0,$ECC0B4,$DCACAC,$CC9CA8,$BC90A8,0,0,0,0,0,0,0,0,0
ColoursEnd

        section tiles
        ds.b    128
; A ring, lit from the top left, as thick as its middle's away from its edge.
RingTiles paint 128,128,pick(disc(64,64,62)<0||disc(64,64,49)>=0,0,pick(disc(58,57,55)<0&&disc(64,64,56)<0,min(7,5-(disc(64,64,60)<0)),max(1,min(7,abs(disc(64,64,57))+(X+Y)/40-1))))
; A storm: a heap of dark discs, and lightning.
StormTiles paint 96,64,pick(max(line(44,40,52,48,2),max(line(52,48,44,50,2),line(44,50,54,63,2)))>=0,7,pick(max(max(disc(24,30,18),disc(44,20,19)),max(max(disc(66,24,18),disc(78,34,14)),box(14,30,84,46)))<0,0,max(1,min(6,1+(Y-6)/8+(noise(X/5,Y/3)>190)-(disc(40,12,14)>0)))))
; A stack of rock with something green on top.
RockTiles paint 64,112,pick(abs(X-32)>12+Y/8+sin(Y*5)/90+noise(3,Y/6)/60-max(0,10-Y),0,pick(Y<10+noise(X/3,1)/50,7-(X>34),max(1,min(6,1+(X-10)/9-(noise(X/6,Y/9)>180)))))
SunTiles paint  64,64,pick(disc(32,32,30)<0,0,min(5,1+max(0,8-disc(32,32,30))/2))
SparkTiles paint 16,16,pick(min(abs(X-8),abs(Y-8))*4+max(abs(X-8),abs(Y-8))>7,0,1+max(abs(X-8),abs(Y-8))/3)
CloudTiles paint 256,48,pick(Y<26+sin(X*3)/40-max(max(disc(40,30,22),disc(70,34,17)),max(max(disc(150,32,20),disc(176,28,24)),disc(204,36,13))),0,max(1,min(6,1+(Y-4)/8)))
; A bird from behind: wings that are thinner further out, and a body.
bird    macro                   ; how much its wings go down for each dot out, in 64ths
        paint   64,48,pick(max(disc(32,24,6),line(32,22,32,34,4))>=0,pick(disc(32,19,3)>=0,1,3+(X>32)+(Y>30)),pick(abs(Y-24-abs(X-32)*(\1)/64+(abs(X-32)*abs(X-32))/90)>5-abs(X-32)/6||abs(X-32)>30,0,pick(abs(X-32)>24,5,2-(Y-24-abs(X-32)*(\1)/64+(abs(X-32)*abs(X-32))/90<0)*-1+(abs(X-32)>14))))
        endm
BirdTiles
        bird    -22
        bird    18
        bird    52
; S K Y L A R, 48 dots each way.
name    macro
        paint   48,48,pick((\1)<0,0,pick((\1)<2,1,3+Y*11/48))
        endm
LogoTiles
        name    max(max(line(34,10,18,10,6),line(18,10,13,17,6)),max(line(13,17,34,30,6),max(line(34,30,29,38,6),line(29,38,11,38,6))))
        name    max(line(13,9,13,38,6),max(line(34,9,16,24,6),line(18,23,35,38,6)))
        name    max(line(11,9,23,23,6),max(line(36,9,23,23,6),line(23,23,23,38,6)))
        name    max(line(13,9,13,38,6),line(13,38,34,38,6))
        name    max(max(line(23,9,10,38,6),line(23,9,37,38,6)),line(16,29,31,29,5))
        name    max(max(line(12,9,12,38,6),line(12,9,28,9,6)),max(line(28,9,34,17,6),max(line(34,17,28,24,6),max(line(28,24,14,24,6),line(22,24,35,38,6)))))

        section fix
        font
HeartTile
        gfx     "........"
        gfx     ".33.33.."
        gfx     "3333333."
        gfx     "3333334."
        gfx     ".33334.."
        gfx     "..334..."
        gfx     "...4...."
        gfx     "........"

        section ram,bss
Joining ds.w    1
Playing ds.w    1
Waited  ds.w    1
Speed   ds.w    2
Travel  ds.l    1
Look    ds.w    1
Until   ds.w    1
Newest  ds.w    1
Turn    ds.w    1
PathX   ds.w    1
PathY   ds.w    1
Streak  ds.w    1
Passed  ds.w    1
Record  ds.w    1
Flash   ds.w    1
CloudsAt ds.w   1
Still   ds.w    1
Shape   ds.w    4
Birds   ds.b    B_SIZEOF*2
Things  ds.b    T_SIZEOF*THINGS
Depth   ds.w    STEPS
MineEnd

        section kept,bss                ; This isn't cleared when we start again
Saved
Mark    ds.l    1               ; What's kept: four letters that say it's ours, and the score
Best    ds.l    1
        ds.b    56              ; (A card's block is 64 bytes.)
        section code
