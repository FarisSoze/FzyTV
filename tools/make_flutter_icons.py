"""Generate Android and Tizen launcher assets from the official Apple artwork.

Run from the repository root: python tools/make_flutter_icons.py
Requires Pillow, as does tools/make_icons.py.
"""

from pathlib import Path
from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "desktop/android/app/src/main/res"
SQUARE = Image.open(ROOT / "tools/icons/icon-ipad.png").convert("RGBA")
WIDE = Image.open(ROOT / "tools/icons/icon-tv.png").convert("RGB")


def cover(image, width, height):
    scale = max(width / image.width, height / image.height)
    image = image.resize((round(image.width * scale), round(image.height * scale)), Image.Resampling.LANCZOS)
    left = (image.width - width) // 2
    top = (image.height - height) // 2
    return image.crop((left, top, left + width, top + height))


for density, scale in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
    folder = RES / f"mipmap-{density}"
    folder.mkdir(parents=True, exist_ok=True)
    size = round(48 * scale)
    icon = SQUARE.resize((size, size), Image.Resampling.LANCZOS)
    icon.save(folder / "ic_launcher.png")
    mask = Image.new("L", (size, size))
    ImageDraw.Draw(mask).ellipse((0, 0, size - 1, size - 1), fill=255)
    rounded = icon.copy()
    rounded.putalpha(mask)
    rounded.save(folder / "ic_launcher_round.png")
    adaptive_size = round(108 * scale)
    SQUARE.resize((adaptive_size, adaptive_size), Image.Resampling.LANCZOS).save(folder / "ic_launcher_foreground.png")

for version in ("mipmap-anydpi-v26",):
    folder = RES / version
    folder.mkdir(parents=True, exist_ok=True)
    xml = ('<?xml version="1.0" encoding="utf-8"?>\n'
           '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
           '    <background android:drawable="@color/ic_launcher_background"/>\n'
           '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
           '</adaptive-icon>\n')
    (folder / "ic_launcher.xml").write_text(xml, encoding="utf-8")
    (folder / "ic_launcher_round.xml").write_text(xml, encoding="utf-8")

(RES / "values/ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<resources><color name="ic_launcher_background">#100704</color></resources>\n',
    encoding="utf-8",
)
cover(WIDE, 320, 180).save(RES / "drawable-xhdpi/tv_banner.png")
SQUARE.resize((512, 512), Image.Resampling.LANCZOS).save(
    ROOT / "desktop/tizen/shared/res/ic_launcher.png"
)
print("Android and Tizen icons generated")
