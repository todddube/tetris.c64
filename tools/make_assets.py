#!/usr/bin/env python3
"""Build the Tetris64 art assets: charset.bin, screens.bin and colour previews.

    python3 tools/make_assets.py            write the assets and the previews
    python3 tools/make_assets.py --check    exit 1 if the files on disk are stale

Inputs
    assets/font.raw   the original 232-char font / title / frame set (Wiebo de Wit)
    this file         the multicolor piece tiles, the new chars, every screen layout
    multicolor.asm    its colourClasses table (read only to colour the previews)

Outputs
    charset.bin       2048 bytes, loaded at : chars 0-255
    screens.bin       5632 bytes, loaded at  (SCREENS in main.asm):
                        5 full screens of 40x25 in page-aligned 1024-byte slots
                        (title, credits, keys, level select / hi-scores, play), then
                        the pause and game over overlays (10x20 in 256-byte slots)
    assets/preview/   PNG renders of every screen as VICE draws them, plus all.png

The layouts below are the SOURCE of the screens; edit them here, not in screens.bin.
The layout constants must match tiles.asm (WELL_X ... PREVIEW_Y).
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ---------------------------------------------------------------- layout (mirror of tiles.asm)
W, H = 40, 25
WELL_X, WELL_Y = 15, 2            # first well cell (the well is 10 x 20)
WELL_W, WELL_H = 10, 20
TILE0, TILECOUNT = 232, 7         # piece tiles L T J S Z I O
FLOOR = 239                       # new brick char for the well floor
TILE_COLOURS = [1, 4, 6, 5, 2, 3, 7]   # WHITE PURPLE BLUE GREEN RED CYAN YELLOW (tileColour in multicolor.asm)
PIECES = {k: TILE0 + i for i, k in enumerate('LTJSZIO')}

# ---------------------------------------------------------------- screen codes of the original charset
SP = 0x20
DITHER, STAR = 0x25, 0x24         # menu backdrop, backdrop with a dot
SIDE_BG, WALL, PANEL_BG = 0x4b, 0x4c, 0x50
HEART, COPYRIGHT = 0x1c, 0x00
FRAME = dict(tl=0xb7, t=0xb8, tr=0xb9, l=0xbb, r=0xba, bl=0xbc, b=0xbd, br=0xbe)  # outer frame
LABEL = dict(tl=0xc0, t=0xbf, tr=0xc6, l=0xc1, r=0xc5, bl=0xc2, b=0xc3, br=0xc4) # menu label box
PANEL = dict(tl=0x4f, t=0x4e, tr=0x51, l=0x4d, r=0x52, bl=0x55, b=0x54, br=0x53)  # play panel box
OVERLAY = dict(tl=0xdd, t=0xde, tr=0xdf, l=0xe0, r=0xe1, bl=0xe2, b=0xe3, br=0xe4) # pause/game over box

def sc(s):
    """ASCII -> screen codes. A-Z are 1-26; '~' is the heart, '@' the copyright sign."""
    out = []
    for ch in s:
        if ch == '~': out.append(HEART)
        elif ch == '@': out.append(COPYRIGHT)
        elif 'A' <= ch <= 'Z': out.append(ord(ch) - 64)
        elif 'a' <= ch <= 'z': out.append(ord(ch) - 96)
        else: out.append(ord(ch))
    return out

class Canvas:
    def __init__(self, w=W, h=H, fill=SP):
        self.w, self.h = w, h
        self.g = [[fill] * w for _ in range(h)]
    def put(self, x, y, c):
        assert 0 <= x < self.w and 0 <= y < self.h, (x, y)
        self.g[y][x] = c
    def get(self, x, y): return self.g[y][x]
    def text(self, x, y, s, shadow=None):
        for i, c in enumerate(sc(s)): self.put(x + i, y, c)
        if shadow is not None:
            for i in range(len(s)): self.put(x + i, y + 1, shadow)
    def centre(self, y, s, x0=0, x1=None):
        x1 = self.w if x1 is None else x1
        self.text(x0 + (x1 - x0 - len(s)) // 2, y, s)
    def rect(self, x, y, w, h, c):
        for j in range(h):
            for i in range(w): self.put(x + i, y + j, c)
    def box(self, x, y, w, h, st, fill=SP):
        """w x h box in style st; the interior is filled with fill (None = leave as is)."""
        if fill is not None: self.rect(x, y, w, h, fill)
        for i in range(1, w - 1): self.put(x + i, y, st['t']); self.put(x + i, y + h - 1, st['b'])
        for j in range(1, h - 1): self.put(x, y + j, st['l']); self.put(x + w - 1, y + j, st['r'])
        self.put(x, y, st['tl']); self.put(x + w - 1, y, st['tr'])
        self.put(x, y + h - 1, st['bl']); self.put(x + w - 1, y + h - 1, st['br'])
    def paste_hex(self, x, y, rows):
        for j, r in enumerate(rows):
            for i in range(len(r) // 2): self.put(x + i, y + j, int(r[2 * i:2 * i + 2], 16))
    def stamp(self, x, y, rows):
        """Free-form tile art: letters L T J S Z I O are tiles, '.' leaves the cell alone."""
        for j, r in enumerate(rows):
            for i, ch in enumerate(r):
                if ch != '.': self.put(x + i, y + j, PIECES[ch])
    def piece(self, kind, rot, x, y):
        """A tetromino of tile chars; refuses to overlap anything but backdrop."""
        for dx, dy in shape(kind, rot):
            assert self.get(x + dx, y + dy) in (DITHER, STAR, SP, PANEL_BG), (kind, rot, x + dx, y + dy)
            self.put(x + dx, y + dy, PIECES[kind])
    def data(self): return bytes(c for row in self.g for c in row)

BASE = dict(L=[(0,0),(0,1),(0,2),(1,2)], T=[(0,0),(1,0),(2,0),(1,1)], J=[(1,0),(1,1),(1,2),(0,2)],
            S=[(1,0),(2,0),(0,1),(1,1)], Z=[(0,0),(1,0),(1,1),(2,1)], I=[(0,0),(0,1),(0,2),(0,3)],
            O=[(0,0),(1,0),(0,1),(1,1)])
def shape(kind, rot):
    pts = BASE[kind]
    for _ in range(rot % 4):
        pts = [(-y, x) for x, y in pts]
        mx, my = min(p[0] for p in pts), min(p[1] for p in pts)
        pts = [(x - mx, y - my) for x, y in pts]
    return pts

# ---------------------------------------------------------------- legacy art
# Windows carried over unchanged from the original CharPad screens (c) Wiebo de Wit:
# title poster 21x17 (with its frame), the credits / keys / level-select interiors 19 wide.
LEGACY_TITLE = [
    "606060606060606060606060606060606060606060",
    "606461616161616161616161616161616161616260",
    "60656668696c7679666869687e7f68878b8c8e8f60",
    "6065676d6a6b757a676d6a6d7d806d868a8d206360",
    "6065206e6f717478206e6f6e7c816e858889206360",
    "606520706f72737720706f707b82707b8384206360",
    "609094949494949494949494949494949494949160",
    "609593939393939393939393939393939393939260",
    "609696969696969696969696969696969696969660",
    "6096969ab59796969696969696969696b096969660",
    "60969699b6989696969696969696afae9696969660",
    "609696969696969696b096969696adac9696969660",
    "60b0969696969696969696969696abaa9696afae60",
    "6096969696969696969696a196a4a5a9a896adac60",
    "60969696b096969696969da096a3b3b4a796abaa60",
    "6096969696969696969b9c9e9fa2b1b2a69fa5a960",
    "606060606060606060606060606060606060606060",
]
LEGACY_CREDITS = [
    "242525c0bfbfbfbfbfbfbfbfbfbfbfc6242525",
    "252525c10d0f12052020090e060f3ac5252525",
    "c8c7c7c2c3c3c3c3c3c3c3c3c3c3c3c4c7c7ce",
    "c9151305200a0f19131409030b2032200f12cd",
    "c920200b05191320140f20100c0119202020cd",
    "c92020202020202020202020202020202020cd",
    "c90633d60635200d0f041320030f0c0f1213cd",
    "d2d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d4",
    "c92020202020202020202020202020202020cd",
    "c9200d1513090320010e0420130f150e0420cd",
    "c9202002192016010e0a012015140e052020cd",
    "c92020202020202020202020202020202020cd",
    "c920202020201408010e0b13212020202020cd",
    "c92020202020202020202020202020202020cd",
    "d2d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d3d4",
    "c92020140809132016051213090f0e202020cd",
    "c92020003230313720021920170417202020cd",
]
LEGACY_KEYS = [
    "24252525c0bfbfbfbfbfbfbfbfbfc625242525",
    "25252525c1140805200b0519133ac525252525",
    "25c8c7c7c2c3c3c3c3dac3c3c3c3c4c7c7ce25",
    "25c92c202020202020d62020200c050614cd25",
    "25c920202020202020d620202020202020cd25",
    "25c92e202020202020d620201209070814cd25",
    "25c920202020202020d620202020202020cd25",
    "25c912051415120e20d6202020040f170ecd25",
    "25c920202020202020d620202020202020cd25",
    "25c901202020202020d614120e20200317cd25",
    "25c920202020202020d620202020202020cd25",
    "25c913202020202020d614120e20030317cd25",
    "25c920202020202020d620202020202020cd25",
    "25c910202020202020d620201001151305cd25",
    "25c920202020202020d620202020202020cd25",
    "25c906312020202020d620201205130514cd25",
    "25c920202020202020d620202020202020cd25",
]
LEGACY_SELECT = [
    "200c0506142f12090708143a13050c05031420",
    "20060912052f12051415120e3a131401121420",
    "25252525252525252525252525252525252525",
    "252525252525c0bfbfbfbfbfc6252525252525",
    "252525252525c10c0516050cc5252525252525",
    "25252525c8c7d8c3dac3dac3d8c7ce25252525",
    "25252525c930d631d632d633d634cd25252525",
    "25252525d2d3d7d3d7d3d7d3d7d3d425252525",
    "25252525c935d636d637d638d639cd25252525",
    "25252525cacbd9cbd9cbd9cbd9cbcc25252525",
    "25252525c0bfbfbfbfbfbfbfbfbfc625252525",
    "25252525c1140f102d13030f1205c525252525",
    "c8c7d8c7c2c3c3c3c3c3c3c3c3c3c4c7c7c7ce",
    "c931d6303030303030202020202020202020cd",
    "c932d6303030303030202020202020202020cd",
    "c933d6303030303030202020202020202020cd",
    "cacbd9cbcbcbcbcbcbcbcbcbcbcbcbcbcbcbcc",
]

# ---------------------------------------------------------------- screens
def footer(c, lines, y):
    """Label box with centred text lines, as the footer of a menu screen."""
    w = max(len(s) for s in lines) + 4
    x = (W - w) // 2
    c.box(x, y, w, len(lines) + 2, LABEL)
    for i, s in enumerate(lines): c.centre(y + 1 + i, s, x, x + w)

# falling tetrominoes in the side margins of the menu screens (cols 1-9 and 31-38, rows 1-18)
MARGIN_PIECES = [
    ('T', 0, 2, 2), ('O', 0, 7, 3), ('J', 0, 3, 6), ('I', 1, 5, 10), ('S', 0, 1, 11),
    ('L', 1, 5, 13), ('Z', 0, 2, 15), ('O', 0, 7, 16),
    ('L', 3, 32, 2), ('I', 0, 37, 3), ('Z', 1, 33, 6), ('T', 2, 35, 9), ('O', 0, 32, 11),
    ('J', 1, 34, 13), ('S', 1, 32, 15), ('T', 0, 35, 17),
]

def menu_base(first_row=0):
    """Frame, dither backdrop and the margin pieces that start at or below first_row."""
    c = Canvas(fill=DITHER)
    c.box(0, 0, W, H, FRAME, fill=None)
    for p in MARGIN_PIECES:
        if p[3] >= first_row: c.piece(*p)
    return c

def title_screen():
    c = menu_base()
    c.paste_hex(10, 2, LEGACY_TITLE)
    footer(c, ['PRESS FIRE OR RETURN', '@2017 ~WDW~  REMASTER 2026'], 20)
    return c

def credits_screen():
    c = menu_base()
    c.paste_hex(11, 1, LEGACY_CREDITS)
    footer(c, ['ORIGINAL GAME @2017 WDW', 'REMASTER 2026 RETRODUBTRVA'], 19)
    return c

def keys_screen():
    c = menu_base()
    c.paste_hex(11, 1, LEGACY_KEYS)
    footer(c, ['JOYSTICK 2 WORKS TOO:', 'UP OR FIRE TURNS, DOWN DROPS'], 19)
    return c

def select_screen():
    """Level select and hi-score table. The digits, the table (row 14-16, col 14) and the
    two message lines (rows 1-2, col 12) are addressed by code: keep their cells in place."""
    c = menu_base(first_row=3)
    c.rect(1, 1, W - 2, 2, SP)                 # the instruction band, widened to the full width
    c.paste_hex(11, 1, LEGACY_SELECT)
    footer(c, ['YOUR TOP 3 SCORES ARE SAVED', 'TO THE DISK IN DRIVE 8'], 19)
    return c

def panel_strip(c, x, y, w):
    """Rule, a blank row for 6 printed digits, rule: the SCORE / TOP-SCORE value strips."""
    c.put(x, y, 0x56); c.put(x, y + 2, 0x57)
    for i in range(1, w): c.put(x + i, y, PANEL['t']); c.put(x + i, y + 2, PANEL['b'])
    for i in range(w): c.put(x + i, y + 1, SP)

def label_panel(c, x, y, title, rows=0, w=11):
    """Panel box h = 3 + rows with the title centred on the first inner row."""
    c.box(x, y, w, 3 + rows, PANEL)
    c.centre(y + 1, title, x + 1, x + w - 1)

LEFT_X, RIGHT_X, PANEL_W = 2, 27, 11

def play_screen():
    c = Canvas(fill=PANEL_BG)
    c.box(0, 0, W, H, FRAME, fill=None)
    # banner: piece tiles either side of the name
    order = 'LTJSZIO'
    for i in range(15):
        c.put(1 + i, 1, PIECES[order[i % 7]]); c.put(38 - i, 1, PIECES[order[i % 7]])
    c.rect(16, 1, 8, 1, SP); c.centre(1, 'TETRIS', 16, 24)
    # the well: wall, side shade, 10 empty columns, floor
    for y in range(WELL_Y, WELL_Y + WELL_H):
        c.put(WELL_X - 2, y, SIDE_BG); c.put(WELL_X - 1, y, WALL)
        c.put(WELL_X + WELL_W, y, WALL); c.put(WELL_X + WELL_W + 1, y, SIDE_BG)
        for x in range(WELL_X, WELL_X + WELL_W): c.put(x, y, SP)
    fy = WELL_Y + WELL_H
    c.put(WELL_X - 2, fy, SIDE_BG); c.put(WELL_X + WELL_W + 1, fy, SIDE_BG)
    for x in range(WELL_X - 1, WELL_X + WELL_W + 1): c.put(x, fy, FLOOR)
    # left panel: top score, level, lines, a tile mosaic
    x = LEFT_X
    label_panel(c, x, 2, 'TOP-SCORE'); panel_strip(c, x, 5, PANEL_W); c.text(x + 3, 6, '000000')
    label_panel(c, x, 8, 'LEVEL', 1);   c.text(x + 4, 10, '000')
    label_panel(c, x, 12, 'LINES', 1);  c.text(x + 4, 14, '000')
    c.box(x, 16, PANEL_W, 6, PANEL)
    c.stamp(x + 1, 17, ['TTT..LZZ.', '.TJ..L.ZZ', '..JOOLLSS', '.JJOO.SS.'])   # a settled stack
    # right panel: score, next piece, key legend
    x = RIGHT_X
    label_panel(c, x, 2, 'SCORE'); panel_strip(c, x, 5, PANEL_W); c.text(x + 3, 6, '000000')
    label_panel(c, x, 8, 'NEXT', 4)
    c.box(x, 15, PANEL_W, 7, PANEL)
    for i, s in enumerate([', . MOVE', 'A S TURN', 'RET DROP', 'P  PAUSE', 'F1 RESET']):
        c.text(x + 2, 16 + i, s)
    # footer band
    c.rect(1, 23, W - 2, 1, SP); c.centre(23, '@2017 ~WDW~  REMASTER 2026', 1, W - 1)
    return c

def pause_overlay():
    c = Canvas(10, 20)
    c.box(0, 1, 10, 7, OVERLAY)
    c.text(3, 3, 'GAME', 0x2a); c.text(2, 5, 'PAUSED', 0x2a)
    c.text(3, 9, 'HIT', 0x2a); c.text(3, 11, "'P'", 0x2a)
    c.text(4, 13, 'TO', 0x2a); c.text(1, 15, 'CONTINUE', 0x2a); c.text(3, 17, 'GAME', 0x2a)
    return c

def gameover_overlay():
    c = Canvas(10, 20)
    c.box(1, 1, 8, 7, OVERLAY)
    c.text(3, 3, 'GAME', 0x29); c.text(3, 5, 'OVER', 0x29)
    c.text(1, 13, 'PLEASE', 0x29); c.text(2, 15, 'TRY', 0x29); c.text(3, 17, 'AGAIN~', 0x29)
    return c

SCREENS_SIZE = 5 * 1024 + 2 * 256

def build_screens():
    out = bytearray()
    for fn in (title_screen, credits_screen, keys_screen, select_screen, play_screen):
        d = fn().data(); assert len(d) == 1000
        out += d + bytes(24)                       # 1024-byte slot: the screen copy is 4 whole pages
    for fn in (pause_overlay, gameover_overlay):
        d = fn().data(); assert len(d) == 200
        out += d + bytes(56)                       # 256-byte slot
    assert len(out) == SCREENS_SIZE

    return bytes(out)

# ---------------------------------------------------------------- charset
def build_charset():
    font = open(os.path.join(ROOT, 'assets', 'font.raw'), 'rb').read()
    assert len(font) == 232 * 8
    cs = bytearray(font)
    for _ in range(TILECOUNT):                     # multicolor tile: 01 highlight, 10 shadow, 11 body
        cs += bytes([0b01010110] + [0b01111110] * 6 + [0b10101010])
    assert len(cs) == FLOOR * 8
    cs += bytes([0xff, 0x80, 0x80, 0x80, 0xff, 0x08, 0x08, 0x08])   # FLOOR: staggered brick course
    cs += bytes(2048 - len(cs))                    # chars 240-255 are free
    return bytes(cs)

# ---------------------------------------------------------------- previews
PALETTE = ['000000', 'ffffff', '68372b', '70a4b2', '6f3d86', '588d43', '352879', 'b8c76f',
           '6f4f25', '433900', '9a6759', '444444', '6c6c6c', '9ad284', '6c5eb5', '959595']
NAMES = dict(BLACK=0, WHITE=1, RED=2, CYAN=3, PURPLE=4, GREEN=5, BLUE=6, YELLOW=7, ORANGE=8, BROWN=9,
             LIGHT_RED=10, DARK_GRAY=11, GRAY=12, LIGHT_GREEN=13, LIGHT_BLUE=14, LIGHT_GRAY=15, FLOOR=FLOOR)
TEXT_COLOUR, BACKGROUND = 5, 11                    # charColor and screenColor defaults (main.asm)

def colour_classes():
    """(first, last, colour) rows of colourClasses in multicolor.asm, in order (later rows win)."""
    rows, on = [], False
    for line in open(os.path.join(ROOT, 'multicolor.asm')):
        if line.startswith('colourClasses:'): on = True; continue
        if not on: continue
        m = re.match(r'\s*\.byte\s+([^,/]+),\s*([^,/]+),\s*([^,/\s]+)', line)
        if not m: break
        v = [x.strip() for x in m.groups()]
        v = [int(x[1:], 16) if x.startswith('$') else NAMES[x] if x in NAMES else int(x) for x in v]
        rows.append(tuple(v))
    return rows

def colour_table():
    t = [TEXT_COLOUR] * 256
    for lo, hi, col in colour_classes():
        for ch in range(lo, hi + 1): t[ch] = col
    for k in range(TILECOUNT): t[TILE0 + k] = TILE_COLOURS[k] | 8
    return t

def render(data, w, h, charset, table, scale=3):
    from PIL import Image
    im = Image.new('RGB', (w * 8 * scale, h * 8 * scale))
    px = im.load()
    rgb = [tuple(int(p[i:i + 2], 16) for i in (0, 2, 4)) for p in PALETTE]
    for r in range(h):
        for cx in range(w):
            ch = data[r * w + cx]; col = table[ch]
            for y in range(8):
                b = charset[ch * 8 + y]
                for x in range(8):
                    if col & 8:                      # multicolor cell: 2-bit pairs, double-wide pixels
                        pair = (b >> (6 - (x // 2) * 2)) & 3
                        c = [BACKGROUND, 15, 0, col & 7][pair]
                    else:
                        c = col if (b >> (7 - x)) & 1 else BACKGROUND
                    for sy in range(scale):
                        for sx in range(scale):
                            px[(cx * 8 + x) * scale + sx, (r * 8 + y) * scale + sy] = rgb[c]
    return im

def write_previews(screens, charset):
    from PIL import Image
    os.makedirs(os.path.join(ROOT, 'assets', 'preview'), exist_ok=True)
    table = colour_table()
    names = ['title', 'credits', 'keys', 'select', 'play']
    ims = []
    for i, n in enumerate(names):
        im = render(screens[i * 1024:i * 1024 + 1000], W, H, charset, table)
        im.save(os.path.join(ROOT, 'assets', 'preview', n + '.png')); ims.append(im)
    sheet = Image.new('RGB', (ims[0].width * 2 + 8, ims[0].height * 3 + 16), (20, 20, 20))
    for i, im in enumerate(ims): sheet.paste(im, ((i % 2) * (im.width + 8), (i // 2) * (im.height + 8)))
    sheet.save(os.path.join(ROOT, 'assets', 'preview', 'all.png'))

def main():
    cs, sc_ = build_charset(), build_screens()
    files = {'charset.bin': cs, 'screens.bin': sc_}
    if '--check' in sys.argv:
        stale = [n for n, d in files.items()
                 if not os.path.exists(os.path.join(ROOT, n)) or open(os.path.join(ROOT, n), 'rb').read() != d]
        print('stale: ' + ', '.join(stale) if stale else 'assets up to date')
        sys.exit(1 if stale else 0)
    for n, d in files.items():
        open(os.path.join(ROOT, n), 'wb').write(d)
        print('wrote %s (%d bytes)' % (n, len(d)))
    try:
        write_previews(sc_, cs); print('wrote assets/preview/*.png')
    except ImportError:
        print('Pillow not installed: previews skipped')

if __name__ == '__main__':
    main()
