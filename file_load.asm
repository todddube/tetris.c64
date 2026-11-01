//==================================================================
// FILE_LOAD - load the hi-score table from disk (device 8)
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Reads the file "HISCORES" from the disk in drive 8 straight into the 30-byte
// table (hiscore_table_start..hiscore_table_end, hi-scores.asm). The file is
// what file_save.asm wrote: a normal PRG, 2-byte load address followed by
// the 30 table bytes. The load is relocated into the table (secondary
// address 0 = use the X/Y address, ignore the file's own header address).
// Because it uses the KERNAL, the KERNAL must be banked in (it always is in
// this game).
//
// Safety: the table is reset to the defaults before the call (main.asm), and
// again here if anything looks wrong. After a successful load the name bytes
// are clamped, see below. There is NO error reporting to the player: a missing
// disk, missing file or wrong-sized file silently leaves the defaults.
//
// Imported by: main.asm (not assemblable on its own), after hi-scores.asm
//   Depends on: kernal.asm (SETLFS, SETNAM, LOAD), hi-scores.asm
//     (hiscore_table_start/_end, ENTRY_LENGTH, TABLE_ENTRIES, RESET_HISCORE_TABLE).
//     file_save.asm uses str_filename/filename_end defined at the end of THIS
//     file, so the two files share one file name.
// Called from: main.asm start-up, once (after RESET_HISCORE_TABLE)
//
// ROUTINES
//   LOAD_FILE   load + validate the table   (in: -  out: table valid  clobbers: A, X, Y, flags)
//
// DATA / STATE  str_filename = "0:HISCORES" (drive 0 prefix, 10 bytes)
// MEMORY / ZERO PAGE  KERNAL load pointers (not ours); writes the table only
// INVARIANTS  The file must end exactly at hiscore_table_end. Known limit
//   (CLAUDE.md): the KERNAL has already written the data when we check the
//   end address, so an OVERSIZED file can run past the table before it is
//   rejected; the 10-byte spill buffer after the table is the only slack.
// TIMING  disk access; not frame-critical (runs once before the IRQ is set up)
//==================================================================

//------------------------------------------------------------------
// LOAD_FILE - load HISCORES into the table, or keep/restore the defaults
//   In:  -     Out: table holds valid data (loaded or defaults)
//   Clobbers: A, X, Y, flags
//   Notes: SETLFS lfn 0, device 8, SA 0 (relocated load). KERNAL LOAD with
//          A = 0 (load, not verify) and X/Y = destination returns carry set on
//          error, and otherwise X/Y = the address after the last byte loaded.
//          That end address is compared with hiscore_table_end: any other
//          size, an error, or no disk jumps to RESET_HISCORE_TABLE (tail call).
//          Does not read the drive's error channel.
//------------------------------------------------------------------
LOAD_FILE:
	// set logical device
	lda #0 					// logical file number 0
	ldx #8 					// device 8 (first disk drive / Ultimate II+)
	ldy #0 					// secondary address 0 = load to the address we give
	jsr SETLFS
	// get length of file name
	lda #filename_end - str_filename
	ldx #<str_filename
	ldy #>str_filename
	jsr SETNAM
	// set memory destination and load
	lda #0
	ldx #<hiscore_table_start
	ldy #>hiscore_table_start
	jsr LOAD 				// on return X/Y = end address (exclusive) of what was loaded
	bcs !bad+ 				// no disk, no file...
	cpx #<hiscore_table_end // file must end exactly at the end of the table
	bne !bad+
	cpy #>hiscore_table_end
	beq !ok+
!bad:
	jmp RESET_HISCORE_TABLE // restore the defaults (tail call, returns to our caller)
!ok:
	// the names go through the KERNAL's CHROUT: a control code in a doctored
	// file (a colour code above all) would change the cursor colour. clamp
	// every name byte to $20-$5a.
	ldx #0 					// index into the table (0..29)
	ldy #0 					// position inside the current entry (0..9)
!loop:
	cpy #3
	bcc !next+ 				// score bytes are left alone
	lda hiscore_table_start,x
	cmp #$20
	bcc !bad+
	cmp #$5b 				// $5b and above are out (lower case/graphics, colour codes)
	bcc !next+
!bad:
	lda #$2e 				// a dot
	sta hiscore_table_start,x
!next:				// (the score bytes are not validated: any value is printed as a digit pair)
	inx
	iny
	cpy #ENTRY_LENGTH
	bne !same+
	ldy #0 					// next entry: back to position 0
!same:
	cpx #TABLE_ENTRIES*ENTRY_LENGTH
	bne !loop-
	rts

// shared with file_save.asm (filename_end - str_filename = 10).
// ".text" gives PETSCII-compatible ASCII upper case; "0:" selects drive 0.
str_filename:
	.text "0:HISCORES"
filename_end:
