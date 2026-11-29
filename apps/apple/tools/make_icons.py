#!/usr/bin/env python3
"""Lager app-ikonene og Top Shelf-bildene for Apple-appene fra Skjold-merket.

    python3 apps/apple/tools/make_icons.py        (krever Pillow og numpy)

Skriver:
  Resources/Assets.xcassets/AppIcon.appiconset/*.png          iOS 1024 + macOS 16–1024
  Resources/TVAssets.xcassets/App Icon & Top Shelf Image.brandassets/…
      App Icon.imagestack               400×240 @1x/@2x  (Front: merket, Back: mørk bakgrunn med glød)
      App Icon - App Store.imagestack   1280×768 @1x
      Top Shelf Image.imageset          1920×720 @1x/@2x (merket + «SKJOLD MEDIA»)
      Top Shelf Image Wide.imageset     2320×720 @1x/@2x

Merket tegnes med nøyaktig geometri fra brand/logo/skjold-merke-*.svg (fem stolper, midterste gull), og ordmerket
følger proporsjonene i brand/logo/skjold-lab-logo-mork-bakgrunn.svg (SKJOLD i Sora SemiBold, produktnavnet i Sora
Light khaki). Merket strekkes, roteres og fargelegges aldri annerledes. Skriptet sjekker resultatet til slutt.
"""
import json
import shutil
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter, ImageFont, ImageDraw

ROOT = Path(__file__).resolve().parents[3]
RES = ROOT / "apps/apple/Resources"
FONTS = ROOT / "brand/fonts/ttf"
APPICON = RES / "Assets.xcassets/AppIcon.appiconset"
TV = RES / "TVAssets.xcassets"
BRAND = TV / "App Icon & Top Shelf Image.brandassets"
INFO = {"author": "xcode", "version": 1}

# Farger (brand/README.md) og glød (OnboardingBackground: indigo til venstre, Skjold-gul/varm til høyre).
BG = (0x0B, 0x0B, 0x0C)
LIGHT = (0xF2, 0xF2, 0xEE)
GOLD = (0xD9, 0xA4, 0x41)
KHAKI = (0xD8, 0xCF, 0xB4)
INDIGO = (28, 51, 158)
WARM = (219, 122, 13)

# Merket, viewBox-enheter fra skjold-merke-mork-bakgrunn.svg: (x, høyde, gull?)
BARS = [(0.00, 58.82, False), (36.76, 88.24, False), (73.53, 117.65, True), (110.29, 88.24, False), (147.06, 58.82, False)]
BAR_W, MARK_W, MARK_H = 22.06, 169.12, 117.65

# Ordmerke-proporsjoner målt i skjold-lab-logo-mork-bakgrunn.svg, i merkehøyder (H = 117.65).
CAP = 73.0 / MARK_H            # versalhøyde
GAP_MARK = 65.9 / MARK_H       # merkets høyrekant → første bokstav
WORD1_W = 520.1 / MARK_H       # blekkbredde «SKJOLD»
GAP_WORD = 85.6 / MARK_H       # «SKJOLD» → produktnavn
BASELINE = (115.0 - 21.18) / MARK_H  # grunnlinje målt fra merkets topp


# ── Tegning ──────────────────────────────────────────────────────────────────────────────────────

def background(w, h, *, r_indigo, r_warm, a_indigo, a_warm, seed):
    """#0B0B0C med myk indigo-glød øverst til venstre og varm glød øverst til høyre, dempet mot bunnen."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32) + 0.5
    img = np.empty((h, w, 3), np.float32)
    img[:] = BG

    def glow(cx, cy, r, color, alpha):
        t = np.clip(1.0 - np.hypot(xx - cx, yy - cy) / r, 0.0, 1.0)
        a = (alpha * t * t * (3 - 2 * t))[..., None]
        img[:] = img * (1 - a) + np.asarray(color, np.float32) * a

    glow(-0.05 * w, 0.08 * h, r_indigo, INDIGO, a_indigo)
    glow(1.05 * w, 0.0, r_warm, WARM, a_warm)
    f = np.clip((yy / h - 0.30) / 0.65, 0.0, 1.0)
    f = (f * f * (3 - 2 * f) * 0.8)[..., None]
    img = img * (1 - f) + np.asarray(BG, np.float32) * f
    # Triangulær dithering mot synlige bånd i mørke gradienter på store TV-er.
    rng = np.random.default_rng(seed)
    img += rng.random((h, w, 1), np.float32) + rng.random((h, w, 1), np.float32) - 1.0
    return np.clip(np.rint(img), 0, 255)


def mark_layers(w, h, left, top, height):
    """Dekningsmasker (0–1) for de lyse stolpene og den gule, eksakt kapselgeometri med kantutjevning."""
    s = height / MARK_H
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32) + 0.5
    light = np.zeros((h, w), np.float32)
    gold = np.zeros((h, w), np.float32)
    r = BAR_W * s / 2
    for x, bh, is_gold in BARS:
        cx = left + (x + BAR_W / 2) * s
        ya, yb = top + r, top + bh * s - r
        d = np.hypot(xx - cx, yy - np.clip(yy, ya, yb)) - r
        cov = np.clip(0.5 - d, 0.0, 1.0)
        target = gold if is_gold else light
        np.maximum(target, cov, out=target)
    return [(light, LIGHT), (gold, GOLD)]


def text_mask(w, h, text, font_path, size, x_ink, baseline, tracking, ss=4):
    """Tekst med sporing, blekk-venstrekant på x_ink. Rendres 4× og skaleres ned (arealsnitt)."""
    font = ImageFont.truetype(str(font_path), round(size * ss))
    pens, pen = [], 0.0
    for ch in text:
        pens.append(pen)
        pen += font.getlength(ch) + tracking * ss
    ink_left = font.getbbox(text[0], anchor="ls")[0]
    canvas = Image.new("L", (w * ss, h * ss), 0)
    draw = ImageDraw.Draw(canvas)
    ox = x_ink * ss - ink_left
    for ch, p in zip(text, pens):
        draw.text((ox + p, baseline * ss), ch, font=font, fill=255, anchor="ls")
    return np.asarray(canvas.resize((w, h), Image.Resampling.BOX), np.float32) / 255.0


def text_metrics(font_path, size, text, tracking):
    font = ImageFont.truetype(str(font_path), 1000)
    k = size / 1000
    pen, left, right = 0.0, None, None
    for i, ch in enumerate(text):
        x0, _, x1, _ = font.getbbox(ch, anchor="ls")
        if i == 0:
            left = pen + x0 * 1
        right = pen + x1
        pen += font.getlength(ch) + tracking / k
    return left * k, right * k  # blekk-venstre/-høyre relativt til penn-start


def cap_ratio(font_path):
    font = ImageFont.truetype(str(font_path), 1000)
    return -font.getbbox("H", anchor="ls")[1] / 1000


def lockup_layers(w, h, height, product="MEDIA"):
    """Merket + «SKJOLD MEDIA», sentrert på flaten, med Skjold Lab-loggens proporsjoner."""
    semi, light = FONTS / "sora_semibold.ttf", FONTS / "sora_light.ttf"
    size = CAP * height / cap_ratio(semi)
    size_l = CAP * height / cap_ratio(light)
    l0, r0 = text_metrics(semi, size, "SKJOLD", 0.0)
    tracking = (WORD1_W * height - (r0 - l0)) / 5
    l1, r1 = text_metrics(light, size_l, product, tracking)
    mark_w = MARK_W * height / MARK_H
    total = mark_w + GAP_MARK * height + WORD1_W * height + GAP_WORD * height + (r1 - l1)
    left = (w - total) / 2
    top = (h - height) / 2
    base = top + BASELINE * height
    x1 = left + mark_w + GAP_MARK * height
    x2 = x1 + WORD1_W * height + GAP_WORD * height
    layers = mark_layers(w, h, left, top, height)
    layers.append((text_mask(w, h, "SKJOLD", semi, size, x1, base, tracking), LIGHT))
    layers.append((text_mask(w, h, product, light, size_l, x2, base, tracking), KHAKI))
    return layers


def centered_mark(w, h, height):
    mark_w = MARK_W * height / MARK_H
    return mark_layers(w, h, (w - mark_w) / 2, (h - height) / 2, height)


def over_opaque(rgb, layers):
    for m, color in layers:
        a = m[..., None]
        rgb = rgb * (1 - a) + np.asarray(color, np.float32) * a
    return Image.fromarray(np.clip(np.rint(rgb), 0, 255).astype(np.uint8), "RGB")


def over_transparent(w, h, layers):
    prem = np.zeros((h, w, 3), np.float32)
    alpha = np.zeros((h, w), np.float32)
    for m, color in layers:
        prem = prem * (1 - m[..., None]) + np.asarray(color, np.float32) * m[..., None]
        alpha = alpha * (1 - m) + m
    rgb = np.where(alpha[..., None] > 0, prem / np.maximum(alpha[..., None], 1e-6), 0)
    rgba = np.dstack([rgb, alpha * 255])
    return Image.fromarray(np.clip(np.rint(rgba), 0, 255).astype(np.uint8), "RGBA")


def icon_bg(w, h, seed):
    m = min(w, h)
    return background(w, h, r_indigo=1.25 * m, r_warm=1.05 * m, a_indigo=0.40, a_warm=0.24, seed=seed)


def shelf_bg(w, h, seed):
    return background(w, h, r_indigo=1.45 * h, r_warm=1.25 * h, a_indigo=0.36, a_warm=0.20, seed=seed)


# ── tvOS ─────────────────────────────────────────────────────────────────────────────────────────

MARK_IN_TV_ICON = 0.40   # merkehøyde / ikonhøyde
LOCKUP_IN_SHELF = 0.15   # merkehøyde / Top Shelf-høyde


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")


def image_stack(name, w, h, scales):
    stack = BRAND / f"{name}.imagestack"
    layers = {
        "Front": lambda sw, sh: over_transparent(sw, sh, centered_mark(sw, sh, MARK_IN_TV_ICON * sh)),
        "Back": lambda sw, sh: over_opaque(icon_bg(sw, sh, seed=sw), []),
    }
    for layer, make in layers.items():
        content = stack / f"{layer}.imagestacklayer/Content.imageset"
        content.mkdir(parents=True, exist_ok=True)
        images = []
        for scale in scales:
            filename = f"{layer.lower()}{'' if scale == 1 else f'@{scale}x'}.png"
            make(w * scale, h * scale).save(content / filename, optimize=True)
            images.append({"filename": filename, "idiom": "tv", "scale": f"{scale}x"})
        write_json(content / "Contents.json", {"images": images, "info": INFO})
        write_json(stack / f"{layer}.imagestacklayer/Contents.json", {"info": INFO})
    # Lagene listes forfra og bakover.
    write_json(stack / "Contents.json", {"info": INFO, "layers": [{"filename": f"{n}.imagestacklayer"} for n in layers]})


def top_shelf(name, w, h, slug):
    path = BRAND / f"{name}.imageset"
    path.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in (1, 2):
        sw, sh = w * scale, h * scale
        filename = f"{slug}{'' if scale == 1 else '@2x'}.png"
        over_opaque(shelf_bg(sw, sh, seed=sw + 1), lockup_layers(sw, sh, LOCKUP_IN_SHELF * sh)).save(path / filename, optimize=True)
        images.append({"filename": filename, "idiom": "tv", "scale": f"{scale}x"})
    images += [{"idiom": "tv-marketing", "scale": "1x"}, {"idiom": "tv-marketing", "scale": "2x"}]
    write_json(path / "Contents.json", {"images": images, "info": INFO})


def make_tv():
    if TV.exists():
        shutil.rmtree(TV)
    write_json(TV / "Contents.json", {"info": INFO})
    image_stack("App Icon", 400, 240, (1, 2))
    image_stack("App Icon - App Store", 1280, 768, (1,))
    top_shelf("Top Shelf Image", 1920, 720, "top-shelf")
    top_shelf("Top Shelf Image Wide", 2320, 720, "top-shelf-wide")
    write_json(BRAND / "Contents.json", {"assets": [
        {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
        {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
    ], "info": INFO})


# ── iOS og macOS ─────────────────────────────────────────────────────────────────────────────────

MARK_W_IN_ICON = 0.50  # merkebredde / ikonbredde (iOS) eller / ikonflate (macOS)


def make_ios_mac():
    s = 1024
    height = MARK_W_IN_ICON * s * MARK_H / MARK_W
    over_opaque(icon_bg(s, s, seed=1024), centered_mark(s, s, height)).save(APPICON / "icon-ios-1024.png", optimize=True)

    # macOS: avrundet flate 824×824 midt i 1024-lerretet med myk skygge (Apples ikonmal), gjennomsiktig rundt.
    inner, off, radius = 824, 100, 185.4
    tile = np.asarray(over_opaque(icon_bg(inner, inner, seed=824),
                                  centered_mark(inner, inner, MARK_W_IN_ICON * inner * MARK_H / MARK_W)), np.float32)
    yy, xx = np.mgrid[0:s, 0:s].astype(np.float32) + 0.5
    qx = np.abs(xx - s / 2) - (inner / 2 - radius)
    qy = np.abs(yy - s / 2) - (inner / 2 - radius)
    sdf = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - radius
    shape = np.clip(0.5 - sdf, 0.0, 1.0)
    shadow = Image.fromarray((shape * 255).astype(np.uint8), "L").filter(ImageFilter.GaussianBlur(14))
    shadow = np.roll(np.asarray(shadow, np.float32) / 255 * 0.35, 10, axis=0)
    rgb = np.zeros((s, s, 3), np.float32)
    rgb[off:off + inner, off:off + inner] = tile
    alpha = shape + shadow * (1 - shape)
    prem = rgb * shape[..., None]  # skyggen er svart
    out = np.where(alpha[..., None] > 0, prem / np.maximum(alpha[..., None], 1e-6), 0)
    master = Image.fromarray(np.clip(np.rint(np.dstack([out, alpha * 255])), 0, 255).astype(np.uint8), "RGBA")
    master.save(APPICON / "icon-mac-1024.png", optimize=True)
    for size in (512, 256, 128, 64, 32, 16):
        small = master.convert("RGBa").resize((size, size), Image.Resampling.LANCZOS).convert("RGBA")
        small.save(APPICON / f"icon-mac-{size}.png", optimize=True)


# ── Kontroll ─────────────────────────────────────────────────────────────────────────────────────

def verify():
    """Sjekker at alle Contents.json er gyldige, at filene finnes, har riktige mål og riktig alfa."""
    problems = []
    brand = json.loads((BRAND / "Contents.json").read_text())
    for asset in brand["assets"]:
        w, h = map(int, asset["size"].split("x"))
        folder = BRAND / asset["filename"]
        if folder.suffix == ".imagestack":
            layers = json.loads((folder / "Contents.json").read_text())["layers"]
            if not 2 <= len(layers) <= 5:
                problems.append(f"{folder.name}: {len(layers)} lag")
            for i, layer in enumerate(layers):
                content = folder / layer["filename"] / "Content.imageset"
                json.loads((folder / layer["filename"] / "Contents.json").read_text())
                for img in json.loads((content / "Contents.json").read_text())["images"]:
                    scale = int(img["scale"][0])
                    im = Image.open(content / img["filename"])
                    if im.size != (w * scale, h * scale):
                        problems.append(f"{content / img['filename']}: {im.size} ≠ {(w * scale, h * scale)}")
                    if i == len(layers) - 1 and im.mode != "RGB":
                        problems.append(f"{content / img['filename']}: bakerste lag må være uten alfa ({im.mode})")
        else:
            for img in json.loads((folder / "Contents.json").read_text())["images"]:
                if "filename" not in img:
                    continue
                scale = int(img["scale"][0])
                im = Image.open(folder / img["filename"])
                if im.size != (w * scale, h * scale) or im.mode != "RGB":
                    problems.append(f"{folder / img['filename']}: {im.size} {im.mode}")
    for img in json.loads((APPICON / "Contents.json").read_text())["images"]:
        im = Image.open(APPICON / img["filename"])
        px = int(float(img["size"].split("x")[0]) * int(img.get("scale", "1x")[0]))
        if im.size != (px, px):
            problems.append(f"{img['filename']}: {im.size} ≠ {px}")
        if img["idiom"] == "universal" and im.mode != "RGB":
            problems.append(f"{img['filename']}: iOS-ikonet må være uten alfa")
    referenced = set()
    for cj in RES.rglob("Contents.json"):
        data = json.loads(cj.read_text())
        for key in ("images", "assets", "layers"):
            referenced |= {cj.parent / e["filename"] for e in data.get(key, []) if "filename" in e}
    for f in RES.rglob("*.png"):
        if f not in referenced:
            problems.append(f"ikke referert: {f}")
    if problems:
        raise SystemExit("Feil:\n  " + "\n  ".join(problems))
    print("OK – alle ikoner og Contents.json er gyldige.")


if __name__ == "__main__":
    make_tv()
    make_ios_mac()
    verify()
