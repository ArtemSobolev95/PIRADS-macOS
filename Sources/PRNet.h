//
//  PRNet.h — runs MONAI's prostate_mri_anatomy network (3D residual U-Net) on the CPU, in plain C.
//  No Python, no PyTorch: only a matrix multiplication (Accelerate on the Mac).
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  The network and its weights: MONAI Consortium, Apache License 2.0 (see Sources/Model/README.md).
//
#ifndef PRNET_H
#define PRNET_H

typedef struct PRNet PRNet;

#define PRNET_PATCH 96          // input patch: 96 x 96 x 96 voxels of 0.5 mm

// NULL on failure, with a message in err.
PRNet *prnet_load(const char *path, char *err, int errlen);
void prnet_free(PRNet *net);

// in: 96^3 values [i][j][k] (i towards the patient's right, j anterior, k superior), normalised.
// out: 3 x 96^3 scores (background, central gland, peripheral zone). 0 on success, -1 out of memory.
int prnet_run(const PRNet *net, const float *in, float *out);

#endif
