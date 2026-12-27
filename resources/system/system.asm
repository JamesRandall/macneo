; MacNeo's own system ROM, for the machine at home and the one in the arcade.
; It's written from the public descriptions of what the machine's own does for
; games, and has none of it in it.
;
; MacNeo sets the two bytes at $C00400: which machine it's in, and which country.

WORK    equ     $100000
STACK   equ     $10F300

; What games look at, or set.
MODE    equ     $10FD80         ; Bit 7: the game has the frame's interrupt
SYSRET  equ     $10FD81
ARCADE  equ     $10FD82
COUNTRY equ     $10FD83
DIPS    equ     $10FD84         ; 16 bytes
PAD1    equ     $10FD94         ; Sort, before, now, just pressed, repeating, timer
PAD2    equ     $10FD9A
PAD3    equ     $10FDA0
STATNOW equ     $10FDAC         ; Start and Select, as bits
STATNEW equ     $10FDAD
REQUEST equ     $10FDAE
DOING   equ     $10FDAF         ; 0 starting, 1 showing off, 2 playing
NEED    equ     $10FDB0         ; Credits, for each player
STARTS  equ     $10FDB4
PLAYERS equ     $10FDB6
MSGEND  equ     $10FDBE
MSGBUSY equ     $10FDC2
CARDDO  equ     $10FDC4
CARDSAY equ     $10FDC6
CARDAT  equ     $10FDC8
CARDLEN equ     $10FDCC
CARDNGH equ     $10FDCE
CARDSUB equ     $10FDD0
YEAR    equ     $10FDD2         ; Then month, day, day of the week, hour, minute, second
WAITING equ     $10FDDA         ; Seconds until a game starts by itself, and frames of one
WAITSUB equ     $10FDDB
FRAMES  equ     $10FE88
RAWNOW  equ     $10FEDC
RAWNEW  equ     $10FEDD
INT1OFF equ     $10FEE3
INT1N   equ     $10FEE4
MESSAGE equ     $10FF00

; Its own.
COINWAS equ     $10FC00
TICKING equ     $10FC01         ; A game's going to start by itself
CHIPS   equ     $10FC02         ; The cartridge's tiles and sounds are in
SHOWN   equ     $10FC04         ; Frames of the picture at the start
WHAT    equ     $10FC08         ; What went wrong, and where
WHERE   equ     $10FC0C
FATS    equ     $10FC20

; The memory with a battery.
MARK    equ     $D00010
CREDIT1 equ     $D00034
RATES   equ     $D0003A         ; Coins, and the credits they make, for each slot
FREE    equ     $D00042
LIMIT   equ     $D00044
SLOT    equ     $D00124
SLOTDIP equ     $D00220
SLOTNAM equ     $D002A0
SLOTRAM equ     $D00320

DOG     equ     $300001
REPLY   equ     $320000
VADDR   equ     $3C0000
VDATA   equ     $3C0002
VSTEP   equ     $3C0004
LSPC    equ     $3C0006
IRQACK  equ     $3C000C

        org     $C00000

        dc.l    STACK,$C00402
        dc.l    CrashBus,CrashAddress,CrashIllegal,CrashOther,CrashOther,CrashOther,CrashOther,CrashOther,CrashOther,CrashOther
        dcb.l   12,CrashOther
        dc.l    Nothing,Frame,Timer,Nothing
        dcb.l   4,Nothing

        org     $C00400
        dc.b    0,1

; Where games' own vectors go, and then the calls. Each is six bytes from the last.
        jmp     Reset
        jmp     CrashBus
        jmp     CrashAddress
        jmp     CrashIllegal
        jmp     CrashOther
        jmp     CrashOther
        jmp     CrashOther
        jmp     Nothing
        jmp     Nothing
        jmp     Frame                   ; $438 SYSTEM_INT1
        jmp     Timer                   ; $43E SYSTEM_INT2
        jmp     Return                  ; $444 SYSTEM_RETURN
        jmp     Input                   ; $44A SYSTEM_IO
        jmp     CreditCheck             ; $450
        jmp     CreditDown              ; $456
        jmp     ReadCalendar            ; $45C
        jmp     SetCalendar             ; $462
        jmp     Card                    ; $468
        jmp     CardError               ; $46E
        jmp     HowToPlay               ; $474
        rept    12
        jmp     Quiet
        endr
        jmp     FixClear                ; $4C2
        jmp     SpritesOff              ; $4C8
        jmp     Messages                ; $4CE
        jmp     Controllers             ; $4D4

Quiet   rts
Nothing rte

; ---------------------------------------------------------------------------
; Switching on

        org     $C00600
Reset   move    #$2700,sr
        move.b  d0,DOG
        move.w  #7,IRQACK
        move.w  #$4000,LSPC
        lea     STACK,sp
        move.b  d0,$3A0003              ; The system's vectors
        move.b  d0,$3A000B              ; and tiles, and sounds
        move.b  d0,$3A0001
        move.b  d0,$3A001F
        move.b  d0,$3A000D
        lea     WORK,a0                 ; Memory
        moveq   #0,d0
        move.w  #$FFFF/16,d1
.clear  move.l  d0,(a0)+
        move.l  d0,(a0)+
        move.l  d0,(a0)+
        move.l  d0,(a0)+
        dbf     d1,.clear
        move.b  d0,DOG
        move.b  $C00400,ARCADE
        move.b  $C00401,COUNTRY
        move.l  #MESSAGE,MSGEND
        move.b  #$FF,COINWAS
        bsr     Battery
        bsr     Controllers
        tst.b   ARCADE
        beq     .home
        bsr     ReadCalendar
.home   bsr     SpritesOff
        bsr     FixClear
        bsr     Colours
        cmpi.l  #'NEO-',$100
        bne     Empty
        cmpi.w  #'GE',$104
        bne     Empty
        cmpi.b  #'O',$106
        bne     Empty
        tst.b   $114                    ; A game can do without this, or do its own
        bne     .plain
        bsr     Welcome
.plain  bsr     Swap
        bsr     Settings
        ; An arcade machine remembers a game's scores, if it's had it in before.
        tst.b   ARCADE
        beq     .new
        move.w  $108,d0
        cmp.w   SLOT,d0
        bne     .remember
        bsr     LoadGame
        moveq   #2,d0
        bra     User
.remember
        bsr     Unlock
        move.w  d0,SLOT
        clr.w   SLOT+2
        bsr     Lock
.new    moveq   #0,d0
        bra     User

; The memory with a battery, if this is the first it's been used.
Battery tst.b   ARCADE
        beq     .done
        lea     MARK,a0
        lea     .mark(pc),a1
        moveq   #3,d0
.look   cmpm.l  (a0)+,(a1)+
        bne     .fresh
        dbf     d0,.look
.done   rts
.fresh  bsr     Unlock
        lea     $D00000,a0
        moveq   #0,d0
        move.w  #$FFFF/8,d1
.wipe   move.l  d0,(a0)+
        move.l  d0,(a0)+
        dbf     d1,.wipe
        move.b  d0,DOG
        lea     MARK,a0
        lea     .mark(pc),a1
        moveq   #3,d0
.copy   move.l  (a1)+,(a0)+
        dbf     d0,.copy
        lea     RATES,a0
        lea     .rates(pc),a1
        moveq   #12,d0
.rate   move.b  (a1)+,(a0)+
        dbf     d0,.rate
        lea     SLOT,a0
        moveq   #7,d0
.slot   move.l  #$0000FFFF,(a0)+
        dbf     d0,.slot
        bra     Lock
.mark   dc.b    "BACKUP RAM OK !",$80
.rates  dc.b    1,1,1,2,1,1,1,3,0,0,$30,$3B,0
        even
Unlock  move.b  d0,$3A001D
        rts
Lock    move.b  d0,$3A000D
        rts

; The cartridge's tiles and sounds for the system's. The Z80 has to be somewhere
; safe while its program's taken away, and says when it is.
Swap    move.b  #1,REPLY
        move.w  #$4000,d1
.wait   move.b  d0,DOG
        cmpi.b  #1,REPLY
        beq     .safe
        dbf     d1,.wait
.safe   move.b  d0,$3A001B
        move.b  d0,$3A0013
        move.b  #3,REPLY
        st      CHIPS
        rts

; ---------------------------------------------------------------------------
; Running a game

; What it's to do is in d0: 0 set itself up, 1 its own picture, 2 show off, 3 ask for players.
User    move    #$2700,sr
        lea     STACK,sp
        lea     STACK,a5
        move.b  d0,DOG
        move.w  #7,IRQACK
        move.w  #$4000,LSPC
        move.b  d0,REQUEST
        cmpi.b  #2,d0
        shs     d1
        neg.b   d1
        move.b  d1,DOING
        clr.l   PLAYERS
        clr.b   STARTS
        clr.b   SYSRET
        move.l  #MESSAGE,MSGEND
        clr.b   MSGBUSY
        movem.l d0/a5,-(sp)
        bsr     SpritesOff
        bsr     FixClear
        movem.l (sp)+,d0/a5
        move.b  d0,$3A0013
        pea     Return(pc)
        move.w  #$2700,d1
        clr.b   MODE
        tst.b   d0
        beq     .quiet
        move.w  #$2000,d1
        move.b  #$80,MODE
.quiet  move    d1,sr
        jmp     $122

; It's finished: what's next?
Return  move    #$2700,sr
        lea     STACK,sp
        move.b  d0,DOG
        clr.b   MODE
        move.b  REQUEST,d1
        bne     .not0
        tst.b   ARCADE
        beq     .home
        bsr     SaveGame
        moveq   #2,d0
        bra     User
.home   moveq   #2,d0
        cmpi.b  #1,$114
        bne     User
        moveq   #1,d0
        bra     User
.not0   moveq   #2,d0
        tst.b   ARCADE
        beq     User
        subq.b  #1,d1
        beq     User
        bsr     SaveGame
        moveq   #2,d0
        clr.b   TICKING
        bsr     Free
        bne     User
        tst.w   CREDIT1
        beq     User
        ; Somebody's still got credits.
        bsr     Countdown
        moveq   #3,d0
        bra     User

; Its settings, for it to look at: what they are to begin with, or have been set to.
Settings
        bsr     Normal
        tst.b   ARCADE
        beq     .done
        move.w  $108,d0
        cmp.w   SLOT,d0
        beq     .kept
        bsr     Unlock
        lea     DIPS,a0
        lea     SLOTDIP,a1
        bsr     .sixteen
        bra     Lock
.kept   lea     SLOTDIP,a0
        lea     DIPS,a1
.sixteen
        moveq   #15,d0
.copy   move.b  (a0)+,(a1)+
        dbf     d0,.copy
.done   rts

Normal  lea     DIPS,a1
        clr.l   (a1)
        clr.l   4(a1)
        clr.l   8(a1)
        clr.l   12(a1)
        moveq   #0,d0
        move.b  COUNTRY,d0
        lsl.w   #2,d0
        lea     $116,a0
        move.l  (a0,d0.w),d0
        beq     .none
        btst    #0,d0
        bne     .none
        movea.l d0,a0
        tst.b   ARCADE
        beq     .title
        bsr     Unlock
        move.w  $108,d1                 ; (Its name's kept too.)
        cmp.w   SLOT,d1
        beq     .named
        move.l  (a0),SLOTNAM
        move.l  4(a0),SLOTNAM+4
        move.l  8(a0),SLOTNAM+8
        move.l  12(a0),SLOTNAM+12
.named  bsr     Lock
.title  lea     16(a0),a0
        moveq   #5,d0
.times  move.b  (a0)+,(a1)+
        dbf     d0,.times
        moveq   #9,d0
.choice move.b  (a0)+,d1
        lsr.b   #4,d1
        move.b  d1,(a1)+
        dbf     d0,.choice
.none   rts

; A game's scores, to and from the memory with a battery.
SaveGame
        lea     SLOTRAM,a1
        movea.l $10E,a0
        bsr     Unlock
        bsr     CopyGame
        bra     Lock
LoadGame
        lea     SLOTRAM,a0
        movea.l $10E,a1
CopyGame
        move.w  $112,d0
        beq     .done
        cmpi.w  #$1000,d0
        bhi     .done
        subq.w  #1,d0
.copy   move.b  (a0)+,(a1)+
        dbf     d0,.copy
        move.b  d0,DOG
.done   rts

; ---------------------------------------------------------------------------
; Every frame

Frame   movem.l d0-d7/a0-a6,-(sp)
        move.w  #4,IRQACK
        move.b  d0,DOG
        tst.b   INT1OFF
        bne     .less
        bsr     Messages
        bsr     Input
.less   addq.b  #1,INT1N
        movem.l (sp)+,d0-d7/a0-a6
        rte

Timer   move.w  #2,IRQACK
        move.w  #$4000,LSPC
        move.b  d0,DOG
        rte

; The sticks, buttons and coins. (It uses any register it likes.)
Input   move.b  d0,DOG
        addq.l  #1,FRAMES
        lea     PAD1,a0
        move.b  $300000,d0
        bsr     Stick
        lea     PAD2,a0
        move.b  $340000,d0
        bsr     Stick
        move.b  $380000,d0
        not.b   d0
        andi.b  #15,d0
        move.b  RAWNOW,d1
        not.b   d1
        and.b   d0,d1
        move.b  d0,RAWNOW
        move.b  d1,RAWNEW
        tst.b   ARCADE
        beq     .all
        andi.b  #5,d0                   ; There's no Select in an arcade
        andi.b  #5,d1
.all    move.b  d0,STATNOW
        move.b  d1,STATNEW
        tst.b   ARCADE
        beq     .done
        tst.b   CHIPS
        beq     .done
        bsr     Coins
        bsr     Numbers
        bra     Starting
.done   rts

; The credits, on the cabinet's two pairs of digits: each takes them as its bit falls.
Numbers move.w  CREDIT1,d0
        not.w   d0
        move.b  d0,d1
        lsr.w   #8,d0
        move.b  #$FF,$380031
        move.b  d0,$380041
        move.b  #$EF,$380031
        move.b  #$FF,$380031
        move.b  d1,$380041
        move.b  #$DF,$380031
        move.b  #$FF,$380031
        rts

Stick   not.b   d0
        move.b  2(a0),d1
        move.b  d1,1(a0)
        move.b  d0,2(a0)
        move.b  d1,d2
        not.b   d2
        and.b   d0,d2
        move.b  d2,3(a0)
        tst.b   d0
        beq     .new
        cmp.b   d0,d1
        bne     .new
        subq.b  #1,5(a0)                ; Held, it's as if it's pressed again and again
        bne     .not
        move.b  #8,5(a0)
        move.b  d0,4(a0)
        rts
.not    clr.b   4(a0)
        rts
.new    move.b  d2,4(a0)
        move.b  #16,5(a0)
        rts

; Whether nothing's to be paid: not zero.
Free    move.b  DOG,d1                  ; A switch inside the machine
        not.b   d1
        andi.b  #$40,d1
        rts

Coins   move.b  REPLY+1,d0
        not.b   d0
        andi.b  #7,d0
        move.b  COINWAS,d7
        not.b   d7
        and.b   d0,d7
        move.b  d0,COINWAS
        beq     .none
        tst.b   d7
        bne     .some
.none   rts
.some   bsr     Unlock
        lea     CREDIT1,a0
        lea     RATES,a1
        btst    #0,d7
        beq     .second
        bsr     .coin
.second btst    #1,d7
        beq     .button
        addq.l  #2,a1
        cmpi.b  #1,COUNTRY              ; Only in America does each player pay their own way
        bne     .pool
        addq.l  #1,a0
        lea     RATES,a1
.pool   bsr     .coin
.button btst    #2,d7
        beq     .paid
        lea     CREDIT1,a0
        moveq   #1,d0
        bsr     .credit
.paid   bsr     Lock
        jsr     $134                    ; The game makes the noise
        cmpi.b  #2,DOING
        beq     .none
        bsr     Countdown
        cmpi.b  #3,REQUEST
        beq     .none
        jsr     $12E                    ; It's shown off enough
        moveq   #3,d0
        bra     User
.coin   move.b  $D00024-CREDIT1(a0),d0  ; It may take a few
        addq.b  #1,d0
        cmp.b   (a1),d0
        bhs     .enough
        move.b  d0,$D00024-CREDIT1(a0)
        rts
.enough clr.b   $D00024-CREDIT1(a0)
        move.b  1(a1),d0
.credit move.b  (a0),d1
        andi    #$EF,ccr
        abcd    d0,d1
        bcc     .fits
        move.b  #$99,d1
.fits   move.b  d1,(a0)
        rts

; With credits and nobody pressing Start, it starts by itself after a while.
Countdown
        move.b  LIMIT,WAITING
        move.b  #60,WAITSUB
        tst.b   $D00043
        seq     TICKING
        rts

Starting
        move.b  DOING,d7
        beq     .none
        moveq   #0,d6                   ; Who wants to
        move.b  RAWNEW,d0
        btst    #0,d0
        beq     .two
        bset    #0,d6
.two    btst    #2,d0
        beq     .asked
        bset    #1,d6
.asked  cmpi.b  #1,d7
        bne     .playing
        btst    #1,d6                   ; The second player's button is for both of them
        beq     .clock
        moveq   #3,d6
.clock  tst.b   TICKING
        beq     .who
        cmpi.b  #3,REQUEST
        bne     .who
        subq.b  #1,WAITSUB
        bne     .who
        move.b  #60,WAITSUB
        move.b  WAITING,d0
        moveq   #1,d1
        andi    #$EF,ccr
        sbcd    d1,d0
        move.b  d0,WAITING
        bne     .who
        clr.b   TICKING
        bset    #0,d6
        bra     .who
.playing
        cmpi.b  #1,PLAYERS              ; Not if they already are
        bne     .other
        bclr    #0,d6
.other  cmpi.b  #1,PLAYERS+1
        bne     .who
        bclr    #1,d6
.who    tst.b   d6
        beq     .none
        clr.l   NEED
        btst    #0,d6
        sne     NEED
        neg.b   NEED
        btst    #1,d6
        sne     NEED+1
        neg.b   NEED+1
        bsr     CreditCheck
        cmpi.b  #3,d6                   ; Both, or not at all: and then one, if there's enough for that
        bne     .one
        tst.b   NEED
        beq     .none
        tst.b   NEED+1
        bne     .one
        cmpi.b  #1,d7
        beq     .none
.one    moveq   #0,d6
        tst.b   NEED
        beq     .no1
        bset    #0,d6
.no1    tst.b   NEED+1
        beq     .no2
        bset    #1,d6
.no2    move.b  d6,STARTS
        beq     .none
        jsr     $128                    ; The game says who it's let in, by leaving them there
        move.b  STARTS,d6
        beq     .none
        btst    #0,d6
        bne     .in1
        clr.b   NEED
.in1    btst    #1,d6
        bne     .in2
        clr.b   NEED+1
.in2    clr.b   TICKING
        clr.b   WAITING
        bra     CreditDown
.none   rts

; Whether there are the credits that NEED says: for a player without, it's made nothing.
CreditCheck
        movem.l d0-d3/a0,-(sp)
        tst.b   ARCADE
        beq     .done
        bsr     Free
        bne     .done
        lea     CREDIT1,a0
        move.b  (a0),d0
        move.b  NEED,d1
        andi    #$EF,ccr
        sbcd    d1,d0
        bcc     .first
        clr.b   NEED
        move.b  (a0),d0
.first  cmpi.b  #1,COUNTRY
        bne     .pool
        move.b  1(a0),d0
.pool   move.b  NEED+1,d1
        andi    #$EF,ccr
        sbcd    d1,d0
        bcc     .done
        clr.b   NEED+1
.done   movem.l (sp)+,d0-d3/a0
        rts
; Takes them.
CreditDown
        movem.l d0-d3/a0,-(sp)
        tst.b   ARCADE
        beq     .done
        bsr     Free
        bne     .done
        bsr     Unlock
        lea     CREDIT1,a0
        move.b  NEED,d1
        bsr     .take
        cmpi.b  #1,COUNTRY
        bne     .pool
        addq.l  #1,a0
.pool   move.b  NEED+1,d1
        bsr     .take
        bsr     Lock
.done   movem.l (sp)+,d0-d3/a0
        rts
.take   move.b  (a0),d0
        andi    #$EF,ccr
        sbcd    d1,d0
        bcc     .left
        moveq   #0,d0
.left   move.b  d0,(a0)
        rts

; What's plugged in: at home they're all sticks.
Controllers
        moveq   #0,d0
        tst.b   ARCADE
        bne     .set
        moveq   #1,d0
.set    move.b  d0,PAD1
        move.b  d0,PAD2
        clr.b   PAD3
        clr.b   PAD3+6
        rts

; ---------------------------------------------------------------------------
; The picture

; Nothing but spaces: black ones down each side.
FixClear
        movem.l d0-d1,-(sp)
        move.w  #$7000,VADDR
        move.w  #1,VSTEP
        moveq   #$20,d0
        moveq   #31,d1
.left   move.w  d0,VDATA
        dbf     d1,.left
        move.w  #$FF,d0
        move.w  #38*32-1,d1
.middle move.w  d0,VDATA
        nop
        nop
        dbf     d1,.middle
        moveq   #$20,d0
        moveq   #31,d1
.right  move.w  d0,VDATA
        dbf     d1,.right
        movem.l (sp)+,d0-d1
        rts

; No sprites: none of them has any height, and they're off the side.
SpritesOff
        movem.l d0-d1,-(sp)
        move.w  #1,VSTEP
        move.w  #$8000,VADDR
        move.w  #$0FFF,d0
        bsr     .all
        move.w  #$8200,VADDR
        moveq   #0,d0
        bsr     .all
        move.w  #$8400,VADDR
        move.w  #$BE00,d0
        bsr     .all
        move.w  #0,VADDR
        moveq   #31,d1
.tiles  move.w  #$FF,VDATA
        nop
        move.w  #0,VDATA
        dbf     d1,.tiles
        movem.l (sp)+,d0-d1
        rts
.all    move.w  #380,d1
.each   move.w  d0,VDATA
        nop
        nop
        dbf     d1,.each
        rts

; Lists of things to put in the fix layer, that a game's left since the last frame.
Messages
        btst    #0,MSGBUSY
        bne     .busy
        movem.l d0-d7/a0-a4,-(sp)
        lea     MESSAGE,a3
.next   cmpa.l  MSGEND,a3
        bhs     .done
        move.l  (a3)+,d0
        beq     .here
        movea.l d0,a0
        bsr     .list
        bra     .next
.here   movea.l a3,a0
        bsr     .list
        movea.l a0,a3
        bra     .next
.done   move.l  #MESSAGE,MSGEND
        movem.l (sp)+,d0-d7/a0-a4
.busy   rts

; a0 is where in the list it's got to, a1 the data, a4 the stack as it was at the start.
; d7 is the address in video memory, d6 the format and d5 what goes with it.
.list   movea.l sp,a4
.loop   move.w  (a0)+,d0
        move.w  d0,d1
        andi.w  #$FF,d1
        lsr.w   #8,d0
        cmpi.w  #13,d1
        bhi     .end
        add.w   d1,d1
        move.w  .table(pc,d1.w),d1
        jsr     .table(pc,d1.w)
        bra     .loop
.table  dc.w    .end-.table,.format-.table,.step-.table,.place-.table,.data-.table,.add-.table,.write-.table,.direct-.table
        dc.w    .tall-.table,.kana-.table,.call-.table,.back-.table,.repeat-.table,.count-.table

.end    movea.l a4,sp                   ; Out of it all, however deep it was
        rts
.format move.w  d0,d6
        move.w  (a0)+,d5
        rts
.step   ext.w   d0
        move.w  d0,VSTEP
        rts
.place  move.w  (a0)+,d7
        move.w  d7,VADDR
        rts
.add    add.w   (a0)+,d7
        move.w  d7,VADDR
        rts
.data   movea.l (a0)+,a1
        bra     .write
.direct movea.l a0,a1
        bsr     .write
        move.l  a1,d0                   ; What's next is at an even address
        addq.l  #1,d0
        andi.w  #-2,d0
        movea.l d0,a0
        rts
.write  btst    #1,d6
        bne     .words
        move.w  d5,d1
        btst    #0,d6
        bne     .sized
.bytes  move.w  d5,d1
        move.b  (a1)+,d1
        cmp.b   d5,d1
        beq     .wrote
        move.w  d1,VDATA
        bra     .bytes
.sized  move.w  d5,d2
        andi.w  #$FF,d2
        bra     .sized2
.sized1 move.b  (a1)+,d1
        move.w  d1,VDATA
.sized2 dbf     d2,.sized1
.wrote  rts
.words  btst    #0,d6
        bne     .many
.word   move.w  (a1)+,d1
        cmp.w   d5,d1
        beq     .wrote
        move.w  d1,VDATA
        bra     .word
.many   move.w  d5,d2
        bra     .many2
.many1  move.w  (a1)+,VDATA
.many2  dbf     d2,.many1
        rts
; Letters two tiles tall: the top halves, and then the bottom ones from the next set.
.tall   lsl.w   #8,d0
        moveq   #1,d3
        move.w  #$20,VSTEP
        movea.l a0,a1
.half   movea.l a1,a0
        move.w  d7,VADDR
.char   move.w  d0,d1
        move.b  (a0)+,d1
        cmpi.b  #$FF,d1
        beq     .line
        move.w  d1,VDATA
        bra     .char
.line   addi.w  #$100,d0
        addq.w  #1,d7
        dbf     d3,.half
        subq.w  #2,d7
.even   move.l  a0,d1
        addq.l  #1,d1
        andi.w  #-2,d1
        movea.l d1,a0
        rts
; Japanese ones, which are in two rows of the first set.
.kana   lsl.w   #8,d0
        moveq   #0,d3
        move.w  #$20,VSTEP
        movea.l a0,a1
.khalf  movea.l a1,a0
        move.w  d7,VADDR
.kchar  moveq   #0,d1
        move.b  (a0)+,d1
        cmpi.b  #$FF,d1
        beq     .kline
        cmpi.b  #$20,d1
        blo     .low
        cmpi.b  #$60,d1
        blo     .plain
        cmpi.b  #$80,d1
        bhs     .plain
        addi.w  #$40,d1
        bra     .add80
.low    addi.w  #$80,d1
.add80  add.w   d3,d1
        move.w  d0,d2
        andi.w  #$F000,d2
        bra     .kput
.plain  move.w  d0,d2
        lsl.w   #2,d3
        add.w   d3,d2
        lsr.w   #2,d3
.kput   or.w    d2,d1
        move.w  d1,VDATA
        bra     .kchar
.kline  addi.w  #$40,d3
        addq.w  #1,d7
        cmpi.w  #$80,d3
        bne     .khalf
        subq.w  #2,d7
        bra     .even
; Another list, and back from it.
.call   movea.l (sp)+,a2
        movea.l (a0)+,a1
        move.l  a0,-(sp)
        movea.l a1,a0
        jmp     (a2)
.back   movea.l (sp)+,a2
        cmpa.l  a4,sp
        bhs     .top
        movea.l (sp)+,a0
        jmp     (a2)
.top    rts
.repeat move.w  (a0)+,d1
        bra     .rep2
.rep1   move.w  d1,VDATA
.rep2   dbf     d0,.rep1
        rts
.count  move.w  (a0)+,d1
        bra     .cnt2
.cnt1   move.w  d1,VDATA
        addq.b  #1,d1
.cnt2   dbf     d0,.cnt1
        rts

; A line of the fix layer from a0, in the letters at d1 on, at column d0's place.
Text    move.w  d0,VADDR
        move.w  #$20,VSTEP
.each   moveq   #0,d2
        move.b  (a0)+,d2
        beq     .done
        add.w   d1,d2
        move.w  d2,VDATA
        bra     .each
.done   rts

Colours lea     .list(pc),a0
        lea     $400000,a1
        moveq   #47,d0
.each   move.w  (a0)+,(a1)+
        dbf     d0,.each
        move.w  #$8000,$401FFE
        rts
ShineOf equ     *
.list   rgb     $000000,$FFF4C8,$FFD040,$E89010,$301800,0,0,0,0,0,0,0,0,0,0,0
        rgb     $000000,$FFF8D8,$FFF0B0,$FFE888,$FFDC60,$FFCC40,$FCB828,$F4A018,$E88810,$D87008,$C05800,$A04400,$803000,$602000,$301000,$181000
        rgb     $000000,$C0C0C8,$9898A0,$707078,$202024,0,0,0,0,0,0,0,0,0,0,0

; MacNeo's name, with a shine going down it.
Welcome bsr     Name
        lea     .here(pc),a0
        tst.b   ARCADE
        beq     .where
        lea     .there(pc),a0
.where  move.w  #$7000+14*32+20,d0
        move.w  #$2000,d1
        bsr     Text
        moveq   #0,d0
        move.b  COUNTRY,d0
        mulu    #8,d0
        lea     .lands(pc),a0
        adda.w  d0,a0
        move.w  #$7000+16*32+22,d0
        bsr     Text
        move.b  #2,REPLY                ; Its tune
        move.w  #150,d7
.frame  bsr     Wait
        bsr     Shine
        move.b  PAD1+3,d0
        or.b    STATNEW,d0
        bne     .done
        dbf     d7,.frame
.done   bsr     FixClear
        rts
.here   dc.b    " FOR THE HOME",0
.there  dc.b    "FOR THE ARCADE",0
.lands  dc.b    " JAPAN",0,0,"AMERICA",0," EUROPE",0
        even

Wait    move.b  FRAMES+3,d0
        move    #$2000,sr
.same   cmp.b   FRAMES+3,d0
        beq     .same
        move    #$2700,sr
        rts

Name    clr.w   SHOWN
        move.w  #1,VSTEP
        move.w  #$1100,d0
        moveq   #17,d1
        move.w  #$7000+11*32+13,d2
.across move.w  d2,VADDR
        moveq   #3,d3
.down   move.w  d0,VDATA
        addq.w  #1,d0
        dbf     d3,.down
        addi.w  #32,d2
        dbf     d1,.across
        rts

Shine   move.w  SHOWN,d1
        addq.w  #1,SHOWN
        lsr.w   #1,d1
        lea     $400022,a1
        lea     ShineOf+34(pc),a0
        moveq   #12,d2
.each   move.w  (a0)+,d3
        cmp.w   d1,d2
        bne     .put
        move.w  #$7FFF,d3
.put    move.w  d3,(a1)+
        dbf     d2,.each
        rts

; There's nothing in it.
Empty   bsr     Name
        lea     .text(pc),a0
        move.w  #$7000+13*32+21,d0
        move.w  #$2000,d1
        bsr     Text
.loop   bsr     Wait
        bsr     Shine
        bra     .loop
.text   dc.b    "NO CARTRIDGE IN",0
        even

; ---------------------------------------------------------------------------
; When it's gone wrong: what, and where

CrashBus
        move.l  #.bus,WHAT
        addq.l  #8,sp
        bra     Crash
.bus    dc.b    "BUS ERROR",0
        even
CrashAddress
        move.l  #.address,WHAT
        addq.l  #8,sp
        bra     Crash
.address
        dc.b    "ADDRESS ERROR",0
        even
CrashIllegal
        move.l  #.illegal,WHAT
        bra     Crash
.illegal
        dc.b    "ILLEGAL INSTRUCTION",0
        even
CrashOther
        move.l  #.other,WHAT
        bra     Crash
.other  dc.b    "UNEXPECTED EXCEPTION",0
        even
Crash   move    #$2700,sr
        move.l  2(sp),WHERE
        lea     STACK,sp
        move.b  d0,$3A000B
        bsr     SpritesOff
        bsr     FixClear
        bsr     Colours
        movea.l WHAT,a0
        move.w  #$7000+10*32+14,d0
        moveq   #0,d1
        bsr     Text
        lea     .at(pc),a0
        move.w  #$7000+10*32+16,d0
        move.w  #$2000,d1
        bsr     Text
        move.l  WHERE,d3
        moveq   #7,d4
.digit  rol.l   #4,d3
        move.w  d3,d2
        andi.w  #15,d2
        cmpi.w  #10,d2
        blo     .number
        addq.w  #7,d2
.number addi.w  #$2030,d2
        move.w  d2,VDATA
        dbf     d4,.digit
.stay   move.b  d0,DOG
        bra     .stay
.at     dc.b    "AT ",0
        even

HowToPlay
        rts
CardError
        rts

        include "calendar.i"
        include "card.i"

        org     $C03000
        ; A turn of a sine wave, for games that use the system's.
        sine    256,256

        section fix
        include "font.i"

        section sound
        include "sound.i"
