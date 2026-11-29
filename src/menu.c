#include "base.h"

static byte menuInfoMode = 0;

byte inputDelay = 0;

static byte shouldFadeTitle = 0;
static const struct ScreenInfo titleInfo = SCREEN_ARRAY(title);
static void loadTitleScreen(void) __z88dk_fastcall {
  if(shouldFadeTitle) {
    fadePaletteDown(1, 1, 0);
  } else {
    // Cold boot: the screen is still the flat orange field setupScreen left
    // behind, and the palette under it is still the loading screen's. Flatten
    // it to that same orange so the blit below lands unseen - blacking it out
    // would hide the blit just as well, but at the cost of a black flash.
    floodPaletteWithBootColour(1);
  }
  loadScreen(titleInfo.screens);
  if(shouldFadeTitle) {
    fadePaletteUp(&titleInfo.palette, 1);
  } else {
    uploadPalette(&titleInfo.palette, 256, 1);
    shouldFadeTitle = 1;
  }
}

// Decompress the title screen into the prefetch pages so the next
// loadTitleScreen is a DMA blit. titleInfo is file-static, so its screens
// pointer is stable and will still match at loadScreen time.
void prefetchTitleScreen(void) __z88dk_fastcall {
  prefetchScreen(titleInfo.screens);
}

static const struct ScreenInfo infoInfo = SCREEN_ARRAY(info);
static void loadInfoScreen(void) __z88dk_fastcall {
  fadePaletteDown(1, 1, 0);
  loadScreen(infoInfo.screens);
  fadePaletteUp(&infoInfo.palette, 1);
}

static void setupTitle(void) __z88dk_fastcall {
  loadTitleScreen();
  setupTitleLeds();
  menuInfoMode = 0;

  word x = 160 - ((4*18) >> 1);
  sprintf(textBuf, "HIGH SCORE %07lu", highScores[0].score);
  print(textBuf, x, 12, 4);

  if(currentStats.highestLevel > 0) {
    x = 160 - ((4*33) >> 1);
    sprintf(textBuf, "PRESS C TO CONTINUE FROM LEVEL %02d", currentStats.highestLevel + 1);
    print(textBuf, x, 241, 18);
  }

  ayStopAllSound();
}

static void setupInfo(void) __z88dk_fastcall {
  ulaAttributeClear();
  loadInfoScreen();
  menuInfoMode = 1;
}

void menuMode(void) __z88dk_fastcall {
  copperEffectOff();
  setSpriteMenuClipping();
  setMenuMouse();
  mouseReset();
  setupLayers(0); // SLU
  ulaAttributeClear();
}

byte menuLoop(void) __z88dk_fastcall {
  stopAudioTimer();
  menuMode();
  status(NULL);
  setupTitle();
  restartMusic(&menuMusic); // carries on through the info screen

  byte loopCount = 0;

  // copperEffectCloud(SLOW_CLOUD, CLOUD_FULL);

  while(1) {
    waitOne();

    // if(loopCount % 4 == 0) {
      // copperEffectUpdate();
    // }

    if(!mouseState.handled) {
      mouseState.handled = 1;

      if(menuInfoMode) {
        setupTitle();

      } else {
        return 0; // nextLevel fades the music out
      }
    }

    if(!menuInfoMode) {
      if(++loopCount == 6) {
        cycleGrayPalette();
        loopCount = 0;
#if MUSIC_DEBUG
        showMusicDebug();
#endif
      }
    }

    byte pressed = readKeyboardLetter();
    musicKey(pressed);

    if(inputDelay) {
      --inputDelay;
    } else {
      if(pressed == 'I') {
        inputDelay = SMALL_INPUT_DELAY;
        if(menuInfoMode) {
          setupTitle();
        } else {
          setupInfo();
        }
      } else if(pressed == 'C') {
        inputDelay = SMALL_INPUT_DELAY;
        if(menuInfoMode) {
          setupTitle();
        } else {
          return currentStats.highestLevel;
        }
      }
    }
  }
}
