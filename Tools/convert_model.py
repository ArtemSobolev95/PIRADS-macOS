#!/usr/bin/env python3
"""Converts the weights of MONAI's prostate_mri_anatomy bundle (Apache 2.0) into the compact file
the plugin reads: batch normalisation folded into the convolutions, weights stored as 8-bit
integers with one scale per output channel.

    python3 convert_model.py model.pt prostate_zones.prnet
"""
import struct, sys
import numpy as np, torch

sd = torch.load(sys.argv[1], map_location="cpu", weights_only=True)
sd = sd.get("model", sd)
g = lambda k: sd[k].float().numpy()
out = open(sys.argv[2], "wb")
out.write(b"PRNET001")

def tensor(prefix, kind, bn=None, act=None):
    w, b = g(prefix + ".weight").astype("f8"), g(prefix + ".bias").astype("f8")
    if kind == 1:                      # transposed convolution: (in, out, ...) -> (out, in, ...)
        w = w.transpose(1, 0, 2, 3, 4)
    if bn:
        s = g(bn + ".weight") / np.sqrt(g(bn + ".running_var").astype("f8") + 1e-5)
        b = (b - g(bn + ".running_mean")) * s + g(bn + ".bias")
        w = w * s[:, None, None, None, None]
    cout, cin, k = w.shape[0], w.shape[1], w.shape[2]
    flat = w.reshape(cout, -1)
    scale = np.maximum(np.abs(flat).max(1), 1e-12) / 127
    q = np.clip(np.rint(flat / scale[:, None]), -127, 127).astype("i1")
    slope = float(g(act)[0]) if act else 1.0
    out.write(struct.pack("<4if", kind, cin, cout, k, slope))
    out.write(scale.astype("<f4").tobytes()); out.write(b.astype("<f4").tobytes()); out.write(q.tobytes())

def unit(p, kind=0):
    tensor(p + ".conv", kind, p + ".adn.N", p + ".adn.A.weight")

p = "model"
for level in range(5):                 # encoder: 4 convolutions and the residual one, at each level
    for u in range(4): unit(f"{p}.0.conv.unit{u}")
    tensor(f"{p}.0.residual", 0)
    p += ".1.submodule"
for u in range(4): unit(f"{p}.conv.unit{u}")
tensor(f"{p}.residual", 0)
for level in range(4, -1, -1):         # decoder, from the deepest level up
    p = p[: -len(".1.submodule")]
    unit(f"{p}.2.0", 1)
    if level: unit(f"{p}.2.1.conv.unit0")
    else: tensor(f"{p}.2.1.conv.unit0.conv", 0)
out.close()
