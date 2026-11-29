SECTION PAGE_28_POSTISR

GLOBAL frameFlag                       ; mutable state (interrupts-rw.asm)
GLOBAL musicPump, _musicActive         ; stream-ro.asm, stream-rw.asm

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
; Wait for the next ULA frame interrupt. Plain `halt` is no longer safe once the
; CTC audio timer runs (it wakes ~16000x/sec), so we halt in a loop until the
; ULA-driven frameFlag actually changes. Preserves all registers.
;
; This is also where the music gets pumped: before the wait, so that it uses time
; the game has finished with. The flag is read first, so a frame that starts
; during the pump still counts (the music's interrupts end the halt promptly).

PUBLIC _waitFrame
_waitFrame:
    push af
    push hl
    ld hl, frameFlag
    ld a, (_musicActive)
    or a
    ld a, (hl)           ; keeps the flags
    call nz, pumpBeforeWait
.waitFrameLoop:
    halt
    cp (hl)
    jr z, waitFrameLoop
    pop hl
    pop af
    ret

.pumpBeforeWait:
    push af
    push bc
    push de
    push hl
    push iy
    call musicPump
    pop iy
    pop hl
    pop de
    pop bc
    pop af
    ret

PUBLIC _setupInterrupts
_setupInterrupts:
    xor a
    ld i, a
    nextreg 0xC0, 9      ; HW IM2 (b0) + stackless (b3); vector LSB high bits = 0
    nextreg 0xC4, 1      ; enable ULA frame interrupt
    nextreg 0xC5, 0      ; CTC channel interrupts off (armed later)
    nextreg 0xC6, 0      ; UART interrupts off
    nextreg 0xC8, 0xFF   ; clear pending ULA/line status
    nextreg 0xC9, 0xFF   ; clear pending CTC status
    nextreg 0xCA, 0xFF   ; clear pending UART status
    ; DMA interrupt routing: which interrupts may break into a running DMA
    ; transfer. Only the music's may, or it would lose samples to every long
    ; transfer. READ THE IM2 NOTE at the top of dma-ro.asm before changing these:
    ; under DI, a pending interrupt selected here stops any DMA from running.
    nextreg 0xCC, 0      ; no DMA-interrupt 0 routing (ULA, line, NMI)
    nextreg 0xCD, 2      ; CTC channel 1, the music (files.c sets this too)
    nextreg 0xCE, 0      ; no DMA-interrupt 2 routing (UARTs)
    im 2
    ei
    ret
