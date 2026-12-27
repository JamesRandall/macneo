; Lanterns: a night on a lake, with nearly every sprite there is. Two hundred
; and thirty paper lanterns drift up, each as big as it is near; and the timer's interrupt moves
; the whole of the water's picture every other line, so that it ripples.

        title   "Lanterns","MacNeo",2026
NUMBER  equ     $9002

LINES   equ     2
RIPPLE  equ     Ripple

        include "lib/start.i"
        include "lib/sound.i"
        include "lib/lake.i"

SHORE   equ     136             ; the line the water starts on
MANY    equ     230             ; how many lanterns
FAR     equ     150             ; how many of them are little ones

; What each is: across and how fast, down and how fast (in 256ths), how big, and which way it's swaying.
        rsreset
L_X     rs.w    1
L_Y     rs.l    1
L_UP    rs.w    1
L_SIZE  rs.w    1
L_SWAY  rs.w    1
L_SIZEOF rs.w   0

Main    lea     Hills,a0
        move.w  #SHORE-62,d0
        jsr     Strip
        move.w  d0,HillsAt
        lea     Water,a0
        move.w  #SHORE,d0
        jsr     Strip
        addi.w  #$8400,d0
        move.w  d0,WaterX

        lea     Sky,a0
        lea     Raster,a1
        moveq   #STEPS,d0
.sky    move.w  (a0)+,(a1)+
        dbf     d0,.sky

        lea     Lanterns,a4
        move.w  #MANY-1,d7
.new    move.w  d7,-(sp)
        jsr     Lantern
        jsr     Random                  ; They're all the way up to start with
        mulu    L_Y(a4),d0
        swap    d0
        sub.w   d0,L_Y(a4)
        lea     L_SIZEOF(a4),a4
        move.w  (sp)+,d7
        dbf     d7,.new

        lea     Words,a0
        moveq   #15,d0
        moveq   #26,d1
        moveq   #0,d2
        jsr     Say
        moveq   #QUIET+1,d0
        jsr     Tell

        ; Everything's tiles stay as they are, so they only need setting once: the moon, the reflections, and then
        ; the lanterns, smallest first. (Their flames flicker by themselves.)
        lea     Moon,a0
        move.w  #232,d0
        move.w  #44,d1
        move.w  #256,d2
        jsr     Draw
        movea.l Next,a0
        move.w  Used,d0
        addq.w  #1,d0
        move.w  d0,UnderAt
        lsl.w   #6,d0
        moveq   #MANY-FAR-1,d1
.under  move.w  d0,(a0)+
        move.w  #3,(a0)+
        move.l  #UnderTiles*65536+$0700,(a0)+
        move.l  #(UnderTiles+1)*65536+$0700,(a0)+
        addi.w  #64,d0
        dbf     d1,.under
        move.w  #FAR-1,d1
.little move.w  d0,(a0)+
        move.w  #1,(a0)+
        move.l  #SparkTiles*65536+$0400,(a0)+
        addi.w  #64,d0
        dbf     d1,.little
        moveq   #MANY-FAR-1,d1
.lamp   move.w  d0,(a0)+
        move.w  #3,(a0)+
        move.l  #LampTiles*65536+$0404,(a0)+
        move.l  #(LampTiles+4)*65536+$0404,(a0)+
        addi.w  #64,d0
        dbf     d1,.lamp
        move.l  a0,Next
        addi.w  #MANY+MANY-FAR,Used

; Each lantern: a4 is it, a5 its sprite in the tables, and a6 its reflection's.
Loop    lea     Lanterns,a4
        lea     Size,a6
        adda.w  UnderAt,a6
        adda.w  UnderAt,a6
        lea     (MANY-FAR)*2(a6),a5
        move.w  #MANY-1,d7
.each   move.w  L_UP(a4),d0
        ext.l   d0
        lsl.l   #8,d0
        sub.l   d0,L_Y(a4)
        cmpi.w  #-20,L_Y(a4)
        bgt     .there
        move.w  d7,-(sp)
        jsr     Lantern
        move.w  (sp)+,d7
.there  addq.w  #1,L_SWAY(a4)
        moveq   #0,d0
        move.b  L_SWAY+1(a4),d0
        add.w   d0,d0
        lea     Sines,a0
        move.w  (a0,d0.w),d0
        move.w  L_SIZE(a4),d2
        muls    d2,d0
        moveq   #13,d1
        asr.l   d1,d0
        add.w   L_X(a4),d0
        ; It's a tile wide, and two tall unless it's a little one: so how big it is is only a matter of shifting.
        subq.w  #1,d2
        move.w  d2,d3
        lsr.w   #4,d3                   ; the width, less 1
        move.w  d3,d4
        lsl.w   #8,d4
        or.w    d2,d4
        move.w  d4,(a5)+
        lsr.w   #1,d3
        sub.w   d3,d0
        lsl.w   #7,d0
        move.w  d0,Across-Size-2(a5)
        cmpi.w  #MANY-FAR,d7
        blo     .near
        move.w  #496,d1
        sub.w   L_Y(a4),d1
        lsl.w   #7,d1
        addq.w  #1,d1
        move.w  d1,High-Size-2(a5)
        lea     L_SIZEOF(a4),a4
        dbf     d7,.each
.near   lsr.w   #4,d2                   ; half its height
        move.w  #496,d1
        add.w   d2,d1
        move.w  d1,d3
        sub.w   L_Y(a4),d1
        lsl.w   #7,d1
        addq.w  #2,d1
        move.w  d1,High-Size-2(a5)
        ; And a paler one in the water, as far under as it's over. (To begin with it's nearer than that would be.)
        move.w  d4,(a6)+
        move.w  d0,Across-Size-2(a6)
        moveq   #0,d1
        cmpi.w  #SHORE-12,L_Y(a4)
        bgt     .none
        subi.w  #SHORE*2+4,d3
        add.w   L_Y(a4),d3
        andi.w  #$1FF,d3
        lsl.w   #7,d3
        addq.w  #2,d3
        move.w  d3,d1
.none   move.w  d1,High-Size-2(a6)
        lea     L_SIZEOF(a4),a4
        dbf     d7,.each

        jsr     Wait
        move.w  HillsAt,d0
        move.w  Frame,d1
        lsr.w   #3,d1
        neg.w   d1
        jsr     Slide
        ; Where the water is, on every other line from the shore down: it sways more the nearer it is.
        lea     Waves,a4
        moveq   #0,d6
.wave   move.w  d6,d0
        mulu    #11,d0
        move.w  Frame,d5
        add.w   d5,d5
        sub.w   d5,d0
        jsr     Sin
        move.w  d6,d1
        addq.w  #6,d1
        muls    d1,d0
        moveq   #11,d1
        asr.l   d1,d0
        move.w  Frame,d1
        lsr.w   #2,d1
        sub.w   d1,d0
        andi.w  #$1FF,d0
        lsl.w   #7,d0
        move.w  d0,(a4)+
        addq.w  #1,d6
        cmpi.w  #STEPS-SHORE/LINES+2,d6
        bne     .wave
        bra     Loop

; On every other line, from the timer: a0 is just after its colour.
Ripple  cmpa.l  #Raster+SHORE/LINES*2+2,a0
        blo     .dry
        move.w  WaterX,VADDR
        move.w  Waves-Raster-SHORE/LINES*2-2(a0),VDATA
.dry    rts

; Makes a4 a new lantern, coming up from behind the hills, or from right in front. d7 is how many come after it.
Lantern jsr     Random
        mulu    #344,d0
        swap    d0
        subi.w  #12,d0
        move.w  d0,L_X(a4)
        jsr     Random
        move.b  d0,L_SWAY+1(a4)
        clr.b   L_SWAY(a4)
        move.w  d0,d2
        lsr.w   #8,d2
        clr.w   L_Y+2(a4)
        cmpi.w  #MANY-FAR,4(sp)
        blo     .near
        lsr.w   #2,d2                   ; Little: 26 to 89
        addi.w  #26,d2
        move.w  #SHORE-6,L_Y(a4)
        bra     .sized
.near   lsr.w   #1,d2                   ; or 110 to 255
        addi.w  #110,d2
        move.w  #40,d0                  ; (The last are the nearest.)
        sub.w   4(sp),d0
        add.w   d0,d2
        cmpi.w  #255,d2
        bls     .most
        move.w  #255,d2
.most   move.w  #244,L_Y(a4)
.sized  move.w  d2,L_SIZE(a4)
        lsr.w   #1,d2
        addi.w  #14,d2
        move.w  d2,L_UP(a4)
        rts

Words   dc.b    "LANTERNS",0
        even

Hills   dc.w    16,4,HillTiles,$0200
Water   dc.w    16,6,WaterTiles,$0300
Moon    dc.w    4,4,MoonTiles,$0600

Sky
N       set     0
        rept    STEPS+1
        if      N*LINES<=SHORE
        rgb     ((6+N*N/56)<<16)|((8+N*N/104)<<8)|(34+N)
        else
        rgb     $101638
        endc
N       set     N+1
        endr

Colours rgb     0,$E8C880,$100C20,0,0,0,0,0,0,0,0,0,0,0,0,0
        rgb     0,$FFFFFF,$201810,0,0,0,0,0,0,0,0,0,0,0,0,0
        rgb     0,$2C2A5A,$222250,$1C1C46,$16173C,$121332,$0E1028,$0A0C20,$080A1A,0,0,0,0,0,0,0
        rgb     0,$141C44,$1A2450,$243060,$34406E,$8A7060,$101638,$0C122E,0,0,0,0,0,0,0,0
        rgb     0,$FFF8D0,$FFE890,$FFD060,$FFB440,$F89430,$E87428,$C85420,$983818,$602010,$FFFFFF,0,0,0,0,0
        dcb.w   16,0
        rgb     0,$FFFCEC,$F4ECD0,$E4DAB8,$D0C4A0,$B8AC90,$605C80,$3C3C68,0,0,0,0,0,0,0,0
        rgb     0,$C89858,$B07C48,$98643C,$805034,$683E30,$50302E,$3A262C,$2A1E2C,0,0,0,0,0,0,0
ColoursEnd

        section tiles
        ds.b    128*4
; A paper lantern, wider at the top, with a flame at the bottom of it.
; (Four of each half, one after another, that differ in the flame: they have to start at a multiple of four.)
LampTiles
lampy   macro
        paint   16,64,pick((Y&15)+\1<2||(Y&15)+\1>27||abs(X*2-15)>13-max(0,(Y&15)+\1-20)/2-max(0,5-(Y&15)-\1)*2,0,pick((Y&15)+\1=27,9,pick((X-7)*(X-7)+((Y&15)+\1-23)*((Y&15)+\1-23)<4+((Y>>4)&1)*3,10,min(8,1+(sqrt((X*2-15)*(X*2-15)+((Y&15)+\1-22)*((Y&15)+\1-22)))*2/7-(((Y&15)=2)||((Y&15)=9))-((Y>>4)=2)))))
        endm
        lampy   0
        lampy   16
UnderTiles paint 16,32,pick((Y&1)||Y<4||Y>29||abs(X*2-15+sin(Y*24)/80)>12-max(0,12-Y)/2,0,min(8,1+abs(X*2-15)/4+abs(Y-9)/4))
SparkTiles paint 16,16,pick(Y<1||Y>14||abs(X*2-15)>12-max(0,Y-10),0,min(7,1+(sqrt((X*2-15)*(X*2-15)+(Y-11)*(Y-11)*4))/3))
MoonTiles paint 64,64,pick(disc(32,32,30)<0,0,pick(disc(32,32,25)<0,pick((X^Y)&1,7,0),min(5,1+(X+Y)/40-(disc(24,26,6)>=0)-(disc(40,38,8)>=0)-(disc(36,20,4)>=0))))
HillTiles paint 256,64,pick(Y<30+sin(X*2)/14+sin(X*3+90)/20+sin(X*7)/50+(noise(X,1)&1)*(noise(X/3,2)&3),0,min(8,1+(Y-30-sin(X*2)/14-sin(X*3+90)/20-sin(X*7)/50)/5))
; The water: streaks that get longer as they get nearer.
WaterTiles paint 256,96,pick(Y=0,5,pick(noise((X+Y*9)/(4+Y/6),Y)<20+Y/3,2-(noise(X/8,Y)>170)-(noise(X/8,Y)>235),pick(noise((X+Y*5)/(6+Y/4),Y+200)<60,6-(Y>50),1)))

        section fix
        font

        section ram,bss
HillsAt ds.w    1
WaterX  ds.w    1
UnderAt ds.w    1
Waves   ds.w    STEPS+4
Lanterns ds.b   L_SIZEOF*MANY
MineEnd
        section code
