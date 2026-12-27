//
//  PRCore.c — see PRCore.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#include "PRCore.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static PRVec add(PRVec a, PRVec b) { PRVec r = {a.x + b.x, a.y + b.y, a.z + b.z}; return r; }
static PRVec sub(PRVec a, PRVec b) { PRVec r = {a.x - b.x, a.y - b.y, a.z - b.z}; return r; }
static PRVec mul(PRVec a, double s) { PRVec r = {a.x * s, a.y * s, a.z * s}; return r; }
static double dot(PRVec a, PRVec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static PRVec cross(PRVec a, PRVec b) { PRVec r = {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; return r; }
static double len(PRVec a) { return sqrt(dot(a, a)); }
static double clampd(double v, double lo, double hi) { return v < lo ? lo : v > hi ? hi : v; }
static long size_of(const PRGrid *g) { return (long)g->w * g->h * g->n; }

PRVec pr_position(const PRGrid *g, double i, double j, double k)
{
    return add(g->origin, add(mul(g->ax, i), add(mul(g->ay, j), mul(g->az, k))));
}

int pr_index(const PRGrid *g, PRVec p, double *i, double *j, double *k)
{
    double det = dot(g->ax, cross(g->ay, g->az));
    if (fabs(det) < 1e-9) return 0;
    PRVec d = sub(p, g->origin);
    *i = dot(d, cross(g->ay, g->az)) / det;
    *j = dot(d, cross(g->az, g->ax)) / det;
    *k = dot(d, cross(g->ax, g->ay)) / det;
    return 1;
}

double pr_voxel_ml(const PRGrid *g) { return fabs(dot(g->ax, cross(g->ay, g->az))) / 1000.0; }

#pragma mark Segmentation

// Keeps the largest 6-connected region of a mask (nonzero voxels).
static int keep_largest(uint8_t *m, int w, int h, int n)
{
    long size = (long)w * h * n, plane = (long)w * h;
    int32_t *id = calloc((size_t)size, sizeof *id);
    long *stack = malloc(sizeof(long) * (size_t)size);
    if (!id || !stack) { free(id); free(stack); return 0; }
    int32_t next = 0, best = 0;
    long bestCount = 0;
    for (long s = 0; s < size; s++) {
        if (!m[s] || id[s]) continue;
        long top = 0, count = 0;
        id[s] = ++next;
        stack[top++] = s;
        while (top) {
            long p = stack[--top], x = p % w, y = (p / w) % h, z = p / plane;
            count++;
            long nb[6]; int c = 0;
            if (x > 0) nb[c++] = p - 1;
            if (x < w - 1) nb[c++] = p + 1;
            if (y > 0) nb[c++] = p - w;
            if (y < h - 1) nb[c++] = p + w;
            if (z > 0) nb[c++] = p - plane;
            if (z < n - 1) nb[c++] = p + plane;
            for (int q = 0; q < c; q++) if (m[nb[q]] && !id[nb[q]]) { id[nb[q]] = next; stack[top++] = nb[q]; }
        }
        if (count > bestCount) { bestCount = count; best = next; }
    }
    for (long s = 0; s < size; s++) m[s] = best && id[s] == best;
    free(id); free(stack);
    return 1;
}

// Fills the holes of each image of a mask.
static int fill_holes(uint8_t *m, int w, int h, int n)
{
    long plane = (long)w * h;
    uint8_t *out = malloc((size_t)plane);
    long *stack = malloc(sizeof(long) * (size_t)plane);
    if (!out || !stack) { free(out); free(stack); return 0; }
    for (int k = 0; k < n; k++) {
        uint8_t *s = m + (long)k * plane;
        long top = 0;
        memset(out, 0, (size_t)plane);
        for (long p = 0; p < plane; p++) {
            long x = p % w, y = p / w;
            if ((x == 0 || y == 0 || x == w - 1 || y == h - 1) && !s[p]) { out[p] = 1; stack[top++] = p; }
        }
        while (top) {
            long p = stack[--top], x = p % w, y = p / w;
            if (x > 0 && !s[p - 1] && !out[p - 1]) { out[p - 1] = 1; stack[top++] = p - 1; }
            if (x < w - 1 && !s[p + 1] && !out[p + 1]) { out[p + 1] = 1; stack[top++] = p + 1; }
            if (y > 0 && !s[p - w] && !out[p - w]) { out[p - w] = 1; stack[top++] = p - w; }
            if (y < h - 1 && !s[p + w] && !out[p + w]) { out[p + w] = 1; stack[top++] = p + w; }
        }
        for (long p = 0; p < plane; p++) s[p] = !out[p];
    }
    free(out); free(stack);
    return 1;
}

static double sample3(const float *v, long nx, long ny, long nz, double x, double y, double z)
{
    x = clampd(x, 0, nx - 1); y = clampd(y, 0, ny - 1); z = clampd(z, 0, nz - 1);
    long i = (long)x, j = (long)y, k = (long)z;
    long i1 = i + 1 < nx ? i + 1 : i, j1 = j + 1 < ny ? j + 1 : j, k1 = k + 1 < nz ? k + 1 : k;
    double a = x - i, b = y - j, c = z - k;
#define V(I, J, K) v[((K) * ny + (J)) * nx + (I)]
    double r0 = (V(i, j, k) * (1 - a) + V(i1, j, k) * a) * (1 - b) + (V(i, j1, k) * (1 - a) + V(i1, j1, k) * a) * b;
    double r1 = (V(i, j, k1) * (1 - a) + V(i1, j, k1) * a) * (1 - b) + (V(i, j1, k1) * (1 - a) + V(i1, j1, k1) * a) * b;
#undef V
    return r0 * (1 - c) + r1 * c;
}

// One pass with a field of crop x crop mm around the middle of the images.
// touches: the prostate reaches the edge of that field.
static int segment_field(const PRNet *net, const float *im, const PRGrid *g, double crop, PRProgress progress, void *ctx,
                         uint8_t *labels, int *touches, char *err, int errlen)
{
    enum { P = PRNET_PATCH };
    const double step = 0.5;
    double sx = len(g->ax), sy = len(g->ay), sz = len(g->az);
    // The network's axes: i to the patient's right, j anterior, k superior.
    double fi = g->ax.x > 0 ? -1 : 1, fj = g->ay.y > 0 ? -1 : 1, fk = g->az.z > 0 ? 1 : -1;
    double ex = fmin(crop, g->w * sx), ey = fmin(crop, g->h * sy);
    int ni = (int)lrint(ex / step), nj = (int)lrint(ey / step), nk = (int)lrint((g->n - 1) * sz / step) + 1;
    int pi = ni < P ? P : ni, pj = nj < P ? P : nj, pk = nk < P ? P : nk;            // padded to a patch at least
    int oi = (pi - ni) / 2, oj = (pj - nj) / 2, ok = (pk - nk) / 2;
    size_t total = (size_t)pi * (size_t)pj * (size_t)pk;
    float *vol = calloc(total, sizeof(float)), *prob = calloc(total * 3, sizeof(float)), *weight = calloc(total, sizeof(float));
    float *in = malloc(sizeof(float) * P * P * P), *out = malloc(sizeof(float) * 3 * P * P * P);
    int status = -1;
    if (!vol || !prob || !weight || !in || !out) { snprintf(err, (size_t)errlen, "not enough memory"); goto done; }
#define AT(I, J, K) (((size_t)(I) * (size_t)pj + (size_t)(J)) * (size_t)pk + (size_t)(K))
    double cx = (g->w - 1) / 2.0, cy = (g->h - 1) / 2.0, cz = (g->n - 1) / 2.0, sum = 0, sum2 = 0;
    for (int i = 0; i < ni; i++) for (int j = 0; j < nj; j++) for (int k = 0; k < nk; k++) {
        double v = sample3(im, g->w, g->h, g->n, cx + fi * (i - (ni - 1) / 2.0) * step / sx, cy + fj * (j - (nj - 1) / 2.0) * step / sy,
                           cz + fk * (k - (nk - 1) / 2.0) * step / sz);
        vol[AT(i + oi, j + oj, k + ok)] = (float)v;
        sum += v; sum2 += v * v;
    }
    double count = (double)ni * nj * nk, mean = sum / count, var = sum2 / count - mean * mean;
    if (!(var > 1e-6)) { snprintf(err, (size_t)errlen, "the images are uniform"); goto done; }
    double inv = 1.0 / sqrt(var);
    for (int i = 0; i < ni; i++) for (int j = 0; j < nj; j++) for (int k = 0; k < nk; k++) {
        float *v = &vol[AT(i + oi, j + oj, k + ok)];
        *v = (float)((*v - mean) * inv);
    }
    float bell[P];
    for (int i = 0; i < P; i++) { double d = (i - (P - 1) / 2.0) / (0.125 * P); bell[i] = (float)fmax(exp(-0.5 * d * d), 1e-3); }
    int counts[3], dims[3] = {pi, pj, pk};
    for (int a = 0; a < 3; a++) counts[a] = dims[a] <= P ? 1 : (int)ceil((dims[a] - P) / (P / 2.0)) + 1;
    int windows = counts[0] * counts[1] * counts[2], doneWindows = 0;
    for (int a = 0; a < counts[0]; a++) for (int b = 0; b < counts[1]; b++) for (int c = 0; c < counts[2]; c++) {
        int si = a * P / 2, sj = b * P / 2, sk = c * P / 2;
        if (si > pi - P) si = pi - P;
        if (sj > pj - P) sj = pj - P;
        if (sk > pk - P) sk = pk - P;
        for (int i = 0; i < P; i++) for (int j = 0; j < P; j++)
            memcpy(in + ((size_t)i * P + (size_t)j) * P, vol + AT(si + i, sj + j, sk), sizeof(float) * P);
        if (prnet_run(net, in, out)) { snprintf(err, (size_t)errlen, "not enough memory"); goto done; }
        const size_t P3 = (size_t)P * P * P;
        for (int i = 0; i < P; i++) for (int j = 0; j < P; j++) for (int k = 0; k < P; k++) {
            size_t q = ((size_t)i * P + (size_t)j) * P + (size_t)k, t = AT(si + i, sj + j, sk + k);
            float x0 = out[q], x1 = out[q + P3], x2 = out[q + 2 * P3], m = fmaxf(x0, fmaxf(x1, x2));
            float e0 = expf(x0 - m), e1 = expf(x1 - m), e2 = expf(x2 - m), w = bell[i] * bell[j] * bell[k], s = w / (e0 + e1 + e2);
            prob[t] += e0 * s; prob[t + total] += e1 * s; prob[t + 2 * total] += e2 * s; weight[t] += w;
        }
        doneWindows++;
        if (progress && progress(ctx, (double)doneWindows / windows)) { status = 1; goto done; }
    }
    for (size_t t = 0; t < total; t++) { float w = 1.0f / weight[t]; prob[t] *= w; prob[t + total] *= w; prob[t + 2 * total] *= w; }

    // Back onto the images. (prob is stored [i][j][k]: k is the fastest axis.)
    long plane = (long)g->w * g->h;
    memset(labels, 0, (size_t)size_of(g));
    for (int z = 0; z < g->n; z++) for (int y = 0; y < g->h; y++) for (int x = 0; x < g->w; x++) {
        double i = fi * (x - cx) * sx / step + (ni - 1) / 2.0, j = fj * (y - cy) * sy / step + (nj - 1) / 2.0;
        double k = fk * (z - cz) * sz / step + (nk - 1) / 2.0;
        if (i < -0.5 || j < -0.5 || i > ni - 0.5 || j > nj - 0.5) continue;
        double b0 = sample3(prob, pk, pj, pi, k + ok, j + oj, i + oi);
        if (b0 >= 0.5) continue;
        double b1 = sample3(prob + total, pk, pj, pi, k + ok, j + oj, i + oi);
        double b2 = sample3(prob + 2 * total, pk, pj, pi, k + ok, j + oj, i + oi);
        labels[(long)z * plane + (long)y * g->w + x] = b2 > b1 ? PR_PERIPHERAL : PR_CENTRAL;
    }
    uint8_t *whole = malloc((size_t)size_of(g));
    if (!whole) { snprintf(err, (size_t)errlen, "not enough memory"); goto done; }
    for (long p = 0; p < size_of(g); p++) whole[p] = labels[p] != 0;
    if (!keep_largest(whole, g->w, g->h, g->n) || !fill_holes(whole, g->w, g->h, g->n)) {
        free(whole); snprintf(err, (size_t)errlen, "not enough memory"); goto done;
    }
    *touches = 0;
    double hx = ex / 2 / sx - 1.5, hy = ey / 2 / sy - 1.5;
    for (long p = 0; p < size_of(g); p++) {
        if (!whole[p]) { labels[p] = 0; continue; }
        if (!labels[p]) labels[p] = PR_CENTRAL;               // a filled hole
        if (fabs((p % g->w) - cx) > hx || fabs(((p / g->w) % g->h) - cy) > hy) *touches = 1;
    }
    free(whole);
    status = 0;
#undef AT
done:
    free(vol); free(prob); free(weight); free(in); free(out);
    return status;
}

int pr_segment(const PRNet *net, const float *im, const PRGrid *g, PRProgress progress, void *ctx, uint8_t *labels, char *err, int errlen)
{
    double sx = len(g->ax), sy = len(g->ay), sz = len(g->az);
    if (!net) { snprintf(err, (size_t)errlen, "the model is not loaded"); return -1; }
    if (g->n < 8 || g->w < 32 || g->h < 32 || !(sx > 0.05 && sy > 0.05 && sz > 0.05)) { snprintf(err, (size_t)errlen, "an axial T2 series of at least 8 images is needed"); return -1; }
    if (fabs(g->ax.x) < 0.7 * sx || fabs(g->ay.y) < 0.6 * sy || fabs(g->az.z) < 0.6 * sz) { snprintf(err, (size_t)errlen, "the images are not axial"); return -1; }
    if (sz > 7 || sx > 1.6 || sy > 1.6) { snprintf(err, (size_t)errlen, "the voxels (%.1f x %.1f x %.1f mm) are too coarse", sx, sy, sz); return -1; }
    int touches = 0;
    int s = segment_field(net, im, g, 120, progress, ctx, labels, &touches, err, errlen);
    if (s) return s;
    long found = 0;
    for (long p = 0; p < size_of(g); p++) found += labels[p] != 0;
    // Off centre, very large, or not found: look again in a wider field.
    if ((touches || found * pr_voxel_ml(g) < 8) && fmax(g->w * sx, g->h * sy) > 130) {
        s = segment_field(net, im, g, 180, progress, ctx, labels, &touches, err, errlen);
        if (s) return s;
        found = 0;
        for (long p = 0; p < size_of(g); p++) found += labels[p] != 0;
    }
    if (found * pr_voxel_ml(g) < 5) { snprintf(err, (size_t)errlen, "no prostate was found on these images"); return -1; }
    return 0;
}

#pragma mark Measurements

double pr_ellipsoid_ml(double a, double b, double c) { return a * b * c * 0.52 / 1000.0; }

void pr_measure(const uint8_t *mask, const PRGrid *g, PRMeasure *m)
{
    memset(m, 0, sizeof *m);
    m->slice = -1;
    long plane = (long)g->w * g->h;
    double cx = 0, cy = 0, cz = 0;
    int cap = 2 * (g->w + g->h) * 4, np;
    double *px = malloc(sizeof(double) * (size_t)cap * 2);
    if (!px) return;
    for (int k = 0; k < g->n; k++) {
        const uint8_t *s = mask + (long)k * plane;
        np = 0;
        for (int y = 0; y < g->h; y++) {
            int lo = -1, hi = -1;
            for (int x = 0; x < g->w; x++) if (s[(long)y * g->w + x]) { if (lo < 0) lo = x; hi = x; m->voxels++; cx += x; cy += y; cz += k; }
            if (lo < 0) continue;
            // The outer corners of each row hold the corners of the region's convex hull.
            for (int e = 0; e < 2 && np + 2 <= cap; e++) {
                px[2 * np] = lo - 0.5; px[2 * np + 1] = y - 0.5 + e; np++;
                px[2 * np] = hi + 0.5; px[2 * np + 1] = y - 0.5 + e; np++;
            }
        }
        double best = -1; int ia = 0, ib = 0;
        for (int a = 0; a < np; a++) for (int b = a + 1; b < np; b++) {
            PRVec d = add(mul(g->ax, px[2 * a] - px[2 * b]), mul(g->ay, px[2 * a + 1] - px[2 * b + 1]));
            double l = dot(d, d);
            if (l > best) { best = l; ia = a; ib = b; }
        }
        if (best < 0 || sqrt(best) <= m->longAxis) continue;
        m->longAxis = sqrt(best);
        m->slice = k;
        m->a = pr_position(g, px[2 * ia], px[2 * ia + 1], k);
        m->b = pr_position(g, px[2 * ib], px[2 * ib + 1], k);
        PRVec u = mul(sub(m->b, m->a), 1.0 / m->longAxis), across = cross(u, cross(g->ax, g->ay));
        across = mul(across, 1.0 / len(across));
        double lo = INFINITY, hi = -INFINITY;
        for (int a = 0; a < np; a++) { double t = dot(pr_position(g, px[2 * a], px[2 * a + 1], k), across); lo = fmin(lo, t); hi = fmax(hi, t); }
        m->shortAxis = hi - lo;
    }
    free(px);
    if (m->voxels) m->centre = pr_position(g, cx / m->voxels, cy / m->voxels, cz / m->voxels);
    m->ml = m->voxels * pr_voxel_ml(g);
}

typedef struct { int x0, x1, y0, y1; long count; } Box;

static Box box_of(const uint8_t *s, int w, int h)
{
    Box b = {w, -1, h, -1, 0};
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) if (s[(long)y * w + x]) {
        if (x < b.x0) b.x0 = x;
        if (x > b.x1) b.x1 = x;
        if (y < b.y0) b.y0 = y;
        if (y > b.y1) b.y1 = y;
        b.count++;
    }
    return b;
}

void pr_gland_size(const uint8_t *labels, const PRGrid *g, PRGlandSize *s)
{
    memset(s, 0, sizeof *s);
    long plane = (long)g->w * g->h;
    double sum = 0; long count = 0; int width = 0;
    for (int k = 0; k < g->n; k++) {
        Box b = box_of(labels + (long)k * plane, g->w, g->h);
        if (!b.count) continue;
        if (b.x1 - b.x0 + 1 > width) width = b.x1 - b.x0 + 1;
        sum += (b.x0 + b.x1) / 2.0 * b.count; count += b.count;
    }
    if (!count) return;
    int mid = (int)lrint(sum / count), first = -1, last = -1, depth = 0;
    for (int k = 0; k < g->n; k++) {
        int lo = -1, hi = -1;
        for (int y = 0; y < g->h; y++) if (labels[(long)k * plane + (long)y * g->w + mid]) { if (lo < 0) lo = y; hi = y; }
        if (lo < 0) continue;
        if (first < 0) first = k;
        last = k;
        if (hi - lo + 1 > depth) depth = hi - lo + 1;
    }
    s->tr = width * len(g->ax);
    s->ap = depth * len(g->ay);
    s->cc = first < 0 ? 0 : (last - first + 1) * len(g->az);
}

void pr_transfer(const uint8_t *mask, const PRGrid *from, const PRGrid *to, uint8_t *out)
{
    for (int k = 0; k < to->n; k++) for (int j = 0; j < to->h; j++) for (int i = 0; i < to->w; i++) {
        double x, y, z;
        uint8_t v = 0;
        if (pr_index(from, pr_position(to, i, j, k), &x, &y, &z)) {
            long a = lrint(x), b = lrint(y), c = lrint(z);
            if (a >= 0 && b >= 0 && c >= 0 && a < from->w && b < from->h && c < from->n) v = mask[(c * from->h + b) * from->w + a];
        }
        out[((long)k * to->h + j) * to->w + i] = v;
    }
}

#pragma mark Sectors

int pr_sector(int level, int part, int side)
{
    if (level < 0 || level > 2 || part < 0 || part >= PR_PARTS || side < 0 || side > 1 || (part == PR_CZ && level != PR_BASE)) return -1;
    return (level * PR_PARTS + part) * 2 + side;
}

int pr_sector_valid(int slot)
{
    if (slot < 0 || slot >= PR_SECTOR_SLOTS) return 0;
    return slot >= 42 || (slot / 2) % PR_PARTS != PR_CZ || slot / (2 * PR_PARTS) == PR_BASE;
}

void pr_sector_split(int slot, int *level, int *part, int *side)
{
    if (slot >= 42) { *level = -1; *part = -1; *side = slot == PR_SV_LEFT ? PR_LEFT : PR_RIGHT; return; }
    *level = slot / (2 * PR_PARTS); *part = (slot / 2) % PR_PARTS; *side = slot % 2;
}

// Which part of its zone a point is in. u: -1 the right edge of the gland … 1 the left edge;
// v: -1 the anterior edge … 1 the posterior edge.
static int part_at(int peripheral, int level, double u, double v)
{
    double a = fabs(u);
    if (peripheral) return v < 0 ? PR_PZA : a < 0.45 ? PR_PZPM : PR_PZPL;
    if ((a < 0.27 && v < -0.52) || (a < 0.5 && v < -0.82)) return PR_AS;
    if (level == PR_BASE && v > 0.22 && a < 0.5) return PR_CZ;
    return v < 0 ? PR_TZA : PR_TZP;
}

int pr_locate(const uint8_t *lesion, const PRGrid *lg, const uint8_t *labels, const PRGrid *pg, PRLocation *out)
{
    memset(out, 0, sizeof *out);
    long plane = (long)pg->w * pg->h, total = 0, inside[3] = {0, 0, 0}, votes[PR_SECTOR_SLOTS] = {0};
    Box *box = malloc(sizeof(Box) * (size_t)pg->n);
    if (!box) return 0;
    int first = -1, last = -1;
    double mid = 0; long area = 0;
    for (int k = 0; k < pg->n; k++) {
        box[k] = box_of(labels + (long)k * plane, pg->w, pg->h);
        if (!box[k].count) continue;
        if (first < 0) first = k;
        last = k;
        mid += (box[k].x0 + box[k].x1) / 2.0 * box[k].count; area += box[k].count;
    }
    if (first < 0) { free(box); return 0; }
    mid /= area;
    for (int k = 0; k < lg->n; k++) for (int j = 0; j < lg->h; j++) for (int i = 0; i < lg->w; i++) {
        if (!lesion[((long)k * lg->h + j) * lg->w + i]) continue;
        total++;
        double x, y, z;
        if (!pr_index(pg, pr_position(lg, i, j, k), &x, &y, &z)) continue;
        long a = lrint(x), b = lrint(y), c = lrint(z);
        int label = (a >= 0 && b >= 0 && c >= 0 && a < pg->w && b < pg->h && c < pg->n) ? labels[c * plane + b * pg->w + a] : 0;
        inside[label > 2 ? 0 : label]++;
        if (c < first) c = first;
        if (c > last) c = last;
        while (c > first && !box[c].count) c--;
        double t = (c - first + 0.5) / (last - first + 1);              // 0 at the first image, 1 at the last
        if (pg->az.z > 0) t = 1 - t;                                    // 0 at the base
        int level = t < 1.0 / 3 ? PR_BASE : t < 2.0 / 3 ? PR_MID : PR_APEX;
        double u = (x - mid) / fmax(1, (box[c].x1 - box[c].x0 + 1) / 2.0), v = (y - (box[c].y0 + box[c].y1) / 2.0) / fmax(1, (box[c].y1 - box[c].y0 + 1) / 2.0);
        if (pg->ax.x < 0) u = -u;
        if (pg->ay.y < 0) v = -v;
        // Outside the segmented gland (a lesion that bulges, or a tight contour): the outer zone.
        int part = part_at(label != PR_CENTRAL, level, u, v), slot = pr_sector(level, part, u >= 0 ? PR_LEFT : PR_RIGHT);
        if (slot >= 0) votes[slot]++;
    }
    free(box);
    if (!total) return 0;
    out->outside = (double)inside[0] / total;
    out->central = (double)inside[1] / total;
    out->peripheral = (double)inside[2] / total;
    long most = 0;
    for (int s = 0; s < 42; s++) if (votes[s] > most) most = votes[s];
    for (int s = 0; s < 42; s++) if (votes[s] && (votes[s] == most || votes[s] >= 0.2 * total)) out->sectors |= (uint64_t)1 << s;
    return 1;
}

#pragma mark Sector map

#define PR_MAP_DATA
#include "PRMapData.h"

// The slot at each point of the figure, unpacked once.
static const unsigned char *map_grid(void)
{
    static unsigned char *grid = NULL;
    if (grid) return grid;
    long size = (long)PR_MAP_W * PR_MAP_H, at = 0;
    unsigned char *g = malloc((size_t)size);
    if (!g) return NULL;
    memset(g, 255, (size_t)size);
    for (size_t r = 0; r + 1 < sizeof kMapRuns / sizeof *kMapRuns; r += 2)
        for (int k = 0; k < kMapRuns[r + 1] && at < size; k++) g[at++] = (unsigned char)kMapRuns[r];
    return grid = g;
}

int pr_map_hit(double x, double y)
{
    const unsigned char *g = map_grid();
    long i = (long)floor(x * PR_MAP_W), j = (long)floor(y * PR_MAP_H);
    if (!g || i < 0 || j < 0 || i >= PR_MAP_W || j >= PR_MAP_H) return -1;
    int s = g[j * PR_MAP_W + i];
    return s == 255 ? -1 : s;
}

void pr_map_overlay(int w, int h, const uint32_t colours[PR_SECTOR_SLOTS], uint8_t *rgba)
{
    memset(rgba, 0, (size_t)w * (size_t)h * 4);
    const double rim = 1.6;                          // of the outline, in points of the figure
    double rx = rim / PR_MAP_WIDTH, ry = rim / PR_MAP_HEIGHT;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        double u = (x + 0.5) / w, v = (y + 0.5) / h;
        int s = pr_map_hit(u, v);
        if (s < 0 || colours[s] == 0xFFFFFFFFu) continue;
        uint32_t c = colours[s];
        int edge = 0;                                // the sectors of one lesion are outlined together
        for (int d = 0; d < 4 && !edge; d++) {
            int t = pr_map_hit(u + (d == 0 ? rx : d == 1 ? -rx : 0), v + (d == 2 ? ry : d == 3 ? -ry : 0));
            if (t != s && (t < 0 || colours[t] != c)) edge = 1;
        }
        int a = edge ? 255 : 140;                    // the figure and its letters stay visible
        uint8_t *p = rgba + ((long)y * w + x) * 4;   // premultiplied
        p[0] = (uint8_t)(((c >> 16) & 255) * a / 255); p[1] = (uint8_t)(((c >> 8) & 255) * a / 255); p[2] = (uint8_t)((c & 255) * a / 255); p[3] = (uint8_t)a;
    }
}

#pragma mark Surface

// Squared distance transform of one line (Felzenszwalb and Huttenlocher), samples `s` mm apart.
static void edt_line(const float *f, int n, double s, float *d, int *v, double *z)
{
    int k = 0;
    double s2 = s * s;
    v[0] = 0; z[0] = -INFINITY; z[1] = INFINITY;
    for (int q = 1; q < n; q++) {
        double at;
        for (;;) {
            int p = v[k];
            at = ((f[q] + s2 * q * q) - (f[p] + s2 * p * p)) / (2 * s2 * (q - p));
            if (at > z[k] || k == 0) break;
            k--;
        }
        if (at <= z[k]) { v[k] = q; z[k + 1] = INFINITY; }          // only for k == 0
        else { k++; v[k] = q; z[k] = at; z[k + 1] = INFINITY; }
    }
    k = 0;
    for (int q = 0; q < n; q++) {
        while (z[k + 1] < q) k++;
        d[q] = (float)(s2 * (q - v[k]) * (q - v[k]) + f[v[k]]);
    }
}

// Signed distance (mm, positive inside) to the outline of a w x h mask that has both values.
static int signed_distance(const uint8_t *m, int w, int h, double sx, double sy, float *out)
{
    int n = w > h ? w : h;
    const float FAR = 1e8f;
    float *f = malloc(sizeof(float) * (size_t)n), *d = malloc(sizeof(float) * (size_t)n), *a = malloc(sizeof(float) * (size_t)w * (size_t)h);
    int *v = malloc(sizeof(int) * (size_t)n);
    double *z = malloc(sizeof(double) * (size_t)(n + 1)), half = 0.25 * (sx + sy);
    int ok = f && d && a && v && z;
    for (int pass = 0; ok && pass < 2; pass++) {                     // 0: distance to the region; 1: to the outside
        for (long p = 0; p < (long)w * h; p++) a[p] = ((m[p] != 0) == (pass == 0)) ? 0 : FAR;
        for (int x = 0; x < w; x++) {
            for (int y = 0; y < h; y++) f[y] = a[(long)y * w + x];
            edt_line(f, h, sy, d, v, z);
            for (int y = 0; y < h; y++) a[(long)y * w + x] = d[y];
        }
        for (int y = 0; y < h; y++) {
            edt_line(a + (long)y * w, w, sx, d, v, z);
            memcpy(a + (long)y * w, d, sizeof(float) * (size_t)w);
        }
        for (long p = 0; p < (long)w * h; p++) {
            if (pass == 0 && !m[p]) out[p] = (float)-(sqrt(a[p]) - half);
            if (pass == 1 && m[p]) out[p] = (float)(sqrt(a[p]) - half);
        }
    }
    free(f); free(d); free(a); free(v); free(z);
    return ok;
}

static int blur(float *v, int nx, int ny, int nz, double sigma)       // sigma in samples
{
    if (sigma < 0.05) return 1;
    int r = (int)ceil(3 * sigma), dims[3] = {nx, ny, nz}, n = nx > ny ? nx : ny;
    if (nz > n) n = nz;
    float *k = malloc(sizeof(float) * (size_t)(r + 1)), *t = malloc(sizeof(float) * (size_t)n);
    if (!k || !t) { free(k); free(t); return 0; }
    double sum = 0;
    for (int i = 0; i <= r; i++) { k[i] = (float)exp(-0.5 * i * i / (sigma * sigma)); sum += i ? 2 * k[i] : k[i]; }
    for (int i = 0; i <= r; i++) k[i] = (float)(k[i] / sum);
    long strides[3] = {1, nx, (long)nx * ny};
    for (int a = 0; a < 3; a++) {
        int b = (a + 1) % 3, c = (a + 2) % 3;
        for (int i = 0; i < dims[b]; i++) for (int j = 0; j < dims[c]; j++) {
            float *p = v + i * strides[b] + j * strides[c];
            for (int q = 0; q < dims[a]; q++) {
                float s = k[0] * p[q * strides[a]];
                for (int e = 1; e <= r; e++) {
                    int lo = q - e < 0 ? 0 : q - e, hi = q + e >= dims[a] ? dims[a] - 1 : q + e;
                    s += k[e] * (p[lo * strides[a]] + p[hi * strides[a]]);
                }
                t[q] = s;
            }
            for (int q = 0; q < dims[a]; q++) p[q * strides[a]] = t[q];
        }
    }
    free(k); free(t);
    return 1;
}

void pr_mesh_free(PRMesh *m) { free(m->position); free(m->normal); free(m->index); memset(m, 0, sizeof *m); }

double pr_mesh_ml(const PRMesh *m)
{
    double v = 0;
    for (int t = 0; t < m->triangles; t++) {
        const float *a = m->position + 3 * m->index[3 * t], *b = m->position + 3 * m->index[3 * t + 1], *c = m->position + 3 * m->index[3 * t + 2];
        const float *o = m->position;                     // relative to a vertex: patient coordinates can be large
        PRVec p = {a[0] - o[0], a[1] - o[1], a[2] - o[2]}, q = {b[0] - o[0], b[1] - o[1], b[2] - o[2]}, r = {c[0] - o[0], c[1] - o[1], c[2] - o[2]};
        v += dot(p, cross(q, r)) / 6;
    }
    return v / 1000;
}

int pr_mesh(const uint8_t *mask, const PRGrid *g, double step, double smooth, PRMesh *out)
{
    memset(out, 0, sizeof *out);
    long plane = (long)g->w * g->h;
    Box all = {g->w, -1, g->h, -1, 0};
    int k0 = -1, k1 = -1;
    for (int k = 0; k < g->n; k++) {
        Box b = box_of(mask + (long)k * plane, g->w, g->h);
        if (!b.count) continue;
        if (k0 < 0) k0 = k;
        k1 = k;
        if (b.x0 < all.x0) all.x0 = b.x0;
        if (b.x1 > all.x1) all.x1 = b.x1;
        if (b.y0 < all.y0) all.y0 = b.y0;
        if (b.y1 > all.y1) all.y1 = b.y1;
    }
    if (k0 < 0) return 0;
    double sx = len(g->ax), sy = len(g->ay), sz = len(g->az), margin = 2.5 * step + 2 * smooth + fmax(sx, sy);
    int mx = (int)ceil(margin / sx), my = (int)ceil(margin / sy);
    int bx = all.x0 - mx, by = all.y0 - my, bw = all.x1 - all.x0 + 1 + 2 * mx, bh = all.y1 - all.y0 + 1 + 2 * my, bn = k1 - k0 + 1;
    float *sd = malloc(sizeof(float) * (size_t)bw * (size_t)bh * (size_t)bn);
    uint8_t *crop = malloc((size_t)bw * (size_t)bh), *empty = calloc((size_t)bn, 1);
    float *f = NULL; int32_t *cell = NULL; float *tmp = NULL; int *links = NULL;
    int status = 0;
    if (!sd || !crop || !empty) goto done;
    for (int k = 0; k < bn; k++) {
        long any = 0;
        for (int y = 0; y < bh; y++) for (int x = 0; x < bw; x++) {
            int X = x + bx, Y = y + by;
            uint8_t v = X >= 0 && Y >= 0 && X < g->w && Y < g->h && mask[(long)(k + k0) * plane + (long)Y * g->w + X];
            crop[(long)y * bw + x] = v; any += v;
        }
        if (!any) empty[k] = 1;
        else if (!signed_distance(crop, bw, bh, sx, sy, sd + (long)k * bw * bh)) goto done;
    }
    // A regular grid: the images' own directions, `step` mm apart, from below the first image to above the last.
    double below = fmax(sz, margin);
    int nx = (int)ceil((bw - 1) * sx / step) + 1, ny = (int)ceil((bh - 1) * sy / step) + 1, nz = (int)ceil(((bn - 1) * sz + 2 * below) / step) + 1;
    long nxy = (long)nx * ny, size = nxy * nz;
    f = malloc(sizeof(float) * (size_t)size);
    if (!f) goto done;
    for (int z = 0; z < nz; z++) {
        double zz = (z * step - below) / sz;
        int a = (int)floor(zz), b = a + 1;
        double t = zz - a;
        int ea = a < 0 || a >= bn || empty[a], eb = b < 0 || b >= bn || empty[b];
        for (int y = 0; y < ny; y++) for (int x = 0; x < nx; x++) {
            double px = x * step / sx, py = y * step / sy, va = -sz, vb = -sz;
            // Next to an image without the region the surface closes about half an image further on.
            if (!ea) { va = sample3(sd + (long)a * bw * bh, bw, bh, 1, px, py, 0); if (eb) va = clampd(va, -sz, sz); }
            if (!eb) { vb = sample3(sd + (long)b * bw * bh, bw, bh, 1, px, py, 0); if (ea) vb = clampd(vb, -sz, sz); }
            f[z * nxy + (long)y * nx + x] = (float)(va * (1 - t) + vb * t);
        }
    }
    if (!blur(f, nx, ny, nz, smooth / step)) goto done;

    // Surface nets: one vertex in each cell the surface crosses, one quad for each crossed edge.
    cell = malloc(sizeof(int32_t) * (size_t)size);
    if (!cell) goto done;
    int nv = 0, nq = 0;
    static const int corner[8][3] = {{0,0,0},{1,0,0},{0,1,0},{1,1,0},{0,0,1},{1,0,1},{0,1,1},{1,1,1}};
    static const int edge[12][2] = {{0,1},{2,3},{4,5},{6,7},{0,2},{1,3},{4,6},{5,7},{0,4},{1,5},{2,6},{3,7}};
#define F(X, Y, Z) f[(long)(Z) * nxy + (long)(Y) * nx + (X)]
    for (int pass = 0; pass < 2; pass++) {
        nv = 0;
        for (int z = 0; z < nz; z++) for (int y = 0; y < ny; y++) for (int x = 0; x < nx; x++) {
            long q = (long)z * nxy + (long)y * nx + x;
            if (pass == 0) cell[q] = -1;
            if (x == nx - 1 || y == ny - 1 || z == nz - 1) continue;
            double v[8]; int in = 0;
            for (int c = 0; c < 8; c++) { v[c] = F(x + corner[c][0], y + corner[c][1], z + corner[c][2]); in += v[c] > 0; }
            if (in == 0 || in == 8) continue;
            if (pass) {
                double s[3] = {0, 0, 0}; int cnt = 0;
                for (int e = 0; e < 12; e++) {
                    const int *p = corner[edge[e][0]], *r = corner[edge[e][1]];
                    double a = v[edge[e][0]], b = v[edge[e][1]];
                    if ((a > 0) == (b > 0)) continue;
                    double t = a / (a - b);
                    for (int c = 0; c < 3; c++) s[c] += p[c] + t * (r[c] - p[c]);
                    cnt++;
                }
                PRVec w = pr_position(g, bx + (x + s[0] / cnt) * step / sx, by + (y + s[1] / cnt) * step / sy,
                                      k0 + ((z + s[2] / cnt) * step - below) / sz);
                out->position[3 * nv] = (float)w.x; out->position[3 * nv + 1] = (float)w.y; out->position[3 * nv + 2] = (float)w.z;
            } else cell[q] = nv;
            nv++;
        }
        if (pass == 0) {
            if (!nv) goto done;
            out->position = malloc(sizeof(float) * 3 * (size_t)nv);
            out->normal = calloc((size_t)nv * 3, sizeof(float));
            if (!out->position || !out->normal) goto done;
        }
    }
    for (int pass = 0; pass < 2; pass++) {
        nq = 0;
        for (int z = 1; z < nz - 1; z++) for (int y = 1; y < ny - 1; y++) for (int x = 1; x < nx - 1; x++) {
            int here = F(x, y, z) > 0;
            long q = (long)z * nxy + (long)y * nx + x, st[3] = {1, nx, nxy};
            for (int a = 0; a < 3; a++) {
                int there = F(x + (a == 0), y + (a == 1), z + (a == 2)) > 0;
                if (here == there) continue;
                long u = st[(a + 1) % 3], w = st[(a + 2) % 3];
                int32_t c[4] = {cell[q - u - w], cell[q - w], cell[q], cell[q - u]};
                if (c[0] < 0 || c[1] < 0 || c[2] < 0 || c[3] < 0) continue;
                if (pass) {
                    int32_t *t = out->index + 6 * (long)nq;
                    int o = here ? 1 : 3, p = here ? 3 : 1;
                    t[0] = c[0]; t[1] = c[o]; t[2] = c[2]; t[3] = c[0]; t[4] = c[2]; t[5] = c[p];
                }
                nq++;
            }
        }
        if (pass == 0) { if (!nq) goto done; out->index = malloc(sizeof(int32_t) * 6 * (size_t)nq); if (!out->index) goto done; }
    }
#undef F
    out->vertices = nv; out->triangles = 2 * nq;
    // Taubin smoothing: evens out the steps of the grid without shrinking the surface.
    tmp = malloc(sizeof(float) * 3 * (size_t)nv); links = malloc(sizeof(int) * (size_t)nv);
    if (!tmp || !links) goto done;
    for (int it = 0; it < 12; it++) {
        memset(tmp, 0, sizeof(float) * 3 * (size_t)nv); memset(links, 0, sizeof(int) * (size_t)nv);
        for (long t = 0; t < 3L * out->triangles; t++) {
            int a = out->index[t], b = out->index[t % 3 == 2 ? t - 2 : t + 1];
            for (int c = 0; c < 3; c++) tmp[3 * a + c] += out->position[3 * b + c] - out->position[3 * a + c];
            links[a]++;
        }
        float amount = it % 2 ? -0.53f : 0.5f;
        for (int v = 0; v < nv; v++) if (links[v]) for (int c = 0; c < 3; c++) out->position[3 * v + c] += amount * tmp[3 * v + c] / links[v];
    }
    if (pr_mesh_ml(out) < 0)                                          // left-handed images: turn the triangles
        for (int t = 0; t < out->triangles; t++) { int32_t s = out->index[3 * t + 1]; out->index[3 * t + 1] = out->index[3 * t + 2]; out->index[3 * t + 2] = s; }
    for (int t = 0; t < out->triangles; t++) {
        const int32_t *i = out->index + 3 * t;
        const float *a = out->position + 3 * i[0], *b = out->position + 3 * i[1], *c = out->position + 3 * i[2];
        PRVec p = {b[0] - a[0], b[1] - a[1], b[2] - a[2]}, q = {c[0] - a[0], c[1] - a[1], c[2] - a[2]}, n = cross(p, q);
        for (int e = 0; e < 3; e++) { out->normal[3 * i[e]] += (float)n.x; out->normal[3 * i[e] + 1] += (float)n.y; out->normal[3 * i[e] + 2] += (float)n.z; }
    }
    for (int v = 0; v < nv; v++) {
        float *n = out->normal + 3 * v, l = sqrtf(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
        if (l > 0) { n[0] /= l; n[1] /= l; n[2] /= l; } else n[2] = 1;
    }
    status = 1;
done:
    free(sd); free(crop); free(empty); free(f); free(cell); free(tmp); free(links);
    if (!status) pr_mesh_free(out);
    return status;
}

int pr_measure3d(const uint8_t *mask, const PRGrid *g, double *greatest, double *craniocaudal)
{
    PRMesh m;
    *greatest = *craniocaudal = 0;
    if (!pr_mesh(mask, g, 0.4, 0.5, &m)) return 0;
    // The greatest diameter is the greatest width over all directions: 4000 of them, evenly spread over half a
    // sphere, are within 2 degrees of any direction (an error below 0.1 %).
    enum { N = 4000 };
    for (int d = -1; d < N; d++) {
        double z = d < 0 ? 1 : (d + 0.5) / N, r = sqrt(1 - z * z), a = d * M_PI * (3 - sqrt(5.0));
        double x = d < 0 ? 0 : r * cos(a), y = d < 0 ? 0 : r * sin(a), lo = INFINITY, hi = -INFINITY;
        for (int v = 0; v < m.vertices; v++) {
            const float *p = m.position + 3 * v;
            double t = p[0] * x + p[1] * y + p[2] * z;
            if (t < lo) lo = t;
            if (t > hi) hi = t;
        }
        if (d < 0) *craniocaudal = hi - lo;
        if (hi - lo > *greatest) *greatest = hi - lo;
    }
    pr_mesh_free(&m);
    return 1;
}

#pragma mark PI-RADS v2.1

int pr_category(int peripheral, int t2, int dwi, int dce)
{
    if (dwi == PR_X) {                                   // assessment without adequate DWI, both zones
        if (dce == PR_DCE_UNSET || t2 == PR_UNSET) return PR_UNSET;
        if (dce == PR_DCE_X || t2 == PR_X) return PR_X;  // DWI and DCE both missing: staging only
        if (t2 == 3) return dce == PR_DCE_POSITIVE ? 4 : 3;
        return t2;
    }
    if (peripheral) {                                    // DWI is dominant
        if (dwi == PR_UNSET) return PR_UNSET;
        if (dwi != 3) return dwi;
        if (dce == PR_DCE_UNSET) return PR_UNSET;
        return dce == PR_DCE_POSITIVE ? 4 : 3;
    }
    if (t2 == PR_UNSET) return PR_UNSET;                 // transition zone: T2W is dominant
    if (t2 == PR_X) return PR_X;
    if (t2 == 2 || t2 == 3) {
        if (dwi == PR_UNSET) return PR_UNSET;
        if (t2 == 2) return dwi >= 4 ? 3 : 2;
        return dwi == 5 ? 4 : 3;
    }
    return t2;
}
