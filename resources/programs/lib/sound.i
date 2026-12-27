; Music and effects, played by the Z80 with everything the sound chip has: four FM
; voices, the SSG's three, drums on the first three ADPCM-A voices, and effects on the
; other three and ADPCM-B.
;
; A program has Songs, a table in the Z80's part of which there are, and includes this after it.
; Each song's four: how many frames a row is, its order, its patterns. A row's seven:
; the tune, its harmony, the bass, a chord's top; the twinkling, and what's under it; and drums, a bit
; each. Notes go up from 1, a low C; 0 leaves a voice as it is, and 255 lets go.

; The 68000's end: tells the Z80 d0.
Tell    move.b  d0,SOUND
        rts
QUIET   equ     $10             ; and then a song each, from $11
HIT     equ     $20             ; effects, from 0: see below
SHOT    equ     HIT+0
BLAST   equ     HIT+1
CHIME   equ     HIT+2
COINS   equ     HIT+3
WHOOSH  equ     HIT+4
GONG    equ     HIT+5

        section samples
Hits
Kick    tone    a,200,190,38,4,45
Snare   tone    a,170,260,150,72,55
Hat     tone    a,45,7000,6500,90,60
Shot    tone    a,180,2400,240,22,38
Blast   tone    a,900,160,28,75,42
Chime   tone    a,500,1568,1568,0,50
Coins   tone    a,380,988,1319,0,30
Whoosh  tone    a,420,240,900,85,25
Gong    tone    b,2600,110,104,3,38
HitsEnd

        section sound
        z80     0
        jp      reset
        org     $38
        jp      tick
        org     $66
        push    af
        in      a,(0)
        cp      1
        jr      z,safe
        cp      3
        jr      z,again
        push    hl
        ld      hl,(told)               ; Kept until there's time: up to 16
        ld      h,$FE
        ld      (hl),a
        inc     l
        ld      a,l
        and     15
        ld      (told),a
        pop     hl
        xor     a
        out     (0),a
        pop     af
        retn

; The ROM's about to be swapped for another: wait in memory.
safe:   di
        call    hush
        ld      hl,$C3FD                ; JP $FFFD, at $FFFD
        ld      ($FFFC),hl
        ld      hl,$FFFD
        ld      ($FFFE),hl
        ld      sp,$FFFC
        push    hl
        xor     a
        out     (0),a
        inc     a
        out     ($0C),a
        retn
again:  xor     a
        out     (0),a
        ld      sp,$FFFC
        ld      hl,0
        push    hl
        retn

reset:  di
        im      1
        ld      sp,$FDE0               ; (Below what it remembers)
        xor     a
        ld      hl,$F800
        ld      de,$F801
        ld      bc,$7F0
        ld      (hl),a
        ldir
        call    hush
        ld      ix,bells                ; Each FM voice's sound
        ld      a,1
        call    patch
        ld      ix,horns
        ld      a,2
        call    patch
        ld      ix,deep
        ld      a,5
        call    patch
        ld      ix,strings
        ld      a,6
        call    patch
        ld      de,$013F                ; How loud ADPCM-A is altogether
        call    putHigh
        ld      de,$26BE                ; A timer, about 59 times a second
        call    putLow
        ld      de,$273A
        call    putLow
        xor     a
        out     (0),a
        out     (8),a                   ; It can be told things now
        ei

listen: ld      a,(heard)
        ld      l,a
        ld      a,(told)
        cp      l
        jr      z,listen
        ld      h,$FE
        ld      b,(hl)
        inc     l
        ld      a,l
        and     15
        ld      (heard),a
        ld      a,b
        di
        call    do
        ei
        jr      listen

; What it's been told: a.
do:     cp      2
        jp      z,chimes
        cp      HIT
        jr      nc,effect
        sub     QUIET
        ret     c
        jp      z,stop
        dec     a
        ld      l,a
        ld      h,0
        add     hl,hl
        ld      de,Songs
        add     hl,de
        ld      a,(hl)
        inc     hl
        ld      h,(hl)
        ld      l,a
play:   ld      (song),hl
        inc     hl
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ld      (place),de
        ld      a,1
        ld      (wait),a
        xor     a
        ld      (rows),a
        ret
stop:   ld      hl,0
        ld      (song),hl
        jp      hush
; The system's shown its picture, and wants a tune with it.
chimes: ld      a,2
        ; and on to
effect: and     15
        cp      5
        jr      z,big
        cp      6
        ret     nc
        add     a,3                     ; Its sample, after the drums
        ld      c,a
        ld      a,(turn)                ; on the next of three voices
        inc     a
        cp      3
        jr      c,turned
        xor     a
turned: ld      (turn),a
        add     a,3
        ld      b,a
        ld      e,$DF

; Sample c on ADPCM-A voice b, as loud as e.
sample: push    bc
        ld      a,$08
        add     a,b
        ld      d,a
        call    putHigh
        ld      l,c
        ld      h,0
        add     hl,hl
        add     hl,hl
        ld      de,table
        add     hl,de
        ld      a,$10
        add     a,b
        ld      d,a
        ld      c,4
part:   ld      e,(hl)                  ; Its start and end, low and high
        inc     hl
        call    putHigh
        ld      a,d
        add     a,8
        ld      d,a
        dec     c
        jr      nz,part
        pop     bc
        ld      a,1
        inc     b
shift:  dec     b
        jr      z,go
        add     a,a
        jr      shift
go:     ld      e,a
        ld      d,0
        jp      putHigh

; The big one, which is ADPCM-B's.
big:    ld      hl,loud
        jp      pairs
loud:   db      $10,$01,$10,$00,$11,$C0,$12,Gong&255,$13,Gong>>8,$14,(HitsEnd-1)&255,$15,(HitsEnd-1)>>8
        db      $19,$00,$1A,$80,$1B,$D0,$10,$80,$FF

tick:   push    af
        push    bc
        push    de
        push    hl
        ld      de,$273A
        call    putLow
        call    fade
        ld      hl,(song)
        ld      a,h
        or      l
        jr      z,ticked
        ld      a,(wait)
        dec     a
        ld      (wait),a
        jr      nz,ticked
        ld      a,(hl)
        ld      (wait),a
        call    row
ticked: pop     hl
        pop     de
        pop     bc
        pop     af
        ei
        ret

; The next row, or pattern, or the start again.
row:    ld      a,(rows)
        or      a
        jr      nz,same
        ld      hl,(place)
        ld      a,(hl)
        cp      255
        jr      nz,more
        ld      hl,(song)
        inc     hl
        ld      a,(hl)
        inc     hl
        ld      h,(hl)
        ld      l,a
        ld      a,(hl)
more:   inc     hl
        ld      (place),hl
        ld      hl,(song)
        ld      de,3
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ld      l,a
        ld      h,0
        add     hl,hl
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ld      (at),de
        ld      a,32
same:   dec     a
        ld      (rows),a
        ld      hl,(at)
        ld      a,1
        call    voice
        ld      a,2
        call    voice
        ld      a,5
        call    voice
        ld      a,6
        call    voice
        ; The SSG's: the second and third are the same note, a little apart.
        ld      a,(hl)
        inc     hl
        or      a
        jr      z,under
        push    hl
        call    period
        ld      a,e
        push    de
        ld      e,a
        ld      d,0
        call    putLow
        pop     de
        ld      e,d
        ld      d,1
        call    putLow
        ld      a,12
        ld      (loud1),a
        pop     hl
under: ld      a,(hl)
        inc     hl
        or      a
        jr      z,beat
        push    hl
        call    period
        push    de
        ld      d,2
        call    putLow
        pop     de
        push    de
        inc     e
        inc     e
        ld      d,4
        call    putLow
        pop     de
        ld      e,d
        ld      d,3
        call    putLow
        ld      d,5
        call    putLow
        ld      a,11
        ld      (loud2),a
        pop     hl
beat:   ld      a,(hl)
        inc     hl
        ld      (at),hl
        ld      b,0
each:   srl     a
        jr      nc,rest
        push    af
        push    bc
        ld      c,b
        ld      hl,volumes
        ld      e,b
        ld      d,0
        add     hl,de
        ld      e,(hl)
        call    sample
        pop     bc
        pop     af
rest:   inc     b
        or      a
        jr      nz,each
        ret
volumes: db     $DF,$DB,$D2

; Where note a is on the SSG: de.
period: add     a,a
        ld      l,a
        ld      h,0
        ld      de,periods-2
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        ret

; Its notes don't die away by themselves.
fade:   ld      hl,loud1
        ld      d,8
        call    less
        ld      hl,loud2
        ld      d,9
        call    less
        ld      d,10
        jp      putLow
less:   ld      a,(frames)
        inc     a
        ld      (frames),a
        and     6
        ld      e,(hl)
        jp      nz,putLow
        ld      a,e
        or      a
        jr      z,gone
        dec     (hl)
gone:   ld      e,(hl)
        jp      putLow

; What the row has for FM voice a, as $28 knows it.
voice: ld      (key),a
        ld      a,(hl)
        inc     hl
        or      a
        ret     z
        push    hl
        ld      c,a
        ld      a,(key)                 ; Let go
        ld      e,a
        ld      d,$28
        call    putLow
        ld      a,c
        cp      255
        jr      z,voiced
        dec     a
        ld      b,0
octave: cp      12
        jr      c,found
        sub     12
        inc     b
        jr      octave
found:  add     a,a
        ld      l,a
        ld      h,0
        ld      de,pitches
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      a,b                     ; The octave, and the top of the number
        inc     a
        add     a,a
        add     a,a
        add     a,a
        or      (hl)
        ld      c,e
        ld      e,a
        ld      a,(key)
        and     3
        add     a,$A4
        ld      d,a
        call    side
        ld      a,d
        sub     4
        ld      d,a
        ld      e,c
        call    side
        ld      a,(key)
        or      $F0
        ld      e,a
        ld      d,$28
        call    putLow
voiced: pop     hl
        ret

; Sound ix for FM voice a: 24 numbers, for $30 to $80 four at a time, and $B0 and $B4.
patch: ld      (key),a
        and     3
        add     a,$30
        ld      d,a
        ld      b,24
next1:  ld      e,(ix+0)
        inc     ix
        call    side
        ld      a,d
        add     a,4
        ld      d,a
        djnz    next1
        add     a,$20
        ld      d,a
        ld      e,(ix+0)
        call    side
        ld      a,d
        add     a,4
        ld      d,a
        ld      e,(ix+1)

; e to register d: of whichever half the voice is in, of the first, and of the second.
side:   ld      a,(key)
        and     4
        jr      nz,putHigh
putLow: ld      a,d
        out     (4),a
        call    busy
        ld      a,e
        out     (5),a
        jr      busy
putHigh: ld      a,d
        out     (6),a
        call    busy
        ld      a,e
        out     (7),a
busy:   push    bc
        ld      b,3
slow:   djnz    slow
        pop     bc
        ret

hush:   ld      hl,silence
        call    pairs
        ld      de,$00BF                ; The samples too
        jp      putHigh
; Pairs at hl, to 255.
pairs:   ld      d,(hl)
        inc     hl
        ld      a,d
        inc     a
        ret     z
        ld      e,(hl)
        inc     hl
        call    putLow
        jr      pairs
silence: db     $28,1,$28,2,$28,5,$28,6,$07,$38,$08,0,$09,0,$0A,0,$10,1,$10,0,$FF

; From C to B.
pitches: dw     617,653,692,733,777,823,872,924,979,1037,1099,1164
; Multiples and detunes, levels, attacks, decays, sustains, releases (operators 1, 3, 2, 4); how they're joined up, and both sides.
bells:  db      $01,$74,$31,$01, 34,38,10,12, $1F,$1F,$1C,$1C, 10,9,6,6, 2,2,1,1, $36,$36,$27,$27, $2C,$E0
horns:  db      $01,$71,$31,$01, 30,36,16,18, $14,$16,$12,$12, 6,6,3,3, 0,0,0,0, $24,$24,$26,$26, $34,$D0
deep:   db      $01,$00,$01,$01, 26,40,28,4, $1F,$1F,$1F,$1F, 12,9,9,7, 4,3,3,2, $47,$36,$36,$28, $18,$C0
strings: db     $02,$71,$31,$01, 40,44,20,20, $12,$12,$0E,$0E, 4,4,3,3, 0,0,0,0, $24,$24,$25,$25, $24,$C0
; The SSG's notes, from a low C.
periods: dw     3823,3608,3405,3214,3034,2863,2703,2551,2408,2273,2145,2025
        dw      1911,1804,1703,1607,1517,1432,1351,1276,1204,1136,1073,1012
        dw      956,902,851,804,758,716,676,638,602,568,536,506
        dw      478,451,426,402,379,358,338,319,301,284,268,253
        dw      239,225,213,201,190,179,169,159,150,142,134,127
        dw      119,113,106,100,95,89,84,80,75,71,67,63

table:  dw      Kick,Snare-1,Snare,Hat-1,Hat,Shot-1,Shot,Blast-1,Blast,Chime-1,Chime,Coins-1,Coins,Whoosh-1,Whoosh,Gong-1

told    equ     $FDF8           ; Where the next thing it's told goes, and the next to do
heard   equ     $FDF9
song    equ     $FDE0
place   equ     $FDE2
at      equ     $FDE4
wait    equ     $FDE6
rows    equ     $FDE7
loud1   equ     $FDE8
loud2   equ     $FDE9
turn    equ     $FDEA
key     equ     $FDEB
frames  equ     $FDEC
        endz80
        section code
