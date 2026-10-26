"""Generates the tvOS layered app icon + top shelf images into Assets.xcassets."""
import json, os
from PIL import Image

A = 'IPTVPlayer/Assets.xcassets'
BA = os.path.join(A, 'App Icon & Top Shelf Image.brandassets')
INFO = {"info": {"author": "xcode", "version": 1}}


def w(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        json.dump(obj, f, indent=2)


TV_SRC = Image.open('tools/icons/icon-tv.png').convert('RGB')      # wide FzyTV artwork
IPAD_SRC = Image.open('tools/icons/icon-ipad.png').convert('RGB')  # square FzyTV artwork


def cover(src, wd, ht):
    """Scale to fill wd x ht, cropping the overflow equally from both sides."""
    r = max(wd / src.width, ht / src.height)
    im = src.resize((round(src.width * r), round(src.height * r)), Image.LANCZOS)
    x, y = (im.width - wd) // 2, (im.height - ht) // 2
    return im.crop((x, y, x + wd, y + ht))


def back(wd, ht):
    return cover(TV_SRC, wd, ht)


def front(wd, ht):
    # tvOS needs two layers; the artwork is all in the back one.
    return Image.new('RGBA', (wd, ht), (0, 0, 0, 0))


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
        im = back(wd, ht)
        fn = f'shelf@{scale}.png'
        im.convert('RGB').save(os.path.join(d, fn))
        imgs.append({"idiom": "tv", "scale": scale, "filename": fn})
    w(os.path.join(d, 'Contents.json'), {"images": imgs, **INFO})


import sys
if '--preview' in sys.argv:
    os.makedirs('docs', exist_ok=True); back(800, 480).save('docs/icon.png'); print('preview ok'); sys.exit()

w(os.path.join(A, 'Contents.json'), INFO)
stack('App Icon', [("1x", (400, 240)), ("2x", (800, 480))], "tv")
stack('App Icon - App Store', [("1x", (1280, 768))], "tv")
shelf('Top Shelf Image', [("1x", (1920, 720)), ("2x", (3840, 1440))])
shelf('Top Shelf Image Wide', [("1x", (2320, 720)), ("2x", (4640, 1440))])
# iPad app icon (single 1024 image)
ip = os.path.join(A, 'AppIcon.appiconset')
os.makedirs(ip, exist_ok=True)
cover(IPAD_SRC, 1024, 1024).save(os.path.join(ip, 'icon-1024.png'))
w(os.path.join(ip, 'Contents.json'), {"images": [{"filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], **INFO})

w(os.path.join(BA, 'Contents.json'), {"assets": [
    {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
    {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
    {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
    {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
], **INFO})

print('icons ok')
