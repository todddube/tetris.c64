//==================================================================
// tiles.asm - screen codes of the empty cell and the seven multicolor piece tiles
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Constants only, no code and no bytes. The tile glyphs themselves are charset
// chars 232-238 ($3f40-$3f77 in tetris_chars2 / main.asm's data placement); the
// piece (T0..T6 = L, T, J, S, Z, I, O) is identified by its char, and
// multicolor.asm turns that char into a colour.
//
// Imported by: main.asm (after sound.asm, before blocks.asm which uses SP/T0-T6)
// Depends on: LIGHT_GREY, BLACK (KickAssembler colour constants)
// Used by: blocks.asm (frame data), multicolor.asm (TILE0, TILECOUNT, MC_*)
//
// INVARIANTS
//   - piece k always has char TILE0+k; "order: L, T, J, S, Z, I, O" is also the
//     order of tileColour in multicolor.asm and of blockFrameStart/End in blocks.asm.
//   - SP = $20 is "empty" everywhere: collision and line detection test it.
//   - Chars 232-255 are free in the charset and unused by the screen data.
//==================================================================

// block tile character codes, shared by blocks.asm and multicolor.asm
// (see multicolor.asm for how the tiles work)

.const SP = $20 					// empty cell (screen code for space; also what the well checks for "free")
.const TILE0 = 232 					// first multicolor tile (free tail of the charset)
.const T0 = TILE0 + 0 				// L
.const T1 = TILE0 + 1 				// T
.const T2 = TILE0 + 2 				// J
.const T3 = TILE0 + 3 				// S
.const T4 = TILE0 + 4 				// Z
.const T5 = TILE0 + 5 				// I
.const T6 = TILE0 + 6 				// O
.const TILECOUNT = 7 				// number of piece tiles; T0..T6 = TILE0..TILE0+6

// multicolor pixel pairs shared by all tiles (see multicolor.asm)
.const MC_HILIGHT = LIGHT_GREY 		// $d022: pixel pair 01
.const MC_SHADOW = BLACK 			// $d023: pixel pair 10
