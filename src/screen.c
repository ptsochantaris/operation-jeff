#include "base.h"

// used in places where we define clipping boundaries
const byte clipBytes[] = {0,159,0,255};

void layer2box(word x, word y, word width, word height, byte color) __z88dk_callee {
  word ey = y + height;
  layer2HorizonalLine(x, y, width, color);
  layer2HorizonalLine(x, ey, width, color);
  ++y;
  layer2VerticalLine(x, y, ey, color);
  layer2VerticalLine(x + width, y, ey, color);
}

void layer2roundedBox(word x, word y, word width, word height, byte color) __z88dk_callee {
  word ey = y + height;
  layer2VerticalLine(x, y+1, ey, color);
  layer2VerticalLine(x+width, y+1, ey, color);
  layer2HorizonalLine(x+1, y, width-2, color);
  layer2HorizonalLine(x+1, ey, width-2, color);
}

void layer2Clear(byte index) __z88dk_fastcall {
  dmaFillPages(LAYER2_BASE_PAGE, 10, index);
}

void updateMouse(void) __z88dk_fastcall;

void waitOne(void) __z88dk_fastcall {
  updateMouse(); // waits for frame
}

void wait(byte time) __z88dk_fastcall {
  for(byte f=0;f!=time;f++) {
    updateMouse(); // waits for frame
  }
}

// paletteBuffer lives in the scratch page (utility.h). Decompressing into it
// needs the compressed palette mapped as well, and the only slot free for that
// is MMU3 itself - MMU1/MMU2 may be playing a sample (nextLevel loads the level
// palette under the siren). So the DMA first copies the compressed palette into
// the scratch page by physical address, and the decompress runs within it.
void loadPaletteBuffer(const struct ResourceInfo *restrict compressedPalette) __z88dk_fastcall {
  dmaCopyPhysical(compressedPalette->page, (byte *)compressedPalette->resource,
                  SCRATCH_PAGE, paletteStage, compressedPalette->length);
  byte previousMmu3 = mmu3Borrow(SCRATCH_PAGE);
  decompressZX0(paletteStage, paletteBuffer);
  mmu3Return(previousMmu3);
  waitOne();
}

void stashPalette(byte paletteMask) __z88dk_fastcall {
  selectPalette(paletteMask);
  byte previousMmu3 = mmu3Borrow(SCRATCH_PAGE);
  layer2StashPalette(paletteBuffer);
  mmu3Return(previousMmu3);
}

void setPaletteCeiling(word numColors, byte shift) __preserves_regs(iyh,iyl) __z88dk_callee __smallc;
void setPaletteFloor(word numColors, byte shift) __preserves_regs(iyh,iyl) __z88dk_callee __smallc;

void flashPaletteUp(void) __z88dk_fastcall {
  stashPalette(1);
  setPaletteFloor(nonHudPaletteColourCount, 2);
  setPaletteFloor(nonHudPaletteColourCount, 5);
  setPaletteFloor(nonHudPaletteColourCount, 6);
}

void fadeToWhite(void) __z88dk_fastcall {
  stashPalette(1);
  for(byte shift=0; shift < 7; ++shift) {
    setPaletteFloor(nonHudPaletteColourCount, shift);
    wait(2);
  }
}

void flashPaletteDown(void) __z88dk_fastcall {
  for(byte shift=8; shift > 0; --shift) {
    setPaletteFloor(nonHudPaletteColourCount, shift-1);
  }
}

void fadePaletteDown(byte paletteMask, byte framesPerFade, byte cycleUlaPalette) __z88dk_callee {
  stashPalette(paletteMask);

  for(byte shift=8; shift > 0; --shift) {
    setPaletteCeiling(256, shift-1);

    if(cycleUlaPalette) {
      cycleGrayPalette();
      selectPalette(paletteMask);
    }

    wait(framesPerFade);
  }
}

void fadeExistingPaletteUp(void) __z88dk_fastcall {
  for(byte shift=0; shift != 8; ++shift) {
    setPaletteCeiling(256, shift);
    waitOne();
  }
}

void fadePaletteUp(const struct ResourceInfo *restrict compressedPalette, byte paletteMask) __z88dk_callee {
  selectPalette(paletteMask);
  loadPaletteBuffer(compressedPalette);
  fadeExistingPaletteUp();
}

void uploadPalette(const struct ResourceInfo *restrict compressedPalette, word numBytes, byte palette) __z88dk_callee {
  selectPalette(palette);
  loadPaletteBuffer(compressedPalette);
  
  z80_outp(0x243b, REG_PALETTE_VALUE_16);
  dmaPageToPort(SCRATCH_PAGE, paletteBuffer, 0x253b, numBytes);
}

void setupLayers(byte mode) __z88dk_fastcall {
  ZXN_NEXTREGA(0x15, 0x23 | (mode << 2)); // 0'0'1'000'1'1 - Hires mode, index 127 on top, sprite window clipping over border, SLU priorities, over border, visible
}

// Which screen (if any) currently sits in the prefetch pages. Must be tagged
// with a statically-allocated slice pointer (e.g. levelInfo[n].level.screens),
// never a stack copy, or the tag will not match at loadScreen time.
static const struct ResourceInfo *prefetchedScreens = NULL;

// Decompress the ten pages of a screen slice into consecutive pages starting at
// basePage. Source asset page is banked in via MMU1, destination via MMU2, so
// this must not run while a sample is playing.
static void decompressScreen(const struct ResourceInfo *restrict slice, byte basePage) __z88dk_callee {
  for(byte page=basePage; page!=(basePage+10); ++page, ++slice) {
    ZXN_WRITE_MMU2(page);
    ZXN_WRITE_MMU1(slice->page);
    decompressZX0((byte *)slice->resource, (byte *)0x4000);
    waitOne();
  }
}

// Decompress a screen into the prefetch pages so a later loadScreen of the same
// slice becomes a fast DMA blit. Call this somewhere the ~5-12 frame cost is
// invisible (e.g. while the player reads the end-of-level stats). NOTE: uses
// MMU1/MMU2, so - like loadScreen - it must not run while a sample is playing.
void prefetchScreen(const struct ResourceInfo *restrict slice) __z88dk_fastcall {
  prefetchedScreens = slice;
  decompressScreen(slice, PREFETCH_BASE_PAGE);
}

void loadScreen(const struct ResourceInfo *restrict slice) __z88dk_fastcall {
  if(slice != prefetchedScreens) {
    decompressScreen(slice, LAYER2_BASE_PAGE);
    return;
  }
  // already decompressed into the prefetch pages - blit them across, all 80K in
  // one physical transfer, so unlike the decompress this touches no MMU slot
  dmaCopyPages(PREFETCH_BASE_PAGE, LAYER2_BASE_PAGE, 10);
}

  /*
  // apply mask to layer 2
  for(byte page=18; page!=28; ++page) {
    ZXN_WRITE_MMU2(page);
    byte *i = (byte *)0x4000;
    const byte *end = (byte *)0x6000;
    for(; i < end; ++i) {
      if(*i == 0) *i = HUD_MASK;
    }
  }
  */

void configLayer2(word writeThroughEnable) __z88dk_fastcall {
  // https://wiki.specnext.dev/Layer_2
  z80_outp(__IO_LAYER_2_CONFIG, IO_123B_SHOW_LAYER_2 | writeThroughEnable);
}

// The orange the title screen's background quantises down to, which is also
// the one the HUD keeps at index 250 - see hudPalette in hud.c. Not static:
// floodPaletteWithBootColour in graphics-ro.asm reads it too.
const byte bootColour[] = { COLOR9(7, 4, 0) };

// Near-black for the save data message (stats.c), in the HUD's black slot.
static const byte bootTextColour[] = { COLOR9(1, 0, 0) };

void setupScreen(void) __z88dk_fastcall {
  configLayer2(1);

  // Clear L2 to avoid loading screen flicker. Clearing to index 0 would leave
  // the screen entirely transparent (see the reg 0x14 write below) until
  // menuMode blacks the ULA out, letting the ULA's boot state - white paper -
  // flash through while the sprites, high scores and title screen load.
  // Borrow the HUD's orange slot and clear to that instead: it is the same
  // orange the title artwork uses for its background, so the boot gap and the
  // menu share one backdrop and the title only has to bring in its lettering.
  // The HUD's black slot gets a colour too, for the save data message. Nothing
  // else on the boot path writes the layer 2 palette, and the menu floods it all
  // with the boot colour before the title comes in, which hides the message too.
  selectPalette(1); // L2 first palette
  writeColourToIndex(bootColour, HUD_ORANGE);
  writeColourToIndex(bootTextColour, HUD_BLACK);
  layer2Clear(HUD_ORANGE);

  // Set res https://wiki.specnext.dev/Layer_2_Control_Register
  ZXN_NEXTREG(0x70, 0x10); // 320x256 8bpp

  // The NEX loader already leaves Layer 2 at 16K bank 9 (where it put the loading
  // screen), and everything drawing through LAYER2_BASE_PAGE relies on it. Say so
  // explicitly, because the DMA's X,Y addressing (layer2fillDma) reads this
  // register, rather than our constant, to find the screen.
  _Static_assert(LAYER2_BASE_PAGE == 9 * 2, "NextReg 0x12 below must name LAYER2_BASE_PAGE's bank");
  ZXN_NEXTREG(0x12, 9); // a literal: the macro pastes it into a nextreg instruction

  // Clipping https://wiki.specnext.dev/Clip_Window_Layer_2_Register
  writeNextReg(0x18, clipBytes, CLIPBYTES_LEN);

  // L2 transparency index as 0
  ZXN_NEXTREG(0x14, 0);

  // ULAnext ink mode
  ZXN_NEXTREG(REG_ULANEXT_PALETTE_FORMAT, 127);
}

// layer2circleFill and its corner tables now live in asm: the routine and its
// state in graphics-rw.asm, the width tables in graphics-ro.asm (bank 28). The
// prototype in screen.h is unchanged, so call sites are untouched. sdcc spent 318
// bytes plus a 16-byte always-mapped pointer array on this; the asm merges rows
// that share a width and colour into single fills instead of one hline each.

void printWithBackground(byte *text, word x, byte y, byte textColor, byte bgColor) __z88dk_callee {
  layer2fill(x, y, strlen(text) * 4 - 1, 5, bgColor);
  print(text, x, y, textColor);
}