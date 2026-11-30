#include "base.h"

#if SMALL_INPUT_DELAY < MUSIC_FADE_FRAMES
#error "Pausing needs the music to fade out before any key can end the pause"
#endif

static void nextLevel(byte gameStart) __z88dk_fastcall {
  byte previousLevel = currentStats.level;
  if(previousLevel == 0xFF) { previousLevel = 0; }
  else if(previousLevel >= LEVEL_COUNT) { previousLevel = LEVEL_COUNT - 1; }

  resetBonuses();
  statsProgressLevel();
  stopAudioTimer(); // stop any potential sample, as level loading will use the same buffers

  if(!gameStart) {
    endOfLeveLoop(previousLevel);
  }

  fadeOutMusic(); // the menu's, or the end of level screen's
  fadePaletteDown(1, 1, 0);
  wait(2); // with the fade above, this makes MUSIC_FADE_FRAMES
  stopMusic();

  gameMode();

  byte newLevel = currentStats.level;
  // must pass the global's slice pointer, not the stack copy's, so that it can
  // match the prefetch tag and turn this load into a DMA blit
  loadScreen(levelInfo[newLevel].level.screens);
  loadSprites(levelInfo[newLevel].sprites);

  const struct LevelInfo info = levelInfo[newLevel];
  loadHeightmap(&info.heightmap);

  cueLevelMusic(newLevel);
  playMusic(&levelMusic); // before the siren, which the OS call would hold up
  effectSiren();
  statsInitLevel();

  selectPalette(1);
  loadPaletteBuffer(&(info.level.palette));
  initHud(newLevel); // also stashes it own palette entries

  fadeExistingPaletteUp();

  sprintf(textBuf, "ZONE %02d", newLevel + 1);
  status(textBuf);
}

static void gameMode(void) __z88dk_fastcall {
  ayStopAllSound();
  setSpriteGameClipping();
  setGameMouse();
  setupLayers(2); // SUL
  ulaAttributeClear();
  mouseReset();
}

// The music is always stopped by now. The cheats leave it that way, as nextLevel
// starts whatever comes next.
static void pauseKeys(byte key) __z88dk_fastcall {
  if(keyboardSymbolShiftPressed && keyboardShiftPressed && key == 'N') {
    nextLevel(0);
    return;
  }
  
  if(keyboardSymbolShiftPressed && key >= 48 && key < 58) {
    if(key=='0') {
      key = 8;
    } else {
      key -= 50;
    }
    if(keyboardShiftPressed) {
      key += 10;
    }
    currentStats.level = key;
    nextLevel(0);
    return;
  }

  playMusic(&levelMusic); // from where the pause's fade started
  status("GO");
}

static void randomZap(void) {
  int r = currentStats.zapLocation.z;
  int d = r << 1;

  int x = currentStats.zapLocation.x;
  int low = x - r;
  int high;
  if(low < 8) { 
    low = 8;
    high = 8 + d;
  } else {
    high = x + r;
    if(high > 311) { 
      high = 311;
      low = 311 - d;
    }
  }
  x = low + (random16() % d);

  int y = currentStats.zapLocation.y;
  low = y - r;
  if(low < 8) { 
    low = 8;
    high = 8 + d;
  } else {
    high = y + r;
    if(high > 246) { 
      high = 246;
      low = 246 - d;
    }
  }
  y = low + (random16() % d);

  bombIfPossible(x, y);
}

static void updateZap(void) __z88dk_fastcall {
  const int radius = currentStats.zapLocation.z;
  if(radius == 0) {
    return;
  }

  if(radius > 100) {
    currentStats.zapLocation.z = 0;
    effectBombLightEnd();
    return;
  }

  randomZap();
  currentStats.zapLocation.z++;
  randomZap();
}

void gameLoop(byte startLevel) __z88dk_fastcall {
  srand16(1 + startLevel);
  gameMode();
  setupGameStats();
  if(startLevel > 0) {
    currentStats.level = startLevel - 1; // gets incremented right below
  }

  initJeffs();
  initBombs();

  nextLevel(1);

  byte loopCount = 0;
  byte sixtyHzUpdates = 0;
  byte pause = 0;

  while(1) {
    do {
      waitOne();

      // Everything below moves once an update, so at 60Hz sit out every sixth frame
      // to run at the same speed as at 50Hz. The cursor and music don't stop for it,
      // and the interrupt keeps any clicks. The rate can change at any time, so
      // it's read every time.
      if((ZXN_READ_REG(REG_PERIPHERAL_1) & RP1_RATE_60) && ++sixtyHzUpdates == 5) {
        sixtyHzUpdates = 0;
        waitOne();
      }

      ++currentStats.frames;

      byte pressed = readKeyboardLetter();

      byte musicWasOn = musicOn;
      if(musicKey(pressed)) {
        pressed = 0; // so that it doesn't end a pause
        if(musicOn != musicWasOn) {
          status(musicOn ? "MUSIC ON" : "NO MUSIC"); // 8 characters is the most that fit
        }
      }

      switch(++loopCount) {
        case 1:
          copperEffectUpdate();
          break;

        case 2:
          switch(pressed) {
            case 'Z':
              mouseState.wheel = 1;
              break;

            case 'X':
              mouseState.wheel = -1;
              break;
          }
          break;

        case 4:
          copperEffectUpdate();
          break;

        case 5:
          updateZap();
          break;

        case 6:
          updateStatus();
          loopCount = 0;
          break;
      }

      if(inputDelay) {
        --inputDelay;

      } else {
        if(pause) {
          // It has faded out by now, as no keys are read for longer than that
          // takes. This comes before any key that could end the pause, and does
          // nothing once the music has stopped.
          stopMusic();
        }

        switch(pressed) {
          case 0:
            break;

          case 'Q':
            inputDelay = SMALL_INPUT_DELAY;
            return; // game over

          case 'P':
            if(!pause) { // else fallthrough
              inputDelay = SMALL_INPUT_DELAY;
              pause = 1;
              fadeOutMusic();
              status("PAUSE");
              break;
            }

          default:
            if(pause) {
              inputDelay = SMALL_INPUT_DELAY;
              pause = 0;
              pauseKeys(pressed);
              break;
            }
        }
      }
    } while(pause);

    updateBombs();
    updateJeffs();
    updateBonuses();

    byte statResults = processGameStats();
    switch(statResults) {
      case 1:
        // game over
        return;

      case 2:
        // level complete
        nextLevel(0);
        break;

      default:
        updateStatsIfNeeded();
        break;
    }
  }
}
