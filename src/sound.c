#include "base.h"

// nextreg 0x09 bits 7:5 force AY 2/1/0 to mono (only the telegraph sets one)
#define AY_MONO_BITS 0xE0

void ayStopAllSound(void) __z88dk_fastcall {
    ZXN_NEXTREGA(REG_PERIPHERAL_4, ZXN_READ_REG(REG_PERIPHERAL_4) & ~AY_MONO_BITS);
    for(byte ayChip=0; ayChip!=3; ++ayChip) {
        ayChipSelect(ayChip);
        for(byte channel=0; channel!=3; ++channel) {
            aySetAmplitude(channel, 0x0);
            aySetMixer(channel, 0, 0);
        }
    }
}
