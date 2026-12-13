# /// script
# requires-python = ">=3.13"
# dependencies = ["fonttools[woff]"]
# ///
"""Build the browser's pixel face with `uv run tools/generate-mark-font.py`.

The compact marks encode a square image as 14 by 4 braille characters.
Use 300-unit advances and 1000-unit lines so they occupy 4.2 by 4 em.
Only the browser uses this face. The text and terminal bytes stay portable.
"""

from hashlib import sha256
from io import BytesIO
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib.tables._g_l_y_f import Glyph


def cell(mask: int) -> Glyph:
    pen = TTGlyphPen(None)
    for row, bits in enumerate(((1, 8), (2, 16), (4, 32), (64, 128))):
        for col, bit in enumerate(bits):
            if mask & bit:
                x, y = col * 150 + 12, 800 - row * 250 - 12
                pen.moveTo((x, y))
                pen.lineTo((x + 126, y))
                pen.lineTo((x + 126, y - 226))
                pen.lineTo((x, y - 226))
                pen.closePath()
    return pen.glyph()


def build() -> bytes:
    font = FontBuilder(1000, isTTF=True)
    font.setupHead(created=3800000000, modified=3800000000)
    font.font.recalcTimestamp = False
    cmap = {0x2800 + mask: f"uni{0x2800 + mask:04X}" for mask in range(256)}
    # ASCII padding and the blank braille cell must advance identically.
    # Otherwise each ragged left row pushes the right-hand mark sideways.
    glyphs = {".notdef": cell(0), "space": cell(0), **{name: cell(cp - 0x2800) for cp, name in cmap.items()}}
    font.setupGlyphOrder(list(glyphs))
    font.setupCharacterMap({32: "space", **cmap})
    font.setupGlyf(glyphs)
    # A cell with only right-hand dots must retain the blank left column.
    metrics = {".notdef": (300, 0), "space": (300, 0)}
    for mask, name in enumerate(cmap.values()):
        bearing = 12 if mask & 0x47 else 162
        metrics[name] = (300, bearing if mask else 0)
    font.setupHorizontalMetrics(metrics)
    font.setupHorizontalHeader(ascent=800, descent=-200)
    font.setupOS2(sTypoAscender=800, sTypoDescender=-200, usWinAscent=800, usWinDescent=200)
    font.setupNameTable({"familyName": "Sprts Marks", "styleName": "Regular"})
    font.setupPost()
    font.font.flavor = "woff2"
    output = BytesIO()
    font.save(output)
    return output.getvalue()


if __name__ == "__main__":
    data = build()
    name = f"sprts-marks-{sha256(data).hexdigest()[:8]}.woff2"
    path = Path(__file__).resolve().parents[1] / "apps/server/src/assets/fonts" / name
    path.write_bytes(data)
    print(f"{path} ({len(data)} bytes)")
