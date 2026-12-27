; The system's own program for the Z80, which is also what a cartridge gets that hasn't one. Commands:
;   1  Get somewhere safe: the ROM's about to be taken away
;   2  The tune for when it's switched on
;   3  Start again
;   4 to 7  A coin, a move, something done, something gone wrong
;   $10 to $3F  A note, half a tone apart from a low A

        z80
        jp      Begin
        org     $38
        jp      Tick

        org     $66
        push    af
        in      a,(0)
        cp      1
        jr      z,Safe
        cp      3
        jr      z,Again
        ld      (asked),a
        xor     a
        out     (0),a
        pop     af
        retn

Safe:   di
        call    Hush
        ld      hl,$C3FD                ; JP $FFFD, at $FFFD
        ld      ($FFFC),hl
        ld      hl,$FFFD
        ld      ($FFFE),hl
        ld      a,$C3
        ld      ($FFFD),a
        xor     a
        out     (0),a
        ld      sp,$FFFC
        ld      hl,$FFFD
        push    hl
        ld      a,1
        out     ($0C),a
        retn

Again:  xor     a
        out     (0),a
        out     ($0C),a
        ld      sp,$FFFC
        ld      hl,0
        push    hl
        retn

Begin:  di
        im      1
        ld      sp,$FFF0
        xor     a
        ld      hl,$F800
        ld      de,$F801
        ld      bc,$7E0
        ld      (hl),a
        ldir
        call    Hush
        call    Voices
        ld      de,$26C0                ; A timer, 54 times a second or so
        call    Put
        ld      de,$273A
        call    Put
        xor     a
        out     (0),a
        out     (8),a                   ; Now it can be told things
        ei
Loop:   ld      a,(asked)
        or      a
        jr      z,Loop
        ld      b,a
        xor     a
        ld      (asked),a
        ld      a,b
        cp      2
        jr      z,Tune
        cp      8
        jr      c,Effect
        cp      $10
        jr      c,Loop
        cp      $40
        jr      nc,Loop
        sub     $10
        ld      c,a
        di                              ; (The timer uses the same registers.)
        call    Pluck
        ei
        jr      Loop
Effect: sub     4
        jr      c,Loop
        add     a,a
        ld      e,a
        ld      d,0
        ld      hl,Effects
        add     hl,de
        ld      a,(hl)
        inc     hl
        ld      h,(hl)
        ld      l,a
        jr      Play
Tune:   ld      hl,Opening
Play:   di
        ld      (at),hl
        ld      a,1
        ld      (left),a
        ei
        jr      Loop

; The timer: on with whatever's playing.
Tick:   push    af
        push    bc
        push    de
        push    hl
        ld      de,$273A
        call    Put
        ld      hl,(at)
        ld      a,h
        or      l
        jr      z,Rest
        ld      a,(left)
        dec     a
        ld      (left),a
        jr      nz,Rest
Notes:  ld      a,(hl)                  ; A note, or $80 and how long until the next
        inc     hl
        or      a
        jr      z,Over
        bit     7,a
        jr      nz,Until
        push    hl
        dec     a
        ld      c,a
        call    Pluck
        pop     hl
        jr      Notes
Until:  and     $7F
        ld      (left),a
        jr      Keep
Over:   ld      hl,0
Keep:   ld      (at),hl
Rest:   pop     hl
        pop     de
        pop     bc
        pop     af
        ei
        ret

; Note c on the next of the four channels.
Pluck:  ld      a,(turn)
        inc     a
        and     3
        ld      (turn),a
        ld      e,a
        ld      d,0
        ld      hl,Keys
        add     hl,de
        ld      a,(hl)                  ; How $28 knows it
        ld      (key),a
        ld      e,a
        ld      d,$28
        call    Put
        ld      a,c
        ld      b,0
Octave: cp      12
        jr      c,InOne
        sub     12
        inc     b
        jr      Octave
InOne:  add     a,a
        ld      e,a
        ld      d,0
        ld      hl,Pitches
        add     hl,de
        ld      e,(hl)
        inc     hl
        ld      a,b
        add     a,2
        add     a,a
        add     a,a
        add     a,a
        or      (hl)
        ld      b,a                     ; b the high part, e the low
        ld      c,e
        ld      a,(key)
        and     3
        add     a,$A4
        ld      d,a
        ld      e,b
        call    Side
        ld      a,d
        sub     4
        ld      d,a
        ld      e,c
        call    Side
        ld      a,(key)
        or      $F0
        ld      e,a
        ld      d,$28
        jp      Put

; e into register d: of the first half, or of whichever half the channel's in.
Side:   ld      a,(key)
        and     4
        jr      nz,Put2
Put:    ld      a,d
        out     (4),a
        call    Busy
        ld      a,e
        out     (5),a
        jr      Busy
Put2:   ld      a,d
        out     (6),a
        call    Busy
        ld      a,e
        out     (7),a
Busy:   push    bc
        ld      b,3
Slow:   djnz    Slow
        pop     bc
        ret

; Every channel the same: a bell.
Voices: ld      hl,Bell
More:   ld      a,(hl)
        inc     hl
        or      a
        ret     z
        ld      d,a
        ld      e,(hl)
        inc     hl
        call    Put
        call    Put2
        inc     d
        call    Put
        call    Put2
        jr      More

Hush:   ld      hl,Silence
Each:   ld      d,(hl)
        inc     hl
        ld      e,(hl)
        inc     hl
        ld      a,d
        inc     a
        ret     z
        call    Put
        jr      Each

Keys:   db      1,2,5,6
; A to G sharp, as the chip has them.
Pitches:
        dw      582,617,653,692,733,777,823,872,924,979,1037,1099
Bell:   db      $31,$01,$35,$04,$39,$02,$3D,$01
        db      $41,$24,$45,$30,$49,$28,$4D,$06
        db      $51,$1F,$55,$1F,$59,$1F,$5D,$1F
        db      $61,$0C,$65,$0E,$69,$0A,$6D,$09
        db      $71,$04,$75,$06,$79,$04,$7D,$05
        db      $81,$26,$85,$26,$89,$26,$8D,$27
        db      $B1,$32,$B5,$C0,0
Silence:
        db      $28,1,$28,2,$28,5,$28,6,$07,$3F,$08,0,$09,0,$0A,0,$10,1,$FF,$FF
Effects:
        dw      Coin,Move,Done,Wrong
Coin:   db      37,$84,42,$90,0
Move:   db      30,$88,0
Done:   db      25,$84,30,$84,34,$90,0
Wrong:  db      8,$86,5,$90,0
Opening:
        db      13,20,$8C,25,$8C,29,$8C,32,$8C,13,37,$98,8,20,36,$8C,32,$8C,13,25,37,41,$C0,0

asked   equ     $FFE8
at      equ     $FFE0
left    equ     $FFE2
turn    equ     $FFE3
key     equ     $FFE4
        endz80
