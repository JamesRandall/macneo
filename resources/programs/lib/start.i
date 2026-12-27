; What every program here starts with: the cartridge's header, what the system
; ROM calls, a frame's interrupt, and tables of sprites that are copied to video
; memory in one go once the picture's been drawn.
;
; Before including it a program has a macro, NAME, of up to 16 letters; and NUMBER,
; what the machine knows it by. It then has:
;   Main        where it starts, for the attract mode and for playing
;   Colours     its palettes, to ColoursEnd
;   Raster      in memory: a colour for the backdrop every LINES lines, top to bottom
;   RIPPLE      if it's there, what else to do every LINES lines, with a0 just after that line's colour
; and if it's a game, GAME equ 1 before, and PlayerStart, DemoEnd, CoinIn, Settings,
; Saved and SAVEDSIZE.

DOG     equ     $300001         ; The watchdog, which wants to hear from us
SOUND   equ     $320000
VADDR   equ     $3C0000
VDATA   equ     $3C0002
VSTEP   equ     $3C0004
LSPC    equ     $3C0006
THIGH   equ     $3C0008
TLOW    equ     $3C000A
IRQACK  equ     $3C000C
PALETTE equ     $400000
BACKDROP equ    $401FFE

MODE    equ     $10FD80
ARCADE  equ     $10FD82
DIPS    equ     $10FD84
PAD1    equ     $10FD96         ; Held: up, down, left, right, A, B, C, D from the bottom
NEW1    equ     $10FD97         ; and just pressed
PAD2    equ     $10FD9C
NEW2    equ     $10FD9D
START   equ     $10FDAC         ; bit 0 the first player's, bit 2 the second's
NEWSTART equ    $10FDAD
REQUEST equ     $10FDAE
DOING   equ     $10FDAF
FLAG    equ     $10FDB4
STATE1  equ     $10FDB6
STATE2  equ     $10FDB7

UP      equ     0
DOWN    equ     1
LEFT    equ     2
RIGHT   equ     3
A_      equ     4
B_      equ     5

        ifnd    GAME
GAME    equ     0
        endc
        ifnd    LINES
LINES   equ     4
        endc
STEPS   equ     224/LINES

        org     0
        dc.l    $10F300,$C00402,$C00408,$C0040E,$C00414
        dcb.l   20,$C00426
        dc.l    Blank,Timer
        dcb.l   37,$C00426

        org     $100
        dc.b    "NEO-GEO",0
        dc.w    NUMBER
        dc.l    0               ; (The assembler puts in how big it is.)
        if      GAME
        dc.l    Saved
        dc.w    SAVEDSIZE
        dc.b    0,0             ; The system's picture first
        dc.l    Settings,Settings,Settings
        else
        dc.l    0
        dc.w    0
        dc.b    0,0
        dc.l    0,0,0
        endc
        jmp     User
        if      GAME
        jmp     PlayerStart
        jmp     DemoEnd
        jmp     CoinIn
        else
        jmp     Nothing
        jmp     Nothing
        jmp     Nothing
        endc

        org     $200
Nothing rts

; The system wants something. The first time it's to set up what it'll save.
User    move.b  d0,DOG
        cmpi.b  #2,REQUEST
        bcc     .go
        if      GAME
        tst.b   REQUEST
        bne     .done
        jsr     FirstTime
        endc
.done   jmp     $C00444
.go     move    #$2700,sr
        lea     $10F300,sp
        lea     Mine,a0                 ; Our own memory
        move.w  #(MineEnd-Mine)/4-1,d0
        moveq   #0,d1
.clear  move.l  d1,(a0)+
        dbf     d0,.clear
        move.b  d0,DOG
        jsr     $C004C8                 ; No sprites, and nothing in front of them
        jsr     $C004C2
        lea     Colours,a0
        lea     PALETTE,a1
        move.w  #(ColoursEnd-Colours)/2-1,d0
.colour move.w  (a0)+,(a1)+
        dbf     d0,.colour
        move.w  #$8000,PALETTE
        lea     High,a0                 ; Every sprite in our tables is nowhere
        move.w  #383,d0
.none   clr.w   (a0)+
        dbf     d0,.none
        move.l  #Queue,Next
        move.l  #$12345678,Seed
        move.w  #$4000,LSPC
        move.w  #7,IRQACK
        move.b  d0,DOG
        move    #$2000,sr
        jmp     Main

; Once a frame, as the picture ends.
Blank   btst    #7,MODE
        bne     .ours
        jmp     $C00438
.ours   movem.l d0-d7/a0-a6,-(sp)
        ; The timer: first to a little before the top line, and from there every few.
        move.w  #$0430,LSPC
        move.w  #0,THIGH
        move.w  #384*40-90,TLOW
        move.w  #$0490,LSPC
        move.w  #384*LINES-1,TLOW
        move.l  #Raster+2,RasterAt
        move.w  Raster,BACKDROP
        move.w  #6,IRQACK
        move.b  d0,DOG
        addq.w  #1,Frame
        jsr     $C0044A
        jsr     $C004CE
        movem.l (sp)+,d0-d7/a0-a6
        rte

; Every few lines: the backdrop's next colour.
Timer   move.l  a0,-(sp)
        movea.l RasterAt,a0
        move.w  (a0)+,BACKDROP
        ifd     RIPPLE
        ; And what that has to do then, unless we've interrupted something that's using video memory.
        tst.b   Flushing
        bne     .busy
        jsr     RIPPLE
.busy
        endc
        move.w  #2,IRQACK
        cmpa.l  #Raster+STEPS*2+2,a0
        bhs     .last
        move.l  a0,RasterAt
.last   movea.l (sp)+,a0
        rte

; Waits for the picture to end, and then makes video memory match our tables.
Wait    move.w  Frame,d0
.same   cmp.w   Frame,d0
        beq     .same
Flush   st      Flushing
        lea     VDATA,a1
        lea     Queue,a0                ; Tiles that have changed
        move.w  #1,VSTEP
.list   cmpa.l  Next,a0
        bhs     .placed
        move.w  (a0)+,VADDR
        move.w  (a0)+,d0
.words  move.w  (a0)+,(a1)
        dbf     d0,.words
        bra     .list
.placed move.l  #Queue,Next
        move.w  Used,d7                 ; Only as many as there are, or were
        move.w  Before,d6
        move.w  d7,Before
        cmp.w   d7,d6
        bls     .most
        move.w  d6,d7
.most   subq.w  #1,d7
        bmi     .none
        lea     Size+2,a0
        move.w  #$8001,VADDR
        bsr     .copy
        lea     High+2,a0
        move.w  #$8201,VADDR
        bsr     .copy
        lea     Across+2,a0
        move.w  #$8401,VADDR
        bsr     .copy
.none   clr.b   Flushing
        rts
.copy   move.w  d7,d0
.each   move.w  (a0)+,(a1)
        dbf     d0,.each
        rts

; Starts the tables again, after the first d0 sprites, which stay as they are.
Begin   move.w  Used,d1
        move.w  d0,Used
        sub.w   d0,d1
        ble     .done
        lea     High+2,a0
        add.w   d0,d0
        adda.w  d0,a0
        subq.w  #1,d1
.none   clr.w   (a0)+
        dbf     d1,.none
.done   rts

; A picture of several columns, as big as it's wanted. Its middle's at d0 across and d1 down, d2 is how
; big: 256 is full size. a0 has columns, rows, the first tile, and the palette (with how it's flipped). Uses d3 to d7 and a1 to a3.
Draw    tst.w   d2
        ble     .out
        move.w  (a0)+,d3                ; columns
        move.w  (a0)+,d4                ; rows
        move.w  Used,d5
        add.w   d3,d5
        cmpi.w  #380,d5
        bhi     .out
        ; How wide and how tall it'll be.
        move.w  d3,d6
        mulu    d2,d6
        lsr.l   #4,d6                   ; in dots
        cmp.w   d3,d6                   ; (There's always one for each column.)
        blo     .out
        move.w  d4,d7
        mulu    d2,d7
        lsr.l   #4,d7
        move.w  d6,d5
        lsr.w   #1,d5
        sub.w   d5,d0
        cmpi.w  #320,d0
        bge     .out
        move.w  d0,d5
        add.w   d6,d5
        ble     .out
        move.w  d7,d5
        lsr.w   #1,d5
        sub.w   d5,d1
        cmpi.w  #224,d1
        bge     .out
        move.w  d1,d5
        add.w   d7,d5
        ble     .out
        ; Down: where, and how many tiles' height shows.
        move.w  #496,d5
        sub.w   d1,d5
        andi.w  #$1FF,d5
        lsl.w   #7,d5
        addi.w  #15,d7
        lsr.w   #4,d7
        or.w    d7,d5                   ; d5 for SCB3
        subq.w  #1,d2
        cmpi.w  #255,d2
        bls     .small
        move.w  #255,d2
.small  move.w  Used,d7
        addq.w  #1,d7                   ; d7 which sprite
        add.w   d3,Used
        lea     Size,a1
        lea     (a1,d7.w),a1
        lea     (a1,d7.w),a1
        move.w  d5,High-Size(a1)
        andi.w  #$1FF,d0
        lsl.w   #7,d0
        move.w  d0,Across-Size(a1)
        ; Its columns, each as wide as brings it nearest to where it should have got to.
        movea.l Next,a2
        move.w  d3,d1
        subq.w  #1,d1                   ; d1 columns to go
        ext.l   d6
        lsl.l   #8,d6
        divu    d3,d6                   ; d6 a column's width, in 256ths
        moveq   #0,d5                   ; d5 how far it's got
        moveq   #0,d0
        move.w  d1,d3
.column move.w  d5,d0
        lsr.w   #8,d0
        add.w   d6,d5
        bcs     .round
        move.w  d5,-(sp)
        lsr.w   #8,d5
        sub.w   d0,d5
        subq.w  #1,d5
        move.w  d5,d0
        move.w  (sp)+,d5
        bra     .wide
.round  move.w  d5,-(sp)                ; (Past 256 dots.)
        lsr.w   #8,d5
        addi.w  #256,d5
        sub.w   d0,d5
        subq.w  #1,d5
        move.w  d5,d0
        move.w  (sp)+,d5
.wide   andi.w  #15,d0
        lsl.w   #8,d0
        or.w    d2,d0
        move.w  d0,(a1)+
        cmp.w   d1,d3
        beq     .first
        move.w  #$40,High-Size-2(a1)    ; Stuck to the last
.first  dbf     d1,.column
        ; And their tiles.
        move.w  (a0)+,d0                ; the first
        move.w  (a0)+,d1                ; the palette
        lsl.w   #6,d7
        move.w  d4,d5
        add.w   d5,d5
        subq.w  #1,d5
        btst    #0,d1
        beq     .tiles
        move.w  d3,d6                   ; Flipped, the last column's first
        mulu    d4,d6
        add.w   d6,d0
.tiles  move.w  d7,(a2)+
        move.w  d5,(a2)+
        move.w  d4,d6
        subq.w  #1,d6
.down   move.w  d0,(a2)+
        move.w  d1,(a2)+
        addq.w  #1,d0
        dbf     d6,.down
        addi.w  #64,d7
        btst    #0,d1
        beq     .next
        sub.w   d4,d0
        sub.w   d4,d0
.next   dbf     d3,.tiles
        move.l  a2,Next
.out    rts

; A strip right across, for things that go past: 32 sprites stuck together, which is as far as places go before
; they start again. a0 is as for Draw, for 16 columns; the top's at d0. Which is the first is in d0 afterwards.
; Then only its place needs to change: see Slide. (Do these first, and give Begin how many sprites they've used.)
Strip   move.w  (a0)+,d1                ; (16)
        move.w  (a0)+,d4                ; rows
        move.w  (a0)+,d2                ; the first tile
        move.w  (a0)+,d1                ; the palette
        move.w  #496,d5
        sub.w   d0,d5
        andi.w  #$1FF,d5
        lsl.w   #7,d5
        or.w    d4,d5
        move.w  Used,d7
        addi.w  #32,Used
        addq.w  #1,d7
        move.w  d7,-(sp)
        lea     Size,a1
        adda.w  d7,a1
        adda.w  d7,a1
        movea.l Next,a2
        lsl.w   #6,d7
        moveq   #31,d3
.column move.w  #$0FFF,(a1)+
        move.w  d5,High-Size-2(a1)
        move.w  #$40,d5
        move.w  d7,(a2)+
        addi.w  #64,d7
        move.w  d4,d6
        add.w   d6,d6
        subq.w  #1,d6
        move.w  d6,(a2)+
        move.w  d4,d6
        subq.w  #1,d6
.down   move.w  d2,(a2)+
        move.w  d1,(a2)+
        addq.w  #1,d2
        dbf     d6,.down
        cmpi.w  #16,d3
        bne     .next
        move.w  d4,d6                   ; Halfway: the picture again
        lsl.w   #4,d6
        sub.w   d6,d2
.next   dbf     d3,.column
        move.l  a2,Next
        move.w  (sp)+,d0
        rts
; Moves the strip whose first sprite's d0 to d1.
Slide   add.w   d0,d0
        lea     Across,a0
        andi.w  #$1FF,d1
        lsl.w   #7,d1
        move.w  d1,(a0,d0.w)
        rts

; Words: a0, at column d0 and row d1 (0 to 27), in palette d2 (0 to 15).
Say     lsl.w   #5,d0
        add.w   d1,d0
        addi.w  #$7002,d0
        ror.w   #4,d2
        move.w  #$20,VSTEP
        move.w  d0,VADDR
.each   moveq   #0,d1
        move.b  (a0)+,d1
        beq     .done
        or.w    d2,d1
        move.w  d1,VDATA
        bra     .each
.done   rts
; A number: d3, in binary-coded decimal, with d4 digits. Otherwise as Say.
Number  lsl.w   #5,d0
        add.w   d1,d0
        addi.w  #$7002,d0
        ror.w   #4,d2
        ori.w   #$30,d2
        move.w  #$20,VSTEP
        move.w  d0,VADDR
        move.w  d4,d0
        lsl.w   #2,d0
        ror.l   d0,d3                   ; The first digit to the top
        subq.w  #1,d4
.each   rol.l   #4,d3
        move.w  d3,d1
        andi.w  #15,d1
        or.w    d2,d1
        move.w  d1,VDATA
        dbf     d4,.each
        rts

; d0: something up to 65535 that can't be guessed.
Random  move.l  Seed,d0
        move.l  d0,d1
        lsl.l   #5,d1
        add.l   d1,d0
        addi.l  #$3619636B,d0
        move.l  d0,Seed
        swap    d0
        eor.w   d1,d0
        andi.l  #$FFFF,d0
        rts

; d0: the sine of d0, whose turn's 256: -256 to 256.
Cos     addi.w  #64,d0
Sin     andi.w  #255,d0
        add.w   d0,d0
        lea     Sines,a0
        move.w  (a0,d0.w),d0
        rts
Sines   sine    256,256

        section ram,bss
Mine
Frame   ds.w    1
RasterAt ds.l   1
Raster  ds.w    STEPS+2
Flushing ds.w   1
Used    ds.w    1               ; Sprites there are
Before  ds.w    1
Next    ds.l    1
Seed    ds.l    1
Size    ds.w    384
High    ds.w    384
Across  ds.w    384
Queue   ds.w    4000
        section code
