"""Build Pocket Phonetic Regular from the bundled Ark Pixel 12px Latin 2026.11.10.

    python -m pip install fonttools==4.68.0
    python -X utf8 tools/build_pocket_phonetic.py

The ASCII and Latin outlines are from https://github.com/TakWolf/ark-pixel-font
Copyright (c) 2021, TakWolf (https://takwolf.com).
The renamed subset, added IPA drawings and this script are distributed under
SIL Open Font License 1.1. Include iOS/Resources/ArkPixel-OFL.txt with the font.
"""

from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont


RESOURCES = Path(__file__).resolve().parents[1] / "iOS" / "Resources"
SOURCE = RESOURCES / "ark-pixel-12px-proportional-latin.ttf"
TARGET = RESOURCES / "PocketPhonetic.ttf"
POSTSCRIPT = "PocketPhonetic-Regular"

# Originals on the same grid: 12 pixels/em, x-height 6, uppercase 9. Each
# tuple gives the height of the top edge above baseline, followed by rows.
PIXELS = {
    "ɐ": (6, "####. #...# #...# ####. #.... .###."),
    "ɑ": (6, ".##.# #..## #...# #...# #..## .##.#"),
    "ɒ": (6, "#.##. ##..# #...# #...# ##..# #.##."),
    "ɔ": (6, ".###. #...# ....# ....# #...# .###."),
    "ɛ": (6, ".#### #.... .###. #.... #.... .####"),
    "ɜ": (6, "####. ....# .###. ....# ....# ####."),
    "ɚ": (6, ".###..## #...##.. ....#... #####... #...#... .###...."),
    "ɝ": (6, "####..## ....##.. .###.... ....#... ....#... ####...."),
    "ɪ": (6, "### .#. .#. .#. .#. ###"),
    "ɫ": (9, ".##.. ..#.. ..#.. ..#.. .##.# #.##. ..#.. ..#.. ...##"),
    "ɹ": (6, "...# ...# ...# ...# ..## ##.#"),
    "ʃ": (9, "...## ..#.. ..#.. ..#.. ..#.. ..#.. ..#.. ..#.. ..#.. ..#.. ##..."),
    "ʊ": (6, "##.## #...# #...# #...# #...# .###."),
    "ʌ": (6, "..#.. ..#.. .#.#. .#.#. #...# #...#"),
    "ʒ": (6, "##### ...#. ..#.. ..##. ....# ....# #...# .###."),
    "ˈ": (10, "# # #"),
    "ˌ": (2, "# # #"),
    "ː": (6, "### .#. ... ... .#. ###"),
    "ˑ": (6, "### .#."),
    "˞": (6, "..## .#.. #..."),
    "ɾ": (6, "..## .#.. .#.. #... #... .#.."),
    "ʔ": (9, ".###. #...# ....# ...#. ..#.. ..#.. ..#.. ..#.. ..#.."),
    "ʍ": (6, ".#...#. .#...#. .#.#.#. #..#..# #..#..# #..#..#"),
    "ʰ": (10, "#.. #.. ##. #.# #.#"),
    "ʷ": (10, "#...# #.#.# #.#.# .#.#."),
    "ʲ": (10, ".# .. .# .# .# #."),
    "ʳ": (9, "#.# ##. #.. #.."),
    "ᵊ": (9, "##. ..# ### #.# .#."),
    "ʧ": (9, ".......## .#....#.. .#....#.. ####..#.. .#....#.. .#....#.. .#....#.. .#....#.. ..##..#.. ......#.. ....##..."),
    "ʤ": (9, "....#...... ....#...... ....#...... .####.##### #...#....#. #...#...#.. #...#...##. #...#.....# .####.....# ......#...# .......###."),
    "\u0303": (9, ".##.# #..#."),  # nasalization (ɑ̃, ɔ̃)
    "\u0329": (-1, "# #"),         # syllabic (n̩, l̩)
}


def outline(top, rows, shift=0):
    """Trace clockwise edges of filled cells. Merge adjacent pixel boundaries."""
    rows = rows.split()
    width = len(rows[0])
    edges = set()
    for i, row in enumerate(rows):
        assert len(row) == width and set(row) <= {".", "#"}
        for j, cell in enumerate(row):
            if cell == ".":
                continue
            x, y = j + shift, top - i
            corners = [(x, y), (x+1, y), (x+1, y-1), (x, y-1)]
            for a, b in zip(corners, corners[1:] + corners[:1]):
                if (b, a) in edges:
                    edges.remove((b, a))
                else:
                    edges.add((a, b))

    pen = TTGlyphPen(None)
    while edges:
        start, end = min(edges)
        a, b = start, end
        pen.moveTo((100 * a[0], 100 * a[1]))
        while True:
            edges.remove((a, b))
            if b == start:
                break
            dx, dy = b[0] - a[0], b[1] - a[1]
            # At a diagonal contact, turn right to keep the two loops separate.
            for ux, uy in ((dy, -dx), (dx, dy), (-dy, dx)):
                c = (b[0] + ux, b[1] + uy)
                if (b, c) in edges:
                    if (ux, uy) != (dx, dy):
                        pen.lineTo((100 * b[0], 100 * b[1]))
                    a, b = b, c
                    break
            else:
                raise ValueError("Broken outline")
        pen.closePath()
    return pen.glyph(), ((width + 1) * 100, shift * 100)


def build():
    if sha256(SOURCE.read_bytes()).hexdigest() != "b6c4d77aed2211f593ef52de4ed7e22bf42a63f03a24d3eb7f7a2010f3f4d7b3":
        raise ValueError("Verify the new Ark source's metrics and license before rebuilding.")
    source = TTFont(SOURCE)
    original = source.getBestCmap()
    glyphs = {".notdef": source["glyf"][".notdef"]}
    metrics = {".notdef": source["hmtx"][".notdef"]}
    cmap = {}
    # Ark's Latin g is already single-storey; ǝ is the turned e.
    equivalents = {"ɡ": "g", "ə": "ǝ"}
    chars = set(map(chr, range(32, 127))) | set("æðŋθœøβχçɡəǝ·‘’“”–—…‐‒ⁿ")
    for c in sorted(chars | PIXELS.keys()):
        glyph = f"uni{ord(c):04X}"
        cmap[ord(c)] = glyph
        if c in PIXELS:
            shift = {"\u0303": -6, "\u0329": -4}.get(c, 0)
            glyphs[glyph], metrics[glyph] = outline(*PIXELS[c], shift=shift)
            if shift:
                metrics[glyph] = (0, shift * 100)
        else:
            name = original[ord(equivalents.get(c, c))]
            assert not source["glyf"][name].isComposite()
            glyphs[glyph], metrics[glyph] = source["glyf"][name], source["hmtx"][name]

    fb = FontBuilder(unitsPerEm=1200)
    fb.font.recalcTimestamp = False
    fb.setupHead(created=source["head"].created, modified=source["head"].modified, unitsPerEm=1200)
    fb.setupGlyphOrder(list(glyphs))
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyphs)
    fb.setupHorizontalMetrics(metrics)
    fb.setupHorizontalHeader(ascent=1300, descent=-300)
    fb.setupOS2(sTypoAscender=1300, sTypoDescender=-300, usWinAscent=1300, usWinDescent=300,
                sxHeight=600, sCapHeight=900, usWeightClass=400, fsSelection=64,
                fsType=source["OS/2"].fsType)
    fb.setupPost(underlinePosition=-100, underlineThickness=100)
    fb.setupNameTable({
        0: source["name"].getDebugName(0),
        1: "Pocket Phonetic", 2: "Regular", 3: POSTSCRIPT + ";1.000",
        4: "Pocket Phonetic Regular", 5: "Version 1.000", 6: POSTSCRIPT,
        10: "Derived from Ark Pixel 12px Prop latin 2026.11.10 by TakWolf, with additional IPA outlines.",
        13: (RESOURCES / "ArkPixel-OFL.txt").read_text(encoding="utf-8"),
        14: "https://openfontlicense.org",
    })
    # With no shaping support, negative bearings also place both marks over
    # the preceding six-pixel advance. GPOS centers them on narrower letters.
    features = [
        "languagesystem DFLT dflt;", "languagesystem latn dflt;",
        "markClass uni0303 <anchor -350 700> @above;",
        "markClass uni0329 <anchor -350 -100> @below;",
        "feature mark {",
    ]
    for c in "aeiouæɑɒɔɛɪʊʌəɜnlmɫ":
        name = cmap[ord(c)]
        shape = glyphs[name]
        x = (shape.xMin + shape.xMax) // 2
        y = shape.yMax + 100
        features.append(f"pos base {name} <anchor {x} {y}> mark @above <anchor {x} -100> mark @below;")
    features.append("} mark;")
    addOpenTypeFeaturesFromString(fb.font, "\n".join(features))
    out = BytesIO()
    fb.save(out)
    return out.getvalue()


def verify(data):
    font = TTFont(BytesIO(data), checkChecksums=2)
    font.ensureDecompiled()
    assert font["name"].getDebugName(6) == POSTSCRIPT
    cmap = font.getBestCmap()
    total = 0
    for stem, field in [("BritishIPA", None), ("StudyLexicon", "i"), ("ReadingLexicon", "ipa")]:
        entries = json.loads((RESOURCES / f"{stem}.json").read_text(encoding="utf-8"))
        for entry in entries.values():
            ipa = entry.get(field) if field else entry
            if ipa:
                missing = set(map(ord, ipa)) - cmap.keys()
                if missing:
                    raise ValueError(f"Missing glyphs in {ipa!r}: {sorted(missing)}")
                total += 1
    for code, name in cmap.items():
        if code != 32:
            assert font["glyf"][name].numberOfContours > 0, name
    print(f"{len(cmap)} characters, {total} transcriptions checked, SHA256 {sha256(data).hexdigest()}")


if __name__ == "__main__":
    output = build()
    verify(output)
    TARGET.write_bytes(output)
