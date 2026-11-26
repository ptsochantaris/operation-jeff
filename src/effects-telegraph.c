#include "base.h"

// Telegraph keyed while the end of level stats type in: random five-character
// Morse groups on channel A of one chip. That chip is put in mono (nextreg 0x09
// bits 7:5 = AY 2/1/0) so the single tone sits centred instead of in the left
// ear; the drone's voice on that chip is channel B, which is centred anyway.
// One generator in mono, rather than A and C in unison, because two unsynced
// tone counters land at an arbitrary phase offset between the ears.
#define TELEGRAPH_CHIP 0
#define TELEGRAPH_MONO_BIT 0x20    // AY 0 mono, must match TELEGRAPH_CHIP
#define TELEGRAPH_CHANNEL 0
#define TELEGRAPH_PERIOD 303       // 722Hz, four octaves over the chip 0 drone voice
#define TELEGRAPH_CHIRP 6          // attack frame sits ~34 cents flat, like a keyed oscillator
#define TELEGRAPH_AMPLITUDE 10
#define TELEGRAPH_ATTACK 7         // one soft frame either side of each element
#define TELEGRAPH_TAIL 6
#define TELEGRAPH_UNIT 3           // frames per Morse unit: 60ms, about 20 WPM
#define TELEGRAPH_GROUP_LETTERS 5

// A-Z then 0-9, as (length << 5) | elements, first element in bit 0, 1 = dah
static const byte morseTable[] = {
  0x42, 0x81, 0x85, 0x61, 0x20, 0x84, 0x63, 0x80, 0x40,  // ABCDEFGHI
  0x8E, 0x65, 0x82, 0x43, 0x41, 0x67, 0x86, 0x8B, 0x62,  // JKLMNOPQR
  0x60, 0x21, 0x64, 0x88, 0x66, 0x89, 0x8D, 0x83, 0xBF,  // STUVWXYZ0
  0xBE, 0xBC, 0xB8, 0xB0, 0xA0, 0xA1, 0xA3, 0xA7, 0xAF,  // 123456789
};

static byte telegraphFrames;    // frames left in the current key state
static byte telegraphKeyed;
static byte telegraphElements;  // remaining elements of this character, next in bit 0
static byte telegraphCount;     // how many of them are left
static byte telegraphLetters;   // characters left in this group
static byte telegraphLevel;     // amplitude currently on the channel
static byte telegraphFinishing; // send no new characters

// Sets the channel up silent. The first effectTelegraphUpdate() keys it.
void effectTelegraphStart(void) __z88dk_fastcall {
  ZXN_NEXTREGA(REG_PERIPHERAL_4, ZXN_READ_REG(REG_PERIPHERAL_4) | TELEGRAPH_MONO_BIT);
  ayChipSelect(TELEGRAPH_CHIP);
  aySetPitch(TELEGRAPH_CHANNEL, TELEGRAPH_PERIOD);
  aySetAmplitude(TELEGRAPH_CHANNEL, 0);
  aySetMixer(TELEGRAPH_CHANNEL, 1, 0);

  telegraphFrames = 1;
  telegraphKeyed = 0;
  telegraphCount = 0;
  telegraphLetters = TELEGRAPH_GROUP_LETTERS;
  telegraphLevel = 0;
  telegraphFinishing = 0;
}

// Lets the character being sent complete, then goes quiet. Keep calling
// effectTelegraphUpdate() so that it can.
void effectTelegraphFinish(void) __z88dk_fastcall {
  telegraphFinishing = 1;
}

// Silences the channel at once. The mono bit is left for ayStopAllSound(), so
// that the drone voice sharing this chip doesn't shift as it plays on into the
// fade.
void effectTelegraphStop(void) __z88dk_fastcall {
  ayChipSelect(TELEGRAPH_CHIP);
  aySetAmplitude(TELEGRAPH_CHANNEL, 0);
  aySetMixer(TELEGRAPH_CHANNEL, 0, 0);
}

static void telegraphNext(void) __z88dk_fastcall {
  if(telegraphKeyed) {
    telegraphKeyed = 0;
    if(telegraphCount) {
      telegraphFrames = TELEGRAPH_UNIT; // between elements
    } else if(--telegraphLetters) {
      telegraphFrames = TELEGRAPH_UNIT * 3; // between characters
    } else {
      telegraphLetters = TELEGRAPH_GROUP_LETTERS;
      telegraphFrames = TELEGRAPH_UNIT * 7; // between groups
    }
    return;
  }

  if(!telegraphCount) {
    if(telegraphFinishing) {
      telegraphFrames = 255; // idle: comes back here every five seconds
      return;
    }
    byte code = morseTable[random16() % sizeof(morseTable)];
    telegraphCount = code >> 5;
    telegraphElements = code;
  }
  telegraphFrames = (telegraphElements & 1) ? TELEGRAPH_UNIT * 3 : TELEGRAPH_UNIT;
  telegraphElements >>= 1;
  --telegraphCount;
  telegraphKeyed = 1;
}

// Call once per frame from effectTelegraphStart() until effectTelegraphStop().
void effectTelegraphUpdate(void) __z88dk_fastcall {
  if(!--telegraphFrames) {
    telegraphNext();
  }

  byte level;
  if(telegraphKeyed) {
    level = telegraphLevel ? TELEGRAPH_AMPLITUDE : TELEGRAPH_ATTACK;
  } else {
    level = telegraphLevel == TELEGRAPH_AMPLITUDE ? TELEGRAPH_TAIL : 0;
  }
  if(level == telegraphLevel) {
    return;
  }

  ayChipSelect(TELEGRAPH_CHIP);
  if(level == TELEGRAPH_ATTACK && !telegraphLevel) {
    aySetPitch(TELEGRAPH_CHANNEL, TELEGRAPH_PERIOD + TELEGRAPH_CHIRP);
  } else if(level == TELEGRAPH_AMPLITUDE) {
    aySetPitch(TELEGRAPH_CHANNEL, TELEGRAPH_PERIOD);
  }
  aySetAmplitude(TELEGRAPH_CHANNEL, level);
  telegraphLevel = level;
}
