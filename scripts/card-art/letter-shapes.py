#!/usr/bin/env python3
"""The letters a card is set in, as outlines: one file for the phone and for a press.

Chrome lettering is cut from its outline, so the phone needs the outline and not the font. Each of the six styles of
vehicle_card_layers (`lettering`) is one weight of an open font, listed below. For every letter this writes its advance and its outline, y up,
in the font's own units, and for every pair the kerning the font itself asks for. Strokes that overlap inside a letter are merged: the
light follows the outline, and a stroke that runs on inside another would show as a crease.

  letter-shapes.py <folder with the .ttf files> <out.json>

The fonts are Cabin, Cabin Condensed and Jost, under the SIL Open Font License 1.1. The licence travels with the file
(glass-card-letters-license.txt beside it). Needs fonttools, uharfbuzz and skia-pathops.
"""
import json, os, sys
import pathops, uharfbuzz as hb
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.ttLib import TTFont

STYLES = dict(name='cabin-condensed-latin-700-normal', figure='jost-latin-600-normal', label='jost-latin-700-normal',
              text='cabin-latin-600-normal', small='jost-latin-600-italic', tab='jost-latin-800-italic')
LETTERS = [chr(c) for c in range(32, 127)] + list('©®°·×–—‘’“”•…½¼¾¡¿£€¥²³ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÑÒÓÔÕÖØÙÚÛÜßàáâãäåæçèéêëìíîïñòóôõöøùúûüÿ')


def style(path):
    t = TTFont(path)
    cmap, glyphs = t.getBestCmap(), t.getGlyphSet()
    have = [c for c in LETTERS if ord(c) in cmap]
    out = {}
    for c in have:
        shape, pen = pathops.Path(), SVGPathPen(None, lambda v: str(round(v)))
        glyphs[cmap[ord(c)]].draw(shape.getPen(glyphSet=glyphs))
        shape.simplify(fix_winding=True, keep_starting_points=False)
        shape.draw(pen)
        out[c] = [round(glyphs[cmap[ord(c)]].width), pen.getCommands()]
    font, kern = hb.Font(hb.Face(open(path, 'rb').read())), {}
    pairs = [c for c in have if ord(c) < 127 or c in '–’×·']
    for a in pairs:
        for b in pairs:
            text = hb.Buffer()
            text.add_str(a + b)
            text.guess_segment_properties()
            hb.shape(font, text, dict(kern=True, liga=False, clig=False, calt=False))
            at = text.glyph_positions
            if len(at) == 2 and at[0].x_advance != out[a][0]:
                kern[a + b] = at[0].x_advance - out[a][0]
    return dict(cap=getattr(t['OS/2'], 'sCapHeight', 0) or round(.7 * t['head'].unitsPerEm), glyphs=out, kern=kern)


if __name__ == '__main__':
    fonts, to = sys.argv[1:3]
    made = {k: style(os.path.join(fonts, f + '.ttf')) for k, f in STYLES.items()}
    with open(to, 'w', encoding='utf-8') as f:
        json.dump(made, f, separators=(',', ':'), ensure_ascii=False)
        f.write('\n')
    for k, s in made.items():
        print(k, len(s['glyphs']), 'letters', len(s['kern']), 'pairs', 'capitals', s['cap'])
