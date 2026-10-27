"""Rebuilds assets/art/bg-home.png from the original compressed wallpaper (bg-home.jpg, see git history).

Usage: python tool/clean_bg.py <bg-home.jpg> <bg-home.png>

1. Removes the JPEG 8x8 block and colour-blotch artifacts with edge-preserving smoothing (the glow rims stay sharp).
2. Adds a 1-level dither so the smooth dark gradients do not band.
3. Guards against RGB(13,11,12): on some PCs that exact colour is shown as pure black (a system colour key,
   not a Flutter bug). It showed up as black speckles along the dark side of the orange curve.
"""
import sys, cv2, numpy as np
src, out = sys.argv[1], sys.argv[2]
img = cv2.imread(src, cv2.IMREAD_COLOR).astype(np.float32)
ycc = cv2.cvtColor(img/255.0, cv2.COLOR_BGR2YCrCb)*255.0
y, cr, cb = cv2.split(ycc)
# luma: edge-preserving smoothing removes 8x8 block steps, keeps the sharp glow rims
for _ in range(3): y = cv2.bilateralFilter(y, 13, 6.0, 5.0)
# chroma: 4:2:0 blotches, smooth harder
for _ in range(3):
    cr = cv2.bilateralFilter(cr, 25, 5.0, 9.0); cb = cv2.bilateralFilter(cb, 25, 5.0, 9.0)
rgb = cv2.cvtColor(cv2.merge([y, cr, cb])/255.0, cv2.COLOR_YCrCb2BGR)*255.0
# triangular dither so the smooth 8-bit gradient does not band
rng = np.random.default_rng(7)
d = rng.random(rgb.shape, dtype=np.float32) - rng.random(rgb.shape, dtype=np.float32)
res = np.clip(np.rint(rgb + d), 0, 255).astype(np.uint8)
# BGR order. Some PCs (an overlay or driver colour key) show RGB(13,11,12) as pure black.
# In near-black pixels keep blue <= green (that colour has blue > green), so neither the pixels
# nor any linear GPU blend of them can be (13,11,12). Orange already has blue < green.
B, G, R = res[..., 0], res[..., 1], res[..., 2]
dark = (R <= 22) & (G <= 20)
res[..., 0] = np.where(dark, np.minimum(B, G), B)
cv2.imwrite(out, res, [cv2.IMWRITE_PNG_COMPRESSION, 9])

