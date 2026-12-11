"""Makes Medium, SemiBold and Bold, and slanted italics, from Geist Serif Regular, the one style
Vercel has released. A proposal: Quire doesn't bundle these yet.

Usage: python3 -I derive_serif.py GeistSerif-Regular.ttf OUTDIR
Writes GeistSerif-{Italic,Medium,SemiBold,SemiBoldItalic,Bold,BoldItalic}.ttf into OUTDIR.
"""
import math, sys
from fontTools.ttLib import TTFont
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib.tables import ttProgram

SRC, OUT = sys.argv[1], sys.argv[2]

def decomposed(font):
    glyf = font['glyf']; gs = font.getGlyphSet()
    for name in font.getGlyphOrder():
        if glyf[name].isComposite():
            pen = TTGlyphPen(gs)
            gs[name].draw(pen)
            glyf[name] = pen.glyph()
    return font

def strip_hinting(font):
    for t in ('fpgm', 'prep', 'cvt ', 'hdmx', 'LTSH', 'VDMX'):
        if t in font: del font[t]
    glyf = font['glyf']
    for name in font.getGlyphOrder():
        g = glyf[name]
        if hasattr(g, 'program'):
            p = ttProgram.Program(); p.fromBytecode(b''); g.program = p

def contours(g):
    coords = g.coordinates; ends = g.endPtsOfContours
    start = 0
    for e in ends:
        yield list(range(start, e + 1)); start = e + 1

def signed_area(font):
    glyf = font['glyf']; total = 0.0
    for name in ('o', 'O', 'H', 'n'):
        g = glyf[name]
        if g.numberOfContours <= 0: continue
        c = g.coordinates
        for idx in contours(g):
            for a, b in zip(idx, idx[1:] + idx[:1]):
                total += c[a][0] * c[b][1] - c[b][0] * c[a][1]
    return total

def embolden(font, xs, ys):
    """FreeType's FT_Outline_EmboldenXY, in floating point. The outline grows by xs to the right
    and ys upward; the left edge and the baseline stay where they are."""
    truetype = signed_area(font) < 0   # clockwise outer contours
    xs /= 2.0; ys /= 2.0
    glyf = font['glyf']; hmtx = font['hmtx']
    for name in font.getGlyphOrder():
        g = glyf[name]
        if g.numberOfContours <= 0:
            continue
        pts = [list(p) for p in g.coordinates]
        for idx in contours(g):
            n = len(idx)
            if n < 2: continue
            # in/out unit vectors around each point, FreeType's walk simplified: every point is
            # moved by the bisector of its two neighbouring edges.
            new = {}
            for k in range(n):
                i_prev = idx[k - 1]; i = idx[k]; i_next = idx[(k + 1) % n]
                inx, iny = pts[i][0] - pts[i_prev][0], pts[i][1] - pts[i_prev][1]
                outx, outy = pts[i_next][0] - pts[i][0], pts[i_next][1] - pts[i][1]
                lin = math.hypot(inx, iny); lout = math.hypot(outx, outy)
                if lin == 0 or lout == 0:
                    new[i] = (pts[i][0] + xs, pts[i][1] + ys); continue
                inx, iny = inx / lin, iny / lin; outx, outy = outx / lout, outy / lout
                d = inx * outx + iny * outy
                if d > -0.9375:
                    d += 1.0
                    sx = iny + outy; sy = inx + outx
                    if truetype: sx = -sx
                    else: sy = -sy
                    q = outx * iny - outy * inx
                    if truetype: q = -q
                    l = min(lin, lout)
                    sx = sx * xs / d if xs * q <= l * d else sx * l / q
                    sy = sy * ys / d if ys * q <= l * d else sy * l / q
                else:
                    sx = sy = 0.0
                new[i] = (pts[i][0] + xs + sx, pts[i][1] + ys + sy)
            for i, p in new.items(): pts[i] = list(p)
        g.coordinates = type(g.coordinates)([(round(x), round(y)) for x, y in pts])
        g.recalcBounds(glyf)
    for name in font.getGlyphOrder():
        adv, lsb = hmtx[name]
        if adv > 0:
            hmtx[name] = (adv + round(2 * xs), lsb)
    return font

def oblique(font, degrees):
    t = math.tan(math.radians(degrees)); pivot = font['OS/2'].sxHeight / 2.0
    glyf = font['glyf']
    for name in font.getGlyphOrder():
        g = glyf[name]
        if g.numberOfContours <= 0: continue
        g.coordinates = type(g.coordinates)([(round(x + (y - pivot) * t), y) for x, y in g.coordinates])
        g.recalcBounds(glyf)
    font['post'].italicAngle = -degrees
    font['hhea'].caretSlopeRise = font['head'].unitsPerEm
    font['hhea'].caretSlopeRun = round(font['head'].unitsPerEm * t)
    return font

def sync_lsb(font):
    glyf = font['glyf']; hmtx = font['hmtx']
    for name in font.getGlyphOrder():
        g = glyf[name]; adv, lsb = hmtx[name]
        hmtx[name] = (adv, g.xMin if g.numberOfContours > 0 else 0)

def anchors(font, fn):
    """Applies fn(x, y) -> (x, y) to every mark-attachment anchor in GPOS."""
    gpos = font['GPOS'].table
    def fix(a):
        if a is None: return
        a.XCoordinate, a.YCoordinate = (round(v) for v in fn(a.XCoordinate, a.YCoordinate))
    for lookup in gpos.LookupList.Lookup:
        for st in lookup.SubTable:
            st = getattr(st, 'ExtSubTable', st)
            if st.LookupType == 4:
                for r in st.MarkArray.MarkRecord: fix(r.MarkAnchor)
                for r in st.BaseArray.BaseRecord:
                    for a in r.BaseAnchor: fix(a)
            elif st.LookupType == 5:
                for r in st.MarkArray.MarkRecord: fix(r.MarkAnchor)
                for lig in st.LigatureArray.LigatureAttach:
                    for comp in lig.ComponentRecord:
                        for a in comp.LigatureAnchor: fix(a)
            elif st.LookupType == 6:
                for r in st.Mark1Array.MarkRecord: fix(r.MarkAnchor)
                for r in st.Mark2Array.Mark2Record:
                    for a in r.Mark2Anchor: fix(a)

def rename(font, style, weight, italic):
    n = font['name']; fam = 'Geist Serif'
    ps = 'GeistSerif-' + style.replace(' ', '')
    full = f'{fam} {style}'
    for rec in list(n.names):
        if rec.nameID in (2, 3, 4, 6, 17): n.removeNames(nameID=rec.nameID)
    legacy_bold = weight >= 700
    # Style linking: Regular/Italic/Bold/Bold Italic share the family name; other weights get
    # their own legacy family, and the typographic family groups them all.
    legacy_family = fam if weight in (400, 700) else f'{fam} {style.replace(" Italic", "")}'
    legacy_sub = ('Bold ' if legacy_bold else '') + ('Italic' if italic else ('' if legacy_bold else 'Regular'))
    legacy_sub = legacy_sub.strip() or 'Regular'
    n.setName(legacy_family, 1, 3, 1, 0x409); n.setName(legacy_sub, 2, 3, 1, 0x409)
    n.setName(f'1.003;QUIRE;{ps}', 3, 3, 1, 0x409); n.setName(full, 4, 3, 1, 0x409)
    n.setName(ps, 6, 3, 1, 0x409); n.setName(fam, 16, 3, 1, 0x409); n.setName(style, 17, 3, 1, 0x409)
    n.setName('Version 1.003; derived by Quire from Geist Serif Regular (outlines changed by a script)', 5, 3, 1, 0x409)
    os2 = font['OS/2']; os2.usWeightClass = weight
    sel = os2.fsSelection & ~(1 | 32 | 64)
    if italic: sel |= 1
    if legacy_bold: sel |= 32
    if not italic and not legacy_bold: sel |= 64
    os2.fsSelection = sel
    font['head'].macStyle = (1 if legacy_bold else 0) | (2 if italic else 0)

STYLES = {  # style name: (weight, x strength, y strength, italic)
    'Italic': (400, 0, 0, True),
    'Medium': (500, 16, 3, False),
    'SemiBold': (600, 30, 6, False),
    'SemiBold Italic': (600, 30, 6, True),
    'Bold': (700, 52, 10, False),
    'Bold Italic': (700, 52, 10, True),
}

def make(style):
    weight, xs, ys, italic = STYLES[style]
    f = decomposed(TTFont(SRC)); strip_hinting(f)
    xh = f['OS/2'].sxHeight
    if xs or ys:
        embolden(f, xs, ys)
        anchors(f, lambda x, y: (x + xs / 2.0, y + (ys if y > xh / 2 else 0)))
    if italic:
        t = math.tan(math.radians(10.0)); pivot = xh / 2.0
        oblique(f, 10.0)
        anchors(f, lambda x, y: (x + (y - pivot) * t, y))
    sync_lsb(f)
    rename(f, style, weight, italic)
    path = f"{OUT}/GeistSerif-{style.replace(' ', '')}.ttf"
    f.save(path); return path

for style in STYLES:
    print('wrote', make(style).split('/')[-1])
