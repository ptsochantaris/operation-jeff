#include "base.h"

static const byte gameClipBytes[] = {8,159,16,255};

void setSpriteGameClipping(void) __z88dk_fastcall {
  writeNextReg(0x19, gameClipBytes, 4);
}

void setSpriteMenuClipping(void) __z88dk_fastcall {
  writeNextReg(0x19, clipBytes, CLIPBYTES_LEN);

  for(byte f=0; f!=127; ++f) {
    hideSprite(f);
  }
}

// For the title, info, end of level and game over screens
const struct ResourceInfo menuSprites[] = SPRITE_SHEET(Menu);

static const struct ResourceInfo spritePalette = R_default_nxp_zx0;
static const byte flashColour[] = { COLOR9(7, 7, 7) };

// Every sheet uses the same palette, but loading one always uploads it again, as
// that's what ends flashSprites. Each half is decompressed into a spare page
// through MMU1/MMU2, so - like loadScreen - this must not run while a sample is
// playing. It also overwrites paletteBuffer, and leaves the sprite palette selected.
void loadSprites(const struct ResourceInfo *restrict half) __z88dk_fastcall {
  ZXN_NEXTREG(REG_SPRITE_TRANSPARENCY_INDEX, 0); // sprite palette index 0 is transparent
  z80_outp(__IO_SPRITE_SLOT, 0); // upload from pattern 0; each half carries on from the last

  ZXN_WRITE_MMU2(SPRITE_STAGE_PAGE);
  for(byte f=0; f!=2; ++f, ++half) {
    ZXN_WRITE_MMU1(half->page);
    decompressZX0((byte *)half->resource, (byte *)0x4000);
    dmaPageToPort(SPRITE_STAGE_PAGE, (byte *)0x4000, __IO_SPRITE_PATTERN, 0x2000);
  }

  uploadPalette(&spritePalette, 512, 2);
}

// Turn all the sprites white, until the next loadSprites. Index 0 turns white too,
// but it stays transparent, as that goes by index rather than colour. It doesn't
// use any MMU slots, so a sample can be playing. Leaves the sprite palette selected.
void flashSprites(void) __z88dk_fastcall {
  floodPalette(flashColour, 2);
}
