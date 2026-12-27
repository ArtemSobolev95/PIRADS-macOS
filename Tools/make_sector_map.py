#!/usr/bin/env python3
"""Finds the 41 sectors in Figure 16 of the PI-RADS v2.1 document and writes, for every point of the figure,
which sector it is in (Sources/PRMapData.h). The figure itself is not copied: the plugin draws it from the document.

    pdftoppm -r 288 -f 75 -l 75 -png Sources/References/PIRADS-v2-1.pdf /tmp/page
    python3 Tools/make_sector_map.py /tmp/page-75.png Sources/PRMapData.h
"""
import sys
import numpy as np
from PIL import Image
from scipy import ndimage as nd

im = np.array(Image.open(sys.argv[1]).convert("RGB")).astype(int)
H, W = im.shape[:2]
dark = im.max(2) < 110
# the figure's frame: the outermost long dark lines below the page header
body = dark.copy(); body[: int(H * .125)] = False; body[int(H * .9):] = False
rows = np.where(body.sum(1) > W * .6)[0]; cols = np.where(body.sum(0) > H * .5)[0]
y0, y1, x0, x1 = rows.min(), rows.max() + 1, cols.min(), cols.max() + 1
print("frame, points:", x0 / 4, y0 / 4, x1 / 4, y1 / 4)
out = np.full((H, W), 255, np.uint8)
K = W / 850                                                    # the coordinates below were read on a page 850 wide
AX, AY, BY = int(495 * K), int(220 * K), int(500 * K)          # origins of the two enlarged views they refer to

def slot(level, part, side): return (level * 7 + part) * 2 + side
def line(p, q):                                                # x -> y of the line through two points
    return lambda x: p[1] + (x - p[0]) * (q[1] - p[1]) / (q[0] - p[0])
def xline(p, q): return lambda y: p[0] + (y - p[1]) * (q[0] - p[0]) / (q[1] - p[1])

def inside(box):
    """Pixels enclosed by the black outlines in a box."""
    a, b, c, d = box
    sub = im[b:d, a:c].max(2) < 175
    sub = nd.binary_closing(np.pad(sub, 12), iterations=8)[12:-12, 12:-12]      # small gaps in the outline
    lab, n = nd.label(~sub)
    edge = set(np.unique(np.r_[lab[0], lab[-1], lab[:, 0], lab[:, -1]]))
    return ~np.isin(lab, list(edge))

def biggest(m, count):
    lab, n = nd.label(m)
    s = nd.sum(m, lab, range(1, n + 1)); keep = np.argsort(s)[::-1][:count] + 1
    return [lab == k for k in keep]

# seminal vesicles and sphincter/urethra: everything within the outline
box = (AX + 10, AY + 20, AX + 725, AY + 238)
v = [nd.binary_fill_holes(m) for m in biggest(inside(box), 2)]
v.sort(key=lambda m: np.nonzero(m)[1].mean())
for s, m in zip((42, 43), v): out[box[1]:box[3], box[0]:box[2]][m] = s
box = (AX + 325, BY + 1040, AX + 420, BY + 1120)
out[box[1]:box[3], box[0]:box[2]][nd.binary_fill_holes(biggest(inside(box), 1)[0])] = 44

levels = [
    dict(box=(AX + 40, AY + 285, AX + 710, AY + 748), o=AY, mid=369, tz=545,
         al=line((185, 545), (55, 577)), ar=line((572, 545), (695, 577)), pl=xline((185, 545), (250, 735)), pr=xline((572, 545), (505, 735)), xl=185, xr=572),
    dict(box=(AX + 70, BY + 55, AX + 665, BY + 505), o=BY, mid=369, tz=294,
         al=lambda x: 294 + 0 * x, ar=lambda x: 294 + 0 * x, pl=xline((172, 294), (240, 485)), pr=xline((568, 294), (505, 480)), xl=172, xr=568),
    dict(box=(AX + 140, BY + 605, AX + 600, BY + 972), o=BY, mid=370, tz=750,
         al=line((275, 750), (158, 780)), ar=line((475, 750), (578, 782)), pl=xline((210, 765), (277, 955)), pr=xline((527, 768), (463, 955)), xl=275, xr=475),
]
COL = {"pz": (243, 216, 224), "tz": (250, 224, 68), "as": (196, 226, 232), "cz": (204, 222, 190), "us": (205, 192, 150), "white": (254, 254, 254)}
names = list(COL)
for L, d in enumerate(levels):
    a, b, c, e = d["box"]
    # the gland: everything coloured or black in the box, without the thin leader lines
    q = im[b:e, a:c]
    m = biggest(nd.binary_opening((q.max(2) - q.min(2) > 9) | (q.max(2) < 175), iterations=4), 1)[0]
    m = nd.binary_fill_holes(nd.binary_closing(np.pad(m, 12), iterations=8)[12:-12, 12:-12])
    px = im[b:e, a:c]
    dist = np.stack([np.abs(px - np.array(COL[n])).sum(2) for n in names])
    z = dist.argmin(0); sure = dist.min(0) < 40
    keep = np.zeros_like(sure)
    for k in range(len(names)):                               # drop specks and the pale rims between zones
        t = nd.binary_opening(sure & (z == k), iterations=3)
        keep |= t
    idx = nd.distance_transform_edt(~keep, return_distances=False, return_indices=True)
    z = z[tuple(idx)]
    yy, xx = np.mgrid[b:e, a:c]; x = xx - AX; y = yy - d["o"]
    left = x >= d["mid"]                                      # the patient's left is on the right of the figure
    s = np.full(z.shape, 255, np.uint8)
    def put(mask, part):
        for side in (0, 1): s[mask & (left == bool(side)) & m] = slot(L, part, side)
    put(z == names.index("as"), 5)
    if L == 0: put(z == names.index("cz"), 6)
    put((z == names.index("tz")) & (y < d["tz"]), 3); put((z == names.index("tz")) & (y >= d["tz"]), 4)
    ant = np.where(x < d["xl"], y < d["al"](x), np.where(x > d["xr"], y < d["ar"](x), y < d["tz"]))
    lateral = (x < d["pl"](y)) | (x > d["pr"](y))
    pz = z == names.index("pz")
    put(pz & ant, 0); put(pz & ~ant & lateral, 1); put(pz & ~ant & ~lateral, 2)
    o = out[b:e, a:c]; o[m] = s[m]

for k in range(45):                                            # one piece per sector: no specks
    m = out == k
    if m.any(): out[m & ~biggest(m, 1)[0]] = 255
fig = out[y0:y1, x0:x1][::2, ::2]
h, w = fig.shape
np.save("/tmp/fig.npy", fig); Image.fromarray(im[y0:y1, x0:x1].astype(np.uint8)).save("/tmp/figure.png")
for k in range(45):
    if k < 42 and (k // 2) % 7 == 6 and k // 14: continue
    n = (fig == k).sum(); assert n > 60, (k, n)
data = []
for r in fig:
    cut = np.flatnonzero(np.diff(r.astype(int))) + 1
    for p, q in zip(np.r_[0, cut], np.r_[cut, w]): data += [int(r[p]), int(q - p)]
with open(sys.argv[2], "w") as f:
    f.write("// Made by Tools/make_sector_map.py: the sector at every point of Figure 16 (PI-RADS v2.1, page 75 of the file),\n"
            "// row by row as pairs of slot (255 = none) and run length.\n")
    f.write(f"#define PR_MAP_W {w}\n#define PR_MAP_H {h}\n")
    f.write("// The figure's frame on the page, in points from the top left corner.\n")
    f.write(f"#define PR_MAP_LEFT {x0 / 4}\n#define PR_MAP_TOP {y0 / 4}\n#define PR_MAP_WIDTH {(x1 - x0) / 4}\n#define PR_MAP_HEIGHT {(y1 - y0) / 4}\n")
    f.write("#ifdef PR_MAP_DATA\nstatic const unsigned short kMapRuns[] = {\n")
    for i in range(0, len(data), 40): f.write(",".join(map(str, data[i:i + 40])) + ",\n")
    f.write("};\n#endif\n")
print(w, h, len(data) // 2, "runs")
np.save("/tmp/fig.npy", fig); Image.fromarray(im[y0:y1, x0:x1].astype(np.uint8)).save("/tmp/figure.png")
