#include "base.h"
#include "music.h"

// Written as E0, A0 and B0 originally, but those table entries (10619, 7955 and
// 7086) all overflow the 12 bit period register and reached the AY as the masked
// values below - which is the chord that has always played. Spelled out as raw
// periods so it stops reading as an E minor triad that it never was.
static const word endOfLevelPitch[] = {2427, 3859, 2990}; // 45.07, 28.34, 36.58 Hz
static const byte endOfLevelEnvelopeType[] = {10, 14, 10};
static const word endOfLevelEnvelopeLength[] = {0x1FFF, 0x0FFF, 0x0FFF};

static void endOfLeveDrone(void) __z88dk_fastcall {
  for(byte chip=0; chip != 3; ++chip) {
    ayChipSelect(chip);
    aySetEnvelope(endOfLevelEnvelopeType[chip], endOfLevelEnvelopeLength[chip]);
    aySetPitch(1, endOfLevelPitch[chip]);
    aySetAmplitude(1, 0x10);
    aySetMixer(1, 1, 0);
  }
  effectTelegraphStart(); // silent until typeFrames starts ticking it
}

#define center 160

// The stats type in a character at a time while the telegraph keys, about
// 12-13 seconds for a typical level. A click shows the rest at once.
#define TYPE_LEAD_IN 50      // frames of drone alone before the first character
#define TYPE_CHAR_FRAMES 5   // frames per character: 5-8
#define TYPE_CHAR_JITTER 3   // mask for the random extra, so one less than a power of two
#define TYPE_LINE_FRAMES 12  // extra pause at the start of each line
#define GLYPH_ADVANCE 4      // print's x step per character

static byte typeSkip;
static byte typeGlyph[2];

// One frame; returns 0 if it was clicked
static byte frameUnclicked(void) __z88dk_fastcall {
  waitOne();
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
  stopAudioTimer();
  effectSting();
  status("CLEAR");
  
  ayStopAllSound();
  jeffFlashAll();
  bombsFlashAll();

  wait(20);
  copperEffectOff();
  fadePaletteDown(1, 4, 1);

  resetAllBombs();
  jeffKillAll(1);

  persistHighestLevel();
  menuMode();

  while(sampleActive) {
    waitOne(); // let the sting finish before reusing the sample banks
  }
  bombsRestoreFromFlash();

  loadScreen(&(levelInfo->endOfLevel.screens));
  endOfLeveDrone();
  status(NULL);

  fadePaletteUp(&(levelInfo->endOfLevel.palette), 1);
}

void endOfLeveLoop(byte oldLevel) __z88dk_fastcall {
  const struct LevelInfo info = levelInfo[oldLevel];
  endOfLevelSequence(&info);

  // decompress the next level's screen before the stats start typing, so the
  // upcoming loadScreen becomes a DMA blit instead of a ~5-12 frame stall, and
  // the typing never waits on it. Safe here: the sting sample has finished
  // (waited on above) and only the AY drone is playing, so MMU1/MMU2 are ours.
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
  effectTelegraphStop(); // the drone carries on alone into the fade out
}
