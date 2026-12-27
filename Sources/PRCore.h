//
//  PRCore.h — PI-RADS Reporting Tool: everything that does not need the viewer, in plain C.
//  Prostate segmentation around the network, measurements, zones and sectors, 3D surfaces,
//  the PI-RADS v2.1 category rules and the sector map.
//
//  Coordinates are DICOM patient coordinates in mm (x to the patient's left, y posterior, z superior).
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#ifndef PRCORE_H
#define PRCORE_H

#include "PRNet.h"
#include <stdint.h>

typedef struct { double x, y, z; } PRVec;

// A stack of images: voxel (i, j, k) is centred at origin + i ax + j ay + k az.
typedef struct { int w, h, n; PRVec origin, ax, ay, az; } PRGrid;

PRVec pr_position(const PRGrid *g, double i, double j, double k);
int pr_index(const PRGrid *g, PRVec p, double *i, double *j, double *k);   // 0 if the grid is degenerate
double pr_voxel_ml(const PRGrid *g);

// ---- Prostate segmentation ----

enum { PR_BACKGROUND = 0, PR_CENTRAL = 1, PR_PERIPHERAL = 2 };   // central = transition + central zone + AFMS

// Called with 0…1; return nonzero to cancel.
typedef int (*PRProgress)(void *context, double fraction);

// Axial T2 images -> labels (w*h*n bytes). Returns 0; 1 cancelled; -1 with a message in err.
int pr_segment(const PRNet *net, const float *images, const PRGrid *g, PRProgress progress, void *context,
               uint8_t *labels, char *err, int errlen);

// ---- Measurements ----

typedef struct {
    long voxels;
    double ml;                      // voxel volume
    double longAxis, shortAxis;     // mm: largest diameter on one image, and the one at right angles to it
    int slice;                      // the image of longAxis, -1 if empty
    PRVec a, b;                     // its ends
    PRVec centre;
} PRMeasure;
void pr_measure(const uint8_t *mask, const PRGrid *g, PRMeasure *m);

// The greatest diameter in any direction and the craniocaudal extent (mm), from the smooth 3D surface, which is
// interpolated between the images: the stepped edges of thick slices would make both too large. 0 if it is empty.
int pr_measure3d(const uint8_t *mask, const PRGrid *g, double *greatest, double *craniocaudal);

typedef struct { double tr, ap, cc; } PRGlandSize;    // mm; ellipsoid volume = tr ap cc 0.52 / 1000
void pr_gland_size(const uint8_t *labels, const PRGrid *g, PRGlandSize *s);
double pr_ellipsoid_ml(double a, double b, double c);

// The mask of one stack resampled onto the images of another (nearest voxel).
void pr_transfer(const uint8_t *mask, const PRGrid *from, const PRGrid *to, uint8_t *out);

// ---- Sectors (41: 38 prostate, 2 seminal vesicles, external sphincter) ----

enum { PR_BASE = 0, PR_MID = 1, PR_APEX = 2 };
enum { PR_PZA = 0, PR_PZPL, PR_PZPM, PR_TZA, PR_TZP, PR_AS, PR_CZ, PR_PARTS };   // CZ at the base only
enum { PR_RIGHT = 0, PR_LEFT = 1 };
enum { PR_SV_RIGHT = 42, PR_SV_LEFT = 43, PR_SPHINCTER = 44, PR_SECTOR_SLOTS = 45 };
int pr_sector(int level, int part, int side);          // slot 0…41, -1 if there is no such sector
int pr_sector_valid(int slot);
void pr_sector_split(int slot, int *level, int *part, int *side);   // level = -1 for slots 42…44

typedef struct {
    double peripheral, central, outside;   // fractions of the lesion in each part of the segmented prostate
    uint64_t sectors;                      // suggested sectors, one bit per slot
} PRLocation;
// 0 if the lesion or the prostate is empty.
int pr_locate(const uint8_t *lesion, const PRGrid *lg, const uint8_t *labels, const PRGrid *pg, PRLocation *out);

// ---- Sector map: Figure 16 of the PI-RADS v2.1 document ----

#include "PRMapData.h"                                 // where the figure is on its page, and its sectors
#define PR_MAP_PAGE 75                                 // page of the file, from 1
int pr_map_hit(double x, double y);                    // slot, or -1; x, y: 0…1 across and down the figure
// The marks to lay over the figure: colours[slot] = 0xRRGGBB, or 0xFFFFFFFF for none. rgba: w*h*4 bytes, premultiplied.
void pr_map_overlay(int w, int h, const uint32_t colours[PR_SECTOR_SLOTS], uint8_t *rgba);

// ---- 3D surface ----

typedef struct { int vertices, triangles; float *position, *normal; int32_t *index; } PRMesh;
// The surface of a mask, interpolated between images by shape. step: mm between vertices;
// smooth: mm of Gaussian smoothing. 0 if the mask is empty or there is no memory.
int pr_mesh(const uint8_t *mask, const PRGrid *g, double step, double smooth, PRMesh *out);
void pr_mesh_free(PRMesh *m);
double pr_mesh_ml(const PRMesh *m);

// ---- PI-RADS v2.1 ----

enum { PR_UNSET = -1, PR_X = 0 };                      // a score not given; not performed or inadequate
enum { PR_DCE_UNSET = -1, PR_DCE_X = 0, PR_DCE_NEGATIVE = 1, PR_DCE_POSITIVE = 2 };
// t2, dwi: 1…5, PR_X or PR_UNSET. Returns 1…5; PR_X: no category (staging only); PR_UNSET: scores missing.
int pr_category(int peripheral, int t2, int dwi, int dce);

#endif
