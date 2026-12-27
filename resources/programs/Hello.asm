; Hello: a ring of big gold letters that come and go by shrinking, in front of the
; sun going down behind a city; and the sky's colour changes on its way down.

        title   "Hello","MacNeo",2026
NUMBER  equ     $9001

        include "lib/start.i"
        include "lib/sound.i"
        include "lib/coins.i"

RING    equ     100             ; how far across the letters go
STARS   equ     40

Main    lea     Hills,a0
        move.w  #128,d0
        jsr     Strip
        move.w  d0,HillsAt
        lea     City,a0
        move.w  #160,d0
        jsr     Strip
        move.w  d0,CityAt
        move.w  Used,Still

        ; The sky: up to the horizon, and what's under the city.
        lea     Sky,a0
        lea     Raster,a1
        moveq   #STEPS,d0
.sky    move.w  (a0)+,(a1)+
        dbf     d0,.sky
        lea     Words,a0
        moveq   #11,d0
        moveq   #3,d1
        moveq   #1,d2
        jsr     Say
        lea     More,a0
        moveq   #6,d0
        moveq   #26,d1
        moveq   #0,d2
        jsr     Say
        moveq   #QUIET+1,d0
        jsr     Tell

Loop    move.w  Still,d0
        jsr     Begin

        ; Stars, which twinkle by themselves: every four tiles, or eight.
        lea     Places,a4
        moveq   #STARS-1,d6
.star   movem.w (a4)+,d0-d1
        lea     Star,a0
        btst    #0,d6
        beq     .one
        lea     Star2,a0
.one    move.w  #255,d2
        move.w  d6,-(sp)
        jsr     Draw
        move.w  (sp)+,d6
        dbf     d6,.star

        ; The sun, which breathes.
        move.w  Frame,d0
        jsr     Sin
        asr.w   #5,d0
        addi.w  #246,d0
        move.w  d0,d2
        lea     Sun,a0
        move.w  #160,d0
        move.w  #124,d1
        jsr     Draw

        ; Where each letter is: how far round, how near, and which.
        lea     Ring,a4
        moveq   #0,d6
.letter move.w  Frame,d7
        add.w   d7,d7
        move.w  d6,d0
        mulu    #51,d0
        sub.w   d7,d0
        lsr.w   #1,d7
        move.w  d0,d5
        jsr     Cos
        move.w  d0,(a4)+                ; near
        move.w  d5,d0
        jsr     Sin
        muls    #RING,d0
        asr.l   #8,d0
        addi.w  #160,d0
        move.w  d0,(a4)+                ; across
        move.w  d5,d0
        add.w   d7,d0
        jsr     Sin
        asr.w   #4,d0
        addi.w  #100,d0
        move.w  d0,(a4)+                ; down
        move.w  d6,(a4)+
        addq.w  #1,d6
        cmpi.w  #5,d6
        bne     .letter

        ; The furthest first, as what's drawn later is in front.
        moveq   #4,d7
.nearer lea     Ring,a4
        move.w  #32767,d5
        moveq   #4,d6
.each   cmp.w   (a4),d5
        ble     .not
        move.w  (a4),d5
        movea.l a4,a5
.not    addq.l  #8,a4
        dbf     d6,.each
        move.w  #32767,(a5)
        movem.w 2(a5),d0-d1/d3
        move.w  d5,d2                   ; A quarter of its size to nearly all of it
        muls    #96,d2
        asr.l   #8,d2
        addi.w  #160,d2
        mulu    #10,d3
        lea     Letters,a0
        adda.w  d3,a0
        move.w  (a0)+,d4                ; darker, if it's at the back
        move.w  d7,-(sp)
        lea     Shape,a1
        move.l  (a0)+,(a1)
        move.l  (a0)+,4(a1)
        move.w  #$0200,6(a1)
        tst.w   d5
        bpl     .bright
        move.w  #$0300,6(a1)
.bright lea     Shape,a0
        jsr     Draw
        move.w  (sp)+,d7
        dbf     d7,.nearer

        jsr     Wait
        move.w  HillsAt,d0
        move.w  Frame,d1
        lsr.w   #2,d1
        neg.w   d1
        jsr     Slide
        move.w  CityAt,d0
        move.w  Frame,d1
        neg.w   d1
        jsr     Slide
        bra     Loop

Words   dc.b    "HELLO FROM MACNEO",0
More    dc.b    "SPRITES  RASTERS  FM  ADPCM",0
        even

; Columns, rows, tile, and palette (with $4 or $8 for tiles that change by themselves).
Hills   dc.w    16,4,HillTiles,$0500
City    dc.w    16,4,CityTiles,$0600
Sun     dc.w    8,8,SunTiles,$0400
Star    dc.w    1,1,StarTiles,$0704
Star2   dc.w    1,1,StarMore,$0708
Letters dc.w    0,4,4,TileH,0, 0,4,4,TileE,0, 0,4,4,TileL,0, 0,4,4,TileL,0, 0,4,4,TileO,0

Places
N       set     0
        rept    STARS
        dc.w    noise(N,1)*5/4,noise(N,2)/2+4
N       set     N+1
        endr

; The sky, from night to where the sun's gone down.
Sky
N       set     0
        rept    STEPS+1
R       set     min(255,14+N*N/7)
G       set     min(190,6+N*N/17)
B       set     max(30,44+N*3-max(0,N-22)*8)
        if      N<49
        rgb     (R<<16)|(G<<8)|B
        else
        rgb     $1C0B20                 ; (Behind the city.)
        endc
N       set     N+1
        endr

Colours rgb     0,$FFD766,$2A1400,0,0,0,0,0,0,0,0,0,0,0,0,0
        rgb     0,$FFFFFF,$402000,0,0,0,0,0,0,0,0,0,0,0,0,0
        rgb     0,$5A2E00,$FFF7D0,$FFF0A0,$FFE680,$FFDA5C,$FFCC40,$FFBC2C,$F6AA20,$EA9818,$DC8612,$CC740C,$BA6208,$A65206,$904404,$FFFFFF
        rgb     0,$241000,$C8B070,$B89A54,$AC8C44,$A07E36,$94702A,$886220,$7C5618,$704C12,$64420E,$58380A,$4C3008,$422806,$382204,$D0C090
        rgb     0,$FFF6B0,$FFEE98,$FFE480,$FFD96C,$FFCD5A,$FFC04C,$FFB242,$FFA33A,$FF9434,$FC8430,$F4742E,$EA642E,$DE5430,$D04432,$C03636
        rgb     0,$7A2C3A,$5C2036,$481A34,$3A1630,$30122C,$280F28,$220D24,$1C0B20,0,0,0,0,0,0,0
        rgb     0,$000004,$0A0610,$FFC844,$B87418,$33203A,0,0,0,0,0,0,0,0,0,0
        rgb     0,$FFFFFF,$A8B0E0,$5860A0,0,0,0,0,0,0,0,0,0,0,0,0
ColoursEnd

        section tiles
        ds.b    128*8                   ; Tile 0's nothing
; (Those that change by themselves have to start at a multiple of four, or eight.)
StarTiles paint 16,64,pick((abs(X-8)+abs((Y&15)-8))<=(3-abs((Y>>4)-2))&&(X=8||(Y&15)=8),1+abs(X-8)+abs((Y&15)-8),0)
        ds.b    128*4
StarMore paint  16,128,pick((abs(X-8)+abs((Y&15)-8))<=((Y>>4)=5)*-2&&(X=8||(Y&15)=8),1+abs(X-8)+abs((Y&15)-8),pick(X=8&&(Y&15)=8,3,0))
; A letter: how far inside it each dot is, and so an edge that catches the light, and gold.
letter  macro
        paint   64,64,pick((\1)<0,0,pick((\1)<4,pick(\2,1,2),3+Y*11/64))
        endm
TileH   letter  max(max(box(4,4,21,59),box(42,4,59,59)),box(4,23,59,40)),Y>55||(X>17&&X<22&&(Y<23||Y>40))||X>55||(Y>36&&Y<41&&X>21&&X<42)
TileE   letter  max(max(box(6,4,23,59),box(6,4,57,19)),max(box(6,24,50,39),box(6,44,57,59))),Y>55||X>53||(Y>15&&Y<20&&X>19)||(Y>35&&Y<40&&X>19)||(X>46&&Y>23&&Y<40)
TileL   letter  max(box(8,4,25,59),box(8,44,57,59)),Y>55||X>53||(X>21&&Y<44)
TileO   letter  min(disc(32,32,28),-disc(32,32,11)),(X+Y>64)=(disc(32,32,20)<0)
SunTiles paint  128,128,pick(disc(64,64,62)<0,0,pick(Y>70&&((Y-70)&15)<(Y-62)/9,0,1+Y*15/128))
HillTiles paint   256,64,pick(Y<26+sin(X*3)/18+sin(X*5+40)/26+sin(X*11+9)/64,0,min(8,1+(Y-26-sin(X*3)/18-sin(X*5+40)/26-sin(X*11+9)/64)/5))
; Blocks of flats: how tall each is depends on where it is; and some have a light on.
CityTiles paint 256,64,pick(Y<8+noise(X>>4,7)*40/256,0,pick((X&15)=0,5,pick((X&3)=2&&(Y&3)>1&&Y<36&&noise(X>>2,Y>>2)>150&&Y>11+noise(X>>4,7)*40/256,3+(noise(X>>2,Y>>2)&1),1-((X&15)>11))))

        section fix
        font

        section ram,bss
HillsAt ds.w    1
CityAt  ds.w    1
Still   ds.w    1
Ring    ds.w    20
Shape   ds.w    4
MineEnd
        section code
