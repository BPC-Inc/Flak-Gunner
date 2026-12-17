; ===========================================================================
;  FLAK GUNNER  -  an anti-aircraft gunsight game for the TRS-80 Model I
;
;  Arrow keys move the gunsight, SPACE fires, Z toggles the 2X zoom scope.
;  Planes start as dots on the horizon and grow as they close in.
;  The farther away you hit them, the more they are worth.
;
;  Needs 16K RAM. No ROM calls are used. Loads at 5200H, runs from 5200H.
;  Assemble with: z80asm -o flak.bin flak.asm   (see build.py)
; ===========================================================================

VIDEO:   equ 3C00h           ; 64x16 video memory
KROW2:   equ 3804h           ; keyboard row: P Q R S T U V W
KROW3:   equ 3808h           ; keyboard row: X Y Z ...
KROW6:   equ 3840h           ; keyboard row: ENTER CLEAR BREAK UP DOWN LEFT RIGHT SPACE
BUF:     equ 6800h           ; back buffer, 1024 bytes (page aligned, see gen.py)
BG:      equ 6C00h           ; pre-rendered sky + terrain, 1024 bytes
STACK:   equ 7F00h

NPL:     equ 4               ; max planes on screen
PSIZE:   equ 16              ; bytes per plane record
; plane record offsets
P_ST:    equ 0               ; 0 free, 1 flying, 2 exploding
P_XL:    equ 1               ; x fixed point 8.8, integer part offset by +64
P_XH:    equ 2
P_YL:    equ 3               ; y fixed point 8.8, integer part offset by +64
P_YH:    equ 4
P_DXL:   equ 5               ; x velocity 8.8 (per speed step)
P_DXH:   equ 6
P_DYL:   equ 7
P_DYH:   equ 8
P_ZL:    equ 9               ; distance 8.8; 255 = horizon, <0 = over your base
P_ZH:    equ 10
P_STG:   equ 11              ; size stage 0 (dot) .. 5 (close)
P_TM:    equ 12              ; explosion timer

OP_OR:   equ 0B6h            ; OR (HL)
OP_XOR:  equ 0AEh            ; XOR (HL)

        org 5200h

start:  di
        ld sp,STACK
        xor a
        out (0FFh),a        ; cassette/sound off, 64 column mode
        call buildbg

; ---------------------------------------------------------------- title
title:  ld sp,STACK
        call drawtitle
tw1:    call rnd            ; stir the random seed while waiting
        ld a,(KROW6)
        and 80h
        jr nz,tw1           ; wait for SPACE to be released
tw2:    call rnd
        ld a,(KROW6)
        and 80h
        jr z,tw2            ; wait for SPACE
        call newgame

; ---------------------------------------------------------------- main loop
main:   ld a,(KROW2)        ; P = pause
        and 1
        call nz,pause
        call input
        call update
        call render
        ld a,(zoom)         ; zoomed frames take longer to draw
        or a
        jr nz,mn1
        ld bc,(fdelay)
        call delaybc
mn1:    ld a,(gover)
        or a
        jr z,main

; ---------------------------------------------------------------- game over
        ld hl,score         ; new high score?
        ld de,hiscore
        ld b,6
hc1:    ld a,(de)
        cp (hl)
        jr c,newhi
        jr nz,nohi
        inc hl
        inc de
        djnz hc1
        jr nohi
newhi:  ld hl,score
        ld de,hiscore
        ld bc,6
        ldir
nohi:   ld hl,gotext
        call prints
        call showbuf
        ld b,3
gw1:    push bc
        ld bc,0
        call delaybc
        pop bc
        djnz gw1
        jp title

; ---------------------------------------------------------------- pause
pause:  xor a
        out (0FFh),a        ; silence
        ld hl,pstext        ; overlay on the last frame
        call prints
        call showbuf
        call pwait          ; let go of P
pa1:    ld a,(KROW2)        ; press P again to resume
        and 1
        jr z,pa1
        ; fall into pwait

; wait for P to be released, with a little debounce
pwait:  ld bc,2000
        call delaybc
pw1:    ld a,(KROW2)
        and 1
        jr nz,pw1
        ld bc,2000
        jp delaybc

; ---------------------------------------------------------------- new game
newgame:
        ld hl,score
        ld b,6
ng1:    ld (hl),'0'
        inc hl
        djnz ng1
        ld a,3
        ld (lives),a
        ld a,1
        ld (level),a
        xor a
        ld (kills),a
        ld (zoom),a
        ld (flash),a
        ld (cool),a
        ld (btime),a
        ld (gover),a
        ld (hold),a
        ld a,64
        ld (aimx),a
        ld a,22
        ld (aimy),a
        ld a,40
        ld (spawnt),a
        call resetguns
        ld hl,300           ; first bonus bomber after ~14 seconds
        ld (bontim),hl
        xor a
        ld (bomber+P_ST),a
        ld (bonmsg),a
        ld hl,planes
        ld de,planes+1
        ld (hl),0
        ld bc,NPL*PSIZE-1
        ldir
        ; fall into setlevel

; zspd = 0100h + (level-1)*28h ; maxpl = min(level+1, 4)
setlevel:
        ld a,(level)
        dec a
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl           ; *8
        ld d,h
        ld e,l
        add hl,hl
        add hl,hl           ; *32
        add hl,de           ; *40
        ld de,100h
        add hl,de
        ld (zspd),hl
        ld a,(level)
        inc a
        cp 5
        jr c,sl1
        ld a,4
sl1:    ld (maxpl),a
        ret

; ---------------------------------------------------------------- input
input:  ld a,(KROW6)
        ld c,a              ; C = arrow / space bits
        ; Z key toggles zoom (on the press only)
        ld a,(KROW3)
        and 4
        ld b,a
        ld a,(lastz)
        ld d,a
        ld a,b
        ld (lastz),a
        ld a,d
        cpl
        and b
        jr z,in1
        ld a,(zoom)
        xor 1
        ld (zoom),a
in1:    ld a,c
        and 78h             ; any arrow?
        jr nz,in2
        xor a
        ld (hold),a
        jr in5
in2:    ld a,(hold)
        inc a
        jr z,in2a
        ld (hold),a
in2a:   ld a,(zoom)         ; zoomed: half speed (move on even frames only)
        or a
        jr z,in2b
        ld a,(frame)
        and 1
        jr nz,in5
in2b:   ld a,(hold)         ; accelerate while a key is held
        ld d,1
        cp 4
        jr c,in3
        inc d
        cp 12
        jr c,in3
        inc d
in3:    ld e,1
        cp 8
        jr c,in3a
        inc e
in3a:   bit 5,c             ; LEFT
        jr z,in3b
        ld a,(aimx)
        sub d
        jr nc,in3c
        xor a
in3c:   ld (aimx),a
in3b:   bit 6,c             ; RIGHT
        jr z,in3d
        ld a,(aimx)
        add a,d
        cp 128
        jr c,in3e
        ld a,127
in3e:   ld (aimx),a
in3d:   bit 3,c             ; UP
        jr z,in3f
        ld a,(aimy)
        sub e
        cp 3
        jr nc,in3g
        ld a,3
in3g:   ld (aimy),a
in3f:   bit 4,c             ; DOWN
        jr z,in5
        ld a,(aimy)
        add a,e
        cp 47
        jr c,in3h
        ld a,46
in3h:   ld (aimy),a
in5:    ld a,(cool)         ; fire (with reload time)
        or a
        jr z,in6
        dec a
        ld (cool),a
        ret
in6:    bit 7,c
        ret z
        ld a,8
        ld (cool),a
        ; fall into fire

; ---------------------------------------------------------------- fire
fire:   ld a,6
        ld (btime),a
        ld a,(aimx)
        ld (bx),a
        ld a,(aimy)
        ld (by),a
        call sndshot
        call getsight       ; B,C = sight centre on screen
        ld ix,planes
        ld a,NPL
fi1:    push af
        ld a,(ix+P_ST)
        cp 1
        jr nz,fi9
        push bc
        call project        ; B,C = plane on screen, D = drawn size
        ld h,b
        ld l,c
        pop bc
        jr c,fi9
        ld a,b              ; |sightx - planex| <= halfwidth+1 ?
        sub h
        call absa
        ld e,a
        push hl
        ld hl,sprhw
        call tabd
        pop hl
        inc a
        cp e
        jr c,fi9
        ld a,c              ; vertical, using top/bottom extents
        sub l
        bit 7,a
        jr z,fi4
        neg
        ld e,a
        ld hl,sprtop
        jr fi5
fi4:    ld e,a
        ld hl,sprbot
fi5:    call tabd
        inc a
        cp e
        jr c,fi9
        ; ---- hit!
        push bc
        ld (ix+P_ST),2
        ld (ix+P_TM),12
        ld a,(ix+P_STG)     ; points = ptstab + stage*6
        ld e,a
        add a,a
        add a,e
        add a,a
        ld e,a
        ld d,0
        ld hl,ptstab+5
        add hl,de
        call addsc
        ld a,(kills)        ; every 10 kills: next level
        inc a
        ld (kills),a
        cp 10
        jr c,fi8
        xor a
        ld (kills),a
        ld a,(level)
        cp 99
        jr nc,fi8
        inc a
        ld (level),a
        call setlevel
fi8:    call sndboom
        pop bc
fi9:    ld de,PSIZE
        add ix,de
        pop af
        dec a
        jr nz,fi1
        ; ---- a falling bomb (50 points)
        ld a,(bombst)
        cp 1
        jr nz,fb9
        call bombpos
        jr c,fb9
        ld h,b
        ld l,c
        call getsight
        ld a,b
        sub h
        call absa
        cp 3
        jr nc,fb9
        ld a,c
        sub l
        call absa
        cp 3
        jr nc,fb9
        ld a,2
        ld (bombst),a
        ld a,8
        ld (bombt),a
        ld hl,bbpts+5
        call addsc
        call sndboom
fb9:    ; ---- the bonus bomber
        ld ix,bomber
        ld a,(ix+P_ST)
        cp 1
        ret nz
        call getsight
        push bc
        call project
        ld h,b
        ld l,c
        pop bc
        ret c
        ld a,b              ; |dx| <= 9
        sub h
        call absa
        cp 10
        ret nc
        ld a,c              ; |dy| <= 3
        sub l
        call absa
        cp 4
        ret nc
        ld (ix+P_ST),2
        ld (ix+P_TM),16
        ld hl,bonpts+5
        call addsc
        ld a,45
        ld (bonmsg),a
        jp sndboom

; A = |A| (signed)
absa:   bit 7,a
        ret z
        neg
        ret

; A = (HL+D)
tabd:   ld a,l
        add a,d
        ld l,a
        jr nc,td1
        inc h
td1:    ld a,(hl)
        ret

; add 6 digit ASCII number ending at HL to score
addsc:  ld de,score+5
        ld b,6
        ld c,0
as1:    ld a,(de)
        add a,(hl)
        sub 96
        add a,c
        ld c,0
        cp 10
        jr c,as2
        sub 10
        ld c,1
as2:    add a,'0'
        ld (de),a
        dec hl
        dec de
        djnz as1
        ret

; B,C = gun sight position on screen
getsight:
        ld a,(zoom)
        or a
        jr z,gs1
        ld bc,64*256+25
        ret
gs1:    ld a,(aimx)
        ld b,a
        ld a,(aimy)
        ld c,a
        ret

; ---------------------------------------------------------------- projection
; IX = plane. Out: B,C screen x,y (8 bit, may be off screen), D = sprite size
; to draw, carry set if too far off screen to draw at all.
project:
        ld a,(ix+P_STG)
        ld d,a
        ld a,(zoom)
        or a
        jr z,pj1
        inc d               ; zoomed: one size bigger
pj1:    ld b,(ix+P_XH)
        ld c,(ix+P_YH)
        ; fall into projpt

; B,C = world point (each offset by +64) -> B,C screen point. Carry = off screen.
projpt: ld a,(zoom)
        or a
        jr nz,pp2
        ld a,b
        sub 64
        ld b,a
        ld a,c
        sub 64
        ld c,a
        or a
        ret
pp2:    push de
        ld a,(aimx)
        add a,64
        ld e,a
        push bc
        ld a,b
        ld c,64+64          ; screen centre x (+64)
        call zproj
        pop bc
        jr c,pp9
        ld b,a
        ld a,(aimy)
        add a,64
        ld e,a
        ld a,c
        ld c,25+64          ; screen centre y (+64)
        call zproj
        jr c,pp9
        ld c,a
pp9:    pop de
        ret

; A = world coord+64, E = aim+64, C = centre+64 -> A = centre + (world-aim)*2
zproj:  push de
        ld l,a
        ld h,0
        ld d,0
        or a
        sbc hl,de
        add hl,hl
        ld e,c
        add hl,de
        pop de
        ld a,h
        or a
        jr nz,zpo
        ld a,l
        sub 64
        or a
        ret
zpo:    scf
        ret

; ---------------------------------------------------------------- update
update: ld hl,frame
        inc (hl)
        ld hl,gexp          ; gun explosion timers
        ld b,3
ug1:    ld a,(hl)
        or a
        jr z,ug2
        dec (hl)
ug2:    inc hl
        djnz ug1
        ld a,(btime)
        or a
        jr z,up1
        dec a
        ld (btime),a
up1:    ld a,(flash)
        or a
        jr z,up1a
        dec a
        ld (flash),a
up1a:   ld a,(bonmsg)
        or a
        jr z,up2
        dec a
        ld (bonmsg),a
up2:    ld a,(lives)
        or a
        jr nz,up3
        ld a,(flash)        ; out of lives: end once the flash is over
        or a
        ret nz
        inc a
        ld (gover),a
        ret
up3:    ld a,(spawnt)
        or a
        jr z,up4
        dec a
        ld (spawnt),a
        jr up5
up4:    call spawn
up5:    ld ix,planes
        ld b,NPL
up6:    push bc
        ld a,(ix+P_ST)
        cp 1
        call z,mvplane
        ld a,(ix+P_ST)
        cp 2
        call z,mvexpl
        pop bc
        ld de,PSIZE
        add ix,de
        djnz up6
        call upbomber
        ; fall into upbombs

; the falling bomb
upbombs:
        ld a,(bombst)
        or a
        ret z
        cp 2
        jr nz,ubb1
        ld hl,bombt         ; shot: burst in the air
        dec (hl)
        ret nz
        xor a
        ld (bombst),a
        ret
ubb1:   ld hl,(bombvy)      ; gravity
        ld de,4
        add hl,de
        ld (bombvy),hl
        ex de,hl
        ld hl,(bomby)
        add hl,de
        ld (bomby),hl
        ld a,(btarget)      ; reached the gun?
        ld e,a
        ld d,0
        ld hl,guny
        add hl,de
        ld a,(hl)
        sub 2
        ld e,a
        ld a,(bomby+1)
        cp e
        ret c
        xor a
        ld (bombst),a
        ld a,(btarget)
        jp killgun

; the bonus bomber: waits, then crosses the top of the sky
upbomber:
        ld ix,bomber
        ld a,(ix+P_ST)
        cp 2
        jp z,mvexpl         ; shot down: falls and burns out
        or a
        jr nz,ub2
        ld hl,(bontim)
        dec hl
        ld (bontim),hl
        ld a,h
        or l
        ret nz
        call rnd            ; next one 256..511 frames after this one is gone
        ld l,a
        ld h,1
        ld (bontim),hl
        ld (ix+P_ST),1
        call pickgun        ; the gun it will bomb
        ld (bdrop),a
        xor a
        ld (ix+P_XL),a
        ld (ix+P_YL),a
        ld (ix+P_STG),4     ; explosion size
        call rnd            ; y = 6..9
        and 3
        add a,6+64
        ld (ix+P_YH),a
        ld a,(level)        ; speed = 1.5 + 1/16 per level (max +0.5) pixels/frame
        dec a
        cp 8
        jr c,ubs1
        ld a,8
ubs1:   ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,180h
        add hl,de
        push hl
        call rnd            ; (rnd uses HL)
        pop hl
        rrca
        jr c,ub1
        ld (ix+P_XH),64-12  ; enter from the left, flying right
        jr ub1a
ub1:    ld (ix+P_XH),64+140 ; enter from the right, flying left
        xor a               ; negate speed
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
ub1a:   ld (ix+P_DXL),l
        ld (ix+P_DXH),h
        ret
ub2:    ld l,(ix+P_XL)
        ld h,(ix+P_XH)
        ld e,(ix+P_DXL)
        ld d,(ix+P_DXH)
        add hl,de
        ld (ix+P_XL),l
        ld (ix+P_XH),h
        ld a,h
        cp 64-16
        jr c,ubgone
        cp 64+144
        jr nc,ubgone
        ld a,(bdrop)        ; over its target gun? drop the bomb
        cp 255
        jr z,ub3
        ld e,a
        ld d,0
        ld hl,gunx
        add hl,de
        ld a,(ix+P_XH)
        sub 64
        sub (hl)
        call absa
        cp 3
        jr nc,ub3
        ld a,(bombst)
        or a
        jr nz,ub3
        ld a,(hl)
        ld (bombx),a
        ld a,(bdrop)
        ld (btarget),a
        ld a,255
        ld (bdrop),a
        ld a,(ix+P_YH)
        sub 64-3
        ld (bomby+1),a
        xor a
        ld (bomby),a
        ld hl,40h
        ld (bombvy),hl
        inc a
        ld (bombst),a
ub3:    ld a,(frame)        ; engine drone
        and 3
        ret nz
        ld bc,12
        ld e,24
        jp noise
ubgone: ld (ix+P_ST),0
        ret

; launch a new plane on the horizon if there is room
spawn:  ld a,10             ; retry soon if no room
        ld (spawnt),a
        ld ix,planes
        ld b,NPL
        ld c,0              ; planes in use
        ld hl,0             ; first free slot
sp1:    ld a,(ix+P_ST)
        or a
        jr nz,sp2
        ld a,h
        or l
        jr nz,sp3
        push ix
        pop hl
        jr sp3
sp2:    inc c
sp3:    ld de,PSIZE
        add ix,de
        djnz sp1
        ld a,(maxpl)
        cp c
        ret z
        ret c
        ld a,h
        or l
        ret z
        push hl
        pop ix
        ld (ix+P_ST),1
        xor a
        ld (ix+P_XL),a
        ld (ix+P_YL),a
        ld (ix+P_ZL),a
        ld (ix+P_STG),a
        ld (ix+P_ZH),255
        call rnd            ; x = 28..99
        and 63
        add a,28+64
        ld b,a
        call rnd
        and 7
        add a,b
        ld (ix+P_XH),a
        call rnd            ; y = 28..35
        and 7
        add a,28+64
        ld (ix+P_YH),a
        call rnd            ; dx = -16..15 /256
        and 31
        sub 16
        ld (ix+P_DXL),a
        ld a,0
        jr nc,sp4
        dec a
sp4:    ld (ix+P_DXH),a
        call rnd            ; dy = -(6..13) /256  (planes climb as they close)
        and 7
        add a,6
        neg
        ld (ix+P_DYL),a
        ld (ix+P_DYH),0FFh
        ld a,(level)        ; next spawn delay: 15..max(70-6*level,15) + 0..31 frames
        cp 10
        jr c,sp4a
        ld a,9
sp4a:   ld b,a
        add a,a
        add a,b
        add a,a
        ld b,a
        ld a,70
        sub b
        jr c,sp5
        cp 15
        jr nc,sp6
sp5:    ld a,15
sp6:    ld b,a
        call rnd
        and 31
        add a,b
        ld (spawnt),a
        ret

; move a flying plane (IX)
mvplane:
        ld l,(ix+P_ZL)
        ld h,(ix+P_ZH)
        ld de,(zspd)
        or a
        sbc hl,de
        jr c,bomb
        ld (ix+P_ZL),l
        ld (ix+P_ZH),h
        ld de,zstage
        ld l,h
        ld h,0
        add hl,de
        ld a,(hl)
        ld (ix+P_STG),a
        inc a               ; closer planes move faster across the sky
        ld b,a
mv1:    ld l,(ix+P_XL)
        ld h,(ix+P_XH)
        ld e,(ix+P_DXL)
        ld d,(ix+P_DXH)
        add hl,de
        ld (ix+P_XL),l
        ld (ix+P_XH),h
        ld l,(ix+P_YL)
        ld h,(ix+P_YH)
        ld e,(ix+P_DYL)
        ld d,(ix+P_DYH)
        add hl,de
        ld (ix+P_YL),l
        ld (ix+P_YH),h
        djnz mv1
        ld a,(ix+P_YH)      ; stop climbing near the top
        cp 64+8
        jr nc,mv2
        xor a
        ld (ix+P_DYL),a
        ld (ix+P_DYH),a
mv2:    ld a,(ix+P_XH)      ; flew off the side: gone
        cp 64-40
        jr c,mvgone
        cp 64+168
        ret c
mvgone: ld (ix+P_ST),0
        ret
bomb:   ld (ix+P_ST),0      ; reached your position: knocks out a gun
        call pickgun
        ; fall into killgun

; destroy gun A (0-2)
killgun:
        ld c,a
        ld hl,gexp
        ld e,a
        ld d,0
        add hl,de
        ld (hl),20
        call gunbit
        ld a,(guns)
        and b
        jp z,sndboom        ; already a wreck
        ld a,b
        cpl
        ld b,a
        ld a,(guns)
        and b
        ld (guns),a
        ld a,(lives)
        dec a
        ld (lives),a
        ld a,9
        ld (flash),a
        call buildbg        ; redraw the background with the wreck
        jp sndbomb

; B = 1 << A
gunbit: ld b,1
        or a
        ret z
gb1:    sla b
        dec a
        jr nz,gb1
        ret

; A = random surviving gun (0 if none left)
pickgun:
        ld a,(guns)
        or a
        ret z
pg1:    call rnd
        and 3
        cp 3
        jr z,pg1
        ld c,a
        call gunbit
        ld a,(guns)
        and b
        ld a,c
        ret nz
        jr pg1

resetguns:
        ld a,7
        ld (guns),a
        xor a
        ld (bombst),a
        ld (gexp),a
        ld (gexp+1),a
        ld (gexp+2),a
        dec a
        ld (bdrop),a
        jp buildbg

; exploding plane falls and burns out
mvexpl: dec (ix+P_TM)
        jr nz,me1
        ld (ix+P_ST),0
        ret
me1:    ld l,(ix+P_YL)
        ld h,(ix+P_YH)
        ld de,50h
        add hl,de
        ld (ix+P_YL),l
        ld (ix+P_YH),h
        ret

; ---------------------------------------------------------------- render
render: ld a,(zoom)
        or a
        jr nz,rz
        ld hl,BG
        ld de,BUF
        ld bc,1024
        call fcopy
        jr r1
rz:     ld hl,BUF+64        ; (also sets BG[0], which is never shown)
        ld de,BUF+65
        ld (hl),128
        ld bc,960
        call fcopy
        call setor
        call zterrain
r1:     call setor
        ld a,(zoom)         ; unzoomed, the guns are part of BG
        or a
        call nz,drawguns
        call drawgexp
        ld ix,planes
        ld b,NPL
r2:     push bc
        ld a,(ix+P_ST)
        or a
        jr z,r5
        call project
        jr c,r5
        ld a,(ix+P_ST)
        cp 2
        jr z,r4
        ld hl,sprtab
        ld a,d
        add a,a
        add a,l
        ld l,a
        jr nc,r3
        inc h
r3:     ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        call drawspr
        jr r5
r4:     call drawexpl
r5:     pop bc
        ld de,PSIZE
        add ix,de
        djnz r2
        ld ix,bomber        ; bonus bomber
        ld a,(ix+P_ST)
        or a
        jr z,r5c
        call project
        jr c,r5c
        ld a,(ix+P_ST)
        cp 2
        jr nz,r5a
        call drawexpl
        jr r5c
r5a:    ld hl,bomr
        ld a,(ix+P_DXH)
        bit 7,a
        jr z,r5b
        ld hl,boml
r5b:    call drawspr
r5c:    call drawbomb
        ld a,(btime)        ; flak burst
        or a
        jr z,r7
        ld a,(bx)
        add a,64
        ld b,a
        ld a,(by)
        add a,64
        ld c,a
        call projpt
        jr c,r7
        ld hl,burst1
        ld a,(btime)
        cp 4
        jr nc,r6
        ld hl,burst2
r6:     call drawspr
r7:     call setxor         ; gun sight, XORed so it shows over anything
        call getsight
        ld hl,sight
        call drawspr
        call setor
        ld a,(flash)
        and 2
        call nz,invert
        call status
        ld a,(bonmsg)
        or a
        jr z,showbuf
        ld hl,bmtext
        call prints
showbuf:
        ld hl,BUF
        ld de,VIDEO
        ld bc,1024
        ; fall into fcopy

; fast block copy, BC = multiple of 16 (unrolled LDI is ~25% faster than LDIR)
fcopy:  ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        ldi
        jp pe,fcopy
        ret

; B,C = falling bomb on screen, carry if off screen
bombpos:
        ld a,(bombx)
        add a,64
        ld b,a
        ld a,(bomby+1)
        add a,64
        ld c,a
        jp projpt

drawbomb:
        ld a,(bombst)
        or a
        ret z
        call bombpos
        ret c
        ld a,(bombst)
        cp 2
        jr z,dbm1
        ld hl,bombspr
        jp drawspr
dbm1:   ld d,1
        jp drawexpl

; your three guns on the ground (wrecks once destroyed)
drawguns:
        xor a
dg1:    ld (gidx),a
        ld e,a
        ld d,0
        ld hl,gunx
        add hl,de
        ld a,(hl)
        add a,64
        ld b,a
        ld hl,guny
        add hl,de
        ld a,(hl)
        add a,64
        ld c,a
        call projpt
        jr c,dg3
        push bc
        ld a,(gidx)
        call gunbit
        ld a,(guns)
        and b
        pop bc
        ld hl,gunspr
        jr nz,dg2
        ld hl,wreck
dg2:    call drawspr
dg3:    ld a,(gidx)
        inc a
        cp 3
        jr c,dg1
        ret

; explosions on guns that were just hit
drawgexp:
        xor a
dx1:    ld (gidx),a
        ld e,a
        ld d,0
        ld hl,gexp
        add hl,de
        ld a,(hl)
        or a
        jr z,dx3
        ld hl,gunx
        add hl,de
        ld a,(hl)
        add a,64
        ld b,a
        ld hl,guny
        add hl,de
        ld a,(hl)
        add a,64-3
        ld c,a
        call projpt
        jr c,dx3
        ld d,4
        call drawexpl
dx3:    ld a,(gidx)
        inc a
        cp 3
        jr c,dx1
        ret

setor:  ld a,OP_OR
        ld (psop),a
        ret
setxor: ld a,OP_XOR
        ld (psop),a
        ret

; terrain for the zoomed view, drawn column by column
zterrain:
        ld b,0
zt1:    ld a,b
        srl a
        ld e,a
        ld a,(aimx)
        add a,e
        sub 32
        jr nc,zt2
        xor a
zt2:    cp 128
        jr c,zt3
        ld a,127
zt3:    ld hl,terrain
        add a,l
        ld l,a
        jr nc,zt3a
        inc h
zt3a:   ld a,(hl)
        ld hl,aimy
        sub (hl)
        add a,a
        add a,25
        cp 48
        jr nc,zt4
        ld c,a
        call colfill
zt4:    inc b
        bit 7,b
        jr z,zt1
        ret

; invert the graphics area (flash when your base is hit)
invert: ld hl,BUF+64
        ld bc,960
iv1:    ld a,(hl)
        xor 3Fh
        ld (hl),a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,iv1
        ret

; status line in row 0
status: ld hl,stmpl
        ld de,BUF
        ld bc,64
        ldir
        ld hl,score
        ld de,BUF+6
        ld bc,6
        ldir
        ld hl,hiscore
        ld de,BUF+20
        ld bc,6
        ldir
        ld a,(level)
        ld b,'0'-1
st0:    inc b
        sub 10
        jr nc,st0
        add a,'0'+10
        ld (BUF+36),a
        ld a,b
        ld (BUF+35),a
        ld a,(lives)
        or a
        jr z,st2
        ld b,a
        ld hl,BUF+45
st1:    ld (hl),191         ; solid block per gun battery left
        inc hl
        inc hl
        djnz st1
st2:    ld a,(zoom)
        or a
        ret z
        ld hl,ztext
        ld de,BUF+55
        ld bc,9
        ldir
        ret

; ---------------------------------------------------------------- graphics
; set (OR) or toggle (XOR) pixel B=x (0-127), C=y (3-47). Off-screen ignored.
; Preserves BC, HL. Uses A, DE.
pset:   ld a,b
        cp 128
        ret nc
        ld a,c
        cp 48
        ret nc
        cp 3
        ret c
        push hl
        ld h,tabpage >> 8
        ld l,a
        ld a,(hl)           ; mask for left pixel of this row
        bit 0,b
        jr z,ps1
        add a,a             ; right pixel
ps1:    ld d,a
        set 6,l
        ld a,b
        srl a
        add a,(hl)          ; row address low + x/2
        ld e,a
        res 6,l
        set 7,l
        ld a,(hl)
        adc a,0
        ld h,a
        ld l,e
        ld a,d
psop:   or (hl)             ; patched to XOR (HL) for the gun sight
        ld (hl),a
        pop hl
        ret

; draw pixel list HL (count, then dx,dy pairs) centred at B,C
drawspr:
        ld a,(hl)
        inc hl
        or a
        ret z
ds1:    push af
        push bc
        ld a,b
        add a,(hl)
        ld b,a
        inc hl
        ld a,c
        add a,(hl)
        ld c,a
        inc hl
        call pset
        pop bc
        pop af
        dec a
        jr nz,ds1
        ret

; random debris for an exploding plane at B,C, size D
drawexpl:
        ld hl,exmx
        call tabd
        ld (exm),a
        ld hl,exmy
        call tabd
        ld (exmv),a
        ld a,d
        add a,a
        add a,d
        add a,4             ; pixel count
de1:    push af
        push bc
        call rnd
        ld e,a
        ld a,(exm)
        ld d,a
        and e
        srl d
        sub d
        add a,b
        ld b,a
        ld a,e
        rrca
        rrca
        rrca
        rrca
        ld e,a
        ld a,(exmv)
        ld d,a
        and e
        srl d
        sub d
        add a,c
        ld c,a
        call pset
        pop bc
        pop af
        dec a
        jr nz,de1
        ret

; fill column B from row C down to the bottom (terrain). OR mode only.
colfill:
        ld a,c
        cp 3
        jr nc,cf1
        ld c,3
cf1:    ld a,c              ; single pixels until a cell boundary
        cp 48
        ret nc
        ld h,tabpage >> 8
        ld l,a
        ld a,(hl)
        cp 1
        jr z,cf2
        call pset
        inc c
        jr cf1
cf2:    set 6,l             ; then whole half-cells
        ld a,b
        srl a
        add a,(hl)
        ld e,a
        res 6,l
        set 7,l
        ld a,(hl)
        adc a,0
        ld h,a
        ld l,e
        ld d,15h
        bit 0,b
        jr z,cf3
        ld d,2Ah
cf3:    ld a,(hl)
        or d
        ld (hl),a
        ld a,l
        add a,64
        ld l,a
        jr nc,cf4
        inc h
cf4:    ld a,c
        add a,3
        ld c,a
        cp 48
        jr c,cf3
        ret

; build the normal (unzoomed) background into BG
buildbg:
        ld hl,BUF
        ld de,BUF+1
        ld (hl),' '
        ld bc,63
        ldir
        ld hl,BUF+64
        ld de,BUF+65
        ld (hl),128
        ld bc,959
        ldir
        call setor
        ld b,0
bb1:    ld hl,terrain
        ld e,b
        ld d,0
        add hl,de
        ld c,(hl)
        call colfill
        inc b
        bit 7,b
        jr z,bb1
        ld a,(zoom)         ; guns, drawn unzoomed
        push af
        xor a
        ld (zoom),a
        call drawguns
        pop af
        ld (zoom),a
        ld hl,BUF
        ld de,BG
        ld bc,1024
        ldir
        ret

; title screen
drawtitle:
        ld hl,BG
        ld de,BUF
        ld bc,1024
        ldir
        xor a
        ld (zoom),a
        call resetguns
        call setor
        ld bc,110*256+24
        ld hl,spr4
        call drawspr
        ld bc,82*256+10     ; a large bomber up and to the left of the sight
        ld hl,spr5
        call drawspr
        call setxor
        ld bc,110*256+24
        ld hl,sight
        call drawspr
        call setor
        ld hl,hiscore
        ld de,tihi
        ld bc,6
        ldir
        ld hl,titext
        call prints
        jp showbuf

; print list: row, col, "text", 0 ... 255   (into BUF)
prints: ld a,(hl)
        inc hl
        cp 255
        ret z
        push hl
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        pop de
        ld a,(de)
        inc de
        add a,l
        ld l,a
        ld bc,BUF
        add hl,bc
pr2:    ld a,(de)
        inc de
        or a
        jr z,pr3
        ld (hl),a
        inc hl
        jr pr2
pr3:    ex de,hl
        jr prints

; ---------------------------------------------------------------- utility
; 16 bit xorshift random number (John Metcalf). Returns A. Uses HL.
rnd:    ld hl,1
        ld a,h
        rra
        ld a,l
        rra
        xor h
        ld h,a
        ld a,l
        rra
        ld a,h
        rra
        xor l
        ld l,a
        xor h
        ld h,a
        ld (rnd+1),hl
        ret

; delay BC*26 T-states (BC=0 -> 65536)
delaybc:
        dec bc
        ld a,b
        or c
        jr nz,delaybc
        ret

; sound through the cassette port. BC = length, E = pitch
noise:  push bc
        call rnd
        and 1
        inc a
        out (0FFh),a
        ld a,e
nz2:    dec a
        jr nz,nz2
        pop bc
        dec bc
        ld a,b
        or c
        jr nz,noise
        xor a
        out (0FFh),a
        ret
sndshot:
        push bc
        ld bc,90
        ld e,2
        call noise
        pop bc
        ret
sndboom:
        ld bc,300
        ld e,9
        jp noise
sndbomb:
        ld bc,1100
        ld e,14
        jp noise

; ---------------------------------------------------------------- data
fdelay: defw 150            ; frame pacing delay (x26 T-states)

;              0         1         2         3         4         5         6
;              0123456789012345678901234567890123456789012345678901234567890123
stmpl:  defb  "SCORE 000000   HIGH 000000   LEVEL 00   GUNS                    "
ztext:  defb  "[ZOOM 2X]"
bmtext: defb 1,24,"  BONUS 500!  ",0,255
bbpts:  defb "000050"

gotext: defb 6,22,"                    ",0
        defb 7,22,"   G A M E  O V E R ",0
        defb 8,22,"                    ",0
        defb 255

pstext: defb 6,22,"                    ",0
        defb 7,22,"     P A U S E D    ",0
        defb 8,22,"  PRESS P TO RESUME ",0
        defb 9,22,"                    ",0
        defb 255

titext: defb 1,21,"F L A K   G U N N E R",0
        defb 3,4,"HIGH SCORE "
tihi:   defb "000000",0
        defb 5,4,"ARROWS   AIM THE GUNSIGHT",0
        defb 6,4,"SPACE    FIRE",0
        defb 7,4,"Z        ZOOM SCOPE ON/OFF",0
        defb 8,4,"P        PAUSE",0
        defb 9,4,"FARTHER AWAY = MORE POINTS",0
        defb 10,4,"200 100 50 25 10 5  BOMBER 500",0
        defb 11,4,"SHOOT ITS BOMBS FOR 50",0
        defb 12,4,"DON'T LET THEM REACH YOUR GUNS!",0
        defb 14,4," PRESS SPACE TO BEGIN ",0
        defb 255

exmx:   defb 1,3,3,7,7,15,15
exmy:   defb 1,1,3,3,3,7,7

        include "tables.inc"

; ---------------------------------------------------------------- variables
aimx:   defb 64
aimy:   defb 22
zoom:   defb 0
lastz:  defb 0
hold:   defb 0
cool:   defb 0
frame:  defb 0
lives:  defb 3
level:  defb 1
kills:  defb 0
flash:  defb 0
gover:  defb 0
spawnt: defb 0
maxpl:  defb 2
zspd:   defw 100h
btime:  defb 0
bx:     defb 0
by:     defb 0
exm:    defb 0
exmv:   defb 0
score:  defb "000000"
hiscore: defb "000000"
bonmsg: defb 0
bontim: defw 300
bomber: defs PSIZE
guns:   defb 7          ; bit per surviving gun
gexp:   defs 3          ; gun explosion timers
gidx:   defb 0
bdrop:  defb 255        ; gun the bomber will bomb, 255 = already dropped
btarget: defb 0
bombst: defb 0          ; 0 none, 1 falling, 2 shot
bombt:  defb 0
bombx:  defb 0
bomby:  defw 0          ; 8.8
bombvy: defw 0
planes: defs NPL*PSIZE
progend:
