# Draws the start-screen player icon and the launcher icon.
# Pose: straight-arm underhand stroke at contact (from "Beginning Handball", Fig. 6B).
# Run from the project folder:  python tools/make_icons.py   (add "preview" to also write tools/preview.png)
import sys
from PIL import Image, ImageDraw

BLUE = (40, 150, 255, 255)   # handball blue
WHITE = (255, 255, 255, 255)
S = 4  # supersample


def limb(d, pts, w):
    pts = [(x * S, y * S) for x, y in pts]
    d.line(pts, fill=WHITE, width=w * S, joint="curve")
    for x, y in pts:
        r = w * S / 2
        d.ellipse((x - r, y - r, x + r, y + r), fill=WHITE)


def player(size, line_w=28, arcs=True, floor=True):
    # Knees bent, left foot stepping in, straight right arm swinging through low
    # beside the body, off arm up in front.
    im = Image.new("RGBA", (400 * S, 400 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    if arcs:  # swing path, from behind the body down and through
        cx, cy = 222 * S, 138 * S
        for r, w, a0, a1 in [(165, 10, 70, 150), (195, 7, 78, 135)]:
            d.arc((cx - r * S, cy - r * S, cx + r * S, cy + r * S), a0, a1, fill=BLUE, width=w * S)
    if floor:
        d.line((20 * S, 386 * S, 385 * S, 386 * S), fill=BLUE, width=8 * S)
    limb(d, [(172, 238), (118, 300), (88, 372)], line_w)        # back (right) leg, knee bent
    limb(d, [(172, 238), (258, 288), (300, 372)], line_w)       # front (left) leg stepping in
    limb(d, [(172, 238), (222, 138)], line_w + 12)              # torso, leaning toward the wall
    limb(d, [(222, 138), (268, 172), (300, 140)], line_w - 6)   # off arm bent up in front
    limb(d, [(222, 138), (252, 205), (280, 266)], line_w - 4)   # straight hitting arm, low
    r = 33; d.ellipse(((250 - r) * S, (92 - r) * S, (250 + r) * S, (92 + r) * S), fill=WHITE)    # head
    r = 19; d.ellipse(((284 - r) * S, (274 - r) * S, (284 + r) * S, (274 + r) * S), fill=BLUE)   # glove
    r = 16; d.ellipse(((330 - r) * S, (296 - r) * S, (330 + r) * S, (296 + r) * S), fill=WHITE, outline=BLUE, width=6 * S)  # ball
    return im.resize((size, size), Image.LANCZOS)


player(130).save("resources/drawables/killshot.png")

# launcher: blue ring + player
L = 70
ic = Image.new("RGBA", (L * S, L * S), (0, 0, 0, 0))
d = ImageDraw.Draw(ic)
d.ellipse((0, 0, L * S - 1, L * S - 1), fill=BLUE)
d.ellipse((4 * S, 4 * S, (L - 4) * S, (L - 4) * S), fill=(0, 0, 0, 255))
ic = ic.resize((L, L), Image.LANCZOS)
ic.alpha_composite(player(54, line_w=34, arcs=False, floor=False), (8, 7))
ic.save("resources/drawables/launcher.png")

if "preview" in sys.argv:
    bg = Image.new("RGBA", (560, 400), (0, 0, 0, 255))
    bg.alpha_composite(player(400), (0, 0))
    bg.alpha_composite(ic.resize((140, 140), Image.LANCZOS), (410, 130))
    bg.save("tools/preview.png")
