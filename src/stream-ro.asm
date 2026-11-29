SECTION PAGE_28_POSTISR

; Read-only half of the music streamer: the pump, which moves music from the SD
; card towards the ISR, and the code to start and stop playback. See
; stream-rw.asm for the ISR, the state, and how it all fits together.

GLOBAL _mmu3Borrow, _mmu3Return
GLOBAL _streamAdvance, _stopMusic      ; stream.c
GLOBAL musicPtr, musicEndPage, _musicSecondPort
GLOBAL _musicActive, _musicTC, _streamSectors, _musicVolume, _musicFade
GLOBAL musicPriming, fifoRead, fifoWrite, fifoPages
GLOBAL _musicWaits, _musicErrors

MUSIC_FIFO_PAGE    equ 212             ; as in utility.h
MUSIC_FIFO         equ $6000           ; that page, at MMU3
FIFO_PAGES         equ 32              ; 256-byte pages, as everywhere below
MUSIC_RING         equ $FB00           ; as in stream-rw.asm
RING_PAGES         equ 5
MUSIC_DAC_PORT     equ $B3             ; as in stream-rw.asm
CTC_MUSIC_CHANNEL  equ $193B           ; channel 1; see ctc-ro.asm for the recipe
SD_DATA_PORT       equ $EB

; Music uses 0.63 of a sector a frame at 50Hz, so two a frame both keeps up and
; refills the FIFO quickly after a hold-up.
SECTORS_PER_PUMP   equ 2
PRIME_PAGES        equ 16              ; buffer this much (4K) before playing

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; The pump. waitFrame calls this once a frame, just before it idles, so every
; loop that waits for frames - fades and image decompression included - keeps
; the music fed. It never waits for the card, and interrupts stay on, except for
; any OS call in _streamAdvance.
;
; Anything that goes without waitFrame for longer than the ring lasts (64 ms)
; will cause an underrun.
;
; Uses af, bc, de, hl, plus whatever the C and OS calls use (not IX).

PUBLIC musicPump
musicPump:
    ld l, MUSIC_FIFO_PAGE
    call _mmu3Borrow
    push hl                ; L = the page it displaced
    call pumpFill
    ld a, (_musicActive)   ; an error will have stopped the music
    or a
    call nz, pumpDrain
    pop hl
    jp _mmu3Return

; SD card -> FIFO, a whole sector at a time.
.pumpFill:
    ld e, SECTORS_PER_PUMP
.pumpFillLoop:
    ld a, (fifoPages)
    cp FIFO_PAGES - 1      ; room for a sector (two pages)?
    ret nc

    ld hl, (_streamSectors)
    ld a, h
    or l
    jr nz, pumpPoll
    push de                ; the end of the file, or of a fragment of it
    call _streamAdvance
    pop de
    ld a, l
    or a
    jp z, pumpError

.pumpPoll:
    ld b, 0                ; 256 tries, ~9000T. If it isn't ready by then, the
.pumpPollLoop:             ; FIFO has plenty to be getting on with
    in a, (SD_DATA_PORT)
    inc a
    jr nz, pumpToken       ; $FF = not ready yet
    djnz pumpPollLoop
    ld hl, (_musicWaits)
    inc hl
    ld (_musicWaits), hl
    ret

.pumpToken:
    inc a
    jr nz, pumpError       ; only $FE means that data follows

    ; The port needs 16T between reads, which ini takes. Each ini also counts B
    ; down, so after 256 bytes the last one in the run leaves Z set.
    ld a, (fifoWrite)
    ld h, a
    ld l, 0
    ld bc, SD_DATA_PORT    ; B = 0, for 256 bytes
    ld d, 2
.pumpReadLoop:
    REPT 32
    ini
    ENDR
    jr nz, pumpReadLoop
    dec d
    jr nz, pumpReadLoop    ; B is 0 again, ready for the second half

    in a, (SD_DATA_PORT)   ; two bytes of CRC, discarded
    nop
    nop
    in a, (SD_DATA_PORT)

    ld a, h
    call pumpFifoWrap
    ld (fifoWrite), a

    ld hl, fifoPages
    inc (hl)
    inc (hl)

    ld hl, (_streamSectors)
    dec hl
    ld (_streamSectors), hl

    dec e
    jp nz, pumpFillLoop
    ret

.pumpError:
    ld hl, (_musicErrors)
    inc hl
    ld (_musicErrors), hl
    jp _stopMusic

; FIFO -> ring, a page at a time, until either the ring is full or the FIFO is
; empty.
;
; musicEndPage's operand is the next page to fill. If that's the page that's
; playing, the ring is full - or empty, but then the ISR has stopped the timer and
; set musicPriming. So musicPriming at the start of a pump always means that the
; ring is empty, because publishing a page clears it (below).
.pumpDrain:
    ld a, (musicPriming)
    or a
    jr z, pumpFade
    ld a, (fifoPages)
    cp PRIME_PAGES
    ret c
    jr pumpCopy            ; the fade starts with the music

.pumpFade:
    ld a, (_musicFade)     ; signed, so it's the sign that says which end to
    ld hl, _musicVolume    ; stop at when the sum goes past it
    or a
    jp m, pumpFadeDown
    add a, (hl)
    jr nc, pumpFadeDone
    ld a, 255
    jr pumpFadeDone
.pumpFadeDown:
    add a, (hl)
    jr c, pumpFadeDone
    xor a
.pumpFadeDone:
    ld (hl), a

.pumpDrainLoop:
    ld a, (musicPtr+2)
    ld hl, musicEndPage+1
    cp (hl)
    ret z                  ; full
    ld a, (fifoPages)
    or a
    ret z

.pumpCopy:
    ld a, (fifoRead)
    ld h, a
    ld a, (musicEndPage+1)
    ld d, a
    ld bc, 256
    ld l, c
    ld e, c
.pumpCopyLoop:             ; 16.3T a byte against ldir's 21. It isn't the DMA, as
    REPT 32                ; that would be reprogrammed for such a short copy, and
    ldi                    ; displace the copper's transfer
    ENDR
    jp pe, pumpCopyLoop    ; until BC is 0

    ld a, h
    call pumpFifoWrap
    ld (fifoRead), a
    ld hl, fifoPages
    dec (hl)

    ld a, (_musicVolume)
    inc a
    call nz, pumpScale     ; not at full volume: scale it

    ; Only now is the new page in place, so only now may the ISR play it
    ld a, d                ; the page after the one just filled
    or a
    jr nz, pumpPublish
    ld a, MUSIC_RING >> 8  ; off the top of memory: back to the start of the ring
.pumpPublish:
    ld (musicEndPage+1), a

    ; If the timer is stopped, start it: there's a page to play now. This covers
    ; both priming and the ring having run dry during the copy.
    ld hl, musicPriming
    ld a, (hl)
    or a
    jp z, pumpDrainLoop
    ld (hl), 0
    ld bc, CTC_MUSIC_CHANNEL
    ld a, $85              ; timer, /16, interrupt on, time constant follows
    out (c), a
    ld a, (_musicTC)
    out (c), a
    jp pumpDrainLoop

; A = the FIFO page to use after a transfer that ended at page A: the same one,
; unless that's past the end.
.pumpFifoWrap:
    and FIFO_PAGES - 1
    or MUSIC_FIFO >> 8
    ret

; Scale the ring page before page D by the volume, about the DAC's centre. With
; the volume as a fraction v of 256, (s - 128) * v + 128 is s * v + 128 * (1 - v),
; and the first part is the high byte of a multiplication. Keeps D. 48T a byte,
; or 21T at zero, where it stays while the music is off.
.pumpScale:
    ld h, d
    dec h
    ld l, 0
    push de
    ld a, (_musicVolume)
    or a
    jr z, pumpSilence
    ld c, a
    srl a
    neg
    add a, $80
    ld b, a                ; 128 - volume / 2
.pumpScaleLoop:
    ld d, (hl)
    ld e, c
    mul d, e
    ld a, d
    add a, b
    ld (hl), a
    inc l
    jp nz, pumpScaleLoop
    pop de
    ret

.pumpSilence:
    ld (hl), $80
    ld d, h
    ld e, 1
    ld bc, 255
    ldir
    pop de
    ret

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; void musicReset(void) - empty the buffers. The CTC channel must be stopped;
; the pump starts it once there's enough to play.

PUBLIC _musicReset
_musicReset:
    ld a, MUSIC_FIFO >> 8
    ld (fifoRead), a
    ld (fifoWrite), a
    xor a
    ld (fifoPages), a
    ld hl, MUSIC_RING
    ld (musicPtr+1), hl
    ld a, h
    ld (musicEndPage+1), a
    ld (hl), $80           ; musicHalt may use this before anything has played
    ld (musicPriming), a   ; any non-zero value
    ret

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; void musicHalt(void) - stop playing, then bring the DACs it was using back to
; their centre a step at a time (under 4 ms), since jumping there would click.

PUBLIC _musicHalt
_musicHalt:
    ld bc, CTC_MUSIC_CHANNEL
    ld a, $03              ; reset: stops the timer and its interrupt. It's this
    out (c), a             ; channel's alone, unlike NextReg $C5 (see ctc-ro.asm)

    ld a, (_musicSecondPort)
    ld c, a                ; only the low byte of a DAC's port matters
    ld hl, (musicPtr+1)
    ld a, l                ; Start from the last byte played, the one before the
    or a                   ; pointer. The exception is at the start of a page: the
    jr z, musicHaltStart   ; pump may have refilled the page before it, so use the
    dec l                  ; next byte to play, which will be close enough.
.musicHaltStart:
    ld a, (hl)
.musicHaltLoop:
    cp $80
    ret z
    jr c, musicHaltUp
    dec a
    dec a
.musicHaltUp:
    inc a
    out (MUSIC_DAC_PORT), a
    out (c), a
    ld b, 60
.musicHaltDelay:
    djnz musicHaltDelay
    jr musicHaltLoop

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; word musicBuffered(void) - bytes read from the card but not yet played

PUBLIC _musicBuffered
_musicBuffered:
    ld hl, 0               ; if the timer is stopped, the ring is empty
    ld a, (musicPriming)
    or a
    jr nz, musicBufferedFifo

    ld hl, (musicPtr+1)    ; a single instruction, so the ISR can't split it
    ld a, (musicEndPage+1)
    sub h                  ; pages from the one that's playing to the next to fill
    jr z, musicBufferedWrap ; (the same page: the ring is full)
    jr nc, musicBufferedRing
.musicBufferedWrap:
    add a, RING_PAGES
.musicBufferedRing:
    ld h, a
    xor a                  ; less what has been played of this page:
    sub l                  ; HL = pages * 256 - L
    ld l, a
    ld a, h
    sbc a, 0
    ld h, a

.musicBufferedFifo:
    ld a, (fifoPages)
    add a, h
    ld h, a
    ret
