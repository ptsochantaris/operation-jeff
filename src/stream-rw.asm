SECTION code_compiler

; Always-mapped half of the music streamer: the CTC channel 1 ISR (which
; self-modifies, like the sample one in ctc-rw.asm), the state it shares with
; the pump in stream-ro.asm, and the two OS calls that start and stop a stream
; (the ROM covers bank 28 while they run).
;
; The path of a byte of music:
;
;   SD card -> 8K FIFO in MUSIC_FIFO_PAGE -> 1.25K ring at MUSIC_RING -> DAC
;             (pump: whole sectors)         (pump: 256-byte pages)    (ISR)
;
; The FIFO rides out a slow card. The ring is what the ISR reads, so it has to
; stay mapped whatever else is going on. Neither uses MMU1/MMU2, which belong to
; the sound effect samples and the image decompressor.

; The top five 256-byte pages of memory. Being absolute, they're page-aligned,
; which the linker can't promise a label (see base.asm). Nothing else may use
; them: REGISTER_SP in zpragma.inc starts the stack just below.
;
; The pump only ever adds whole pages, so the ring can only run dry at the end of
; one, and the ISR only has to check for that there. It can't refill the page
; that's playing, so a pump leaves at least four whole pages (64 ms) to play.
MUSIC_RING equ $FB00

; DACs B (left) and C (right) at once. The samples use $DF, which is A and D, and
; the hardware adds each side's pair together, so the two mix by themselves.
;
; Where no samples can play, the music goes to $DF as well, which makes it twice
; as loud (+6dB). See _musicSecondPort.
MUSIC_DAC_PORT equ $B3

CTC_MUSIC_CHANNEL equ $193B            ; channel 1; see ctc-ro.asm for the recipe

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; CTC channel 1 ISR: play one byte from the ring. IM2 vector slot 4, in base.asm.
;
; This runs 16055 times a second, so it's worth shaving: 111T, down from 144T
; when it kept its pointer in HL and checked for an empty ring on every byte. The
; pointer is now the operand of the load, and most of the time only its low byte
; changes, so A is the only register that needs saving.

PUBLIC musicHandler, musicPtr, musicEndPage

musicHandler:
    push af

musicPtr:
    ld a, (MUSIC_RING)     ; SMC: the next byte to play
    out (MUSIC_DAC_PORT), a
    DB $D3                 ; out (n), a
PUBLIC _musicSecondPort
_musicSecondPort:
    DB MUSIC_DAC_PORT      ; SMC: n, set by playMusic. Either $DF, or the first port
                           ; again, where writing the same value changes nothing
    ld a, (musicPtr+1)
    inc a
    ld (musicPtr+1), a     ; keeps the flags from the inc
    jr z, musicNextPage
.musicDone:
    pop af
    ei
    reti

    ; cold tails
.musicNextPage:
    ld a, (musicPtr+2)
    inc a
    jr nz, musicPageReady
    ld a, MUSIC_RING >> 8  ; off the top of memory: back to the start of the ring
.musicPageReady:
    ld (musicPtr+2), a
musicEndPage:
    cp MUSIC_RING >> 8     ; SMC: the page the pump will fill next
    jr nz, musicDone

    ; The pump has fallen behind, and there's nothing left to play. Stop the timer,
    ; holding the DAC where it is, until the pump has enough to start it again.
    push bc
    push hl
    ld bc, CTC_MUSIC_CHANNEL
    ld a, $03              ; reset: stops this channel and its interrupt
    out (c), a
    ld (musicPriming), a   ; any non-zero value
    ld hl, (_musicUnderruns)
    inc hl
    ld (_musicUnderruns), hl
    pop hl
    pop bc
    jr musicDone

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; State. Apart from the operands above, the ISR only touches musicPriming and
; _musicUnderruns. The FIFO only holds whole pages too, so the high bytes of its
; addresses (with its page at MMU3) are all that's needed.

PUBLIC _musicActive, _musicTC, _streamSectors, _musicVolume, _musicFade
PUBLIC musicPriming, fifoRead, fifoWrite, fifoPages

_musicActive:   DB 0       ; a stream is open, and the pump should run
_musicTC:       DB 109     ; CTC time constant, chosen by initMusic
musicPriming:   DB 0       ; non-zero = the CTC is stopped and the ring is empty,
                           ; until the FIFO has enough to start (or restart)
_musicVolume:   DB 255     ; 0-255, applied on the way into the ring
_musicFade:     DB 0       ; added to the volume by every pump, as far as 0 or 255
_streamSectors: DW 0       ; sectors still to come from the open stream
fifoRead:       DB 0       ; the page to copy to the ring next
fifoWrite:      DB 0       ; the page the next sector starts at
fifoPages:      DB 0       ; how many pages it holds, up to 32

; Diagnostics, shown on the title screen when MUSIC_DEBUG is set (stream.h)
PUBLIC _musicUnderruns, _musicWaits, _musicErrors
_musicUnderruns: DW 0      ; times the ring ran dry
_musicWaits:     DW 0      ; pumps that found the card not ready
_musicErrors:    DW 0      ; bad data tokens, and streams that failed to reopen

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; The streaming calls. Only files.c may call these, with the ROM paged in.

GLOBAL __esx_stream_card_flags         ; z88dk's: set by esx_disk_filemap

; byte diskStreamStart(const struct esx_filemap_entry *entry) __z88dk_fastcall
; Returns 1 if the stream opened. z88dk's esx_disk_stream_start would also wait
; for the card to find the data, with interrupts off and so with all the audio
; stopped. Bit 7 of the flags (NextZXOS 2.01 on) leaves that wait to the pump.
PUBLIC _diskStreamStart
_diskStreamStart:
    push ix                ; sdcc's frame pointer
    ld e, (hl)
    inc hl
    ld d, (hl)
    inc hl
    ld c, (hl)
    inc hl
    ld b, (hl)
    inc hl
    push bc
    pop ix                 ; IXDE = card address
    ld c, (hl)
    inc hl
    ld b, (hl)             ; BC = sectors (SD streams ignore it, and never end)
    ld a, (__esx_stream_card_flags)
    or $80
    rst $08
    DB $86                 ; DISK_STRMSTART
    pop ix
    ld l, 1
    ret nc
    dec l
    ret

; void diskStreamEnd(void) __z88dk_fastcall
PUBLIC _diskStreamEnd
_diskStreamEnd:
    push ix
    ld a, (__esx_stream_card_flags)
    rst $08
    DB $87                 ; DISK_STRMEND
    pop ix
    ret
