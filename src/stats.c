#include "base.h"

#define DAMAGE 25

struct stats currentStats;

struct ScoreRecord highScores[] = {
    { "MINILAMB  ", 1000 },
    { "MACROLAMB ", 900 },
    { "MAXILAMB  ", 800 },
    { "MICROLAMB ", 700 },
    { "MINTYLAMB ", 600 },
    { "MILLILAMB ", 500 },
    { "MINILAMP  ", 400 },
    { "REGULAMB  ", 300 },
    { "PICOLAMB  ", 200 },
    { "JEFFFFFFFF", 100 }
};

// The save file, created in full on the first run so that every later save
// overwrites space it already has (see createFile in files.c for why). Each block
// has a 512-byte sector to itself, so saving one shouldn't rewrite the other, with
// the rest of the sector spare for later additions. Spare bytes are zero, so
// anything added there must take zero to mean "not set". Use that space rather
// than growing SAVE_SIZE: existing files would then count as incomplete, and be
// reset to the defaults.
#define SAVE_LEVEL_OFFSET  0x000 // 1 byte
#define SAVE_SCORES_OFFSET 0x200 // the high score table, 150 bytes
#define SAVE_SIZE          0x400

// Not const: it has to stay readable during OS calls - see files.h
static char saveFilename[] = "OperationJeff.sav";

static void createSaveFile(void) __z88dk_fastcall {
    // 44 glyphs, 4 px apart, centred on the 320x256 screen. It stays up until the
    // menu floods the palette.
    print("CREATING SAVE DATA, THIS CAN TAKE A WHILE...", 159 - ((4*44) >> 1), 126, HUD_BLACK);

    // Level zero and the default scores. Everything goes in with a single write,
    // so that an interrupted one should leave a short file, which the next boot
    // will fill in.
    byte previousMmu3 = mmu3Borrow(SCRATCH_PAGE);
    bzero(saveImage, SAVE_SIZE);
    memcpy(saveImage + SAVE_SCORES_OFFSET, highScores, sizeof(highScores));
    createFile(saveImage, SAVE_SIZE, saveFilename);
    mmu3Return(previousMmu3);
}

void initStats(void) __z88dk_fastcall {
    setupGameStats();
    currentStats.highestLevel = 0;

    if(isFileIncomplete(saveFilename, SAVE_SIZE)) {
        createSaveFile();
    } else {
        transferData(&currentStats.highestLevel, SAVE_LEVEL_OFFSET, 1, saveFilename, ESX_MODE_READ);
        transferData(highScores, SAVE_SCORES_OFFSET, sizeof(highScores), saveFilename, ESX_MODE_READ);
    }
}

void setupGameStats(void) __z88dk_fastcall {
    currentStats.energy = 0x80;
    currentStats.health = 0x80;
    currentStats.score = 0;
    currentStats.fireRate = FIRE_RATE_MIN + (FIRE_RATE_MAX - FIRE_RATE_MIN) / 2;
    currentStats.level = 255; // so it loops to zero at game start
}

void newHighScore(byte *name, byte pos) {
    byte i = HIGHSCORE_SLOTS - 1;
    while(i > pos) {
        highScores[i] = highScores[--i];
    }
    highScores[pos].score = currentStats.score;
    memcpy(highScores[pos].name, name, HIGHSCORE_SLOT_NAME_LEN);

    transferData(highScores, SAVE_SCORES_OFFSET, sizeof(highScores), saveFilename, ESX_MODE_WRITE);
}

void persistHighestLevel(void) __z88dk_fastcall {
    if(currentStats.level <= currentStats.highestLevel) {
        return;
    }
    currentStats.highestLevel = currentStats.level;
    transferData(&currentStats.highestLevel, SAVE_LEVEL_OFFSET, 1, saveFilename, ESX_MODE_WRITE);
} 

word displayHighScoreTable(word x, word top, byte newPos) {
    word entryTop = 0;
    word row = 0;
    for(byte i = 0; i != HIGHSCORE_SLOTS; ++i) {
        byte color;
        long score;
        top += 10;
        if(i == newPos) {
            // name left blank: the caller draws the entry box here
            entryTop = top;
            color = HUD_WHITE;
            score = currentStats.score;
            newPos = 255;
        } else {
            struct ScoreRecord record = highScores[row];
            print(record.name, x, top, HUD_ORANGE);    
            color = HUD_ORANGE;      
            score = record.score;
            ++row;
        }
        sprintf(textBuf, "%07lu", score);
        print(textBuf, x + 48, top, color);    
    }
    return entryTop;
}

void statsProgressLevel(void) __z88dk_fastcall {
    ++currentStats.level;
    
    if(currentStats.level >= LEVEL_COUNT) {
        currentStats.level = 0;
    }
}

void statsInitLevel(void) __z88dk_fastcall {
    const struct LevelInfo info = levelInfo[currentStats.level];

    currentStats.killsInLevel = 0;
    currentStats.difficultyCountdown = 0;
    currentStats.generationPeriod = info.initialGenerationPeriod;
    currentStats.generationCountdown = currentStats.generationPeriod;
    currentStats.difficultyStepInLevel = info.difficultyStep;
    currentStats.maxKillsInLevel = info.killsRequired;

    currentStats.supergun = 0;
    currentStats.holdCount = 0;
    currentStats.invunerableCount = 0;
    currentStats.extraRangeBombs = 0;
    currentStats.umbrellaCountdown = 0;
    currentStats.damageFlash = 0;

    currentStats.slowMo = 0;
    currentStats.sloMoHold = 0;

    currentStats.zapLocation.z = 0;
    currentStats.magnetLocation.z = 0;

    currentStats.shotsHit = 0;
    currentStats.shotsMiss = 0;
    currentStats.bonusesHit = 0;
    currentStats.bonusesLanded = 0;
    currentStats.frames = 0;
}

static byte energyLoop = 0;
static word healthLoop = 0;

byte processGameStats(void) __z88dk_fastcall {
    byte chargePoint = FIRE_RATE_MAX - currentStats.fireRate;
    
    if(++energyLoop > chargePoint) {
        energyLoop = 0;
        if(currentStats.energy < 255) {
            ++currentStats.energy;
        }
    }

    word healthPoint = 80 + chargePoint * 20;
    if(++healthLoop > healthPoint) {
        healthLoop = 0;
        if(currentStats.health < 255) {
            ++(currentStats.health);
        }
    }

    if(currentStats.health == 0) {
        return 1;
    }

    if(mouseState.wheel != 0) {
        if(mouseState.wheel > 0 && currentStats.fireRate < FIRE_RATE_MAX) {
            ++currentStats.fireRate;
        } else if(mouseState.wheel < 0 && currentStats.fireRate > FIRE_RATE_MIN) {
            --currentStats.fireRate;
        }
        mouseState.wheel = 0;
    }

    if(currentStats.killsInLevel > currentStats.maxKillsInLevel) {
        return 2;
    }

    return 0;
}

// Jeffs hold a ground position but are drawn at (pos.x, pos.y - pos.z), with
// pos.z sampled from the heightmap at that ground position (see jeffpos.asm).
// Bonus tiles are placed straight onto the tilemap with no such lift, so a
// jeff sent to the tile's raw y renders a whole terrain height above it. Push
// the target back down the slope so the lift cancels out.
static int groundYForScreenY(int x, int screenY) __z88dk_callee {
    if(x < 0) x = 0;
    x >>= 2;
    if(x > (HEIGHTMAP_WIDTH-1)) x = HEIGHTMAP_WIDTH-1;

    int y = screenY;
    if(y < 0) y = 0;
    y >>= 2;
    if(y > (HEIGHTMAP_HEIGHT-1)) y = HEIGHTMAP_HEIGHT-1;

    return screenY + heightMap[y * HEIGHTMAP_WIDTH + x];
}

void processBonusHit(byte type, int x, int y) __z88dk_callee {
    switch(type) {
        case BONUS_NONE: 
            return;

        case BONUS_SMARTBOMB: 
            effectBomb();
            flashPaletteUp();
            jeffKillAll(0);
            flashPaletteDown();
            return;

        case BONUS_MINIBOMB:
            effectBombRise();
            tilemapFlash(x, y, 1);
            wait(20);
            jeffKillAllAt(x, y);
            effectBombShort();
            tilemapFlash(x, y, 0);
            return;

        case BONUS_ZAP:
            currentStats.zapLocation.x = x;
            currentStats.zapLocation.y = y;
            currentStats.zapLocation.z = 16; // using z for radius
            effectBombLightStart();
            return;

        case BONUS_CHARGE: 
            currentStats.energy = 255;
            status("+CHARGE");
            break;

        case BONUS_HEALTH: 
            currentStats.health = 255;
            status("+HEALTH");
            break;

        case BONUS_RATE: 
            currentStats.supergun = SUPERGUN_SHOTS;
            status("SUPERGUN");
            break;

        case BONUS_SCORE: 
            currentStats.score += 100;
            status("+100 PTS");
            break;

        case BONUS_FREEZE:
            currentStats.holdCount = FREEZE_TICKS;
            status("FREEZE");
            break;

        case BONUS_MAGNET:
            currentStats.magnetLocation.x = x;
            currentStats.magnetLocation.y = groundYForScreenY(x, y - 1);
            currentStats.magnetLocation.z = MAGNET_TICKS; // using z as switch
            jeffsMagnetise();
            break;

        case BONUS_INVUNERABLE:
            currentStats.invunerableCount = INVUNERABLE_TICKS;
            status("SHIELD");
            break;

        case BONUS_RANGE:
            currentStats.extraRangeBombs = EXTRA_RANGE_BOMBS;
            status("+RANGE");
            break;

        case BONUS_UMBRELLA:
            currentStats.umbrellaCountdown = UMBRELLA_TICKS;
            status("UMBRELLA");
            break;

        case BONUS_SLOW:
            currentStats.slowMo = SLOWMO_TICKS;
            status("SLOW");
            break;
    }

    effectBonus();
    effectZap();
}

void processJeffHit(void) __z88dk_fastcall {
    if(currentStats.health >= DAMAGE) 
        currentStats.health -= DAMAGE;
    else 
        currentStats.health = 0;
}

void processJeffKill(byte score) __z88dk_fastcall {
    currentStats.score += score;
    ++currentStats.killsInLevel;
}
