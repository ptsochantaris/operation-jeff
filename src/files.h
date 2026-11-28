#ifndef __FILES_H__
#define __FILES_H__

#include "types.h"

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
// extends one, so it avoids createFile's stall.
void transferData(void *data, word offset, word len, const char *restrict filename, byte mode) __z88dk_callee;

#endif
