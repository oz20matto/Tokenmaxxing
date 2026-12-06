#!/usr/bin/env python3

import html
import math
import re
from pathlib import Path


CANVAS_SIZE = 1024
ICON_SIZE = 824
ICON_CORNER_RADIUS = 185
ICON_X = (CANVAS_SIZE - ICON_SIZE) / 2
ICON_Y = ICON_X
CENTRE_X = CANVAS_SIZE / 2
CENTRE_Y = CANVAS_SIZE / 2

SHAPE_DIR = Path(__file__).resolve().parent / "shapes"
SHAPE_NAMES = ("bloom", "comet", "moon", "prompt")

SPIRAL_B = 0.12  # more turns, fuller galaxy
START_ANGLE_DEG = -105
OUTER_SHAPE_SIZE = 110  
MIN_SHAPE_SIZE = 5
SHAPE_EDGE_MARGIN = 40

MAX_SIZE_TO_RADIAL_GAP = 0.75
NEIGHBOUR_ARC_SPACING = 1.1
OVERLAP_CIRCLE_DIAMETER = 0.9
OVERLAP_RETRY_SCALE = 0.95

OPACITY_START = 0.98
OPACITY_BEFORE_CORE = 0.72
CORE_FADE_START_SIZE = 24

CORE_GLOW_RADIUS = 112
CORE_DISC_RADIUS = 18

R0 = ICON_SIZE / 2 - SHAPE_EDGE_MARGIN - OUTER_SHAPE_SIZE / 2
BASE_SIZE_RADIUS_RATIO = OUTER_SHAPE_SIZE / R0
ARC_LENGTH_FACTOR = math.sqrt(1 + SPIRAL_B**2) / SPIRAL_B

GLYPH_ARM_DOT_COUNT = 6
GLYPH_TURNS = 1.5
GLYPH_START_ANGLE_DEG = -135
GLYPH_OUTER_RADIUS = 5.75
GLYPH_INNER_RADIUS = 2.15
GLYPH_DOT_START_RADIUS = 0.95
GLYPH_DOT_END_RADIUS = 0.52
GLYPH_CENTRE_DOT_RADIUS = 0.88
GLYPH_MIN_NORMAL_DIAMETER = 1.2

PATH_TAG_RE = re.compile(r"<path\b[^>]*>", re.IGNORECASE | re.DOTALL)
D_ATTRIBUTE_RE = re.compile(
    r"""\bd\s*=\s*(['"])(.*?)\1""", re.DOTALL
)
FILL_RULE_RE = re.compile(
    r"""\bfill-rule\s*=\s*(['"])(.*?)\1""", re.DOTALL
)
ID_ATTRIBUTE_RE = re.compile(r"""\bid\s*=\s*(['"])(.*?)\1""")


def number(value):
    text = f"{value:.3f}".rstrip("0").rstrip(".")
    return "0" if text in ("-0", "") else text


def clamp(value, low=0.0, high=1.0):
    return max(low, min(high, value))


def smoothstep(value):
    value = clamp(value)
    return value * value * (3 - 2 * value)


def spiral_xy(radius, angle):
    return (
        CENTRE_X + radius * math.cos(angle),
        CENTRE_Y + radius * math.sin(angle),
    )


def read_shape(path):
    source = path.read_text(encoding="utf-8")
    paths = []

    for tag in PATH_TAG_RE.findall(source):
        d_match = D_ATTRIBUTE_RE.search(tag)
        if not d_match:
            continue
        fill_rule_match = FILL_RULE_RE.search(tag)
        paths.append(
            (
                d_match.group(2).strip(),
                fill_rule_match.group(2).strip()
                if fill_rule_match
                else None,
            )
        )

    if not paths:
        raise ValueError(f"No SVG path data found in {path}")
    return paths


def shape_definitions(shapes):
    lines = []
    for name in SHAPE_NAMES:
        lines.append(f'    <g id="shape-{name}">')
        for d, fill_rule in shapes[name]:
            rule = (
                f' fill-rule="{html.escape(fill_rule, quote=True)}"'
                if fill_rule
                else ""
            )
            lines.append(
                f'      <path d="{html.escape(d, quote=True)}"{rule}/>'
            )
        lines.append("    </g>")
    return "\n".join(lines)


def shape_opacity(size):
    progress = clamp(
        (OUTER_SHAPE_SIZE - size) / (OUTER_SHAPE_SIZE - MIN_SHAPE_SIZE)
    )
    base = OPACITY_START + progress * (
        OPACITY_BEFORE_CORE - OPACITY_START
    )
    fade = smoothstep(
        (CORE_FADE_START_SIZE - size)
        / (CORE_FADE_START_SIZE - MIN_SHAPE_SIZE)
    )
    return base * (1 - fade)


def generate_layout(size_radius_ratio):
    radial_gap_fraction = 1 - math.exp(-math.tau * SPIRAL_B)
    assert (
        size_radius_ratio
        <= MAX_SIZE_TO_RADIAL_GAP * radial_gap_fraction
    ), "Shape size exceeds 0.75 of the radial gap between turns."

    spacing_ratio = NEIGHBOUR_ARC_SPACING * size_radius_ratio / 2
    assert ARC_LENGTH_FACTOR > spacing_ratio

    radial_step = (
        (ARC_LENGTH_FACTOR - spacing_ratio)
        / (ARC_LENGTH_FACTOR + spacing_ratio)
    )
    angle_step = -math.log(radial_step) / SPIRAL_B

    placements = []
    radius = R0
    relative_angle = 0.0

    while size_radius_ratio * radius >= MIN_SHAPE_SIZE:
        size = size_radius_ratio * radius
        angle = math.radians(START_ANGLE_DEG) + relative_angle
        x, y = spiral_xy(radius, angle)

        dx = radius * (
            -SPIRAL_B * math.cos(angle) - math.sin(angle)
        )
        dy = radius * (
            -SPIRAL_B * math.sin(angle) + math.cos(angle)
        )
        tangent = math.degrees(math.atan2(dy, dx))

        placements.append(
            {
                "name": SHAPE_NAMES[len(placements) % len(SHAPE_NAMES)],
                "x": x,
                "y": y,
                "radius": radius,
                "relative_angle": relative_angle,
                "size": size,
                "tangent": tangent,
                "opacity": shape_opacity(size),
            }
        )

        radius *= radial_step
        relative_angle += angle_step

    return placements


def assert_layout_geometry(placements, size_radius_ratio):
    safe_radius = ICON_SIZE / 2 - SHAPE_EDGE_MARGIN

    for item in placements:
        centre_distance = math.hypot(
            item["x"] - CENTRE_X,
            item["y"] - CENTRE_Y,
        )
        assert centre_distance + item["size"] / 2 <= safe_radius + 1e-7, (
            "A shape violates the squircle edge margin."
        )

    for current, following in zip(placements, placements[1:]):
        arc_distance = ARC_LENGTH_FACTOR * (
            current["radius"] - following["radius"]
        )
        requested_distance = NEIGHBOUR_ARC_SPACING * (
            current["size"] + following["size"]
        ) / 2
        assert math.isclose(
            arc_distance,
            requested_distance,
            rel_tol=1e-10,
            abs_tol=1e-7,
        ), "Arc-length spacing calculation failed."

        expected_radius = current["radius"] * math.exp(
            -SPIRAL_B
            * (following["relative_angle"] - current["relative_angle"])
        )
        assert math.isclose(
            following["radius"],
            expected_radius,
            rel_tol=1e-10,
            abs_tol=1e-7,
        ), "Logarithmic radius calculation failed."

        assert math.isclose(
            following["size"],
            size_radius_ratio * following["radius"],
            rel_tol=1e-10,
            abs_tol=1e-7,
        ), "Shape size is not proportional to its local radius."


def assert_no_overlaps(placements):
    circle_scale = OVERLAP_CIRCLE_DIAMETER / 2

    for index, first in enumerate(placements):
        for second_index in range(index + 1, len(placements)):
            second = placements[second_index]
            centre_distance = math.hypot(
                second["x"] - first["x"],
                second["y"] - first["y"],
            )
            combined_radius = circle_scale * (
                first["size"] + second["size"]
            )
            assert centre_distance > combined_radius, (
                f"Shape circles {index} and {second_index} intersect "
                f"(centre distance {centre_distance:.3f}, "
                f"combined radius {combined_radius:.3f})"
            )


def build_clean_layout():
    size_radius_ratio = BASE_SIZE_RADIUS_RATIO
    attempt = 1

    while True:
        placements = generate_layout(size_radius_ratio)
        assert_layout_geometry(placements, size_radius_ratio)

        try:
            assert_no_overlaps(placements)
        except AssertionError as error:
            print(
                f"Warning: {error}. Shrinking k by 5% and retrying "
                f"(attempt {attempt + 1})."
            )
            size_radius_ratio *= OVERLAP_RETRY_SCALE
            attempt += 1
            continue

        return placements


def palette_definitions(mode):
    if mode == "light":
        return """
    <linearGradient id="background" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#fffefa"/>
      <stop offset="55%" stop-color="#f3f1eb"/>
      <stop offset="100%" stop-color="#e5e4df"/>
    </linearGradient>
    <radialGradient id="ambient">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="0.95"/>
      <stop offset="55%" stop-color="#dce7ff" stop-opacity="0.25"/>
      <stop offset="100%" stop-color="#c7d4ef" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="tint-neutral" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#303c5b"/>
      <stop offset="48%" stop-color="#151d33"/>
      <stop offset="100%" stop-color="#080d1b"/>
    </linearGradient>
    <radialGradient id="core-light">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="1"/>
      <stop offset="20%" stop-color="#fff8d9" stop-opacity="0.98"/>
      <stop offset="45%" stop-color="#ffd48c" stop-opacity="0.52"/>
      <stop offset="72%" stop-color="#8eb8ff" stop-opacity="0.18"/>
      <stop offset="100%" stop-color="#8eb8ff" stop-opacity="0"/>
    </radialGradient>"""

    if mode == "color":
        tint_gradients = """
    <linearGradient id="tint-bloom" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#ffc0a2"/>
      <stop offset="45%" stop-color="#f58b68"/>
      <stop offset="100%" stop-color="#d95f46"/>
    </linearGradient>
    <linearGradient id="tint-comet" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#ffffff"/>
      <stop offset="50%" stop-color="#d9e0ec"/>
      <stop offset="100%" stop-color="#929db2"/>
    </linearGradient>
    <linearGradient id="tint-moon" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#a2e5ff"/>
      <stop offset="45%" stop-color="#49b5ff"/>
      <stop offset="100%" stop-color="#326cff"/>
    </linearGradient>
    <linearGradient id="tint-prompt" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#fffdf4"/>
      <stop offset="52%" stop-color="#f1e4cb"/>
      <stop offset="100%" stop-color="#c9b895"/>
    </linearGradient>"""
        core_gradients = """
    <radialGradient id="core-coral">
      <stop offset="0%" stop-color="#ffb18e" stop-opacity="0.95"/>
      <stop offset="35%" stop-color="#ef765c" stop-opacity="0.55"/>
      <stop offset="100%" stop-color="#ef765c" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="core-blue">
      <stop offset="0%" stop-color="#b4edff" stop-opacity="0.95"/>
      <stop offset="35%" stop-color="#438cff" stop-opacity="0.58"/>
      <stop offset="100%" stop-color="#326cff" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="core-warm">
      <stop offset="0%" stop-color="#fff9e9" stop-opacity="0.9"/>
      <stop offset="40%" stop-color="#e8d5ae" stop-opacity="0.4"/>
      <stop offset="100%" stop-color="#e8d5ae" stop-opacity="0"/>
    </radialGradient>"""
    else:
        tint_gradients = ""
        core_gradients = ""

    return f"""
    <linearGradient id="background" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#191a35"/>
      <stop offset="48%" stop-color="#0a0c1c"/>
      <stop offset="100%" stop-color="#03050c"/>
    </linearGradient>
    <radialGradient id="ambient">
      <stop offset="0%" stop-color="#5765bb" stop-opacity="0.25"/>
      <stop offset="50%" stop-color="#34336d" stop-opacity="0.12"/>
      <stop offset="100%" stop-color="#15162f" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="tint-neutral" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#ffffff"/>
      <stop offset="48%" stop-color="#e9edff"/>
      <stop offset="100%" stop-color="#b9c4e4"/>
    </linearGradient>{tint_gradients}
    <radialGradient id="core-white">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="1"/>
      <stop offset="18%" stop-color="#f4f5ff" stop-opacity="0.98"/>
      <stop offset="42%" stop-color="#adbaff" stop-opacity="0.48"/>
      <stop offset="72%" stop-color="#6679e8" stop-opacity="0.13"/>
      <stop offset="100%" stop-color="#6679e8" stop-opacity="0"/>
    </radialGradient>{core_gradients}"""


def core_artwork(mode):
    if mode == "light":
        return f"""
      <circle cx="{number(CENTRE_X)}" cy="{number(CENTRE_Y)}"
              r="{number(CORE_GLOW_RADIUS)}" fill="url(#core-light)"/>
      <circle cx="{number(CENTRE_X)}" cy="{number(CENTRE_Y)}"
              r="{number(CORE_DISC_RADIUS)}" fill="#fffefa"/>
      <circle cx="{number(CENTRE_X - 4)}" cy="{number(CENTRE_Y - 5)}"
              r="5" fill="#ffffff"/>"""

    colour_glows = ""
    if mode == "color":
        colour_glows = """
      <g style="mix-blend-mode:screen">
        <circle cx="492" cy="512" r="102" fill="url(#core-coral)"/>
        <circle cx="532" cy="498" r="106" fill="url(#core-blue)"/>
        <circle cx="519" cy="535" r="90" fill="url(#core-warm)"/>
      </g>"""

    return f"""{colour_glows}
      <circle cx="{number(CENTRE_X)}" cy="{number(CENTRE_Y)}"
              r="{number(CORE_GLOW_RADIUS)}" fill="url(#core-white)"/>
      <circle cx="{number(CENTRE_X)}" cy="{number(CENTRE_Y)}"
              r="{number(CORE_DISC_RADIUS)}" fill="#ffffff"/>
      <circle cx="{number(CENTRE_X - 4)}" cy="{number(CENTRE_Y - 5)}"
              r="5" fill="#ffffff"/>"""


def make_icon(mode, shapes, placements):
    titles = {
        "dark": "Tokenmaxxing spiral — dark",
        "color": "Tokenmaxxing spiral — tinted",
        "light": "Tokenmaxxing spiral — light",
    }
    uses = []

    for item in placements:
        fill = (
            f"url(#tint-{item['name']})"
            if mode == "color"
            else "url(#tint-neutral)"
        )
        scale = item["size"] / 24
        uses.append(
            f'      <use href="#shape-{item["name"]}" fill="{fill}" '
            f'opacity="{number(item["opacity"])}" '
            f'transform="translate({number(item["x"])} {number(item["y"])}) '
            f'rotate({number(item["tangent"])}) scale({number(scale)}) '
            f'translate(-12 -12)"/>'
        )

    is_light = mode == "light"
    shadow_colour = "#24304c" if is_light else "#000000"
    shadow_opacity = "0.18" if is_light else "0.42"
    border_colour = "#26324c" if is_light else "#ffffff"
    border_opacity = "0.12" if is_light else "0.14"

    return f"""<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg"
     width="1024" height="1024" viewBox="0 0 1024 1024">
  <title>{titles[mode]}</title>
  <defs>
    <clipPath id="icon-clip">
      <rect x="{number(ICON_X)}" y="{number(ICON_Y)}"
            width="{ICON_SIZE}" height="{ICON_SIZE}"
            rx="{ICON_CORNER_RADIUS}"/>
    </clipPath>
    <filter id="icon-shadow" x="-20%" y="-20%" width="140%" height="150%">
      <feDropShadow dx="0" dy="12" stdDeviation="18"
                    flood-color="{shadow_colour}"
                    flood-opacity="{shadow_opacity}"/>
    </filter>{palette_definitions(mode)}
{shape_definitions(shapes)}
  </defs>

  <rect x="{number(ICON_X)}" y="{number(ICON_Y)}"
        width="{ICON_SIZE}" height="{ICON_SIZE}"
        rx="{ICON_CORNER_RADIUS}" fill="url(#background)"
        filter="url(#icon-shadow)"/>

  <g clip-path="url(#icon-clip)">
    <circle cx="350" cy="260" r="530" fill="url(#ambient)"/>
    <circle cx="760" cy="820" r="390" fill="url(#ambient)" opacity="0.35"/>

    <g>
{chr(10).join(uses)}
    </g>

{core_artwork(mode)}
  </g>

  <rect x="{number(ICON_X + 1)}" y="{number(ICON_Y + 1)}"
        width="{ICON_SIZE - 2}" height="{ICON_SIZE - 2}"
        rx="{ICON_CORNER_RADIUS - 1}" fill="none"
        stroke="{border_colour}" stroke-opacity="{border_opacity}"
        stroke-width="2"/>
</svg>
"""


def glyph_layout():
    centre = 8.0
    total_angle = GLYPH_TURNS * math.tau
    angle_step = total_angle / (GLYPH_ARM_DOT_COUNT - 1)
    spiral_b = math.log(GLYPH_OUTER_RADIUS / GLYPH_INNER_RADIUS) / total_angle
    dots = []

    for index in range(GLYPH_ARM_DOT_COUNT):
        t = index / (GLYPH_ARM_DOT_COUNT - 1)
        relative_angle = index * angle_step
        angle = math.radians(GLYPH_START_ANGLE_DEG) + relative_angle
        radius = GLYPH_OUTER_RADIUS * math.exp(-spiral_b * relative_angle)

        x = centre + radius * math.cos(angle)
        y = centre + radius * math.sin(angle)
        dot_radius = GLYPH_DOT_START_RADIUS + t * (
            GLYPH_DOT_END_RADIUS - GLYPH_DOT_START_RADIUS
        )

        if (
            index < GLYPH_ARM_DOT_COUNT - 1
            and dot_radius * 2 < GLYPH_MIN_NORMAL_DIAMETER
        ):
            raise ValueError("A non-smallest glyph dot is below 1.2 px diameter.")

        dots.append((x, y, dot_radius))

    dots.append((centre, centre, GLYPH_CENTRE_DOT_RADIUS))
    return dots


def make_glyph():
    dots = "\n".join(
        f'  <circle cx="{number(x)}" cy="{number(y)}" r="{number(radius)}"/>'
        for x, y, radius in glyph_layout()
    )
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg"
     width="16" height="16" viewBox="0 0 16 16">
  <title>Tokenmaxxing menu-bar glyph</title>
  <g fill="#000000">
{dots}
  </g>
</svg>
"""


def validate_unique_ids(filename, source):
    ids = [match.group(2) for match in ID_ATTRIBUTE_RE.finditer(source)]
    duplicates = sorted({value for value in ids if ids.count(value) > 1})
    if duplicates:
        raise ValueError(
            f"Duplicate SVG IDs in {filename}: {', '.join(duplicates)}"
        )


def main():
    shapes = {
        name: read_shape(SHAPE_DIR / f"{name}.svg")
        for name in SHAPE_NAMES
    }
    placements = build_clean_layout()

    outputs = {
        "spiral-dark-icon.svg": make_icon("dark", shapes, placements),
        "spiral-color-icon.svg": make_icon("color", shapes, placements),
        "spiral-light-icon.svg": make_icon("light", shapes, placements),
        "spiral-glyph.svg": make_glyph(),
    }

    for filename, source in outputs.items():
        validate_unique_ids(filename, source)
        destination = Path(__file__).resolve().parent / filename
        destination.write_text(source, encoding="utf-8")
        print(f"Wrote {destination}")


if __name__ == "__main__":
    main()
