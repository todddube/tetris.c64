//==================================================================
// FILE_SAVE - write the hi-score table to disk (device 8)
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Saves the 30-byte table (hiscore_table_start..hiscore_table_end, hi-scores.asm)
// as the PRG file "HISCORES" on drive 8. The KERNAL SAVE refuses to overwrite
// an existing file (DOS error 63, FILE EXISTS), so the old file is scratched
// first through the command channel.
//
// There is NO error reporting: neither the status of OPEN/SAVE (carry) nor the
// drive's error channel is read. No disk, a write-protected disk or a full
// disk simply means the new score is not stored. Scratching a file that does not
// exist gives a harmless "files scratched: 0" status that nobody reads.
//
// Imported by: main.asm (not assemblable on its own), after file_load.asm
//   Depends on: kernal.asm (SETLFS, SETNAM, OPEN, CLOSE, SAVE), hi-scores.asm
//     (table labels), file_load.asm (str_filename, filename_end: the PRG's name)
// Called from: entername.asm, once a new name has been typed (EndEnterNameMode follows)
//
// ROUTINES
//   SAVE_FILE   scratch the old file, then save the table  (clobbers A, X, Y, flags, $fe/$ff)
//
// DATA / STATE  str_scratch = "S0:HISCORES" (scratch command for drive 0)
// MEMORY / ZERO PAGE  startsave = $fe/$ff: the KERNAL SAVE takes the START
//   address from a zero-page pointer whose address is passed in A. $fe is
//   also screenPointer2+1 (blocks.asm), $ff is free; nothing keeps live
//   data there across this call.
// INVARIANTS  KERNAL banked in. Device 8. File name must match file_load.asm.
// TIMING  disk access (seconds on a real 1541; fast on the Ultimate); blocks the game.
//==================================================================

// zero page pointers
.const startsave = $fe  // pointer to memory block to save ($fe low, $ff high)

//------------------------------------------------------------------
// SAVE_FILE - write the hi-score table to "HISCORES" on device 8
//   In:  hiscore_table_start.._end   Out: -   (no status returned)
//   Clobbers: A, X, Y, flags, $fe/$ff
//   Notes: step 1: open command channel 15 (lfn 15, device 8, SA 15) with the
//          name "S0:HISCORES"; opening it with a name sends that string as a
//          DOS command, which scratches the file. Close it again.
//          step 2: SETLFS lfn 0, device 8, SA 1 (write the file), SETNAM
//          "0:HISCORES", then SAVE with A = zero-page address of the start
//          pointer and X/Y = END address (exclusive: the first byte after
//          the table, hiscore_table_end).
//------------------------------------------------------------------
SAVE_FILE:
	// scratch the old file first: SAVE refuses to overwrite an existing
	// file (DOS error 63). the scratch error for a missing file is harmless.
	lda #15 				// logical file number 15
	ldx #8 					// device 8
	ldy #15 				// secondary address 15 = command channel
	jsr SETLFS
	lda #scratch_end - str_scratch
	ldx #<str_scratch
	ldy #>str_scratch
	jsr SETNAM
	jsr OPEN 				// the open sends the S0: command to the drive
	lda #15
	jsr CLOSE 				// close the command channel

	// set logical file system
	lda #0 					// logical file number 0
	ldx #8 					// device 8
	ldy #1 					// secondary address 1 = write a PRG file
	jsr SETLFS

	// get length of file name
	lda #filename_end - str_filename
	ldx #<str_filename
	ldy #>str_filename
	jsr SETNAM

	// set pointers to the memory block to save
	lda #<hiscore_table_start
	sta startsave
	lda #>hiscore_table_start
	sta startsave+1

	// save up until to the end address
	lda #<startsave 		// A = ZERO PAGE ADDRESS of the pointer ($fe), not the data address
	ldx #<hiscore_table_end
	ldy #>hiscore_table_end
	jsr SAVE 				// carry (error) is ignored
	rts

str_scratch:
	.text "S0:HISCORES"
scratch_end:
