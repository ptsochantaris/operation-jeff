#include "base.h"

// Relative to the NEX's folder, as the Makefile lays it out. Not const: they have
// to stay readable during OS calls - see files.h
static char menuFilename[] = "music/OperationJeffMenu.pcm";
static char levelFilename[] = "music/OperationJeffLevel.pcm";
static char endOfLevelFilename[] = "music/OperationJeffLevelEnd.pcm";
static char gameOverFilename[] = "music/OperationJeffGameOver.pcm";

struct MusicTrack menuMusic;
struct MusicTrack levelMusic;
struct MusicTrack endOfLevelMusic;
struct MusicTrack gameOverMusic;

static struct MusicTrack *currentTrack;
static word fragmentEnd; // the sector of the track that follows the open stream's last one
static byte streamOpen = 0;
static byte fadingOut;
static byte musicKeyDown = 0;
byte musicOn = 1;
static byte previousPeripheral2;

// The CTC runs off the 28MHz clock, which isn't 28MHz in every video mode, so a
// fixed time constant would play flat over HDMI (27MHz) and sharp on most VGA
// settings. These are the nearest to 16055Hz (28MHz / 16 / 109) for each NextReg
// 0x11 mode, all within 7 cents.
static const byte timeConstants[] = { 109, 111, 115, 117, 121, 125, 128, 105 };

// Added to or taken from the volume (0-255) by every pump
#define MUSIC_FADE_STEP 20

#define MUSIC_PORT 0xB3  // the music's own pair of DACs
#define SAMPLE_PORT 0xDF // the samples' pair

#define NMI_BUTTONS 0x18 // NextReg 0x06: the DRIVE (bit 4) and M1 (bit 3) buttons

// The buffers can hold up to 19 sectors, and savePosition steps back over them
#define MIN_TRACK_SECTORS 32

// The maps are only needed at boot and when opening a stream, so they're in the
// scratch page rather than the main bank
#define trackMap(n) ((struct esx_filemap_entry *)(SCRATCH_WINDOW + MUSIC_MAPS_OFFSET) + (n) * MUSIC_MAX_FRAGMENTS)

// How far into the level music each level begins after the one before. Every
// level has its own place, however long the others took, so the music builds up
// with them. Even a perfect run lasts longer than the track, so without this the
// last levels would get its quiet opening again.
#define LEVEL_MUSIC_SECONDS 70
#define LEVEL_MUSIC_STEP ((word)(LEVEL_MUSIC_SECONDS * 16055L / 512)) // in sectors

#if MUSIC_DEBUG
// The stack grows down towards the end of the BSS section. Fill what's free with
// a pattern at boot, then see how much of it survives.
#define STACK_PAINT 0x55
#define STACK_MARGIN 64 // below paintStack's own locals, for whatever it calls

extern byte _BSS_END_tail[];

static void paintStack(void) __z88dk_fastcall {
    byte local;
    byte *end = &local - STACK_MARGIN;
    for(byte *p = _BSS_END_tail; p < end; ++p) {
        *p = STACK_PAINT;
    }
}

static word untouchedStack(void) __z88dk_fastcall {
    byte *p = _BSS_END_tail;
    while(*p == STACK_PAINT) {
        ++p;
    }
    return p - _BSS_END_tail;
}

static word longestGap = 0; // in raster lines

static word rasterLine(void) __z88dk_fastcall {
    byte high = ZXN_READ_REG(0x1E) & 1;
    return ((word)high << 8) | ZXN_READ_REG(0x1F);
}
#endif

static void initTrack(struct MusicTrack *track, char *filename, struct esx_filemap_entry *map) __z88dk_callee {
    track->map = map;
    track->position = 0;
    track->sectors = mapFile(filename, map, MUSIC_MAX_FRAGMENTS);
    if(track->sectors < MIN_TRACK_SECTORS) {
        track->sectors = 0;
    }
}

void initMusic(void) __z88dk_fastcall {
#if MUSIC_DEBUG
    paintStack();
#endif
    musicTC = timeConstants[ZXN_READ_REG(0x11) & 7];
    byte previousMmu3 = mmu3Borrow(SCRATCH_PAGE);
    initTrack(&menuMusic, menuFilename, trackMap(0));
    initTrack(&levelMusic, levelFilename, trackMap(1));
    initTrack(&endOfLevelMusic, endOfLevelFilename, trackMap(2));
    initTrack(&gameOverMusic, gameOverFilename, trackMap(3));
    mmu3Return(previousMmu3);
}

static void closeCurrentStream(void) __z88dk_fastcall {
    if(streamOpen) {
        streamOpen = 0;
        closeStream();
    }
}

// Opens a stream at a sector of the current track. It can run up to the end of
// the fragment that sector is in.
static byte openStreamAt(word sector) __z88dk_fastcall {
    byte previousMmu3 = mmu3Borrow(SCRATCH_PAGE); // the pump has borrowed it too
    const struct esx_filemap_entry *entry = currentTrack->map;
    word end = entry->sectors;
    while(end <= sector) { // the map covers every sector of the track, so this ends
        ++entry;
        end += entry->sectors;
    }

    struct esx_filemap_entry start;
    start.sectors = end - sector;
    uint32_t offset = entry->sectors - start.sectors;
    if(!streamUsesSectorAddresses()) {
        offset <<= 9;
    }
    start.address = entry->address + offset;
    mmu3Return(previousMmu3);

    streamOpen = openStream(&start);
    streamSectors = start.sectors;
    fragmentEnd = end;
    return streamOpen;
}

// For the pump, once it has read everything in the open stream: moves on to the
// file's next fragment, or back to its start. Returns 0 if that failed.
//
// Interrupts are off in the OS calls, which holds up the audio. At the end of the
// track that happens in the silence convert.sh adds there, which is longer than
// the buffers are. Between fragments it happens mid-tune.
byte streamAdvance(void) __z88dk_fastcall {
#if MUSIC_DEBUG
    word line = rasterLine();
#endif
    closeCurrentStream();
    byte opened = openStreamAt(fragmentEnd == currentTrack->sectors ? 0 : fragmentEnd);
#if MUSIC_DEBUG
    // Wrong if it takes a frame or more, as that's all the raster can measure, or
    // if the frame wraps in between, so those are ignored.
    word now = rasterLine();
    if(now > line && now - line > longestGap) {
        longestGap = now - line;
    }
#endif
    return opened;
}

// Towards full volume, or silence if the music is off
static void fadeToSetting(void) __z88dk_fastcall {
    musicFade = musicOn ? MUSIC_FADE_STEP : -MUSIC_FADE_STEP;
}

byte musicKey(byte key) __z88dk_fastcall {
    if(key != 'M') {
        musicKeyDown = 0;
        return 0;
    }
    if(!musicKeyDown) { // once per press
        musicKeyDown = 1;
        musicOn = !musicOn;
        if(musicActive && !fadingOut) { // otherwise the next playMusic will apply it
            fadeToSetting();
        }
    }
    return 1;
}

void playMusic(struct MusicTrack *track) __z88dk_fastcall {
    stopMusic();
    if(!track->sectors) {
        return;
    }

    // Both buttons run code that may use the card, which could crash the machine
    // mid-stream
    previousPeripheral2 = ZXN_READ_REG(REG_PERIPHERAL_2);
    ZXN_NEXTREGA(REG_PERIPHERAL_2, previousPeripheral2 & ~NMI_BUTTONS);

    currentTrack = track;
    musicReset();
    // No samples play during the other tracks, so those can use their DACs too, for
    // another 6dB. Anything that plays a sample over one would have to change this.
    musicSecondPort = track == &levelMusic ? MUSIC_PORT : SAMPLE_PORT;
    fadingOut = 0;
    fadeToSetting();
    musicVolume = (musicOn && !track->position) ? 255 : 0;
    if(openStreamAt(track->position)) {
        musicActive = 1; // the pump takes it from here
    } else {
        ++musicErrors;
        ZXN_NEXTREGA(REG_PERIPHERAL_2, previousPeripheral2);
    }
}

void restartMusic(struct MusicTrack *track) __z88dk_fastcall {
    stopMusic(); // first, as it would set the position if this track is playing
    track->position = 0;
    playMusic(track);
}

// Carry on from what was last heard, not what was last read: step back over
// what's buffered, rounding up to whole sectors so that nothing is skipped.
static void savePosition(void) __z88dk_fastcall {
    word position = fragmentEnd - streamSectors;
    word buffered = (musicBuffered() + 511) >> 9;
    if(position < buffered) {
        position += currentTrack->sectors; // it has looped since
    }
    position -= buffered;
    if(position >= currentTrack->sectors) {
        position = 0;
    }
    currentTrack->position = position;
}

void fadeOutMusic(void) __z88dk_fastcall {
    if(musicActive && !fadingOut) {
        savePosition();
        fadingOut = 1;
        musicFade = -MUSIC_FADE_STEP;
    }
}

void cueLevelMusic(byte level) __z88dk_fastcall {
    word position = 0;
    for(; level; --level) {
        position += LEVEL_MUSIC_STEP;
        if(position >= levelMusic.sectors) {
            position = 0;
        }
    }
    levelMusic.position = position;
}

void stopMusic(void) __z88dk_fastcall {
    if(!musicActive) {
        return;
    }
    musicActive = 0;
    musicHalt();
    if(!fadingOut) { // otherwise it was saved when the fade started
        savePosition();
    }

    closeCurrentStream();
    ZXN_NEXTREGA(REG_PERIPHERAL_2, previousPeripheral2);
}

#if MUSIC_DEBUG
// On the title screen:
//   U  times the buffers ran dry (should stay at 0)
//   W  times the card wasn't ready when asked (harmless unless U goes up too)
//   G  the longest wait for the OS to reopen a stream, in raster lines of about
//      64us. Only looping and moving between fragments count.
//   E  read errors, each of which stops the music (should stay at 0)
//   S  bytes of stack that have never been used (if it gets low, a deeper call could overwrite variables)
//   M  the size of each track in sectors, 0 if missing or too fragmented
void showMusicDebug(void) __z88dk_fastcall {
    // only %d and %lu are built in (zpragma.inc)
    sprintf(textBuf, "U%lu W%lu G%d E%d S%d M%lu %lu %lu %lu", (uint32_t)musicUnderruns, (uint32_t)musicWaits, longestGap, musicErrors, untouchedStack(),
        (uint32_t)menuMusic.sectors, (uint32_t)levelMusic.sectors,
        (uint32_t)endOfLevelMusic.sectors, (uint32_t)gameOverMusic.sectors);
    printWithBackground(textBuf, 4, 249, 4, 11); // the title's own background
}
#endif
