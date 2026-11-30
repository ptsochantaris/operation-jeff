// Run with `swift -O makeAssets.swift`

import CoreGraphics
import Foundation
import ImageIO
import Compression
import Foundation
import Foundation

let GAME_ROOT = ""
let ORIG = "resources_original"
let DST = "resources"
let LETTERS = "ABCDEFGHIJKLMNOPQ"
let NUMBERS = "0123456789"
let fm = FileManager.default

// Assets may occupy pages 29 ..< ASSET_PAGE_LIMIT. The engine reserves the top
// of the 2MB Next's 1792K map (pages 0-223; 224-255 are the divMMC/esxDOS
// window - see files.c, which pages 255 in for file I/O):
//
//   211      sprite sheet staging - SPRITE_STAGE_PAGE in src/utility.h
//   212      music read-ahead     - MUSIC_FIFO_PAGE in src/utility.h
//   213      scratch buffers      - SCRATCH_PAGE in src/utility.h (copper image,
//                                   palette buffer + staging, game over stash,
//                                   save file image)
//   214-223  screen prefetch      - PREFETCH_BASE_PAGE in src/utility.h
//
// The limit is what keeps the packer off them, so it has to move down whenever
// something new is reserved. If assets outgrow it, the reserved pages must move
// first: growing past them silently corrupts whatever is parked there, with no
// build error to catch it.
let ASSET_PAGE_LIMIT = 211

// A compressed palette is DMA'd into a 1K staging slot in the scratch page before
// it is decompressed (PALETTE_STAGE_OFFSET, src/utility.h), so one larger than
// that would overrun the game over stash behind it.
let PALETTE_STAGE_LIMIT = 1024

// Text is printed by the DMA (_print in src/dma-ro.asm): one transparent copy per
// glyph from an 8bpp copy of src/font.asm with the ink already in it, because the
// DMA can only move bytes, not colour them. So every colour text is printed in
// needs a variant baked here. Each variant is the ASCII 32-95 run (space,
// punctuation, digits, upper case - everything the game prints; the keyboard only
// produces A-Z, 0-9 and space) at 15 bytes a glyph, a screen column of 5 at a time.
//
// The colours are palette indices, as passed to print/printSideways. One missing
// from here prints in the last colour of its list, rather than failing.
let FONT_FILE = "font.fnt"
let FONT_FIRST_CHAR = 32
let FONT_GLYPH_COUNT = 64
let FONT_GLYPH_BYTES = 15
let FONT_VARIANTS: [(colour: Int, name: String)] = [
    (250, "HUD_ORANGE"),
    (249, "HUD_BLACK"),
    (246, "HUD_FILL_TEXT"),
    (4, "title screen, high score"),
    (18, "title screen, continue prompt"),
    (255, "HUD_WHITE"), // last: the fallback
]
let FONT_SIDEWAYS_VARIANTS: [(colour: Int, name: String)] = [
    (255, "HUD_WHITE"),
]

// Sprite sheets: one for each level, named after its artwork's letter (spritesA.spr
// goes with OperationJeffLevelA.png), and spritesMenu.spr for the menus, end of
// level and game over screens. Each has all 64 16x16 patterns, in the same order
// (the pattern numbers are in src/jeff.c, src/bomb.c, src/bomb.h and
// src/control-rw.asm), as 8-bit indices into the palette they all share,
// SPRITE_PALETTE.
//
// Load that palette when editing them. Index 0 is transparent, so use index 4 for
// black. It's the Next's standard palette, except for 17 entries set to the exact
// colours of some of the Jeff. Most only differ in the lowest bit of blue, which
// the standard palette can't choose, but 4 (black), 5, 218 and 241 are colours
// that would otherwise have clashed with another entry.
let SPRITE_SHEETS = LETTERS.map { String($0) } + ["Menu"]
let SPRITE_PALETTE = "default.nxp"
let SPRITE_PATTERN_BYTES = 256
let SPRITE_SHEET_BYTES = 64 * SPRITE_PATTERN_BYTES
let SPRITE_HALF_BYTES = SPRITE_SHEET_BYTES / 2 // an 8K page, which is how they're decompressed

// Level screens. Layer 2's transparent colour (NextReg $14, set by setupScreen) is
// black, compared against the top 8 bits of each 9-bit colour - so any artwork that
// converts to black, 9th blue bit or not, is a hole showing the copper's fallback
// colour (NextReg $4A) behind it. Dark backgrounds (levels 3 and 4 are all dark
// gradients that round to black) would carry the bonus effects right across the
// screen. In the play area, such pixels become LEVEL_OPAQUE_BLACK: no opaque
// colour is truly black, and this is the darkest (L* ~3.4).
//
// Outside it is the HUD's L, the top rows and left columns, which the sprites are
// clipped to stay out of (gameClipBytes in src/sprites.c). That's always plain,
// transparent black, whatever the artwork has there, so that stray pixels don't
// show around the HUD.
let LEVEL_HUD_ROWS = 16
let LEVEL_HUD_COLUMNS = 16
let LEVEL_OPAQUE_BLACK = (r: 1, g: 0, b: 0) // RGB333
let LEVEL_PALETTE_LIMIT = 245 // HUD_BASE in src/hud.h: the HUD's colours take the entries from there up

// Level backgrounds and the loading screen can be 24-bit sRGB PNGs, or have a
// 256-colour palette. Every other image needs a 256-colour palette.
//
// This is how the 24-bit ones are converted. Dithering suits gradients and
// texture, but its dots stand out on flat surfaces, so levels can have their own
// settings here. A higher contrast penalty means less dithering and so less grain,
// but less accurate colours. At 1 there's next to no dithering left, but colours
// are still matched by how they look. `nearest` doesn't dither at all: each pixel
// gets the nearest RGB colour, like paletted PNGs do.
enum ImageConversion {
    case dither(contrastPenalty: Double)
    case nearest
}
let DEFAULT_CONTRAST_PENALTY = 0.08 // for levels that aren't listed
let LEVEL_CONVERSIONS: [Character: ImageConversion] = [
    "B": .dither(contrastPenalty: 0.12), "H": .dither(contrastPenalty: 1),
    "K": .nearest, "P": .dither(contrastPenalty: 1),
]
let LOADING_CONVERSION: ImageConversion = .dither(contrastPenalty: 0.12)

// The NEX loader draws its loading bar over the loading screen in a fixed palette
// entry (--nex-loadbar in the Makefile), so that entry has to keep its colour
// whatever the screen's other colours are. Layer 2's transparent colour is still
// the Next's default at that point, so black is fine there, but this isn't.
let LOADING_BAR_INDEX = 19
let LOADING_BAR_COLOUR = (r: 7, g: 4, b: 0) // RGB333, the same orange as bootColour in src/screen.c
let LOADING_TRANSPARENT = 0xE3 // RGB332

// Disable stdout buffering so partial prints (terminator: "") appear immediately
setvbuf(stdout, nil, _IONBF, 0)

do {
    if !GAME_ROOT.isEmpty {
        print("Working in \(GAME_ROOT)")
        guard fm.changeCurrentDirectoryPath(GAME_ROOT) else {
            fatalError("Could not change directory to GAME_ROOT: \(GAME_ROOT)")
        }
    }

    if fm.fileExists(atPath: DST) {
        print("Removing \(DST)")
        try fm.removeItem(atPath: DST)
    }

    print("Creating \(DST)")
    try fm.createDirectory(atPath: DST, withIntermediateDirectories: false)

    let resourceSource = try fm.contentsOfDirectory(atPath: ORIG).filter {
        $0.hasSuffix(".pcm") || $0.hasSuffix(".nxp")
    }
    print("Copying: ", terminator: "")
    for item in resourceSource {
        print(item, terminator: " ")
        try fm.copyItem(atPath: "\(ORIG)/\(item)", toPath: "\(DST)/\(item)")
    }
    print("Done")

    print("Font: ", terminator: "")
    try bakeFont().write(to: URL(fileURLWithPath: "\(DST)/\(FONT_FILE)"))
    print("Done")

    print("Sprites: ", terminator: "")
    let spritePaletteSize = try Data(contentsOf: URL(fileURLWithPath: "\(ORIG)/\(SPRITE_PALETTE)")).count
    guard spritePaletteSize == 512 else {
        fatalError("\(SPRITE_PALETTE) is \(spritePaletteSize) bytes - it needs 256 9-bit colours, which is 512")
    }
    for sheet in SPRITE_SHEETS {
        print(sheet, terminator: " ")
        try convertSprites(sheet)
    }
    print("Done")

    // Convert all heightmaps (CoreGraphics, sequential — they are small and fast).
    let heightmaps = try fm.contentsOfDirectory(atPath: ORIG).filter {
        $0.hasPrefix("OperationJeffHeightmap") && $0.hasSuffix(".png")
    }
    print("Heightmaps: ", terminator: "")
    var heightmapFiles = [String]()
    for file in heightmaps {
        print(file, terminator: " ")
        let outputData = convertHeightMap(at: "\(ORIG)/\(file)")
        let outputFileName = file.replacing(".png", with: ".hm")
        try outputData.write(to: URL(filePath: "\(DST)/\(outputFileName)"))
        heightmapFiles.append(outputFileName)
    }
    print("Done")

    // Phase A: convert every image to its raster banks (.nxi) + palette (.nxp).
    // Each conversion is independent, so run them all concurrently.
    print("Converting images... ", terminator: "")
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try convertBanked(from: "\(ORIG)/OperationJeffTitle.png", baseName: "title") }
        group.addTask { try convertBanked(from: "\(ORIG)/OperationJeffInfo.png", baseName: "info") }
        group.addTask { try convertBanked(from: "\(ORIG)/OperationJeffGameOver.png", baseName: "gameOver") }
        for letter in LETTERS {
            group.addTask { try convertBanked(from: "\(ORIG)/OperationJeffLevel\(letter).png", baseName: "level\(letter)", kind: .level,
                                                  conversion: LEVEL_CONVERSIONS[letter] ?? .dither(contrastPenalty: DEFAULT_CONTRAST_PENALTY)) }
            group.addTask { try convertBanked(from: "\(ORIG)/OperationJeffLevelComplete\(letter).png", baseName: "levelComplete\(letter)") }
        }
        try await group.waitForAll()
    }
    print("Done")

    // Phase B: ZX0-compress every output file. Each file is an independent task
    // so the work spreads across all available cores.
    print("Compressing... ", terminator: "")
    try await withThrowingTaskGroup(of: Void.self) { group in
        // Raster banks (10 per image).
        let rasterBases = ["title", "info", "gameOver"] + LETTERS.flatMap { ["level\($0)", "levelComplete\($0)"] }
        for base in rasterBases {
            for number in NUMBERS {
                group.addTask { try compressFile("\(DST)/\(base)_\(number).nxi", to: "\(DST)/\(base)_\(number).nxi.zx0") }
            }
        }
        // Sprite sheets (2 halves each).
        for sheet in SPRITE_SHEETS {
            for half in 0 ..< 2 {
                group.addTask { try compressFile("\(DST)/sprites\(sheet)_\(half).spr", to: "\(DST)/sprites\(sheet)_\(half).spr.zx0") }
            }
        }
        // Palettes (default is copied from source, the rest are generated).
        let paletteBases = ["title", "info", "gameOver", "default"] + LETTERS.flatMap { ["level\($0)", "levelComplete\($0)"] }
        for base in paletteBases {
            group.addTask { try compressFile("\(DST)/\(base).nxp", to: "\(DST)/\(base).nxp.zx0") }
        }
        // Heightmaps (OperationJeffHeightmapX.hm -> heightmapX.hm.zx0).
        for hm in heightmapFiles {
            let suffix = hm.replacingOccurrences(of: "OperationJeffHeightmap", with: "").replacingOccurrences(of: ".hm", with: "")
            group.addTask { try compressFile("\(DST)/\(hm)", to: "\(DST)/heightmap\(suffix).hm.zx0") }
        }
        try await group.waitForAll()
    }
    print("Done")

    let filesDst = try fm.contentsOfDirectory(atPath: DST).filter {
        $0.hasSuffix(".nxp") || $0.hasSuffix(".nxi") || $0.hasSuffix(".spr") || $0.hasSuffix(".hm")
    }
    for file in filesDst {
        try fm.removeItem(atPath: "\(DST)/\(file)")
    }

    let assetFiles = try fm.contentsOfDirectory(atPath: DST).filter {
        $0.hasSuffix(".nxp.zx0") || $0.hasSuffix(".pcm") || $0.hasSuffix(".nxi.zx0") || $0.hasSuffix(".spr.zx0") || $0.hasSuffix(".hm.zx0") || $0 == FONT_FILE
    }.map {
        DST + "/" + $0
    }
    makeAssets(from: assetFiles)

    print("Loading screen")
    try convertEmbedded(from: "\(ORIG)/OperationJeffLoading.png", to: "\(DST)/loadingScreen.nxi")
    print("All done")

} catch {
    print("Error: \(error)")
}

// ----------------------------------------------------------------------- Top level calls

/// Converts a PNG (paletted, or 24-bit for levels) to banked Next raster files (`<base>_<n>.nxi`) plus a
/// `<base>.nxp` palette, matching `gfx2next <in> -pal-min -bitmap-y -bank-8k <out>`.
private func convertBanked(from pngPath: String, baseName: String, kind: ImageKind = .other,
                           conversion: ImageConversion = .nearest) throws {
    let png = try decodePNG(at: pngPath)
    let image = Gfx2Next.convert(png: png, layout: .bitmapY, kind: kind, conversion: conversion)
    if kind == .level, image.colourCount > LEVEL_PALETTE_LIMIT {
        fatalError("\(pngPath) needs \(image.colourCount) colours - the HUD owns palette entries \(LEVEL_PALETTE_LIMIT) and up")
    }
    for (index, bank) in Gfx2Next.banks(image.raster).enumerated() {
        try bank.write(to: URL(fileURLWithPath: "\(DST)/\(baseName)_\(index).nxi"))
    }
    try image.paletteBytes.write(to: URL(fileURLWithPath: "\(DST)/\(baseName).nxp"))
}

/// Splits a sprite sheet into two 8K halves (`sprites<sheet>_<n>.spr`). See SPRITE_SHEETS.
private func convertSprites(_ sheet: String) throws {
    let path = "\(ORIG)/sprites\(sheet).spr"
    let patterns = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    guard patterns.count == SPRITE_SHEET_BYTES else {
        fatalError("\(path) is \(patterns.count) bytes - it needs all 64 8-bit patterns, which is \(SPRITE_SHEET_BYTES)")
    }
    for half in 0 ..< 2 {
        let bytes = patterns[half * SPRITE_HALF_BYTES ..< (half + 1) * SPRITE_HALF_BYTES]
        try Data(bytes).write(to: URL(fileURLWithPath: "\(DST)/sprites\(sheet)_\(half).spr"))
    }
}

/// Converts the loading screen's PNG (paletted or 24-bit) to a single raster file
/// with the palette embedded at the front, matching `gfx2next <in> -pal-min -pal-embed -bitmap <out>`.
private func convertEmbedded(from pngPath: String, to outPath: String) throws {
    let png = try decodePNG(at: pngPath)
    let image = Gfx2Next.convert(png: png, layout: .row, kind: .loadingScreen, conversion: LOADING_CONVERSION)
    var data = Data()
    data.append(image.paletteBytes)
    data.append(image.raster)
    try data.write(to: URL(fileURLWithPath: outPath))
}

/// ZX0-compresses a file, matching `zx0 -f <in> <out>`.
private func compressFile(_ inPath: String, to outPath: String) throws {
    let input = try Data(contentsOf: URL(fileURLWithPath: inPath))
    try zx0Compress(input).write(to: URL(fileURLWithPath: outPath))
    if let fileName = inPath.components(separatedBy: "/").last {
        print(fileName, terminator: " ")
    }
}

private struct FileGroup {
    var files: [FileInfo]
    var totalSize: Int
    let page: Int
    let org: String
    let orgOffset: Int

    mutating func addFile(info: FileInfo) {
        var info = info
        info.pos = totalSize
        files.append(info)
        totalSize += info.size
    }

    func canFit(info: FileInfo) -> Bool {
        info.size <= (8192 - totalSize)
    }

    init(page: Int, org: String, orgOffset: Int) {
        self.page = page
        self.org = org
        self.orgOffset = orgOffset
        files = [FileInfo]()
        totalSize = 0
    }
}

private struct FileInfo {
    let name: String
    let size: Int
    var pos: Int

    var variableName: String {
        name.replacingOccurrences(of: ".", with: "_").components(separatedBy: "/").last!
    }
}

private func getFileSize(_ path: String) -> Int? {
    do {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        if let fileSize = attributes[.size] as? Int {
            return fileSize
        }
    } catch {
        print("Error getting file size for \(path): \(error)")
    }
    return nil
}

private func makeAssets(from filePaths: [String]) {
    var mmu1Files = [FileInfo]()
    var mmu3Files = [FileInfo]()

    for filePath in filePaths where !filePath.contains("loadingScreen.") {
        if let fileSize = getFileSize(filePath) {
            let info = FileInfo(name: filePath, size: fileSize, pos: 0)
            if filePath.contains(".nxp") {
                if fileSize > PALETTE_STAGE_LIMIT {
                    fatalError("\(filePath) is \(fileSize) bytes compressed - over the \(PALETTE_STAGE_LIMIT) byte palette staging slot (PALETTE_STAGE_OFFSET in src/utility.h)")
                }
                mmu3Files.append(info)
            } else {
                mmu1Files.append(info)
            }
        }
    }
    mmu1Files = mmu1Files.sorted { $0.size > $1.size }
    mmu3Files = mmu3Files.sorted { $0.size > $1.size }

    var firstPage = 29

    var mmu3Groups = (firstPage ..< ASSET_PAGE_LIMIT).map { FileGroup(page: $0, org: "0x6000", orgOffset: 0x6000) }
    for info in mmu3Files {
        if let firstFit = mmu3Groups.firstIndex(where: { $0.canFit(info: info) }) {
            var group = mmu3Groups[firstFit]
            group.addFile(info: info)
            mmu3Groups[firstFit] = group
        } else {
            fatalError("Could not place \(info.name) (\(info.size) bytes) - asset pages exhausted (limit \(ASSET_PAGE_LIMIT), reserved for screen prefetch)")
        }
    }
    mmu3Groups.removeAll { $0.totalSize == 0 }

    if let lastFilled = mmu3Groups.last?.page {
        firstPage = lastFilled + 1
    }

    var mmu1Groups = (firstPage ..< ASSET_PAGE_LIMIT).map { FileGroup(page: $0, org: "0x2000", orgOffset: 0x2000) }
    for info in mmu1Files {
        if let firstFit = mmu1Groups.firstIndex(where: { $0.canFit(info: info) }) {
            var group = mmu1Groups[firstFit]
            group.addFile(info: info)
            mmu1Groups[firstFit] = group
        } else if let firstEmpty = mmu1Groups.firstIndex(where: { $0.totalSize == 0 }) {
            var group = mmu1Groups[firstEmpty]
            group.addFile(info: info)
            mmu1Groups.remove(at: firstEmpty)
            mmu1Groups[firstEmpty] = group
        } else {
            fatalError("Could not place \(info.name) (\(info.size) bytes) - asset pages exhausted (limit \(ASSET_PAGE_LIMIT), reserved for screen prefetch)")
        }
    }
    mmu1Groups.removeAll { $0.totalSize == 0 }

    let groups = mmu3Groups + mmu1Groups

    var outputContent = ""
    for group in groups {
        outputContent += """
        ;-------------------------------------------------     

        SECTION PAGE_\(group.page)\n
        """
        for file in group.files {
            outputContent +=
                """
                BINARY "\(file.name)"\n
                """
        }
        outputContent += "\n"
    }

    guard let fontGroup = groups.first(where: { $0.files.contains { $0.name.hasSuffix("/\(FONT_FILE)") } }),
          let fontFile = fontGroup.files.first(where: { $0.name.hasSuffix("/\(FONT_FILE)") }) else {
        fatalError("\(FONT_FILE) was not placed")
    }
    outputContent += fontVariantTables(page: fontGroup.page, offset: fontFile.pos)

    do {
        try outputContent.write(to: URL(fileURLWithPath: "src/assets.asm"), atomically: true, encoding: .utf8)
        print("assets.asm created")
    } catch {
        print("Error writing to output file: \(error)")
    }

    outputContent = """
    #ifndef __ASSETS_H__
    #define __ASSETS_H__\n
    """
    for group in groups {
        for file in group.files {
            let offset = group.orgOffset + file.pos
            outputContent += """
            #define R_\(file.variableName) { \(offset), \(file.size), \(group.page) }\n
            """
        }
    }
    outputContent += "\n#endif\n"

    do {
        try outputContent.write(to: URL(fileURLWithPath: "src/assets.h"), atomically: true, encoding: .utf8)
        print("assets.h created")
    } catch {
        print("Error writing to output file: \(error)")
    }
}

// ----------------------------------------------------------------------- Font

/// Reads src/font.asm (6 `DB` rows a glyph from char 32, the top 3 bits of the top
/// 5 rows used) and bakes FONT_VARIANTS, then FONT_SIDEWAYS_VARIANTS, into one file.
///
/// The DMA's Layer 2 X,Y mode runs each 2D row down a screen column, so a glyph is
/// stored a screen column at a time: 3 columns of 5 for print, 5 of 3 for
/// printSideways. Unlit pixels are 0, which the DMA's transparency skips.
private func bakeFont() throws -> Data {
    let source = try String(contentsOfFile: "src/font.asm", encoding: .utf8)
    let rows = source.split(separator: "\n").compactMap { line -> [Bool]? in
        let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count == 2, parts[0] == "DB", parts[1].count == 8, parts[1].allSatisfy({ $0 == "X" || $0 == "_" }) else {
            return nil
        }
        return parts[1].map { $0 == "X" }
    }
    guard rows.count % 6 == 0, rows.count / 6 >= FONT_GLYPH_COUNT else {
        fatalError("src/font.asm: expected 6 rows a glyph and at least \(FONT_GLYPH_COUNT) glyphs, found \(rows.count) rows")
    }
    func lit(_ glyph: Int, row: Int, column: Int) -> Bool {
        rows[glyph * 6 + row][column]
    }

    var data = Data()
    for variant in FONT_VARIANTS {
        let ink = UInt8(variant.colour)
        for glyph in 0 ..< FONT_GLYPH_COUNT {
            for column in 0 ..< 3 {
                for row in 0 ..< 5 {
                    data.append(lit(glyph, row: row, column: column) ? ink : 0)
                }
            }
        }
    }
    // Sideways text reads upwards: glyph row r is screen column x + r, and glyph
    // column c is screen row y - c, so a column runs from glyph column 2 down to 0.
    for variant in FONT_SIDEWAYS_VARIANTS {
        let ink = UInt8(variant.colour)
        for glyph in 0 ..< FONT_GLYPH_COUNT {
            for row in 0 ..< 5 {
                for column in (0 ..< 3).reversed() {
                    data.append(lit(glyph, row: row, column: column) ? ink : 0)
                }
            }
        }
    }
    guard data.count <= 8192 else {
        fatalError("\(FONT_FILE) is \(data.count) bytes - over a page, so its physical address would not keep one 23:16 byte")
    }
    print("\(FONT_VARIANTS.count) + \(FONT_SIDEWAYS_VARIANTS.count) sideways variants, \(data.count) bytes", terminator: " ")
    return data
}

/// The colour -> source tables _print and _printSideways search, appended to
/// assets.asm because only the packer knows where the font landed. Each table is a
/// count, then per variant: colour, physical address bits 23:16, bits 15:0.
private func fontVariantTables(page: Int, offset: Int) -> String {
    let variantBytes = FONT_GLYPH_COUNT * FONT_GLYPH_BYTES
    let base = 0x40000 + page * 0x2000 + offset

    func table(_ label: String, _ variants: [(colour: Int, name: String)], from first: Int) -> String {
        var text = "\(label):\n    DB \(variants.count)\n"
        for (index, variant) in variants.enumerated() {
            let physical = base + (first + index) * variantBytes
            text += String(format: "    DB %d, $%02X\n    DW $%04X ; %@\n", variant.colour, physical >> 16, physical & 0xFFFF, variant.name)
        }
        return text
    }

    return """
    ;------------------------------------------------- font variants (see _print in dma-ro.asm)

    SECTION PAGE_28_POSTISR
    PUBLIC fontVariants, fontSidewaysVariants

    \(table("fontVariants", FONT_VARIANTS, from: 0))
    \(table("fontSidewaysVariants", FONT_SIDEWAYS_VARIANTS, from: FONT_VARIANTS.count))
    """
}

private func convertHeightMap(at imagePath: String) -> Data {
    guard let imageSource = CGImageSourceCreateWithURL(URL(fileURLWithPath: imagePath) as CFURL, nil) else {
        fatalError("Could not load image from file: $imagePath)")
    }

    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let image = CGImageSourceCreateImageAtIndex(imageSource, 0, options) else {
        fatalError("Could not create image from source")
    }

    let width = image.width
    let height = image.height
    let bitsPerComponent = 8
    let bytesPerRow = width * 4 // 4 bytes per pixel for RGBA
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

    guard let context = CGContext(data: nil,
                                  width: width,
                                  height: height,
                                  bitsPerComponent: bitsPerComponent,
                                  bytesPerRow: bytesPerRow,
                                  space: colorSpace,
                                  bitmapInfo: bitmapInfo.rawValue)
    else {
        fatalError("Could not create CGContext")
    }

    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

    guard let pixelData = context.data else {
        fatalError("Could not get pixel data")
    }

    let buffer = pixelData.assumingMemoryBound(to: UInt8.self)

    var brightnessBytes = Data()

    for y in 0 ..< height {
        for x in 0 ..< width {
            let byteIndex = 4 * (y * width + x) // 4 bytes per pixel (R, G, B, A)
            let r = buffer[byteIndex]
            brightnessBytes.append(r / 8)
        }
    }
    return brightnessBytes
}

// ----------------------------------------------------------------------- ZX0
//
//  Swift port of the standalone ZX0 optimal data compressor (v2.2).
//  Ported only to the extent exercised by this tool: the default
//  `zx0 -f <input> <output>` behaviour (skip = 0, offset limit = 32640,
//  forward mode, interlaced/inverted Elias gamma). Produces byte-identical
//  output to the reference binary.
//
//  The optimal parser is the hot path (O(n * offset) per input), so its
//  working storage uses raw pointers to avoid Swift's array bounds and
//  copy-on-write overhead. The algorithm is a 1:1 translation of the C source.
//
//  Derived from ZX0 by Einar Saukas:
//  (c) Copyright 2021 by Einar Saukas. All rights reserved. (BSD 3-Clause)
//

/// Compresses `input` using ZX0 with the same parameters as `zx0 -f`.
/// A fresh instance is used per call so this is safe to run concurrently.
private func zx0Compress(_ input: [UInt8]) -> [UInt8] {
    ZX0(capacity: input.count * 4 + 1024).run(input)
}

private func zx0Compress(_ input: Data) -> Data {
    Data(zx0Compress([UInt8](input)))
}

private struct Block {
    var chain: Int = -1
    var ghostChain: Int = -1
    var bits: Int = 0
    var index: Int = 0
    var offset: Int = 0
    var references: Int = 0
}

private final class ZX0 {
    private static let initialOffset = 1
    private static let maxOffsetZX0 = 32640

    // MARK: Block pool (memory.c)
    //
    // Blocks live in a contiguous buffer, referenced by index (-1 == NULL).
    // The ghost-chain free list reclaims unreferenced blocks exactly as the C
    // original does, keeping the pool bounded; the buffer only grows when the
    // free list is empty and all slots are in use. Reclamation is purely a
    // memory optimisation and does not affect output.

    private var pool: UnsafeMutablePointer<Block>
    private var poolCapacity: Int
    private var poolUsed = 0
    private var ghostRoot = -1

    init(capacity: Int) {
        poolCapacity = max(capacity, 1024)
        pool = UnsafeMutablePointer<Block>.allocate(capacity: poolCapacity)
        pool.initialize(repeating: Block(), count: poolCapacity)
    }

    deinit {
        pool.deallocate()
    }

    @inline(__always)
    private func growPool() {
        let newCapacity = poolCapacity * 2
        let newPool = UnsafeMutablePointer<Block>.allocate(capacity: newCapacity)
        newPool.initialize(repeating: Block(), count: newCapacity)
        newPool.update(from: pool, count: poolUsed)
        pool.deallocate()
        pool = newPool
        poolCapacity = newCapacity
    }

    @inline(__always)
    private func allocate(_ bits: Int, _ index: Int, _ offset: Int, _ chain: Int) -> Int {
        let ptr: Int
        if ghostRoot != -1 {
            ptr = ghostRoot
            ghostRoot = pool[ptr].ghostChain
            let oldChain = pool[ptr].chain
            if oldChain != -1 {
                pool[oldChain].references -= 1
                if pool[oldChain].references == 0 {
                    pool[oldChain].ghostChain = ghostRoot
                    ghostRoot = oldChain
                }
            }
        } else {
            if poolUsed == poolCapacity { growPool() }
            ptr = poolUsed
            poolUsed += 1
        }
        pool[ptr].bits = bits
        pool[ptr].index = index
        pool[ptr].offset = offset
        if chain != -1 { pool[chain].references += 1 }
        pool[ptr].chain = chain
        pool[ptr].references = 0
        return ptr
    }

    @inline(__always)
    private func assign(_ slot: UnsafeMutablePointer<Int>, _ chain: Int) {
        pool[chain].references += 1
        let old = slot.pointee
        if old != -1 {
            pool[old].references -= 1
            if pool[old].references == 0 {
                pool[old].ghostChain = ghostRoot
                ghostRoot = old
            }
        }
        slot.pointee = chain
    }

    // MARK: Cost helpers (optimize.c)

    @inline(__always)
    private func offsetCeiling(_ index: Int, _ offsetLimit: Int) -> Int {
        if index > offsetLimit { return offsetLimit }
        if index < Self.initialOffset { return Self.initialOffset }
        return index
    }

    @inline(__always)
    private func eliasGammaBits(_ value: Int) -> Int {
        var bits = 1
        var v = value
        while true {
            v >>= 1
            if v == 0 { break }
            bits += 2
        }
        return bits
    }

    @inline(__always)
    private func makeIntBuffer(_ count: Int, _ value: Int) -> UnsafeMutablePointer<Int> {
        let p = UnsafeMutablePointer<Int>.allocate(capacity: count)
        p.initialize(repeating: value, count: count)
        return p
    }

    // MARK: Optimal parse (optimize.c)

    private func optimize(_ inputData: UnsafePointer<UInt8>, _ inputSize: Int, _ skip: Int, _ offsetLimit: Int) -> Int {
        var maxOffset = offsetCeiling(inputSize - 1, offsetLimit)

        let lastLiteral = makeIntBuffer(maxOffset + 1, -1)
        let lastMatch = makeIntBuffer(maxOffset + 1, -1)
        let optimal = makeIntBuffer(inputSize, -1)
        let matchLength = makeIntBuffer(maxOffset + 1, 0)
        let bestLength = makeIntBuffer(inputSize, 0)
        defer {
            lastLiteral.deallocate()
            lastMatch.deallocate()
            optimal.deallocate()
            matchLength.deallocate()
            bestLength.deallocate()
        }

        if inputSize > 2 {
            bestLength[2] = 2
        }

        // Start with fake block.
        assign(lastMatch + Self.initialOffset, allocate(-1, skip - 1, Self.initialOffset, -1))

        var index = skip
        while index < inputSize {
            var bestLengthSize = 2
            maxOffset = offsetCeiling(index, offsetLimit)
            var offset = 1
            while offset <= maxOffset {
                if index != skip && index >= offset && inputData[index] == inputData[index - offset] {
                    // Copy from last offset.
                    if lastLiteral[offset] != -1 {
                        let length = index - pool[lastLiteral[offset]].index
                        let bits = pool[lastLiteral[offset]].bits + 1 + eliasGammaBits(length)
                        assign(lastMatch + offset, allocate(bits, index, offset, lastLiteral[offset]))
                        if optimal[index] == -1 || pool[optimal[index]].bits > bits {
                            assign(optimal + index, lastMatch[offset])
                        }
                    }
                    // Copy from new offset.
                    matchLength[offset] += 1
                    if matchLength[offset] > 1 {
                        if bestLengthSize < matchLength[offset] {
                            var bits = pool[optimal[index - bestLength[bestLengthSize]]].bits + eliasGammaBits(bestLength[bestLengthSize] - 1)
                            repeat {
                                bestLengthSize += 1
                                let bits2 = pool[optimal[index - bestLengthSize]].bits + eliasGammaBits(bestLengthSize - 1)
                                if bits2 <= bits {
                                    bestLength[bestLengthSize] = bestLengthSize
                                    bits = bits2
                                } else {
                                    bestLength[bestLengthSize] = bestLength[bestLengthSize - 1]
                                }
                            } while bestLengthSize < matchLength[offset]
                        }
                        let length = bestLength[matchLength[offset]]
                        let bits = pool[optimal[index - length]].bits + 8 + eliasGammaBits((offset - 1) / 128 + 1) + eliasGammaBits(length - 1)
                        if lastMatch[offset] == -1 || pool[lastMatch[offset]].index != index || pool[lastMatch[offset]].bits > bits {
                            assign(lastMatch + offset, allocate(bits, index, offset, optimal[index - length]))
                            if optimal[index] == -1 || pool[optimal[index]].bits > bits {
                                assign(optimal + index, lastMatch[offset])
                            }
                        }
                    }
                } else {
                    // Copy literals.
                    matchLength[offset] = 0
                    if lastMatch[offset] != -1 {
                        let length = index - pool[lastMatch[offset]].index
                        let bits = pool[lastMatch[offset]].bits + 1 + eliasGammaBits(length) + length * 8
                        assign(lastLiteral + offset, allocate(bits, index, 0, lastMatch[offset]))
                        if optimal[index] == -1 || pool[optimal[index]].bits > bits {
                            assign(optimal + index, lastLiteral[offset])
                        }
                    }
                }
                offset += 1
            }
            index += 1
        }

        return optimal[inputSize - 1]
    }

    // MARK: Output bitstream (compress.c)

    private var output = [UInt8]()
    private var outputIndex = 0
    private var bitIndex = 0
    private var bitMask = 0
    private var diff = 0
    private var backtrack = false

    @inline(__always)
    private func readBytes(_ n: Int, _ delta: inout Int) {
        diff += n
        if delta < diff { delta = diff }
    }

    @inline(__always)
    private func writeByte(_ value: Int) {
        output[outputIndex] = UInt8(truncatingIfNeeded: value)
        outputIndex += 1
        diff -= 1
    }

    @inline(__always)
    private func writeBit(_ value: Bool) {
        if backtrack {
            if value { output[outputIndex - 1] |= 1 }
            backtrack = false
        } else {
            if bitMask == 0 {
                bitMask = 128
                bitIndex = outputIndex
                writeByte(0)
            }
            if value { output[bitIndex] |= UInt8(bitMask) }
            bitMask >>= 1
        }
    }

    private func writeInterlacedEliasGamma(_ value: Int, _ backwardsMode: Bool, _ invertMode: Bool) {
        var i = 2
        while i <= value { i <<= 1 }
        i >>= 1
        while true {
            i >>= 1
            if i == 0 { break }
            writeBit(backwardsMode)
            let dataBit = (value & i) != 0
            writeBit(invertMode ? !dataBit : dataBit)
        }
        writeBit(!backwardsMode)
    }

    private func emit(_ optimalTail: Int, _ inputData: UnsafePointer<UInt8>, _ inputSize: Int, _ skip: Int, _ backwardsMode: Bool, _ invertMode: Bool) -> [UInt8] {
        var lastOffset = Self.initialOffset

        let outputSize = (pool[optimalTail].bits + 25) / 8
        output = [UInt8](repeating: 0, count: outputSize)

        // Un-reverse optimal sequence.
        var prev = -1
        var cur = optimalTail
        while cur != -1 {
            let next = pool[cur].chain
            pool[cur].chain = prev
            prev = cur
            cur = next
        }

        // Initialise data.
        var delta = 0
        diff = outputSize - inputSize + skip
        var inputIndex = skip
        outputIndex = 0
        bitMask = 0
        backtrack = true

        // Generate output.
        var p = prev
        var o = pool[prev].chain
        while o != -1 {
            let length = pool[o].index - pool[p].index
            let offset = pool[o].offset

            if offset == 0 {
                writeBit(false)
                writeInterlacedEliasGamma(length, backwardsMode, false)
                for _ in 0 ..< length {
                    writeByte(Int(inputData[inputIndex]))
                    inputIndex += 1
                    readBytes(1, &delta)
                }
            } else if offset == lastOffset {
                writeBit(false)
                writeInterlacedEliasGamma(length, backwardsMode, false)
                inputIndex += length
                readBytes(length, &delta)
            } else {
                writeBit(true)
                writeInterlacedEliasGamma((offset - 1) / 128 + 1, backwardsMode, invertMode)
                if backwardsMode {
                    writeByte(((offset - 1) % 128) << 1)
                } else {
                    writeByte((127 - (offset - 1) % 128) << 1)
                }
                backtrack = true
                writeInterlacedEliasGamma(length - 1, backwardsMode, false)
                inputIndex += length
                readBytes(length, &delta)

                lastOffset = offset
            }

            p = o
            o = pool[o].chain
        }

        // End marker.
        writeBit(true)
        writeInterlacedEliasGamma(256, backwardsMode, invertMode)

        return output
    }

    // MARK: Entry point (matches `zx0 -f`)

    func run(_ input: [UInt8]) -> [UInt8] {
        if input.isEmpty { return [] }
        return input.withUnsafeBufferPointer { buffer -> [UInt8] in
            let base = buffer.baseAddress!
            let inputSize = buffer.count
            let tail = optimize(base, inputSize, 0, Self.maxOffsetZX0)
            return emit(tail, base, inputSize, 0, false, true)
        }
    }
}

// ----------------------------------------------------------------------- Gfx2Next
//
//  Swift port of the gfx2next conversion paths exercised by this tool:
//      gfx2next <in.png> -pal-min -bitmap-y -bank-8k <out.nxi>   (screens/levels)
//      gfx2next <in.png> -pal-min -pal-embed -bitmap <out.nxi>   (loading screen)
//
//  Both use the defaults colour_mode = DISTANCE and 8-bit (non-4bit) output.
//  Produces byte-identical .nxi/.nxp data to the reference binary.
//
//  Derived from Gfx2Next by RustyPixels (MIT License, 2020).
//

private enum RasterLayout {
    case bitmapY // -bitmap-y: column-major (320x256 layer 2)
    case row     // -bitmap: row-major
}

private enum ImageKind {
    case level         // see LEVEL_OPAQUE_BLACK
    case loadingScreen // see LOADING_BAR_INDEX
    case other         // paletted PNGs only
}

private struct NextImage {
    /// 256 entries * 2 bytes, little-endian (512 bytes).
    let paletteBytes: Data
    /// Palette indices arranged per the requested layout (width * height bytes).
    let raster: Data
    /// Distinct colours in the palette (the rest is black padding).
    let colourCount: Int
}

private enum Gfx2Next {
    static let bankSize = 8192

    // MARK: Colour conversion helpers (gfx2next.c)

    private static func c8_to_c3(_ c8: Int) -> Int {
        // COLORMODE_DISTANCE behaves as ROUND.
        Int((Double(c8) * 7.0 / 255.0).rounded())
    }

    private static func c3_to_c8(_ c3: Int) -> Int {
        Int((Double(c3) * 255.0 / 7.0).rounded())
    }

    private static func rgb888(_ r: Int, _ g: Int, _ b: Int) -> Int {
        (r << 16) | (g << 8) | b
    }

    private static func rgb888_to_rgb333(_ packed: Int) -> Int {
        let r8 = (packed >> 16) & 0xff
        let g8 = (packed >> 8) & 0xff
        let b8 = packed & 0xff
        return (c8_to_c3(r8) << 6) | (c8_to_c3(g8) << 3) | c8_to_c3(b8)
    }

    fileprivate static func rgb333_to_rgb888(_ rgb333: Int) -> Int {
        let r3 = (rgb333 >> 6) & 7
        let g3 = (rgb333 >> 3) & 7
        let b3 = rgb333 & 7
        return rgb888(c3_to_c8(r3), c3_to_c8(g3), c3_to_c8(b3))
    }

    /// Nearest of the 512 RGB333 colours by Euclidean distance (use_333 path).
    /// Squared distance preserves the reference's ordering and tie-breaking.
    private static func nearestRGB333Color(_ packed: Int) -> Int {
        let r = (packed >> 16) & 0xff
        let g = (packed >> 8) & 0xff
        let b = packed & 0xff
        var match = 0
        var minDist = Double.greatestFiniteMagnitude
        for i in 0 ..< 512 {
            let pal = rgb333_to_rgb888(i)
            let rp = (pal >> 16) & 0xff
            let gp = (pal >> 8) & 0xff
            let bp = pal & 0xff
            let dr = Double(rp - r), dg = Double(gp - g), db = Double(bp - b)
            let dist = dr * dr + dg * dg + db * db
            if dist < minDist {
                match = pal
                minDist = dist
                if dist == 0 { return pal }
            }
        }
        return match
    }

    // MARK: Conversion

    /// Reproduces gfx2next's process_palette (DISTANCE + pal-min) and
    /// create_next_palette, plus the pixel-index remap and raster layout.
    /// For levels, the HUD's L comes out black, and pixels elsewhere that would be
    /// the transparent colour come out as LEVEL_OPAQUE_BLACK instead.
    /// `conversion` is only for 24-bit images, which aren't gfx2next's. They're
    /// dithered (see Dither) or get the nearest colours, like paletted ones.
    static func convert(png: DecodedPNG, layout: RasterLayout, kind: ImageKind, conversion: ImageConversion) -> NextImage {
        let width = png.width
        let height = png.height

        if png.trueColours != nil, kind == .other {
            fatalError("Only level backgrounds and the loading screen can be 24-bit PNGs - export the others with a 256-colour palette")
        }
        if let trueColours = png.trueColours, case let .dither(contrastPenalty) = conversion {
            let pixelColours = kind == .level
                ? Dither.convert(trueColours, width: width, height: height, colours: .level, contrastPenalty: contrastPenalty,
                                 left: LEVEL_HUD_COLUMNS, top: LEVEL_HUD_ROWS)
                : Dither.convert(trueColours, width: width, height: height, colours: .loadingScreen, contrastPenalty: contrastPenalty)
            // Black is always in the palette for paletted levels too
            return build(pixelColours, colours: pixelColours + [0], width: width, height: height, layout: layout, kind: kind)
        }

        var converted = [Int]() // the whole palette's colours, even unused ones
        var pixelColours: [Int]
        if let trueColours = png.trueColours {
            var nearest = [Int: Int]()
            pixelColours = trueColours.map { colour in
                let match = nearest[colour] ?? nearestRGB333Color(colour)
                nearest[colour] = match
                return match
            }
        } else {
            // Build the full 256-entry palette (unused entries are black), then
            // convert every colour to its nearest RGB333 representation.
            converted = [Int](repeating: 0, count: 256)
            for i in 0 ..< 256 {
                let src: Int
                if i < png.palette.count {
                    let c = png.palette[i]
                    src = rgb888(Int(c.r), Int(c.g), Int(c.b))
                } else {
                    src = 0
                }
                converted[i] = nearestRGB333Color(src)
            }
            pixelColours = png.indices.map { converted[Int($0)] }
        }

        // For levels, fill the playfield's holes and clear the rest
        let opaqueBlack = rgb333_to_rgb888(LEVEL_OPAQUE_BLACK.r << 6 | LEVEL_OPAQUE_BLACK.g << 3 | LEVEL_OPAQUE_BLACK.b)
        if kind == .level {
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let i = y * width + x
                    if y < LEVEL_HUD_ROWS || x < LEVEL_HUD_COLUMNS {
                        pixelColours[i] = 0
                    } else if rgb888_to_rgb333(pixelColours[i]) >> 1 == 0 {
                        pixelColours[i] = opaqueBlack
                    }
                }
            }
        }

        return build(pixelColours, colours: converted + pixelColours + (kind == .level ? [0] : []),
                     width: width, height: height, layout: layout, kind: kind)
    }

    /// Makes the palette from `colours`, which has to include every pixel's, and
    /// the raster from the pixels.
    private static func build(_ pixelColours: [Int], colours: [Int], width: Int, height: Int, layout: RasterLayout, kind: ImageKind) -> NextImage {
        // Minimise: sort ascending, remove duplicates, pad the tail with 0.
        var minimized = [Int]()
        for colour in colours.sorted() where minimized.last != colour {
            minimized.append(colour)
        }
        if kind == .loadingScreen {
            let bar = rgb333_to_rgb888(LOADING_BAR_COLOUR.r << 6 | LOADING_BAR_COLOUR.g << 3 | LOADING_BAR_COLOUR.b)
            minimized.removeAll { $0 == bar }
            minimized += [Int](repeating: 0, count: max(0, LOADING_BAR_INDEX - minimized.count))
            minimized.insert(bar, at: LOADING_BAR_INDEX)
        }
        guard minimized.count <= 256 else {
            fatalError("\(minimized.count) colours after conversion - more than a palette holds")
        }
        let colourCount = minimized.count
        minimized += [Int](repeating: 0, count: 256 - colourCount) // padding to black

        // Map each colour to its index in the minimised palette, and remap pixels.
        var firstIndex = [Int: Int]()
        for (j, colour) in minimized[0 ..< colourCount].enumerated() {
            firstIndex[colour] = j
        }
        let remapped = pixelColours.map { UInt8(truncatingIfNeeded: firstIndex[$0]!) }

        // Build the Next palette (512 bytes, little-endian uint16 per entry).
        var paletteBytes = Data(capacity: 512)
        for i in 0 ..< 256 {
            let rgb333 = rgb888_to_rgb333(minimized[i])
            let rgb332 = (rgb333 >> 1) & 0xff
            let b1 = rgb333 & 1
            let word = (b1 << 8) | rgb332
            paletteBytes.append(UInt8(word & 0xff))
            paletteBytes.append(UInt8((word >> 8) & 0xff))
        }

        // Arrange the raster.
        var raster = [UInt8](repeating: 0, count: width * height)
        switch layout {
        case .row:
            raster = remapped
        case .bitmapY:
            for y in 0 ..< height {
                for x in 0 ..< width {
                    raster[y + x * height] = remapped[y * width + x]
                }
            }
        }

        return NextImage(paletteBytes: paletteBytes, raster: Data(raster), colourCount: colourCount)
    }

    /// Splits raster data into 8 KB banks, matching `-bank-8k`.
    static func banks(_ raster: Data) -> [Data] {
        var result = [Data]()
        var offset = 0
        while offset < raster.count {
            let end = min(offset + bankSize, raster.count)
            result.append(raster.subdata(in: offset ..< end))
            offset = end
        }
        return result
    }
}

// ----------------------------------------------------------------------- Dither
//
//  Converts 24-bit level backgrounds and loading screens. The Next only has 8 levels each of red,
//  green and blue, so the nearest colour is often a visibly different hue, and
//  smooth areas turn into patches. The images don't come close to filling the
//  palette, so more entries wouldn't help. Instead, each colour becomes whichever
//  mix of two Next colours looks closest to it, less a penalty for how different
//  those two look, which keeps the grain down. A blue noise pattern decides which
//  of the two each pixel gets, since it has no visible structure.
//
//  Colours are compared in OKLab (https://bottosson.github.io/posts/oklab/), and
//  mixed in linear light, as the eye would.
//

private enum Dither {
    /// How much differences in hue and saturation count, compared to lightness
    static let chromaWeight = 2.0
    /// Mixes are in eighths, of this many of the nearest colours
    static let mixSteps = 8
    static let candidateCount = 14

    typealias Vector = SIMD3<Double>

    private struct Mix {
        let dark: Int
        let light: Int
        let lightShare: Double
    }

    fileprivate struct NextColour {
        let rgb888: Int
        let linear: Vector
        let lab: Vector
    }

    /// The colours an image can use: every Next colour but the transparent one, which
    /// is compared as RGB332. `limit` is how many there's room for in the palette,
    /// counting black, which is always in it.
    struct Colours {
        fileprivate let opaque: [NextColour]
        fileprivate let darkestLightness: Double
        fileprivate let limit: Int

        static let level = Colours(transparent: 0, limit: LEVEL_PALETTE_LIMIT) // see LEVEL_OPAQUE_BLACK
        static let loadingScreen = Colours(transparent: LOADING_TRANSPARENT, limit: 255) // and the loading bar's

        private init(opaque: [NextColour], limit: Int) {
            self.opaque = opaque
            self.limit = limit
            darkestLightness = opaque.map(\.lab.x).min()!
        }

        private init(transparent: Int, limit: Int) {
            let opaque = (0 ..< 512).filter { $0 >> 1 != transparent }.map {
                let rgb = Gfx2Next.rgb333_to_rgb888($0)
                // The exact level rather than the rounded one, so that greys are neutral
                let linear = Vector(linearLevel($0 >> 6 & 7), linearLevel($0 >> 3 & 7), linearLevel($0 & 7))
                return NextColour(rgb888: rgb, linear: linear, lab: weightedLab(linear))
            }
            self.init(opaque: opaque, limit: limit)
        }

        fileprivate func keeping(_ kept: Set<Int>) -> Colours {
            Colours(opaque: opaque.filter { kept.contains($0.rgb888) }, limit: limit)
        }
    }

    fileprivate static func linearLevel(_ level: Int) -> Double {
        toLinear(Double(level) / 7)
    }

    private static func toLinear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    /// Linear sRGB to OKLab, with its a and b scaled by chromaWeight
    fileprivate static func weightedLab(_ c: Vector) -> Vector {
        let l = cbrt(0.4122214708 * c.x + 0.5363325363 * c.y + 0.0514459929 * c.z)
        let m = cbrt(0.2119034982 * c.x + 0.6806995451 * c.y + 0.1073969566 * c.z)
        let s = cbrt(0.0883024619 * c.x + 0.2817188376 * c.y + 0.6299787005 * c.z)
        return Vector(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            (1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s) * chromaWeight,
            (0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s) * chromaWeight
        )
    }

    private static func squaredDistance(_ a: Vector, _ b: Vector) -> Double {
        let d = a - b
        return (d * d).sum()
    }

    private static func bestMix(for packed: Int, from colours: Colours, contrastPenalty: Double) -> Mix {
        let target = weightedLab(Vector(
            toLinear(Double(packed >> 16 & 0xff) / 255),
            toLinear(Double(packed >> 8 & 0xff) / 255),
            toLinear(Double(packed & 0xff) / 255)
        ))
        // Ties go to the first, so that the output never varies between runs
        let nearest = colours.opaque.enumerated()
            .map { (index: $0.offset, distance: squaredDistance($0.element.lab, target)) }
            .sorted { ($0.distance, $0.index) < ($1.distance, $1.index) }
            .prefix(candidateCount)
        let candidates = nearest.map { colours.opaque[$0.index] }

        var best = Mix(dark: candidates[0].rgb888, light: candidates[0].rgb888, lightShare: 0)
        // Nothing opaque is this dark, so a mix could only cancel out the hue, by
        // speckling what should be solid black with something lighter
        if target.x < colours.darkestLightness {
            return best
        }

        var bestCost = nearest[0].distance
        for i in 0 ..< candidates.count {
            for j in i + 1 ..< candidates.count {
                // Always dark to light, so that neighbouring mixes' patterns line up
                let (dark, light) = candidates[i].lab.x <= candidates[j].lab.x
                    ? (candidates[i], candidates[j]) : (candidates[j], candidates[i])
                let contrast = squaredDistance(dark.lab, light.lab)
                for step in 1 ..< mixSteps {
                    let share = Double(step) / Double(mixSteps)
                    let mixed = weightedLab(dark.linear * (1 - share) + light.linear * share)
                    // Even mixes are the grainiest
                    let cost = squaredDistance(mixed, target) + contrastPenalty * contrast * 4 * share * (1 - share)
                    if cost < bestCost {
                        bestCost = cost
                        best = Mix(dark: dark.rgb888, light: light.rgb888, lightShare: share)
                    }
                }
            }
        }
        return best
    }

    /// Returns each pixel's colour. Anything left of `left` or above `top` is black.
    /// If that takes more colours than the palette has room for, it's done again
    /// with only the most used ones, so that the mixes make the best of those.
    static func convert(_ pixels: [Int], width: Int, height: Int, colours: Colours, contrastPenalty: Double,
                        left: Int = 0, top: Int = 0) -> [Int] {
        let result = dither(pixels, width: width, height: height, colours: colours, contrastPenalty: contrastPenalty, left: left, top: top)
        var uses = [Int: Int]()
        for colour in result where colour != 0 {
            uses[colour, default: 0] += 1
        }
        guard uses.count > colours.limit - 1 else {
            return result
        }
        let mostUsed = uses.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(colours.limit - 1).map(\.key)
        return dither(pixels, width: width, height: height, colours: colours.keeping(Set(mostUsed + [0])),
                      contrastPenalty: contrastPenalty, left: left, top: top)
    }

    private static func dither(_ pixels: [Int], width: Int, height: Int, colours: Colours, contrastPenalty: Double,
                               left: Int, top: Int) -> [Int] {
        var mixes = [Int: Mix]()
        var result = [Int](repeating: 0, count: pixels.count)
        for y in top ..< height {
            for x in left ..< width {
                let i = y * width + x
                let colour = pixels[i]
                let mix = mixes[colour] ?? bestMix(for: colour, from: colours, contrastPenalty: contrastPenalty)
                mixes[colour] = mix
                let threshold = blueNoise[(y % noiseSize) * noiseSize + x % noiseSize]
                result[i] = threshold < mix.lightShare ? mix.light : mix.dark
            }
        }
        return result
    }

    // MARK: Blue noise

    static let noiseSize = 64

    /// A tiling threshold map (0-1) from Ulichney's void-and-cluster method. Points
    /// are added or removed one at a time, always in the biggest gap or the
    /// tightest cluster, and the order they go in is the map.
    private static let blueNoise: [Double] = {
        let n = noiseSize
        let count = n * n
        let sigma = 1.5
        let kernel: [Double] = (0 ..< count).map {
            let x = min($0 % n, n - $0 % n)
            let y = min($0 / n, n - $0 / n)
            return exp(-Double(x * x + y * y) / (2 * sigma * sigma))
        }

        var on = [Bool](repeating: false, count: count)
        var energy = [Double](repeating: 0, count: count)
        func set(_ point: Int, _ value: Bool) {
            on[point] = value
            let sign = value ? 1.0 : -1.0
            let px = point % n
            let py = point / n
            for y in 0 ..< n {
                let row = ((y - py + n) % n) * n
                for x in 0 ..< n {
                    energy[y * n + x] += sign * kernel[row + (x - px + n) % n]
                }
            }
        }
        func tightestCluster() -> Int {
            (0 ..< count).filter { on[$0] }.max { energy[$0] < energy[$1] }!
        }
        func biggestGap() -> Int {
            (0 ..< count).filter { !on[$0] }.min { energy[$0] < energy[$1] }!
        }

        // Start with a tenth of the points, from a fixed seed so that every run
        // gives the same output, and even them out
        var seed: UInt32 = 12345
        let initial = count / 10
        var placed = 0
        while placed < initial {
            seed = seed &* 1664525 &+ 1013904223
            let point = Int(seed >> 16) % count
            if !on[point] {
                set(point, true)
                placed += 1
            }
        }
        for _ in 0 ..< count {
            let from = tightestCluster()
            set(from, false)
            let to = biggestGap()
            set(to, true)
            if from == to { break }
        }

        var rank = [Int](repeating: 0, count: count)
        let startingOn = on
        let startingEnergy = energy
        for r in stride(from: initial - 1, through: 0, by: -1) {
            let point = tightestCluster()
            rank[point] = r
            set(point, false)
        }
        on = startingOn
        energy = startingEnergy
        for r in initial ..< count {
            let point = biggestGap()
            rank[point] = r
            set(point, true)
        }
        return rank.map { (Double($0) + 0.5) / Double(count) }
    }()
}

// ----------------------------------------------------------------------- PNGDecoder
//
//  Minimal PNG decoder for 8-bit paletted (colour type 3) images, which is
//  the only format gfx2next accepts, and 24-bit ones (2, or 6 with alpha,
//  which is ignored). Parses IHDR/PLTE/IDAT, inflates the image data with the
//  system Compression framework and reverses the PNG scanline filters. For
//  paletted images, returns the raw palette indices and the palette table,
//  exactly as gfx2next obtains them from LodePNG. Colour profiles are ignored,
//  so images have to be sRGB.
//

private struct DecodedPNG {
    let width: Int
    let height: Int
    /// One palette index per pixel, row-major (count == width * height).
    let indices: [UInt8]
    /// Palette entries from the PLTE chunk, in file order (RGB).
    let palette: [(r: UInt8, g: UInt8, b: UInt8)]
    /// For 24-bit images only, and then instead of the above: one packed RGB
    /// colour per pixel, row-major.
    let trueColours: [Int]?
}

private enum PNGDecodeError: Error {
    case notAPNG
    case unsupportedFormat(String)
    case truncated
    case inflateFailed
}

private func decodePNG(at path: String) throws -> DecodedPNG {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    return try decodePNG(data)
}

private func decodePNG(_ data: Data) throws -> DecodedPNG {
    let bytes = [UInt8](data)
    let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    guard bytes.count > 8, Array(bytes[0 ..< 8]) == signature else {
        throw PNGDecodeError.notAPNG
    }

    func be32(_ offset: Int) -> Int {
        (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
    }

    var width = 0
    var height = 0
    var channels = 1
    var palette = [(r: UInt8, g: UInt8, b: UInt8)]()
    var idat = [UInt8]()

    var p = 8
    while p + 8 <= bytes.count {
        let length = be32(p)
        let typeStart = p + 4
        guard typeStart + 4 <= bytes.count else { throw PNGDecodeError.truncated }
        let type = String(bytes: bytes[typeStart ..< typeStart + 4], encoding: .ascii) ?? ""
        let dataStart = typeStart + 4
        guard dataStart + length + 4 <= bytes.count else { throw PNGDecodeError.truncated }

        switch type {
        case "IHDR":
            width = be32(dataStart)
            height = be32(dataStart + 4)
            let bitDepth = bytes[dataStart + 8]
            let colorType = bytes[dataStart + 9]
            let interlace = bytes[dataStart + 12]
            guard bitDepth == 8, let count = [3: 1, 2: 3, 6: 4][colorType] else {
                throw PNGDecodeError.unsupportedFormat("Must be an 8-bit paletted or 24-bit image (bitDepth=\(bitDepth), colorType=\(colorType))")
            }
            channels = count
            guard interlace == 0 else {
                throw PNGDecodeError.unsupportedFormat("Interlaced PNGs are not supported")
            }
        case "PLTE":
            var i = dataStart
            while i + 3 <= dataStart + length {
                palette.append((bytes[i], bytes[i + 1], bytes[i + 2]))
                i += 3
            }
        case "IDAT":
            idat.append(contentsOf: bytes[dataStart ..< dataStart + length])
        case "IEND":
            p = bytes.count
            continue
        default:
            break
        }

        p = dataStart + length + 4 // skip data + CRC
    }

    guard width > 0, height > 0 else { throw PNGDecodeError.truncated }

    // Inflate the zlib stream. The system Compression framework's ZLIB
    // algorithm is raw DEFLATE (RFC 1951), so drop the 2-byte zlib header
    // and the trailing 4-byte Adler-32 checksum.
    guard idat.count > 6 else { throw PNGDecodeError.inflateFailed }
    let deflate = Array(idat[2 ..< idat.count - 4])

    let rowBytes = width * channels
    let stride = rowBytes + 1 // one filter-type byte per scanline + the pixels
    let rawSize = stride * height
    var raw = [UInt8](repeating: 0, count: rawSize)
    let produced = deflate.withUnsafeBufferPointer { src -> Int in
        raw.withUnsafeMutableBufferPointer { dst in
            compression_decode_buffer(dst.baseAddress!, rawSize, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
        }
    }
    guard produced == rawSize else { throw PNGDecodeError.inflateFailed }

    // Reverse the per-scanline filters (bpp == 1 for 8-bit indexed).
    var samples = [UInt8](repeating: 0, count: rowBytes * height)
    let bpp = channels
    for y in 0 ..< height {
        let filterType = raw[y * stride]
        let rowIn = y * stride + 1
        let rowOut = y * rowBytes
        for x in 0 ..< rowBytes {
            let value = Int(raw[rowIn + x])
            let a = x >= bpp ? Int(samples[rowOut + x - bpp]) : 0          // left
            let b = y > 0 ? Int(samples[rowOut - rowBytes + x]) : 0           // up
            let c = (y > 0 && x >= bpp) ? Int(samples[rowOut - rowBytes + x - bpp]) : 0 // up-left
            let recon: Int
            switch filterType {
            case 0: recon = value
            case 1: recon = value + a
            case 2: recon = value + b
            case 3: recon = value + (a + b) / 2
            case 4: recon = value + paeth(a, b, c)
            default: throw PNGDecodeError.unsupportedFormat("Unknown filter type \(filterType)")
            }
            samples[rowOut + x] = UInt8(truncatingIfNeeded: recon)
        }
    }

    guard channels > 1 else {
        return DecodedPNG(width: width, height: height, indices: samples, palette: palette, trueColours: nil)
    }
    let trueColours = Swift.stride(from: 0, to: samples.count, by: channels).map {
        Int(samples[$0]) << 16 | Int(samples[$0 + 1]) << 8 | Int(samples[$0 + 2])
    }
    return DecodedPNG(width: width, height: height, indices: [], palette: [], trueColours: trueColours)
}

private func paeth(_ a: Int, _ b: Int, _ c: Int) -> Int {
    let p = a + b - c
    let pa = abs(p - a)
    let pb = abs(p - b)
    let pc = abs(p - c)
    if pa <= pb && pa <= pc { return a }
    if pb <= pc { return b }
    return c
}
