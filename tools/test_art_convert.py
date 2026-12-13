from pathlib import Path

from PIL import Image, ImageDraw

import art_convert as art
from art_sources import compact


def test_two_tone_mark_keeps_black_pixels() -> None:
    gray = Image.new("L", (8, 4), 255)
    gray.putpixel((0, 0), 0)
    gray.putpixel((1, 3), 0)
    assert art.to_braille(gray, 4) == ["\u2881"]


def test_white_mark_uses_alpha_and_matches_black_mark(tmp_path: Path) -> None:
    def draw(ink: str) -> list[str]:
        image = Image.new("RGBA", (64, 64))
        ImageDraw.Draw(image).polygon([(4, 4), (59, 32), (4, 59)], fill=ink)
        path = tmp_path / f"{ink}.png"
        image.save(path)
        gray, rgba = art.load_both(str(path), None)
        mono = art.to_braille(gray, 14)
        color = art.to_braille_color(gray, rgba, 14)
        assert mono
        assert mono == [art.strip_sgr(row) for row in color]
        return mono

    assert draw("white") == draw("black")


def test_compact_scoreboard_keeps_each_dot_including_light_strokes() -> None:
    for rows in compact.MARKS.values():
        gray, rgba = compact.images(rows)
        mono = art.to_braille(gray, 14)
        color = art.to_braille_color(gray, rgba, 14)
        assert mono == [art.strip_sgr(row) for row in color]
        assert len(mono) == 4
        for y, row in enumerate(rows):
            for x, dot in enumerate(row.ljust(28)):
                cell = mono[y // 4].ljust(14, art.BLANK)[x // 2]
                bit = ((1, 8), (2, 16), (4, 32), (64, 128))[y % 4][x % 2]
                assert bool(ord(cell) & bit) == (dot != " ")


def test_solid_black_mark_does_not_invert_to_blank() -> None:
    assert art.to_braille(Image.new("L", (8, 4), 0), 4) == ["\u28ff" * 4]


def test_transparent_mark_is_blank(tmp_path: Path) -> None:
    path = tmp_path / "empty.png"
    Image.new("RGBA", (32, 32)).save(path)
    gray, _ = art.load_both(str(path), None)
    assert art.to_braille(gray, 14) == []
