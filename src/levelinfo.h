#ifndef __LEVEL_INFO__
#define __LEVEL_INFO__

#include "types.h"

#define LEVEL_COUNT 17

#define SCREEN_ARRAY(X) { { \
    R_##X##_0_nxi_zx0, \
    R_##X##_1_nxi_zx0, \
    R_##X##_2_nxi_zx0, \
    R_##X##_3_nxi_zx0, \
    R_##X##_4_nxi_zx0, \
    R_##X##_5_nxi_zx0, \
    R_##X##_6_nxi_zx0, \
    R_##X##_7_nxi_zx0, \
    R_##X##_8_nxi_zx0, \
    R_##X##_9_nxi_zx0 \
}, R_##X##_nxp_zx0 }

// 32 patterns (8K) in each half
#define SPRITE_SHEET(X) { \
    R_sprites##X##_0_spr_zx0, \
    R_sprites##X##_1_spr_zx0 \
}

typedef struct ResourceInfo {
    word resource;
    word length;
    byte page;        
};

typedef struct ScreenInfo {
    struct ResourceInfo screens[10];
    struct ResourceInfo palette;
};

// The fill and font colours are for the HUD's kill counter. The fills match the
// level's Jeff, but the Jeff's own colours are in their sprite sheet.
typedef struct LevelInfo {
    byte fillLight[2];
    byte fillDark[2];
    byte fontDark[2];
    word killsRequired;
    word difficultyStep;
    byte initialGenerationPeriod;
    struct ScreenInfo level;
    struct ResourceInfo heightmap;
    struct ScreenInfo endOfLevel;
    struct ResourceInfo sprites[2];
};

extern const struct LevelInfo levelInfo[];

#endif
