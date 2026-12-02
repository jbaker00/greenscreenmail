# Draws the app icon from an original 5x7 dot-matrix font (no font files used).
import sys
from PIL import Image, ImageDraw, ImageFilter
out = sys.argv[1]
G = {
 'M': ["10001","11011","10101","10101","10001","10001","10001"],
 'A': ["01110","10001","10001","11111","10001","10001","10001"],
 'I': ["11111","00100","00100","00100","00100","00100","11111"],
 'L': ["10000","10000","10000","10000","10000","10000","11111"],
 '=': ["00000","00000","11111","00000","11111","00000","00000"],
 '>': ["10000","01000","00100","00010","00100","01000","10000"],
}
S = 1024
img = Image.new("RGB", (S, S), (0, 0, 0))
d = ImageDraw.Draw(img)
cyan, green = (48, 220, 255), (80, 255, 140)
d.rectangle([0, 0, S, 150], fill=cyan)
def text(s, x, y, px, col, gap=1):
    for ch in s:
        g = G[ch]
        for r, row in enumerate(g):
            for c, bit in enumerate(row):
                if bit == "1":
                    d.rectangle([x + c*px + 2, y + r*px + 2, x + (c+1)*px - 2, y + (r+1)*px - 2], fill=col)
        x += (5 + gap) * px
    return x
px = 28
x = text("MAIL", 104, 400, px, green)
d.rectangle([x + 4, 400, x + 4 + 5*px, 400 + 7*px], fill=green)          # block cursor
text("===>", 104, 700, 20, cyan)
glow = img.filter(ImageFilter.GaussianBlur(10))
img = Image.blend(glow, img, 0.75)
img.save(out + "/icon-1024.png")
for n in (16, 32, 64, 128, 256, 512):
    img.resize((n, n), Image.LANCZOS).save(f"{out}/icon-{n}.png")
