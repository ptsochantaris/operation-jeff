INSTALL_PATH=$(shell pwd)/../nextsync12/server/OperationJeff

CC=zcc
AS=zcc
SUBTYPE=nex
TARGET=+zxn
# NOTE: must stay sdcc_iy, not sdcc_ix. The variants are otherwise identical; the only
# difference is that zxn.cfg adds --reserve-regs-iy to zsdcc for this one, which takes IY
# out of sdcc's register allocator entirely (verified: zero IY operands in the generated
# code). jeffpos/zx0/copper-ro/graphics-ro/graphics-rw all take IY without saving it, so
# switching variant would silently corrupt them.
CLIB=sdcc_iy
VERBOSITY=-vn
PRAGMA_FILE=zpragma.inc
INCLUDES=
# NOTE: --fomit-frame-pointer is deliberately NOT used. zsdcc 4.5 ignored it and always
# built IX frames; 4.6 honours it and addresses locals SP-relatively, but miscompiles that
# path - it emits a dead "ld hl,N / add hl,sp" that clobbers the pointer a following
# "dec hl" chain relies on, so an operand is read (N-M) bytes low, off the end of the
# frame into the return address (broke layer2box/layer2roundedBox). It is also documented
# as incompatible with --reserve-regs-iy, so it would cost us the free IY as well.
# NOTE: --opt-code-speed used to arrive implicitly: the --math16 alias expands to
# --opt-code-speed=inlineints, and it changes the generated code in 13 of the C files. The
# project no longer uses floating point, so --math16/-lm/-float=ieee16 are gone and the
# speed option is spelled out to keep the codegen identical. (The =inlineints suffix only
# means something to sccz80; zsdcc receives a bare --opt-code-speed either way.)
CFLAGS=$(TARGET) $(VERBOSITY) -c -SO3 --max-allocs-per-node200000 --opt-code-speed --constsegPAGE_28_POSTISR -compiler=sdcc -clib=$(CLIB) -pragma-include=$(PRAGMA_FILE) $(INCLUDES)
LDFLAGS=$(TARGET) $(VERBOSITY) -Cz"--nex-border 0" -Cz"--nex-loadbar 19" -Cz"--nex-screen resources/loadingScreen.nxi" -Cz"--clean" -compiler=sdcc -clib=$(CLIB) -pragma-include=$(PRAGMA_FILE)
ASFLAGS=$(TARGET) $(VERBOSITY) -c
OBJDIR=build
SRC=src

OBJECTS = $(addprefix $(OBJDIR)/, \
	jeff.o \
	ctc.o \
	jeffpos.o \
	copper-ro.o \
	copper-rw.o \
	screen.o \
	bomb.o \
	stars.o \
	stats.o \
	effects.o \
	effects-telegraph.o \
	end_of_level.o \
	hud.o \
	keyboard.o \
	files.o \
	stream.o \
	stream-ro.o \
	stream-rw.o \
	sprites.o \
	copper.o \
	leds.o \
	mouse.o \
	gameover.o \
	menu.o \
	game.o \
	levelinfo.o \
	sound.o \
	bonus.o \
	tilemap.o \
	tiles.o \
	main.o \
	assets.o \
	base.o \
	zx0.o \
	font.o \
	dma-ro.o \
	dma-rw.o \
	graphics-ro.o \
	graphics-rw.o \
	control-ro.o \
	control-rw.o \
	ctc-ro.o \
	ctc-rw.o \
	interrupts-ro.o \
	interrupts-rw.o \
	utility-ro.o \
	utility-rw.o \
	audio.o \
)

# Every object depends on every header: there is no per-file dependency
# tracking, and a stale object is far worse than a rebuild (make -j20 does a
# clean build in ~30s). makeAssets.swift regenerates assets.h, and the C files
# holding resource tables (levelinfo.c, sprites.c, ...) must pick up the new
# addresses - a stale one points the game at the wrong data.
HEADERS=$(wildcard $(SRC)/*.h)

$(OBJDIR)/%.o: $(SRC)/%.c $(PRAGMA_FILE) $(HEADERS)
	$(CC) $(CFLAGS) -o $@ $<

$(OBJDIR)/%.o: $(SRC)/%.asm
	$(AS) $(ASFLAGS) -o $@ $<

# assets.asm BINARY-includes the converted resources
$(OBJDIR)/assets.o: $(wildcard resources/*)

# The finished game: a folder with the NEX in it, and the music it streams in a
# "music" subfolder, which is where src/stream.c looks for it. src/stream.h says
# what format it has to be in.
PACKAGE=dist/OperationJeff
MUSIC=$(wildcard music/*.pcm)

.PHONY: all makedir OperationJeff install clean

all: OperationJeff

makedir:
	mkdir -p build

# The oldest core the game will start on. The DMA code (src/dma-ro.asm) needs the
# zxnDDMA of core 3.03.00, but 3.03.03 also made 28MHz operation faster. The game
# could run slower on anything older without anyone realising why, so that's the
# minimum.
#
# appmake has no option for the NEX header's "required core version" (bytes
# 135-137: major, minor, sub-minor) and writes 3.02.00 there, so patch it after
# linking. The NEX loader then refuses to start the game on an older core. One
# without the zxnDDMA would misread the new commands' operands as register writes.
NEX_CORE_VERSION=\003\003\003

OperationJeff: makedir $(OBJECTS)
	$(CC) $(LDFLAGS) $(OBJECTS) -o $(OBJDIR)/OperationJeff.nex -create-app -subtype=$(SUBTYPE)
	printf '$(NEX_CORE_VERSION)' | dd of=$(OBJDIR)/OperationJeff.nex bs=1 seek=135 conv=notrunc 2>/dev/null
	mkdir -p $(PACKAGE)/music
	cp $(OBJDIR)/OperationJeff.nex $(PACKAGE)/
	$(if $(MUSIC),cp -p $(MUSIC) $(PACKAGE)/music/)

# Puts the same folder where NextSync will send it from. Only copy the music that
# changed: a newer timestamp makes NextSync send the whole file again.
install: all
	mkdir -p $(INSTALL_PATH)/music
	cp $(PACKAGE)/OperationJeff.nex $(INSTALL_PATH)/
	@for f in $(MUSIC); do \
		cmp -s $$f $(INSTALL_PATH)/$$f || cp -v $$f $(INSTALL_PATH)/$$f || exit 1; \
	done

clean:
	rm build/*
