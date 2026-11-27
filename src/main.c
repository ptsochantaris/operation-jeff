#include "base.h"

int main(void) {
  ZXN_NEXTREG(REG_TURBO_MODE, 3);
  ZXN_NEXTREGA(REG_PERIPHERAL_3, RP3_DISABLE_CONTENTION | RP3_ENABLE_TURBOSOUND | RP3_ENABLE_SPECDRUM);

  esxDosRomSetup(); // Must happen before inerrupt setup
  copperInit();
  setupScreen();
  initTilemap();

  // initStats takes several seconds: NextOS stalls on the first file write of
  // a session (see stats.c), so show that the game hasn't hung. 11 glyphs, 4 px
  // apart, centred on the 320x256 screen.
  print("POWERING UP", 159 - ((4*11) >> 1), 126, HUD_BLACK);
  initStats();

  setupInterrupts();
  loadSprites(); // must happen after interrupt setup

  // The title has to be decompressed at boot anyway, so do it into the prefetch
  // pages: the cold-boot cost is one extra DMA blit, and in exchange the copy
  // stays tagged for the rest of the session, making every info->title toggle
  // (and every return from game over) a blit instead of a decompress.
  prefetchTitleScreen();

  while(1) {
    byte startLevel = menuLoop();
    gameLoop(startLevel);
    gameOverLoop();
  }
}
