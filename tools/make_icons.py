"""Generates the tvOS layered app icon + top shelf images into Assets.xcassets."""
import json, os
from PIL import Image, ImageDraw, ImageFilter

A = 'IPTVPlayer/Assets.xcassets'
BA = os.path.join(A, 'App Icon & Top Shelf Image.brandassets')
INFO = {"info": {"author": "xcode", "version": 1}}


def w(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        json.dump(obj, f, indent=2)


def back(wd, ht):
    im = Image.new('RGB', (wd, ht))
    d = ImageDraw.Draw(im)
    for y in range(ht):
        t = y / ht
        d.line([(0, y), (wd, y)], fill=(int(24 - 14 * t), int(20 - 13 * t), int(38 - 26 * t)))
    glow = Image.new('RGBA', (wd, ht), (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    r = int(ht * 0.55)
    g.ellipse([wd // 2 - r, ht // 2 - r, wd // 2 + r, ht // 2 + r], fill=(255, 120, 40, 120))
    glow = glow.filter(ImageFilter.GaussianBlur(ht * 0.18))
    im.paste(glow, (0, 0), glow)
    return im


def front(wd, ht):
    im = Image.new('RGBA', (wd, ht), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    s = ht / 240
    tw, th = 200 * s, 128 * s
    x0, y0 = (wd - tw) / 2, (ht - th) / 2 - 8 * s
    d.rounded_rectangle([x0, y0, x0 + tw, y0 + th], radius=22 * s, outline=(255, 255, 255, 255), width=int(9 * s))
    # stand
    d.rounded_rectangle([wd / 2 - 34 * s, y0 + th + 10 * s, wd / 2 + 34 * s, y0 + th + 18 * s], radius=4 * s, fill=(255, 255, 255, 230))
    # play triangle
    cx, cy, r = wd / 2 + 4 * s, y0 + th / 2, 34 * s
    d.polygon([(cx - r * 0.75, cy - r), (cx - r * 0.75, cy + r), (cx + r, cy)], fill=(255, 140, 56, 255))
    return im


def layer_set(stack_dir, name, sizes, idiom, maker):
    lay = os.path.join(stack_dir, name + '.imagestacklayer')
    iset = os.path.join(lay, 'Content.imageset')
    imgs = []
    for scale, (wd, ht) in sizes:
        fn = f'{name.lower()}@{scale}.png'
        os.makedirs(iset, exist_ok=True)
        maker(wd, ht).save(os.path.join(iset, fn))
        imgs.append({"idiom": idiom, "scale": scale, "filename": fn})
    w(os.path.join(iset, 'Contents.json'), {"images": imgs, **INFO})
    w(os.path.join(lay, 'Contents.json'), INFO)


def stack(name, sizes, idiom):
    d = os.path.join(BA, name + '.imagestack')
    layer_set(d, 'Front', sizes, idiom, front)
    layer_set(d, 'Back', sizes, idiom, back)
    w(os.path.join(d, 'Contents.json'), {"layers": [{"filename": "Front.imagestacklayer"}, {"filename": "Back.imagestacklayer"}], **INFO})


def shelf(name, sizes):
    d = os.path.join(BA, name + '.imageset')
    os.makedirs(d, exist_ok=True)
    imgs = []
    for scale, (wd, ht) in sizes:
        im = back(wd, ht).convert('RGBA')
        f = front(int(ht * 400 / 240), ht)
        im.paste(f, ((wd - f.width) // 2, 0), f)
        fn = f'shelf@{scale}.png'
        im.convert('RGB').save(os.path.join(d, fn))
        imgs.append({"idiom": "tv", "scale": scale, "filename": fn})
    w(os.path.join(d, 'Contents.json'), {"images": imgs, **INFO})


import sys
if '--preview' in sys.argv:
    p = back(800, 480).convert('RGBA'); f = front(800, 480); p.paste(f, (0, 0), f)
    os.makedirs('docs', exist_ok=True); p.convert('RGB').save('docs/icon.png'); print('preview ok'); sys.exit()

w(os.path.join(A, 'Contents.json'), INFO)
stack('App Icon', [("1x", (400, 240)), ("2x", (800, 480))], "tv")
stack('App Icon - App Store', [("1x", (1280, 768))], "tv")
shelf('Top Shelf Image', [("1x", (1920, 720)), ("2x", (3840, 1440))])
shelf('Top Shelf Image Wide', [("1x", (2320, 720)), ("2x", (4640, 1440))])
# iPad app icon (single 1024 image)
ip = os.path.join(A, 'AppIcon.appiconset')
os.makedirs(ip, exist_ok=True)
sq = back(1024, 1024).convert('RGBA'); fr = front(1024, 1024); sq.paste(fr, (0, 0), fr)
sq.convert('RGB').save(os.path.join(ip, 'icon-1024.png'))
w(os.path.join(ip, 'Contents.json'), {"images": [{"filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], **INFO})

w(os.path.join(BA, 'Contents.json'), {"assets": [
    {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
    {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
    {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
    {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
], **INFO})

print('icons ok')
