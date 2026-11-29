SECTION code_compiler

; Always-mapped half of the CTC audio module: the sample ISR. The handler used to
; live in bank 28 alongside the rest of the player, but it is among the most
; executed code in the game (8000 interrupts/sec for zap/siren, 16000 for the
; sting), and moving it here lets it keep its state in its own operands -
; impossible in bank 28, where Layer 2 write-through (configLayer2(1)) sends any
; store to VRAM instead of the code.
;
; Measured with z88dk-ticks, in T-states per interrupt: 183 in bank 28, 151 with
; its state in its operands, and now 107:
;   - The pointer is the operand of ld a,(nn), and only its low byte changes most
;     of the time, as in the music's ISR (stream-rw.asm). So A is the only
;     register that needs saving.
;   - One compare on that low byte catches both the end of a page and the end of
;     the sample, because only one of them can be next. It starts out as 0, for
;     the end of the page, and becomes the low byte of the end address once the
;     sample reaches its last page.
;
; The SMC slots are PUBLIC because _startSample (ctc-ro.asm) primes them. Bank 28
; writing into code_compiler like this is the same trick _print already uses for
; the glyph ink.

GLOBAL _sampleActive

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; CTC channel 0 ISR: stream one PCM byte to the DAC, advance, and stop at the
; end. Wired into IM2 vector slot 3 by the table in base.asm.

SAMPLE_DAC_PORT equ $DF    ; SpecDrum/covox DAC. Only the low byte of the port counts

PUBLIC ctcAudioHandler, ctcPtr, ctcStop, ctcEndHi, ctcEndLo

ctcAudioHandler:
    push af

ctcPtr:
    ld a, (0)              ; SMC: the next byte to play
    out (SAMPLE_DAC_PORT), a
    ld a, (ctcPtr+1)
    inc a
    ld (ctcPtr+1), a
ctcStop:
    cp 0                   ; SMC: the low byte to stop and check at
    jr z, ctcCheck         ; 1 in 256 at most, so the hot path falls through (7T)
.ctcSampleDone:
    pop af
    ei
    reti

    ; cold tail
.ctcCheck:
    or a
    jr nz, ctcSampleEnd    ; not the end of a page, so it's the end of the sample
    ld a, (ctcPtr+2)
    inc a
    ld (ctcPtr+2), a
ctcEndHi:
    cp 0                   ; SMC: high byte of the end address
    jr nz, ctcSampleDone
ctcEndLo:
    ld a, 0                ; SMC: low byte of the end address
    or a
    jr z, ctcSampleEnd     ; the sample ended with the page
    ld (ctcStop+1), a      ; this is the last page, so stop at the end instead
    jr ctcSampleDone

    ; The pointer is left one past the end, which is harmless: _startSample always
    ; primes it again.
.ctcSampleEnd:
    nextreg 0xC5, 2        ; stop the CTC interrupt (but not the music's)
    xor a
    ld (_sampleActive), a
    jr ctcSampleDone
