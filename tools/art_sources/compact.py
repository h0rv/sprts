"""Small redraws for ESPN marks that lose their features in grayscale."""

from __future__ import annotations

from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from PIL.Image import Image as PillowImage

# One character per dot at scoreboard size. Keep the navy parts of the
# bear open and draw the white facemask separately from the orange shell.
MARKS = {
    # At terminal sizes the individual stars turn into stray strokes.
    # Keep their ring, but draw it as evenly spaced blue dots.
    ("nba", "PHI"): (
        "      bb bb",
        "    bb     bb",
        "   b         b",
        "   b         b",
        "    bb     bb",
        "      bb bb",
        "                   bbbbbb",
        "  rr         rr  bbbbbbbbbb",
        "  rrrrrrrrrrrr  bbbbb   bbb",
        "  rrrrrrrrrrr  bbbbb     b",
        "  rrrr   rrr   bbbbb",
        "       rrrr    bbbbbbbbbbbb",
        "      rrrrr    bbbbb   bbbbb",
        "     rrrrrr    bbbbb   bbbbb",
        "    rrrrrr      bbbbbbbbbbb",
        "    rrrrr        bbbbbbbbb",
    ),
    ("nfl", "CHI"): (
        "        ####    ####",
        "  ######  ########  ######",
        " ##   #####  ##  #####   ##",
        " #  ####  ########  ####  #",
        "   ###  ##   ##   ##  ###",
        "   ##       ####       ##",
        "  ###  ##  ######  ##  ###",
        "  ##  ### #      # ###  ##",
        "  ###  ##  #    #  ##  ###",
        "   ###  #   ####   #  ###",
        "    ###   ########   ###",
        "      ##  #      #  ##",
        "        # #      # #",
        "          #      #",
        "           ######",
        "            ####",
    ),
    ("nfl", "CLE"): (
        "",
        "       ########",
        "    #############",
        "   ################",
        "  ##################",
        " ####################",
        " ###############......",
        " ##############.    .",
        " ###########  .     .",
        "  ##########  .     .......",
        "  ######  ### .      .    .",
        "   ##########  ............",
        "    ########## .      .   .",
        "      ########  ...........",
        "                  .......",
        "",
    ),
}


def images(rows: tuple[str, ...]) -> tuple[PillowImage, PillowImage]:
    from PIL import Image, ImageOps

    ink = {
        "#": (255, 95, 0, 255),
        ".": (198, 198, 198, 255),
        "r": (215, 0, 0, 255),
        "b": (0, 95, 175, 255),
    }
    image = Image.new("RGBA", (28, 16))
    for y, row in enumerate(rows):
        for x, dot in enumerate(row):
            if dot != " ":
                image.putpixel((x, y), ink[dot])
    # 112 is the smallest square canvas with whole 28 x 16 grid steps.
    square = image.resize((112, 112), Image.Resampling.NEAREST)
    return ImageOps.invert(square.getchannel("A")), square
