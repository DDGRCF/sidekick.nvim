"""Rebuild with fonttools 4.69.1 and skia-pathops 0.9.2.

Pass the icons-static-svg-1.107.0.tgz archive from @lobehub/icons-static-svg.
"""
from pathlib import Path
import sys
import tarfile
import xml.etree.ElementTree as ET

import pathops
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import parse_path

# Keep codepoints stable across releases. See lua/sidekick/cli/icons.lua.
names = "codex claude githubcopilot cursor opencode antigravity grok pi devin".split()
glyphs = {".notdef": TTGlyphPen(None).glyph()}
metrics = {".notdef": (1000, 0)}
with tarfile.open(sys.argv[1]) as archive:
    for name in names:
        svg = ET.fromstring(archive.extractfile(f"package/icons/{name}.svg").read())
        assert svg.get("viewBox") == "0 0 24 24"
        shape = pathops.Path()
        for node in svg.findall("{*}path"):
            part = pathops.Path()
            parse_path(node.attrib["d"], part.getPen())
            part.fillType = pathops.FillType.EVEN_ODD
            shape.addPath(pathops.simplify(part))
        pen = TTGlyphPen(None)
        pathops.simplify(shape).draw(TransformPen(Cu2QuPen(pen, 0.5), (40, 0, 0, -40, 20, 830)))
        glyphs[name] = pen.glyph()
        metrics[name] = (1000, min(x for x, y in glyphs[name].coordinates))

font = FontBuilder(1000, isTTF=True)
font.setupGlyphOrder(list(glyphs))
font.setupCharacterMap({0xF5000 + i: name for i, name in enumerate(names)})
font.setupGlyf(glyphs)
font.setupHorizontalMetrics(metrics)
font.setupHorizontalHeader(ascent=850, descent=-150)
font.setupNameTable(dict(familyName="Sidekick Icons", styleName="Regular",
                         fullName="Sidekick Icons Regular", psName="SidekickIcons-Regular",
                         uniqueFontIdentifier="SidekickIcons-Regular-1.0", version="Version 1.0",
                         copyright="Icon artwork copyright (c) 2023 LobeHub, MIT"))
font.setupOS2(sTypoAscender=850, sTypoDescender=-150, usWinAscent=850, usWinDescent=150)
font.setupPost(isFixedPitch=1)
font.font["head"].created = font.font["head"].modified = 3850070400
font.save(Path(__file__).with_name("SidekickIcons.ttf"))
