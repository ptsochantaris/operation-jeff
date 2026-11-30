#include "base.h"

int main(void) {
  ZXN_NEXTREG(REG_TURBO_MODE, 3);
  ZXN_NEXTREGA(REG_PERIPHERAL_3, RP3_DISABLE_CONTENTION | RP3_ENABLE_TURBOSOUND | RP3_ENABLE_SPECDRUM);

  esxDosRomSetup(); // Must happen before inerrupt setup
  copperInit();
  setupScreen();
  initTilemap();
  initStats();
  initMusic(); // while interrupts are still off, as there's nothing for it to hold up
  setupInterrupts();
  loadSprites(menuSprites); // must happen after interrupt setup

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
