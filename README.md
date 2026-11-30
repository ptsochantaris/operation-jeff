# Operation Jeff

A simple arcade game for the ZX Spectrum Next - Work in progress!

The code can be compiled with `make` and the z88dk toolchain. It is developed using Visual Studio Code. It targets Next Core 3.03.03 and up.

### Instructions

Use the mouse to point and shoot. The bolts you fire land and explode shortly later, and will dematerialise any nearby Jeff.

Do not let any Jeff reach the edge of the screen, or you will lose health and eventually the game will be over. Once a certain number of Jeff is eliminated, you move onto the next area.

Shooting uses _charge_ which slowly replenishes over time. You can trade fire rate for charge speed (and the reverse) by using the mouse wheel.

Shoot bonuses for various benefits:
- Red plus: Replenish health
- Green plus: Replenish charge
- Black plus: Bonus points
- Yellow diamond: Smart bomb
- Blue clock: Freeze the Jeff for a few seconds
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

If music playback has issues, use `.defrag` on the music files to ensure they are defragmented.

|![Screenshot 1](screenshots/OperationJeffScreenshot1.jpg)|![Screenshot 2](screenshots/OperationJeffScreenshot2.jpg)|
|--|--|

|![Screenshot 3](screenshots/OperationJeffScreenshot3.jpg)|![Screenshot 4](screenshots/OperationJeffScreenshot4.jpg)|![Screenshot 5](screenshots/OperationJeffScreenshot5.jpg)|![Screenshot 6](screenshots/OperationJeffScreenshot6.jpg)|
|--|--|--|--|
|![Screenshot 7](screenshots/OperationJeffScreenshot7.jpg)|![Screenshot 8](screenshots/OperationJeffScreenshot8.jpg)|![Screenshot 9](screenshots/OperationJeffScreenshot9.jpg)|![Screenshot 10](screenshots/OperationJeffScreenshot10.jpg)|

### Resources

The resources are converted to native Next formats from the files in `resources_original` via the `makeAssets.swift` utility, with most, except for music files, packed into the NEX. It performs these steps:

- Level backgrounds and the loading screen are dithered to the Next's 512 colours. Levels where that doesn't look good, such as those with flat surfaces, have their own settings in `LEVEL_CONVERSIONS`.
- Level heightmaps are converted from PNG to *.hm files (which are just a raster of 8-bit brightness values).
- Generated images, heightmaps, spritesheets, and palettes are compressed using the ZX0 algorithm.
- Digital audio effects are copied through.
- The assets are then included in a generated `assets.asm` file. The ASM file builds the binary blob with all the binary data, sorted to fill each memory page as much as possible.
- An accompanying `assets.h` file is created, and it creates defines which are used in the game to refer to each resource's (paged-in) address, data length, and page.
- Finally the loading screen for the NEX is converted in a slightly different native format as required by the NEX spec.

### Music

The music is streamed from the SD card while the game runs, as 8-bit mono PCM at about 16kHz. Each track is a separate file, in the `music` folder next to the NEX. The game runs without them, just with no music.

### Graphic Layers

- Sprite layer at the top handles the mouse pointer, Jeff hordes, bolts, and explosions.
- The ULA handles the large "OSD" style messages that are displayed.
- The tilemap handles the bonuses that appear in random locations, and the blast zone indicator.
- Layer2 is configured for "high res" 320x256 mode and used for the menus, in-game stats, and level backgrounds.

### Memory map

![Memory map diagram](screenshots/memory_map.svg)

Like most z80 targeting software, the code makes heavy use of paging. This diagram may help make code and memory setup more understandable. The main strategy is:

#### The low 16k (`MMU0` and `MMU1`)

The ROM is configured as `ROM3`, which is the traditional 48k Sinclair ZX Spectrum ROM and is required by the ESX Dos API. However outside of making ESX Dos API calls, _the ROM is usually paged-out_. Instead the layout of the bottom 16k is this:

- `MMU0` is read-only and set to page 28, containing the interrupt vectors, code that doesn't modify itself, and most constant values used in the program. The interrupt handlers themselves are in the top 32k.
- `MMU1` is also read-only and mostly used for loading and buffering, like the compressed contents of levels or as the first half of the digital audio buffer.
- `MMU0` and `MMU1` are configured as write-only for writing to the Layer 2 display in 16k chunks.

#### The middle 16k (`MMU2` and `MMU3`)

- `MMU2` would traditionally be the ULA on a Spectrum but that is shifted to page 10 and assigned to `MMU3` below. Instead this slot is either (a) used as an extension for 16k-size buffers starting at `MMU1`, like when playing digital audio, or (b) as a write destination for data when we're decompressing zx0 data read from `MMU1`, such as level screens and sprite sheets. Screens go straight to Layer 2's pages, or to pages 214-223 if they're for later. Sprite sheets go through page 211, half at a time, on their way to the sprite hardware.
- `MMU3` would traditionally point to the tilemap on the ZX Spectrum Next, but most of the time we point it to page 10, which is to where the ULA has been relocated (so that `MMU1` and `MMU2` can form a contiguous memory space for audio playback). The game can flip between the two when required to modify each one.
- `MMU3` is also where other pages are borrowed for a moment and then handed back, as that can happen while playing digital sound from the "main" buffer area at `MMU1` and `MMU2`. Page 212 holds music read ahead from the SD card, and page 213 is shared by several small buffers, such as for palettes and the copper.

#### The top 32k (`MMU4` -> `MMU7`)

- `MMU4` to `MMU7` hold the executable code and read/write variables, buffers, etc.
- The top 1.25k, from `$FB00`, is the buffer that music is played from. The stack grows down from just below it.

*All code, and the converted music in the `music` folder, (c) 2025-2026 Paul Tsochantaris, published under the MIT license.*
