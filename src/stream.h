#ifndef _STREAM_H_
#define _STREAM_H_

#include "types.h"
#include <arch/zxn/esxdos.h>

// Music, streamed from files on the SD card. stream-rw.asm explains how it works.
//
// The files are raw 8-bit unsigned mono PCM, with no header. They play at 16055Hz
// (28MHz / 16 / 109), so anything else will be a little off: 16000Hz plays 0.34%
// fast. A partial sector (512 bytes) at the end is ignored.
//
// Nothing processes them: the files in the music folder are used exactly as they
// are. To export one from Audacity, choose "Other uncompressed files", with a "RAW
// (header-less)" header, "Unsigned 8-bit PCM" encoding, in mono, and at 16055Hz, which
// has to be typed into the project rate as it isn't on the list.
//
// They have to end with at least 0.7 seconds of silence. When a track loops, the OS
// call that reopens it holds up the audio, and that happens when the last sector
// has been *read*. What's being heard then is up to the 9472 bytes of the buffers
// (an 8K FIFO and a 1.25K ring) further back.
//
// The level music plays on half as many DACs as the rest, as the samples need the
// others, which makes it 6dB quieter.
//
// The card can't do anything else while a stream is open, so transferData stops
// the music before it touches a file. Call playMusic afterwards to carry on.

// Set to 1 to show the streaming counters on the title screen - see showMusicDebug
#define MUSIC_DEBUG 0

// The map of where a track is on the card has one entry per fragment, and a track
// with more than this many can't be played, so if one's there but doesn't play,
// try running .defrag on it. Files have to be under 32MB, about 34 minutes, so
// that their sectors can be counted in a word.
#define MUSIC_MAX_FRAGMENTS 48

struct MusicTrack {
    word sectors;  // in the whole file, or 0 if it can't be played
    word position; // the sector to play from next, kept by stopMusic
    struct esx_filemap_entry *map; // in the scratch page, so only with it at MMU3
};

extern struct MusicTrack menuMusic;
extern struct MusicTrack levelMusic;
extern struct MusicTrack endOfLevelMusic;
extern struct MusicTrack gameOverMusic;

// Finds the files. Call once at boot: it's slow, so it's best done before there
// is anything to interrupt.
void initMusic(void) __z88dk_fastcall;

// Each track loops. A track that can't be played leaves things silent.
//
// Plays from track->position, fading in unless that's the start
void playMusic(struct MusicTrack *track) __z88dk_fastcall;
void restartMusic(struct MusicTrack *track) __z88dk_fastcall; // from the start
// Starts a fade out, about a third of a second long. It only advances in
// waitFrame, so wait at least MUSIC_FADE_FRAMES frames and then call stopMusic.
// Playing this track again will carry on from where the fade started.
void fadeOutMusic(void) __z88dk_fastcall;
void stopMusic(void) __z88dk_fastcall; // both are safe to call when nothing is playing

// Whether the player wants music. When this is off, the tracks still play, but
// silently, so everything else works the same and it can come back at any time.
extern byte musicOn;

// M turns the music on and off. Call this every frame on any screen that should
// allow it, with the key that's down or 0 for none, so that holding M only counts
// once. Returns 1 if the key was M, which then shouldn't do anything else.
byte musicKey(byte key) __z88dk_fastcall;

// 13 pumps to reach silence, then up to 5 frames to play what's in the ring
#define MUSIC_FADE_FRAMES 18

// Puts the level music where this level (from 0) begins. Call it while it's stopped.
void cueLevelMusic(byte level) __z88dk_fastcall;

#if MUSIC_DEBUG
void showMusicDebug(void) __z88dk_fastcall;
#endif

// stream-ro.asm
void musicReset(void) __preserves_regs(b,c,d,e,iyh,iyl) __z88dk_fastcall;
void musicHalt(void) __preserves_regs(d,e,iyh,iyl) __z88dk_fastcall;
word musicBuffered(void) __preserves_regs(b,c,iyh,iyl) __z88dk_fastcall;

// stream-rw.asm
extern volatile byte musicActive;
extern byte musicSecondPort;
extern byte musicTC;
extern byte musicVolume;
extern signed char musicFade;
extern volatile word streamSectors;
extern volatile word musicUnderruns;
extern word musicWaits;
extern word musicErrors;

#endif
