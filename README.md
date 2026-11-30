# Operation Jeff

A simple arcade game for the ZX Spectrum Next - Work in progress!

The code can be compiled with `make` and the z88dk toolchain. It is developed using Visual Studio Code.

More details will be added here soon.

### Instructions

Use the mouse to point and shoot. The bolts you fire land and explode shortly later, and will dematerialise any nearby Jeff.

Do not let any Jeff reach the edge of the screen, or you will lose health and eventually the game will be over. Once a certain number of Jeff is eliminated, you move onto the next area.

Shooting uses _charge_ which slowly replenishes over time. You can trade fire rate for charge speed (and the reverse) by using the mouse wheel.

Shoot bonuses for various benefits:
- Red plus: Replenish health
- Green plus: Replenish charge
- Black plus: Bonus points
- Yellow diamond: Smart bomb
- Blue clock: Freeze the Jeff for 5 seconds
- Black and blue rectangle: Temporary shield from damage
- Purple umbrella-like-thingy: Pause Jeff arrivals for a moment
- Round yellow down arrow: Slow down the Jeff temporarily
- Orange concentric circles: Extended bomb range (for a limited number of shots)
- Circle with bolt in the middle: Supergun (fast rate, no charge cost, for a limited number of shots)
- Magnet: Temporarily draw all the Jeff to that spot for a few seconds
- Cluster of small circles: Artillery will fire on that area for a short while.
- Yellow circle with red edge: Satellite target, will zap Jeff nearby

If a bolt explodes especially close enough to a Jeff you get a small bonus as well.

Press P to pause during the game, and M to turn the music on or off at any time (except while typing your name for a high score).

|![Screenshot 1](screenshots/OperationJeffScreenshot1.jpg)|![Screenshot 2](screenshots/OperationJeffScreenshot2.jpg)|
|--|--|

|![Screenshot 3](screenshots/OperationJeffScreenshot3.jpg)|![Screenshot 4](screenshots/OperationJeffScreenshot4.jpg)|![Screenshot 5](screenshots/OperationJeffScreenshot5.jpg)|![Screenshot 6](screenshots/OperationJeffScreenshot6.jpg)|
|--|--|--|--|
|![Screenshot 7](screenshots/OperationJeffScreenshot7.jpg)|![Screenshot 8](screenshots/OperationJeffScreenshot8.jpg)|![Screenshot 9](screenshots/OperationJeffScreenshot9.jpg)|![Screenshot 10](screenshots/OperationJeffScreenshot10.jpg)|

### Resources

The game packs all its resources into a single NEX file. Almost all data, except the executable code and digial audio, is compressed using the zx0 compressor and decompressed at the time of use.

- The resources are converted to native Next formats from the files in `resources_original` via the `makeAssets.swift` script. This script performs these steps:

- Level backgrounds are converted from PNG to native Next using the `gfx2next` utility.
- Level backgrounds and the loading screen can also be 24-bit sRGB PNGs, which are dithered to the Next's 512 colours. Levels where that doesn't look good, such as those with flat surfaces, can have their own settings in `LEVEL_CONVERSIONS`. Those with a 256-colour palette are converted as they are, with each colour becoming the nearest Next one. Every other image needs a 256-colour palette.
- Generated images and palettes are compressed using the `zx0` utility.
- There's a sprite sheet for each level, with the same letter as its background (`spritesA.spr` goes with `OperationJeffLevelA.png`), and `spritesMenu.spr` for the menus, end of level and game over screens. Each has all 64 patterns, as 16x16 8-bit sprites, in the same order. They all use the palette in `default.nxp`, so load that when editing them. It's the Next's standard palette, except for 17 entries set to the exact colours of some of the Jeff. Index 0 is transparent, so use index 4 for black.
- At the end of a level, all the sprites turn white, whatever colours they use.
- Digital audio is copied through.
- Level heightmaps are converted from PNG to *.hm files (which are just a raster of 8-bit brightness values).
- The converted assets are then included a generated `assets.asm` file with an accompanying `assets.h` file. The ASM file builds the binary blob with all the binary data, sorted to fill each memory page as much as possible, and the H file creates defines which are used in the game to refer to each resource's (paged-in) address, data length, and page.
- Finally the loading screen for the NEX is converted in a slightly different native format as required by the NEX spec.

### Music

The music is streamed from the SD card while the game runs, as 8-bit mono PCM at about 16KHz. Each track is a separate file, in a `music` folder next to the NEX. The game still works without them, just without music.

- The tracks are in the `music` folder, and are used exactly as they are. They can be exported from Audacity as "Other uncompressed files", with a "RAW (header-less)" header, "Unsigned 8-bit PCM" encoding, in mono, and at 16000Hz. The game plays them at 16055Hz, the closest it can get, which is 0.34% fast.
- Each track needs at least 0.7 seconds of silence at the end, to hide the pause while it's reopened to loop, and has to be under 34 minutes.
- `make all` puts the whole game in `dist/OperationJeff`, ready to copy to the SD card: the NEX, with the tracks in a `music` folder next to it.
- `make install` copies that folder to where NextSync can send it from, skipping any tracks that haven't changed.
- If a track doesn't play but its file is there, it may be too fragmented: run `.defrag` on it.
- `src/stream-rw.asm` describes how the streaming works.

### Graphic Layers

- The ULA is on top and handles the large "OSD" style messages that are displayed.
- Sprite layer handles the mouse pointer and JEFF hoardes.
- The tilemap handles the bonuses that appear in random locations.
- Layer2 is configured for "high res" 320x256 mode and used for the menus, in-game stats, and level backgrounds.

### Memory map

![Memory map diagram](screenshots/memory_map.png)

Like most z80 targetting software, the code makes heavy use of paging. This diagram may help make code and memory setup more understandable. The main strategy is:

#### The low 16k (`MMU0` and `MMU1`)

The ROM is configured as `ROM3`, which is the traditional 48k Sinclair ZX Spectrum ROM and is required by the ESX Dos API. However outside of making ESX Dos API calls, _the ROM is usually paged-out_. Instead the layout of the bottom 16k is this:

- `MMU0` is read-only and set to page 28, containing the ISR routine, and most constant values used in the program.
- `MMU1` is also read-only and mostly used for loading and buffering, like the compressed contents of levels or as the first half of the digital audio buffer.
- `MMU0` and `MMU1` are configured as write-only for writing to the Layer 2 display in 16k chunks.

#### The middle 16k (`MMU2` and `MMU3`)

- `MMU2` would traditionally be the ULA on a Spectrum but that is shifted to page 10 and assigned to `MMU3` below. Instead this slot is either (a) used as an extension for 16k-size buffers starting at `MMU1`, like when playing digital audio, or (b) as a write destination for data when we're decompressing zx0 data read from `MMU1`, such as level screens and sprite sheets.
- `MMU3` would traditionally point to the tilemap on the ZX Spectrum Next, but most of the time we point it to page 10, which is to where the ULA has been relocated (so that `MMU1` and `MMU2` can form a contiguous memory space for audio playback). The game can flip between the two when required to modify each one.
- `MMU3` Acts as secondary buffer as well, currently used when loading palettes, as that can happen simultaneously while playing digital sound from the "main" buffer area at `MMU1` and `MMU2`.

#### The top 32k (`MMU4` -> `MMU7`)

- `MMU4` to `MMU7` hold the executable code and read/write variables, buffers, etc.
- The top 1.25k, from `$FB00`, is the buffer that music is played from. The stack grows down from just below it.

*All code, and the converted music in the `music` folder, (c) 2025-2026 Paul Tsochantaris, published under the MIT license.*
