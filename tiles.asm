//==================================================================
// tiles.asm - layout constants, the empty cell and the seven multicolor piece tiles
// KickAssembler v5.25 / Commodore 64 (6502)         (Tetris C64, original (c) WdW; see main.asm)
//
// Constants only, no code and no bytes. The tile glyphs themselves are charset
// chars 232-238 ($3f40-$3f77, built into charset.bin by tools/make_assets.py); the
// piece (T0..T6 = L, T, J, S, Z, I, O) is identified by its char, and
// multicolor.asm turns that char into a colour.
//
// LAYOUT: where everything sits on the 40x25 screen. tools/make_assets.py draws the
// screens with the SAME numbers (its LAYOUT block): change both together, then rerun it.
//
// Imported by: main.asm (after sound.asm, before blocks.asm which uses SP/T0-T6, WELL_*)
// Depends on: LIGHT_GREY, BLACK (KickAssembler colour constants)
// Used by: blocks.asm (frame data), multicolor.asm (TILE0, TILECOUNT, MC_*)
//
// INVARIANTS
//   - piece k always has char TILE0+k; "order: L, T, J, S, Z, I, O" is also the
//     order of tileColour in multicolor.asm and of blockFrameStart/End in blocks.asm.
//   - SP = $20 is "empty" everywhere: collision and line detection test it.
//   - Chars 232-238 are the tiles, FLOOR (239) the brick course of the well floor;
//     240-255 are free. The screen data uses the tiles only where it draws them
//     on purpose (banner, margin pieces, the mosaic): the colour comes from colourTable.
//   - The well sits at WELL_X/WELL_Y on EVERY play screen, including the saved well
//     and the pause / game over overlays: all well code addresses it through these.
//==================================================================

// ---- layout (screen cells: column, row) ----
.const WELL_X = 15 					// well: columns 15-24 (walls at 14 and 25), centred on the screen
.const WELL_Y = 2 					// well: rows 2-21 (banner above, floor on row 22)
.const WELL_WIDTH = 10
.const WELL_HEIGHT = 20
.const WELL_ADDR = $0400 + WELL_Y*40 + WELL_X 	// screen RAM address of the well's top-left cell
.const SPAWN_X = WELL_X + 3 		// a new piece's 4x4 frame starts here ...
.const SPAWN_Y = WELL_Y 			// ... on the top row of the well
.const PREVIEW_X = 30 				// next-piece preview: 4x4 cells in the NEXT box (right panel)
.const PREVIEW_Y = 10
.const SCORE_X = 30 				// 6 digits, row 6, right panel
.const SCORE_Y = 6
.const TOP_X = 5 					// the best score of the table, 6 digits, left panel
.const TOP_Y = 6
.const LEVEL_X = 6 					// 3 digits in the LEVEL box
.const LEVEL_Y = 10
.const LINES_X = 6 					// 3 digits in the LINES box
.const LINES_Y = 14
.const SCREENS = $6400 				// screens.bin: 5 full screens in 1 KB slots, then the 2 overlays
.const FLOOR = 239 					// brick char of the well floor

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
