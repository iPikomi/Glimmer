#!/usr/bin/env python3
"""Generate Glimmer app icons (primary + alternates) as SVG and 1024px PNG.

Usage: python3 design/icon/generate.py
Writes the SVG sources next to this script and the PNGs into App/Assets.xcassets
(primary AppIcon with dark/tinted appearances, alternate icons, and picker previews).
Needs: pip install cairosvg pillow
"""
import io
import os

import cairosvg
from PIL import Image

S = 1024
C = S / 2
# Mark scale relative to the 0.9.x icon (cards were 440 wide on a 1024 canvas).
SCALE = 1.32
# Nudge the whole mark so the card stack (not the stack + small sparkle) sits centered.
OFFSET = (14, 14)


def sparkle(cx, cy, r, fill, extra=""):
    k = r * 0.16
    return (
        f'<path d="M{cx} {cy - r} C{cx + k} {cy - k} {cx + k} {cy - k} {cx + r} {cy} '
        f'C{cx + k} {cy + k} {cx + k} {cy + k} {cx} {cy + r} '
        f'C{cx - k} {cy + k} {cx - k} {cy + k} {cx - r} {cy} '
        f'C{cx - k} {cy - k} {cx - k} {cy - k} {cx} {cy - r} Z" fill="{fill}" {extra}/>'
    )


CARD = 'x="-220" y="-175" width="440" height="350" rx="72"'
BACK_T = "rotate(9) translate(-30 40)"
FRONT_T = "rotate(-6) translate(16 -30)"
SMALL = (258, -272, 32)  # small sparkle, local coords


def mark(back, front, star, small, back_extra="", front_extra="", star_extra="", small_extra=""):
    """Card stack + sparkle in local coordinates centered on the canvas."""
    ox, oy = OFFSET
    sx, sy, sr = SMALL
    return (
        f'<g transform="translate({C + ox} {C + oy}) scale({SCALE})">'
        f'<g transform="{BACK_T}"><rect {CARD} fill="{back}" {back_extra}/></g>'
        f'<g transform="{FRONT_T}"><rect {CARD} fill="{front}" {front_extra}/>'
        f'{sparkle(0, 0, 104, star, star_extra)}</g>'
        f'{sparkle(sx, sy, sr, small, small_extra)}'
        f'</g>'
    )


def lin(id_, a, b, x1=180, y1=860, x2=840, y2=160):
    return (
        f'<linearGradient id="{id_}" gradientUnits="userSpaceOnUse" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}">'
        f'<stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient>'
    )


# Mark gradient lives in mark-local coordinates.
def mark_lin(id_, a, b):
    return lin(id_, a, b, -300, 300, 300, -300)


def svg(defs, body):
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {S} {S}" width="{S}" height="{S}">'
        f"<defs>{defs}</defs>{body}</svg>"
    )


BLUE, VIOLET = "#5A9CF0", "#BE66F2"


def default():
    return svg(
        lin("bg", BLUE, VIOLET) + mark_lin("m", BLUE, VIOLET),
        '<rect width="1024" height="1024" fill="url(#bg)"/>'
        + mark("#FFFFFF", "#FFFFFF", "url(#m)", "#FFFFFF", back_extra='opacity="0.35"'),
    )


def dark():
    return svg(
        mark_lin("m", BLUE, VIOLET),
        '<rect width="1024" height="1024" fill="#15141B"/>'
        + mark("url(#m)", "url(#m)", "#15141B", VIOLET, back_extra='opacity="0.35"'),
    )


def tinted():
    return svg(
        "",
        '<rect width="1024" height="1024" fill="#000000"/>'
        + mark("#FFFFFF", "#FFFFFF", "#000000", "#FFFFFF", back_extra='opacity="0.4"'),
    )


def firefly():
    defs = (
        '<radialGradient id="bg" cx="0.5" cy="0.42" r="0.75">'
        '<stop offset="0" stop-color="#1D3B3A"/><stop offset="1" stop-color="#07120F"/></radialGradient>'
        '<radialGradient id="glow" cx="0" cy="0" r="1" gradientUnits="objectBoundingBox">'
        '<stop offset="0" stop-color="#E6FF7A" stop-opacity="0.55"/>'
        '<stop offset="1" stop-color="#E6FF7A" stop-opacity="0"/></radialGradient>'
        '<radialGradient id="halo" cx="0.5" cy="0.5" r="0.5">'
        '<stop offset="0" stop-color="#E9FF8A" stop-opacity="0.6"/>'
        '<stop offset="0.45" stop-color="#C8F25A" stop-opacity="0.18"/>'
        '<stop offset="1" stop-color="#C8F25A" stop-opacity="0"/></radialGradient>'
    )
    ox, oy = OFFSET
    sx, sy, _ = SMALL
    gx, gy = C + ox, C + oy
    halos = (
        f'<circle cx="{gx}" cy="{gy - 20}" r="330" fill="url(#halo)"/>'
        f'<circle cx="{gx + sx * SCALE}" cy="{gy + sy * SCALE}" r="120" fill="url(#halo)"/>'
    )
    dots = "".join(
        f'<circle cx="{x}" cy="{y}" r="{r}" fill="#E6FF7A" opacity="{o}"/>'
        for x, y, r, o in [(210, 250, 7, 0.55), (300, 820, 5, 0.4), (820, 770, 8, 0.5), (160, 600, 4, 0.35), (700, 160, 5, 0.4)]
    )
    return svg(
        defs,
        '<rect width="1024" height="1024" fill="url(#bg)"/>' + halos + dots
        + mark("#BFE7C9", "#F3FFE0", "#9BC93A", "#F2FF9E", back_extra='opacity="0.18"'),
    )


def sunset():
    return svg(
        lin("bg", "#FF9A4D", "#F2508C") + mark_lin("m", "#FF9A4D", "#F2508C"),
        '<rect width="1024" height="1024" fill="url(#bg)"/>'
        + mark("#FFFFFF", "#FFFFFF", "url(#m)", "#FFF3D6", back_extra='opacity="0.35"'),
    )


def mint():
    return svg(
        lin("bg", "#2BB59A", "#9BE36D") + mark_lin("m", "#2BB59A", "#7FD66A"),
        '<rect width="1024" height="1024" fill="url(#bg)"/>'
        + mark("#FFFFFF", "#FFFFFF", "url(#m)", "#FFFFFF", back_extra='opacity="0.35"'),
    )


def paper():
    return svg(
        "",
        '<rect width="1024" height="1024" fill="#F3ECDF"/>'
        + mark("#D9734E", "#D9734E", "#F3ECDF", "#D9734E", back_extra='opacity="0.3"'),
    )


def mono():
    return svg(
        "",
        '<rect width="1024" height="1024" fill="#FFFFFF"/>'
        + mark("#111114", "#111114", "#FFFFFF", "#111114", back_extra='opacity="0.18"'),
    )


def neon():
    stroke = 'stroke-width="18" stroke-linejoin="round"'
    defs = mark_lin("m", "#38E1FF", "#FF4FD8")
    glow = (
        '<radialGradient id="halo" cx="0.5" cy="0.5" r="0.5">'
        '<stop offset="0" stop-color="#7A3CFF" stop-opacity="0.35"/>'
        '<stop offset="1" stop-color="#7A3CFF" stop-opacity="0"/></radialGradient>'
    )
    body = (
        '<rect width="1024" height="1024" fill="#08070D"/>'
        '<circle cx="512" cy="512" r="430" fill="url(#halo)"/>'
        + mark(
            "none", "none", "none", "#FF4FD8",
            back_extra=f'stroke="#38E1FF" stroke-opacity="0.55" {stroke}',
            front_extra=f'stroke="url(#m)" {stroke}',
            star_extra='stroke="url(#m)" stroke-width="16" stroke-linejoin="round"',
        )
    )
    return svg(defs + glow, body)


def pixel():
    """8-bit take: the same mark hand-placed on an 18x18 pixel grid."""
    grid = 18
    cell = S / grid
    bg, back, front, star = "#2B2A4C", "#6F6BD0", "#F7F3E8", "#FF8A5B"
    px = {}

    def card(x0, y0, x1, y1, col):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                if (x in (x0, x1)) and (y in (y0, y1)):
                    continue  # rounded corners
                px[(x, y)] = col

    card(3, 7, 13, 15, back)
    card(5, 4, 15, 12, front)
    cx, cy = 10, 8
    for d in range(-3, 4):
        px[(cx + d, cy)] = star
        px[(cx, cy + d)] = star
    sx, sy = 15, 2
    for dx, dy in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)]:
        px[(sx + dx, sy + dy)] = front
    rects = "".join(
        f'<rect x="{x * cell:.2f}" y="{y * cell:.2f}" width="{cell + 0.6:.2f}" height="{cell + 0.6:.2f}" fill="{c}"/>'
        for (x, y), c in px.items()
    )
    return svg("", f'<rect width="1024" height="1024" fill="{bg}"/>' + rects)


# Primary icon appearances: file name in AppIcon.appiconset -> builder.
PRIMARY = {
    "AppIcon": default,
    "AppIcon-dark": dark,
    "AppIcon-tinted": tinted,
}

# Alternate icons users pick in 外观 › 应用图标. Keep in sync with
# ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES in project.yml and AppIconChoice in FeatureSettings.
ALTERNATES = {
    "AppIcon-Midnight": dark,
    "AppIcon-Firefly": firefly,
    "AppIcon-Sunset": sunset,
    "AppIcon-Mint": mint,
    "AppIcon-Paper": paper,
    "AppIcon-Mono": mono,
    "AppIcon-Neon": neon,
    "AppIcon-Pixel": pixel,
}

PREVIEW_PX = 240
CONTENTS_INFO = '"info" : { "author" : "xcode", "version" : 1 }'


def png(src, path, px=S):
    """Render opaque RGB: App Store icons must not carry an alpha channel."""
    data = cairosvg.svg2png(bytestring=src.encode(), output_width=px, output_height=px)
    Image.open(io.BytesIO(data)).convert("RGB").save(path)


def write(path, text):
    with open(path, "w") as f:
        f.write(text)


def icon_set(path, files):
    """files: [(filename, appearance or None)]"""
    os.makedirs(path, exist_ok=True)
    images = []
    for name, appearance in files:
        extra = ""
        if appearance:
            extra = f'"appearances" : [ {{ "appearance" : "luminosity", "value" : "{appearance}" }} ], '
        images.append(f'    {{ {extra}"filename" : "{name}", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }}')
    write(os.path.join(path, "Contents.json"), "{\n  \"images\" : [\n" + ",\n".join(images) + f"\n  ],\n  {CONTENTS_INFO}\n}}\n")


def preview_set(path, src):
    os.makedirs(path, exist_ok=True)
    png(src, os.path.join(path, "preview.png"), PREVIEW_PX)
    write(os.path.join(path, "Contents.json"),
          '{\n  "images" : [ { "filename" : "preview.png", "idiom" : "universal" } ],\n'
          f'  {CONTENTS_INFO}\n}}\n')


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.abspath(os.path.join(here, "..", ".."))
    assets = os.path.join(repo, "App", "Assets.xcassets")

    sources = {name: fn() for name, fn in {**PRIMARY, **ALTERNATES}.items()}
    for name, src in sources.items():
        write(os.path.join(here, f"{name}.svg"), src)

    primary = os.path.join(assets, "AppIcon.appiconset")
    icon_set(primary, [("AppIcon.png", None), ("AppIcon-dark.png", "dark"), ("AppIcon-tinted.png", "tinted")])
    for name in PRIMARY:
        png(sources[name], os.path.join(primary, f"{name}.png"))

    for name in ALTERNATES:
        icon_set(os.path.join(assets, f"{name}.appiconset"), [(f"{name}.png", None)])
        png(sources[name], os.path.join(assets, f"{name}.appiconset", f"{name}.png"))

    # Alternate app icons can't be loaded as images at runtime, so the picker uses these copies.
    preview_set(os.path.join(assets, "AppIconPreview.imageset"), sources["AppIcon"])
    for name in ALTERNATES:
        preview_set(os.path.join(assets, name.replace("AppIcon-", "AppIconPreview-") + ".imageset"), sources[name])
    print(f"wrote {len(sources)} icons")


if __name__ == "__main__":
    main()
