#!/usr/bin/env python3
import os
import shutil
import subprocess
import tempfile

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets")
ICON_DOC = os.path.join(ASSETS, "AppIcon.icon")
MIN_MACOS = "13.0"

def glove_layer():
    """Cut the glove hand off its stick, mirror it to point up-left and save it as the icon layer."""
    im = Image.open(os.path.join(ASSETS, "hand_glove.png")).convert("RGBA")
    px = im.load()
    # Fill the stick socket under the cuff by blending across each row.
    left, right = 470, 585
    for y in range(674, 702):
        a, b = px[left, y], px[right, y]
        for x in range(left + 1, right):
            t = (x - left) / (right - left)
            px[x, y] = tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(4))
    hand = im.crop((0, 0, im.width, 702)).transpose(Image.FLIP_LEFT_RIGHT)
    hand = hand.rotate(18, resample=Image.BICUBIC, expand=True)
    hand = hand.crop(hand.getchannel("A").point(lambda v: 255 if v > 20 else 0).getbbox())
    os.makedirs(os.path.join(ICON_DOC, "Assets"), exist_ok=True)
    hand.save(os.path.join(ICON_DOC, "Assets", "hand.png"))

def developer_dir():
    return subprocess.run(["xcode-select", "-p"], check=True, capture_output=True, text=True).stdout.strip()

def compile_car(tmp):
    out = os.path.join(tmp, "car")
    os.makedirs(out)
    subprocess.run([
        "xcrun", "actool", ICON_DOC, "--compile", out,
        "--output-partial-info-plist", os.path.join(out, "partial.plist"),
        "--app-icon", "AppIcon", "--include-all-app-icons",
        "--enable-on-demand-resources", "NO", "--development-region", "en",
        "--target-device", "mac", "--platform", "macosx",
        "--minimum-deployment-target", MIN_MACOS,
    ], check=True, stdout=subprocess.DEVNULL)
    shutil.copy(os.path.join(out, "Assets.car"), os.path.join(ASSETS, "Assets.car"))

def app_icon(tmp):
    ictool = os.path.join(developer_dir(), "..", "Applications", "Icon Composer.app", "Contents", "Executables", "ictool")
    shape = os.path.join(tmp, "shape.png")
    subprocess.run([
        ictool, ICON_DOC, "--export-image", "--output-file", shape, "--platform", "macOS",
        "--rendition", "Default", "--width", "824", "--height", "824", "--scale", "1",
    ], check=True, stdout=subprocess.DEVNULL)
    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    canvas.alpha_composite(Image.open(shape).convert("RGBA"), (100, 100))
    return canvas

def build_icns(icon, tmp):
    iconset = os.path.join(tmp, "AppIcon.iconset")
    os.makedirs(iconset)
    for base in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = base * scale
            name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
            icon.resize((px, px), Image.LANCZOS).save(os.path.join(iconset, name))
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(ASSETS, "AppIcon.icns")], check=True)

def main():
    tmp = tempfile.mkdtemp()
    try:
        glove_layer()
        compile_car(tmp)
        icon = app_icon(tmp)
        build_icns(icon, tmp)
    finally:
        shutil.rmtree(tmp)
    print("wrote assets/Assets.car, assets/AppIcon.icns")

if __name__ == "__main__":
    main()
