#ifndef __FILES_H__
#define __FILES_H__

#include "types.h"
#include <arch/zxn/esxdos.h>

void esxDosRomSetup(void) __z88dk_fastcall;

// Every pointer passed to these, filenames included, must be to memory outside
// 0x0000-0x3FFF: the ROM covers it during the call. That rules out string
// literals and anything else const, which all live in bank 28.

// 1 if the file doesn't exist, or is shorter than size
byte isFileIncomplete(const char *restrict filename, word size) __z88dk_callee;
// Writes a file from the start, creating it if needed. Can stall for a minute or more.
void createFile(void *src, word len, const char *restrict filename) __z88dk_callee;
// Reads (ESX_MODE_READ) or overwrites (ESX_MODE_WRITE) part of an existing file. Does
// nothing if the file is missing or ends before offset + len: it never creates or
// extends one, so it avoids createFile's stall. Stops the music first.
void transferData(void *data, word offset, word len, const char *restrict filename, byte mode) __z88dk_callee;

// Streaming, for stream.c. While a stream is open, closeStream is the only OS call
// that's allowed.

// Fills in where a file is on the card, and returns its size in whole sectors.
// Returns 0 if it's missing, empty, 32MB or more, or in too many fragments for
// the map.
word mapFile(const char *restrict filename, struct esx_filemap_entry *restrict map, byte maxEntries) __z88dk_callee;
// Whether card addresses (after mapFile) count sectors, rather than bytes
byte streamUsesSectorAddresses(void) __z88dk_fastcall;
// Returns 1 if it worked. The data may not be ready yet: poll for the token first.
byte openStream(const struct esx_filemap_entry *entry) __z88dk_fastcall;
void closeStream(void) __z88dk_fastcall;

#endif
