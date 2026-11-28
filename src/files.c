#include "base.h"

static byte previousMmu1;

static void prepareForEsxCall(void) __z88dk_fastcall {
    // Disable interrupts for the whole ROM-paged window: the ULA ISR's
    // inputHandler calls into bank 28 (clampMouse*/joystickSpeed*), which is
    // displaced by the ROM we page in below.
    saveAndDisableInterrupts();

    // Abort any DMA operation, just in case it's accessing pages 0 or 1.
    dmaReset();

    // disable write-through
    configLayer2(0);

    // page in ROM
    previousMmu1 = ZXN_READ_MMU1();
    ZXN_WRITE_MMU0(255);
    ZXN_WRITE_MMU1(255);

    errno = 0;
}

static void completedEsxCall(void) __z88dk_fastcall {
    errno = 0;

    // page out ROM
    ZXN_WRITE_MMU0(28);
    ZXN_WRITE_MMU1(previousMmu1);

    // re-enable write-through
    configLayer2(1);

    restoreInterrupts();
}

void esxDosRomSetup(void) __z88dk_fastcall {
    // Normally ROM is paged out, but when we page it in we want it to
    // be the ROM3 (i.e. valilla 48k speccy) which esxdos API requires
    z80_outp(0x1FFD, 1 << 2); // high bit
    z80_outp(0x7FFD, 1 << 4); // low bit

    ZXN_WRITE_MMU0(28);
}

byte isFileIncomplete(const char *restrict filename, word size) __z88dk_callee {
    byte incomplete = 0;

    prepareForEsxCall();
    byte handle = esx_f_open(filename, ESX_MODE_READ | ESX_MODE_OPEN_EXIST);
    if(errno) {
        // Any other error says nothing about the file, and reporting it as
        // missing could get a good one overwritten.
        incomplete = (errno == ESX_ENOENT);
    } else {
        struct esx_stat stsx;
        if(!esx_f_fstat(handle, &stsx)) {
            incomplete = (stsx.size < size);
        }
        esx_f_close(handle);
    }
    completedEsxCall();

    return incomplete;
}

// The first time in a session that NextZXOS has to allocate space for a file, it
// can stall: 14 to 70 seconds at 28MHz on the two cards measured.
// Overwriting space a file already has doesn't, hence the split between this and
// transferData. Truncating (OPEN_CREAT_TRUNC) gives up that space, so it would
// bring the stall back for every session's first save.
void createFile(void *src, word len, const char *restrict filename) __z88dk_callee {
    prepareForEsxCall();
    byte handle = esx_f_open(filename, ESX_MODE_WRITE | ESX_MODE_OPEN_CREAT);
    if(!errno) {
        esx_f_write(handle, src, len);
        esx_f_close(handle);
    }
    completedEsxCall();
}

void transferData(void *data, word offset, word len, const char *restrict filename, byte mode) __z88dk_callee {
    prepareForEsxCall();
    byte handle = esx_f_open(filename, mode | ESX_MODE_OPEN_EXIST);
    if(!errno) {
        struct esx_stat stsx;
        // Seeking past the end stops there without an error, so check the size
        // rather than end up in the wrong place.
        if(!esx_f_fstat(handle, &stsx) && stsx.size >= offset + len) {
            esx_f_seek(handle, offset, ESX_SEEK_SET);
            if(!errno) {
                if(mode == ESX_MODE_WRITE) {
                    esx_f_write(handle, data, len);
                } else {
                    esx_f_read(handle, data, len);
                }
            }
        }
        esx_f_close(handle);
    }
    completedEsxCall();
}
