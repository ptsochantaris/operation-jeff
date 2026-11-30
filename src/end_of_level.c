#include "base.h"

#define center 160

// The stats type in a character at a time while the telegraph keys, about
// 12-13 seconds for a typical level. A click shows the rest at once.
#define TYPE_LEAD_IN 50      // frames of music alone before the first character
#define TYPE_CHAR_FRAMES 5   // frames per character: 5-8
#define TYPE_CHAR_JITTER 3   // mask for the random extra, so one less than a power of two
#define TYPE_LINE_FRAMES 12  // extra pause at the start of each line
#define GLYPH_ADVANCE 4      // print's x step per character

static byte typeSkip;
static byte typeGlyph[2];

// One frame; returns 0 if it was clicked
static byte frameUnclicked(void) __z88dk_fastcall {
  waitOne();
  musicKey(readKeyboardLetter());
  if(!mouseState.handled) {
    mouseState.handled = 1;
    return 0;
  }
  return 1;
}

static void typeFrames(byte frames) __z88dk_fastcall {
  do {
    if(!frameUnclicked()) {
      typeSkip = 1;
      return;
    }
    effectTelegraphUpdate();
  } while(--frames);
}

// Types textBuf in, skipping the time on spaces, which are only alignment
static void typeLine(word x, byte y, word color) __z88dk_callee {
  byte *c = textBuf;
  if(!typeSkip) {
    typeFrames(TYPE_LINE_FRAMES);
  }
  for(; *c; ++c, x += GLYPH_ADVANCE) {
    if(typeSkip) {
      print(c, x, y, color);
      return;
    }
    if(*c != ' ') {
      typeGlyph[0] = *c;
      print(typeGlyph, x, y, color);
      typeFrames(TYPE_CHAR_FRAMES + (random16() & TYPE_CHAR_JITTER));
    }
  }
}

static void waitForClick(void) __z88dk_fastcall {
  while(frameUnclicked()) {
    effectTelegraphUpdate(); // lets the last character finish
  }
}

static void displayStats(word top, word x, byte oldLevel, word color, byte twoColumns) __z88dk_callee {
  word originalTop = top;

  applyHudPalette();

  sprintf(textBuf, "  ZONE %02d: CLEAR", oldLevel + 1);
  typeLine(x, top, color);

  top += 16;
  sprintf(textBuf, "     TIME: %lu SEC", currentStats.frames / 50);
  typeLine(x, top, color);

  if(twoColumns) {
    top = originalTop;
    x += 178;
  } else {
    top += 16;
  }

  long totalShots = currentStats.shotsHit + currentStats.shotsMiss;
  sprintf(textBuf, "    SHOTS: %lu", totalShots);
  typeLine(x, top, color);

  top += 8;
  sprintf(textBuf, "     HITS: %lu", currentStats.shotsHit);
  typeLine(x, top, color);

  top += 8;
  sprintf(textBuf, "   MISSES: %lu", currentStats.shotsMiss);
  typeLine(x, top, color);

  if(currentStats.shotsMiss) {
    top += 8;
    int roundedRatio = (int)((currentStats.shotsHit * 100) / totalShots);
    sprintf(textBuf, " ACCURACY: %02d%%", roundedRatio);
    typeLine(x, top, color);
  }

  top += 16;
  sprintf(textBuf, "  BONUSES: %lu", currentStats.bonusesLanded);
  typeLine(x, top, color);
  top += 8;

  sprintf(textBuf, "COLLECTED: %lu", currentStats.bonusesHit);
  typeLine(x, top, color);
}

static void endOfLevelSequence(const struct LevelInfo *levelInfo) __z88dk_fastcall {
  fadeOutMusic();
  stopAudioTimer();
  effectSting();
  status("CLEAR");
  
  ayStopAllSound();
  flashSprites();

  wait(20);
  copperEffectOff();
  fadePaletteDown(1, 4, 1);

  resetAllBombs();
  jeffKillAll(1);

  stopMusic(); // long since faded out
  persistHighestLevel();
  menuMode();

  while(sampleActive) {
    waitOne(); // let the sting finish before reusing the sample banks
  }
  loadSprites(menuSprites); // also ends the flash

  loadScreen(&(levelInfo->endOfLevel.screens));
  // The last effects' envelopes may still be going, and the telegraph shares
  // their chip. This has to come first, as it also undoes the telegraph's mono.
  ayStopAllSound();
  effectTelegraphStart(); // silent until typeFrames starts ticking it
  restartMusic(&endOfLevelMusic); // after the save, which would stop it
  status(NULL);

  fadePaletteUp(&(levelInfo->endOfLevel.palette), 1);
}

void endOfLeveLoop(byte oldLevel) __z88dk_fastcall {
  const struct LevelInfo info = levelInfo[oldLevel];
  endOfLevelSequence(&info);

  // decompress the next level's screen before the stats start typing, so the
  // upcoming loadScreen becomes a DMA blit instead of a ~5-12 frame stall, and
  // the typing never waits on it. Safe here: the sting sample has finished
  // (waited on above) and the music doesn't use them, so MMU1/MMU2 are ours.
  // currentStats.level was already advanced by statsProgressLevel() before
  // endOfLeveLoop was called.
  prefetchScreen(levelInfo[currentStats.level].level.screens);

  typeSkip = 0;
  for(byte f = TYPE_LEAD_IN; f; --f) {
    if(!frameUnclicked()) {
      typeSkip = 1;
      break;
    }
  }

  if(oldLevel >= LEVEL_COUNT - 1) {
    displayStats(28, 42, oldLevel, HUD_BLACK, 1);
  } else {
    displayStats(55, 127, oldLevel, HUD_WHITE, 0);
  }

  effectTelegraphFinish();
  waitForClick();
  effectTelegraphStop(); // the music carries on alone, and nextLevel fades it out
}
