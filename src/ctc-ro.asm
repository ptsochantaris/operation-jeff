SECTION PAGE_28_POSTISR

; CTC audio sample player - the pure code half (no self-modification of its own,
; no data), so it lives in bank 28 to save the always-mapped code_compiler
; region. The ISR lives in ctc-rw.asm with its state in its operands: the handler
; self-modifies, which bank 28 cannot do (Layer 2 write-through would send the
; store to VRAM), and it is hot enough to be worth the always-mapped bytes.
; The routines here are only called from mainline code with bank 28 mapped.
;
; CTC channel 0 timer recipe (see interrupts-ro.asm for the IM2 wiring):
; CTC clock is a constant 28 MHz (unaffected by NextReg 0x07 / turbo). Timer
; mode, /16 prescaler -> rate = 28e6 / 16 / TC. Channel 0 (port 0x183B),
; interrupt = NextReg 0xC5 bit0, IM2 vector slot 3. Matches em00k/playwav32.
;
; Control word 0x85 = %1000 0101:
;   b7=1 interrupt enable   b6=0 timer mode      b5=0 /16 prescaler
;   b4=0 edge (n/a)         b3=0 auto-trigger    b2=1 time constant follows
;   b1=0 NO reset           b0=1 control word
; NOTE: setting b1 (software reset) holds the channel reset on the Next so it
; never counts.
;
; NextReg 0xC5 writes every channel's interrupt enable, and it's the same bit as
; the control word's b7, so whichever was written last counts. Channel 1 plays the music (stream-rw.asm), so everything
; written to 0xC5 keeps bit 1 set. That's harmless when no music is playing, as
; the channel is stopped then.

GLOBAL _sampleActive
GLOBAL ctcPtr, ctcStop, ctcEndLo, ctcEndHi ; the ISR's SMC slots (ctc-rw.asm)

CTC_AUDIO_CHANNEL equ 0x183b

; void startSample(word source, word length, byte tc) __z88dk_callee __smallc
PUBLIC _startSample
_startSample:
    pop hl                ; return address
    pop bc                ; time constant (in C)
    pop de                ; length (not zero)
    ex (sp), hl           ; HL = source, return address back on stack

    ; Everything below is state the ISR reads, so it goes up under di. A sample
    ; already playing would otherwise slip an interrupt between these stores and
    ; write its own (stale) pointer over the new one.
    di
    ld (ctcPtr+1), hl     ; prime the handler's pointer operand
    ld a, h
    add hl, de            ; end = source + length
    cp h                  ; does it end in the page it starts in? (the loads below
    ld a, l               ; keep the flags)
    ld (ctcEndLo+1), a
    jr z, startSampleStop ; if so, the first stop is the end of the sample...
    xor a                 ; ...and otherwise it's the end of the page
.startSampleStop:
    ld (ctcStop+1), a
    ld a, h
    ld (ctcEndHi+1), a
    ld a, 1
    ld (_sampleActive), a
    ld e, c
    ld bc, CTC_AUDIO_CHANNEL
    ld a, 0x85            ; timer, /16, int enable, TC follows, no reset
    out (c), a
    out (c), e            ; per-effect rate (28MHz/16/TC)
    nextreg 0xC5, 3       ; enable CTC channel 0 interrupt (and keep the music's)
    ei
    ret

PUBLIC _stopAudioTimer
_stopAudioTimer:
    nextreg 0xC5, 2      ; mask CTC channel 0 interrupt (but not the music's)
    ld bc, CTC_AUDIO_CHANNEL
    ld a, 0x03           ; control word + software reset (halts the channel)
    out (c), a
    xor a
    ld (_sampleActive), a
    ret
