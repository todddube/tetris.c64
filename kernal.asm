//==================================================================
// kernal.asm - KERNAL jump table entry points used by the game
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Labels only, no code. KERNAL and BASIC stay banked in for the whole game
// ($01 = $37), so these calls are valid. Used for the high-score file
// (SETLFS/SETNAM/OPEN/CLOSE/LOAD/SAVE, device 8) and for name entry
// (GETIN keys, PRINT = CHROUT output, PLOT cursor).
//
// Imported by: main.asm (#import, first thing; #importonce)   Depends on: nothing
// Used by: file_load.asm, file_save.asm, entername.asm, controlled_input.asm (grep for the rest)
//
// INVARIANTS: addresses are the fixed KERNAL jump-table slots; they do not change
//             between KERNAL revisions.
//==================================================================
// C64 kernal jump table values

#importonce 				// safe to import from more than one file

// documented KERNAL jump-table entries, valid with the KERNAL banked in
.label SETLFS   = $ffba 	// set logical file, device, secondary address
.label SETNAM	= $ffbd 	// set file name (A = length, X/Y = address lo/hi)
.label OPEN		= $ffc0
.label CLOSE	= $ffc3
.label PRINT 	= $ffd2 	// CHROUT: output one character (PETSCII) in A
.label LOAD 	= $ffd5 	// A=0 load, X/Y = target when secondary address is 0
.label SAVE 	= $ffd8 	// A = zero page pointer to start address, X/Y = end
.label GETIN 	= $ffe4 	// read one key from the keyboard buffer
.label PLOT 	= $fff0 	// carry set: read cursor (X=row, Y=col); carry clear: set it

