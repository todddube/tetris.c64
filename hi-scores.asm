//==================================================================
// HI-SCORES - the 3-entry high-score table: compare, insert, print, reset
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// The table is TABLE_ENTRIES (3) entries of ENTRY_LENGTH (10) bytes, kept in
// descending score order (entry 1 = best), 30 bytes in all at
// hiscore_table_start:
//     +0 +1 +2   score, 3 bytes packed BCD, MSB FIRST (same as `score`, scores.asm)
//     +3 .. +9   name, 7 bytes, PETSCII/ASCII-compatible characters $20-$5a
//                (names are printed through CHROUT; padded with '.' = $2e)
// The comparison is done byte for byte from the MSB, so it only works because
// the BCD bytes are stored MSB first.
//
// Flow (entername.asm): copy the game's `score` into new_score, call
// PROCESS_NEW_SCORE. If it is a hi-score the entry is inserted (lower entries
// slide down, the last one falls off), new_hiscore = its 1-based position
// and entry_offset = its byte offset; the name is then typed in
// (controlled_input.asm), stored at entry_offset+3 and the table is saved to
// disk (file_save.asm). The table is shown by PRINT_HISCORE_TABLE.
//
// Imported by: main.asm (not assemblable on its own)
//   Depends on: kernal.asm (PLOT, PRINT); file_load.asm/file_save.asm use
//     hiscore_table_start/_end, ENTRY_LENGTH, TABLE_ENTRIES defined here
// Called from: entername.asm, attract.asm, levelselect.asm (print), main.asm
//   (RESET_HISCORE_TABLE at start-up before LOAD_FILE)   Mode(s): enter name, attract, level select
//
// ROUTINES
//   PROCESS_NEW_SCORE   test new_score against the table, insert if it qualifies
//   INSERT_HISCORE_ENTRY  open a gap at entry_offset (shift lower entries down)
//   GET_ENTRY_OFFSET    X = entry number (1-based) -> entry_offset (binary)
//   PRINT_HISCORE_TABLE print the table at a screen position
//   RESET_HISCORE_TABLE fill the table with default_table_entry x 3
//
// DATA / STATE
//   new_score (3, BCD, MSB first)  input to PROCESS_NEW_SCORE
//   new_hiscore  0 = none, 1-3 = position of the new entry (also the flag)
//   entry_offset  byte offset (0, 10, 20) of the entry being handled
//   current_entry  1-based loop counter (compare loop / print loop / reset loop)
//   compare_flags (3)  per-byte result of the last compare: 0 equal, 1 higher, $ff lower
//   hiscore_table_start .. _end   the 30-byte table; followed by a 10-byte spill buffer
//
// MEMORY / ZERO PAGE  none (all variables are local to this file); screen
//   output goes through KERNAL PLOT/CHROUT.
//
// INVARIANTS
//   - Score length is 3 bytes: the compare chain in PROCESS_NEW_SCORE is
//     unrolled for exactly 3 bytes. Do not change TABLE_SCORELENGTH.
//   - The 10 bytes after hiscore_table_end must stay free: INSERT_HISCORE_ENTRY
//     shifts the last entry into them.
//   - Compares are unsigned (bcs); a score of 0 never qualifies; a tie goes
//     ABOVE the existing equal entry.
//   - Table order is descending; names contain only $20-$5a (file_load.asm enforces it).
//==================================================================

.const TABLE_ENTRIES = 3			// # entries in the table
.const TABLE_NAMELENGTH = 7		// # characters for the name
.const TABLE_SCORELENGTH = 3		// 3 bytes, up to 999999. hardcoded!!

// do NOT change the number of bytes in a score.
.const ENTRY_LENGTH = TABLE_NAMELENGTH + TABLE_SCORELENGTH

// you can have 255 characters in the table. depending on the length of the
// names there is a max to entries. // example: 3+8=11, 255/11= 23 entries


//------------------------------------------------------------------
// PROCESS_NEW_SCORE - does new_score make the table? If so insert it.
//   In:  new_score (3 bytes BCD, MSB first)
//   Out: new_hiscore = 0 (no) or 1-3 (position); entry_offset = byte offset
//        of the new entry; the entry holds the score and the name "......."
//   Clobbers: A, X, Y, flags, compare_flags, current_entry, entry_offset
//   Algorithm: for each entry 1..3 in turn, compare the 3 score bytes from the
//          MSB: compare_flags[i] = 0 equal / +1 higher / -1 (255) lower. The
//          first non-equal byte decides; if all bytes are equal, or only the
//          last is equal/higher, it counts as higher (tie = new score goes
//          first). Higher: found_hiscore. Lower: try the next entry; after
//          entry 3 give up. Score 0 returns at once with new_hiscore = 0.
//   Notes: Y is the running table index inside entry_compare; it is reloaded
//          from entry_offset when moving to the next entry.
//------------------------------------------------------------------
PROCESS_NEW_SCORE:
	// start with no hiscore
	lda #0
	sta new_hiscore
	// a score of 0 never makes the table (a tie would otherwise qualify)
	lda new_score
	ora new_score+1
	ora new_score+2
	bne !skip+
	rts
!skip:
	// reset entries counter
	lda #1
	sta current_entry
 	// reset table data offset
	ldy #0


entry_compare:
	// reset byte compare flags for this entry
	lda #0
	sta compare_flags
	sta compare_flags+1
	sta compare_flags+2
	//reset the compare flag counter
	ldx #0

byte_compare_loop:
	// X = score byte 0..2, Y = table index. check each byte in the new_score with current entry
	// set compare flag accordingly
	lda new_score,x
	cmp hiscore_table_start,y
	beq byte_compared	// score is same. skip
	bcs byte_is_higher	// score is higher (unsigned: carry set, not equal)
	dec compare_flags,x	// score is lower
	jmp byte_compared
byte_is_higher:
	inc compare_flags,x
byte_compared:
	iny 			// inc data counter
	inx 			// inc byte counter
	cpx #TABLE_SCORELENGTH
	bne byte_compare_loop

	// Y now points at the entry's name (3 past its start); no_hiscore reloads it.
	// lets see if new_score was higher than the table entry
	// this is fixed to a score length of 3 bytes !!
	lda compare_flags
	beq !skip+ 			// this byte was the same, check next
	bpl found_hiscore 	// higher! :)
	jmp no_hiscore 		// lower :(
!skip:
	lda compare_flags+1
	beq !skip+ 			// same, check 3rd byte
	bpl found_hiscore   // :)
	jmp no_hiscore      // :(
!skip:
	lda compare_flags+2
	bmi no_hiscore 		// last byte is lower. so no new hi
	jmp found_hiscore 	// all 3 digits the same or last higher. new hiscore!
no_hiscore:
	// new_score was lower than this entry.
	// check the rest of the entries if not yet all done.
	inc current_entry
	ldx current_entry
	cpx #TABLE_ENTRIES+1
	beq all_entries_compared 	// all entries compared
								// so no hiscore at all! exit

	// goto start of next table entry
//	ldx current_entry
	jsr GET_ENTRY_OFFSET    // this uses X register.
	ldy entry_offset        // get offset to beginnig of next entry
	jmp entry_compare		// do the next entry

all_entries_compared:
	rts


found_hiscore:
	// hiscore found and its position is in current_entry
	// (also reached by "jmp" from the compare chain above)
	// lda current_entry

	// save this so input routine can use it for name entry
	ldx current_entry
	jsr GET_ENTRY_OFFSET 	// -> entry_offset (kept for the name entry later)
	jsr INSERT_HISCORE_ENTRY

	// add the score to the entry
	ldy entry_offset
	lda new_score
	sta hiscore_table_start,y
	lda new_score+1
	sta hiscore_table_start+1,y
	lda new_score+2
	sta hiscore_table_start+2,y

	// clear the name. add dots
	ldx #TABLE_NAMELENGTH
	lda #$2e
!loop:
	sta hiscore_table_start+3,y
	iny
	dex
	bne !loop-

	// mark that a new hiscore has been detected at this entry.
	lda current_entry
	sta new_hiscore

	rts

//------------------------------------------------------------------
// INSERT_HISCORE_ENTRY - open a 10-byte gap at entry_offset
//   In:  entry_offset (set by GET_ENTRY_OFFSET; the X register is NOT used)
//   Out: entries from entry_offset on moved down one place; the old last
//        entry now sits in the spill buffer after hiscore_table_end (lost
//        for all practical purposes); the gap is filled with $01 bytes, which
//        the caller (found_hiscore) overwrites with score and dots.
//   Clobbers: A, X, Y, flags
//   Notes: the move runs backwards, one byte at a time, Y from the table size
//          (30) down to entry_offset: table[y] = table[y-10]. The loop ends
//          when Y drops below entry_offset (cpy + bpl, both values are < 128 so
//          the signed test is safe). For entry 1 it reads 10 bytes before
//          hiscore_table_start; those are harmless and overwritten anyway.
//          The comment on the original said "set X"; the code ignores X.
//------------------------------------------------------------------
INSERT_HISCORE_ENTRY:
	// first we need to move the data down.
	// point memory offset to end of table.
	ldy #hiscore_table_end - hiscore_table_start

!loop:
	// move data until we're on the wanted offset.
	lda hiscore_table_start - ENTRY_LENGTH,y
	sta hiscore_table_start,y
	dey
	cpy entry_offset
	bpl !loop-  		// keep going

clear_entry:
	ldy entry_offset
	lda #$01
	ldx #0
!loop:
	sta hiscore_table_start,y
	iny
	inx
	cpx #ENTRY_LENGTH
	bne !loop-
!exit:
	rts

// ------------------------------------------

//------------------------------------------------------------------
// GET_ENTRY_OFFSET - byte offset of entry number X
//   In:  X = entry number, 1-based (1..3)    Out: entry_offset = (X-1) * ENTRY_LENGTH
//   Clobbers: A, X (counted down to 0), flags
//   Notes: repeated addition instead of a multiply (the table is tiny).
//          X = 0 would loop 256 times: never call it with 0.
//------------------------------------------------------------------
GET_ENTRY_OFFSET:
	lda #0
!loop:
	dex
	beq !done+
	clc
	adc #ENTRY_LENGTH
	jmp !loop-
!done:
	sta entry_offset
	rts

// ------------------------------------------

//------------------------------------------------------------------
// PRINT_HISCORE_TABLE - print all 3 entries, one per line: "SSSSSS NNNNNNN"
//   In:  X = screen row, Y = screen column (the PLOT convention) of the first line
//   Out: -   Clobbers: A, X, Y, flags, current_entry, hiscore_table_position
//   Notes: each entry prints its 6 BCD digits (high nibble then low nibble of
//          each byte, +$30), a space, then the 7 name bytes as stored. Later
//          lines are positioned with PLOT at the same column, one row lower.
//          Relies on CHROUT preserving X and Y.
//------------------------------------------------------------------
PRINT_HISCORE_TABLE:
	// save coordinates
	stx hiscore_table_position
	sty hiscore_table_position+1
	// place cursor
	clc
	jsr PLOT
	// reset the entries done counter
	lda #1
	sta current_entry
	// reset data offset
	ldy #0

print_table_entry:
	ldx #TABLE_SCORELENGTH	// this amount of bytes in score
!loop:
	lda hiscore_table_start, y
	pha 				// store value
	lsr 				// shift right 4 times
	lsr
	lsr
	lsr
	clc
	adc #$30 			// add $30 to get a screen code
	jsr PRINT 			// print it
	pla 				// retrieve original value
	and #%00001111 		// get rid of leftmost bits
	clc
	adc #$30
	jsr PRINT
	iny
	dex 				// dec number counter
	bne !loop-

	// add a space
	lda #$20
	jsr PRINT
	// print the name
	ldx #TABLE_NAMELENGTH
!loop:
	lda hiscore_table_start,y
	jsr PRINT
	iny
	dex
	bne !loop-
	// all entries done?
	lda current_entry
	cmp #TABLE_ENTRIES
	beq !exit+
	// get ready for next entry
	inc current_entry
	// save memory pointer. we need the y register
	tya
	pha
	// go one line down
	inc hiscore_table_position
	// position cursor
	ldx hiscore_table_position
	ldy hiscore_table_position+1
	clc
	jsr PLOT
 	// restore memory pointer
	pla
	tay
	jmp print_table_entry
!exit:
	rts

// -------------------------------------------

//------------------------------------------------------------------
// RESET_HISCORE_TABLE - fill the table with 3 copies of default_table_entry
//   In: -   Out: table = 3 x (score 000000, name "WDWBEST")
//   Clobbers: A, X, Y, flags, current_entry
//   Notes: called at start-up and by LOAD_FILE when the disk file is missing or wrong.
//------------------------------------------------------------------
RESET_HISCORE_TABLE:
	lda #TABLE_ENTRIES
	sta current_entry
	ldx #0
start_entry_reset:
	ldy #0
!loop:
	lda default_table_entry,y
	sta hiscore_table_start,x
	inx
	iny
	cpy #ENTRY_LENGTH
	bne !loop-
	dec current_entry
	bne start_entry_reset
!exit:
	rts


// ------ data -------------------------------------------------------------

// flags for each byte in the score
// 0 means the byte in new score is the same as the checked hiscore
// 1 means the byte in new score is higher than the checked hiscore
// -1 means the byte in new score is lower than the checked hiscore
compare_flags:
	.fill TABLE_SCORELENGTH, 0

// new score needs to stored here, msB first (packed BCD, copied from `score` by entername.asm).
new_score:
	.fill TABLE_SCORELENGTH, 0

// new score needs to be inserted on this position in the list
// is also used as a flag to indicate if a hiscore has been found
new_hiscore:
	.byte 0

// offset pointer, used by INSERT_ENTRY
// offset is counted from hiscore_table_start
entry_offset:
	.byte 0

// counter for RESET_HISCORES_TABLE and PRINT_HISCORE_TABLE
current_entry:
	.byte 0

// x and y positions for PRINT_HISCORE_TABLE
hiscore_table_position:
	.byte 0,0

// the default entry: score 000000 and the 7-character name "WDWBEST"
// (7 chars = TABLE_NAMELENGTH; the old note said 8)
default_table_entry:
	.byte $00,$00,$00 // ,$12,$06
	.text "WDWBEST"
//         ------- 7 chars

// the hiscore table itself: 3 entries x 10 bytes (3 BCD score bytes MSB first + 7 name bytes)
// the labels _start/_end are the memory range file_load.asm/file_save.asm load and save
hiscore_table_start:
	.fill ENTRY_LENGTH*TABLE_ENTRIES, 0
hiscore_table_end:

	// spill buffer for moving data: INSERT_HISCORE_ENTRY copies the last entry here.
	.fill ENTRY_LENGTH, 0
