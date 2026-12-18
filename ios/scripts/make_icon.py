"""Generates Toast Test's original app icon: a receipt ticket with a check mark on an orange field.
Run: python3 ios/scripts/make_icon.py  (needs Pillow). Output is a flat, opaque 1024x1024 PNG."""
import sys
from PIL import Image, ImageDraw

S = 4  # supersample
N = 1024 * S
ORANGE_TOP, ORANGE_BOTTOM = (0xF5, 0x7C, 0x3A), (0xE0, 0x55, 0x14)
img = Image.new("RGB", (N, N))
d = ImageDraw.Draw(img)
for y in range(N):  # vertical gradient
    t = y / (N - 1)
    d.line([(0, y), (N, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(ORANGE_TOP, ORANGE_BOTTOM)))

def sc(v): return int(v * S)

# Soft shadow of the ticket
shadow = Image.new("L", (N, N), 0)
sd = ImageDraw.Draw(shadow)
L, R, T, B = 262, 762, 150, 860
tooth = 50
def ticket_poly(dx=0, dy=0):
    pts = [(sc(L + dx), sc(T + dy)), (sc(R + dx), sc(T + dy)), (sc(R + dx), sc(B + dy))]
    x = R
    up = True
    while x > L:
        x2 = max(L, x - tooth / 2)
        pts.append((sc(x2 + dx), sc((B - 34 if up else B) + dy)))
        x, up = x2, not up
    pts.append((sc(L + dx), sc(B + dy)))
    return pts
sd.polygon(ticket_poly(0, 18), fill=90)
from PIL import ImageFilter
shadow = shadow.filter(ImageFilter.GaussianBlur(sc(18)))
img.paste((120, 40, 5), (0, 0), shadow)
d = ImageDraw.Draw(img)

# Ticket body with rounded top corners
r = 46
mask = Image.new("L", (N, N), 0)
md = ImageDraw.Draw(mask)
md.polygon(ticket_poly(0, 0), fill=255)
md.rectangle([sc(L), sc(T), sc(R), sc(T + r)], fill=0)  # carve square corners...
md.rounded_rectangle([sc(L), sc(T), sc(R), sc(T + 3 * r)], radius=sc(r), fill=255)  # ...and round them
img.paste((255, 255, 255), (0, 0), mask)
d = ImageDraw.Draw(img)

# Header bar and text lines (charcoal)
ink = (0x23, 0x27, 0x2F)
d.rounded_rectangle([sc(322), sc(222), sc(702), sc(262)], radius=sc(20), fill=ink)
for i, w in enumerate([330, 250, 300]):
    y = 318 + i * 62
    d.rounded_rectangle([sc(322), sc(y), sc(322 + w), sc(y + 26)], radius=sc(13), fill=(0xC9, 0xCD, 0xD4))
d.rounded_rectangle([sc(322), sc(508), sc(702), sc(516)], radius=sc(4), fill=(0xD9, 0xDC, 0xE1))

# Check-mark badge
cx, cy, cr = 512, 650, 112
d.ellipse([sc(cx - cr), sc(cy - cr), sc(cx + cr), sc(cy + cr)], fill=(0x1E, 0x8E, 0x4F))
d.line([(sc(cx - 52), sc(cy + 4)), (sc(cx - 14), sc(cy + 44)), (sc(cx + 58), sc(cy - 40))], fill=(255, 255, 255), width=sc(30), joint="curve")
for (px, py) in [(cx - 52, cy + 4), (cx + 58, cy - 40)]:
    d.ellipse([sc(px - 15), sc(py - 15), sc(px + 15), sc(py + 15)], fill=(255, 255, 255))

out = img.resize((1024, 1024), Image.LANCZOS)
out.save(sys.argv[1] if len(sys.argv) > 1 else "AppIcon-1024.png", optimize=True)
