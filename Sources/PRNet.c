//
//  PRNet.c — see PRNet.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#include "PRNet.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <Accelerate/Accelerate.h>
#else
#include <cblas.h>
#endif

enum { LEVELS = 5, TENSORS = LEVELS * 5 + 5 + LEVELS * 2 };

typedef struct {
    int transposed, cin, cout, k;       // k: 1 or 3
    float slope;                        // PReLU slope; 1 = no activation
    float *w;                           // cout x (cin * k^3)
    float *b;                           // cout
} Conv;

struct PRNet { Conv c[TENSORS]; };

static const int kWidth[LEVELS + 1] = {16, 32, 64, 128, 256, 512};

void prnet_free(PRNet *net)
{
    if (!net) return;
    for (int i = 0; i < TENSORS; i++) { free(net->c[i].w); free(net->c[i].b); }
    free(net);
}

static int read_conv(FILE *f, Conv *c)
{
    int32_t h[4];
    float slope;
    if (fread(h, 4, 4, f) != 4 || fread(&slope, 4, 1, f) != 1) return 0;
    if (h[0] < 0 || h[0] > 1 || h[1] < 1 || h[1] > 1024 || h[2] < 1 || h[2] > 1024 || (h[3] != 1 && h[3] != 3)) return 0;
    c->transposed = h[0]; c->cin = h[1]; c->cout = h[2]; c->k = h[3]; c->slope = slope;
    size_t per = (size_t)c->cin * (size_t)(c->k * c->k * c->k), n = per * (size_t)c->cout;
    float *scale = malloc(sizeof(float) * (size_t)c->cout);
    int8_t *q = malloc(n);
    c->b = malloc(sizeof(float) * (size_t)c->cout);
    c->w = malloc(sizeof(float) * n);
    int ok = scale && q && c->b && c->w && fread(scale, 4, (size_t)c->cout, f) == (size_t)c->cout
             && fread(c->b, 4, (size_t)c->cout, f) == (size_t)c->cout && fread(q, 1, n, f) == n;
    if (ok)
        for (int o = 0; o < c->cout; o++)
            for (size_t i = 0; i < per; i++) c->w[(size_t)o * per + i] = scale[o] * (float)q[(size_t)o * per + i];
    free(scale); free(q);
    return ok;
}

// The shape every tensor must have, so that a damaged file is refused instead of read out of bounds.
static int expected(int i, Conv *e)
{
    memset(e, 0, sizeof *e);
    e->k = 3;
    if (i < LEVELS * 5) {
        int l = i / 5, u = i % 5, in = l ? kWidth[l - 1] : 1;
        e->cout = kWidth[l]; e->cin = (u == 0 || u == 4) ? in : kWidth[l];
        return 1;
    }
    i -= LEVELS * 5;
    if (i < 5) {
        e->cout = 512; e->cin = (i == 0 || i == 4) ? 256 : 512;
        if (i == 4) e->k = 1;
        return 1;
    }
    i -= 5;
    int l = LEVELS - 1 - i / 2, out = l ? kWidth[l - 1] : 3;
    if (i % 2 == 0) { e->transposed = 1; e->cin = l == LEVELS - 1 ? 256 + 512 : 2 * kWidth[l]; }
    else e->cin = out;
    e->cout = out;
    return 1;
}

PRNet *prnet_load(const char *path, char *err, int errlen)
{
    FILE *f = fopen(path, "rb");
    if (!f) { snprintf(err, (size_t)errlen, "the model file cannot be opened"); return NULL; }
    char magic[8];
    PRNet *net = calloc(1, sizeof *net);
    int ok = net && fread(magic, 1, 8, f) == 8 && !memcmp(magic, "PRNET001", 8);
    for (int i = 0; ok && i < TENSORS; i++) {
        Conv e;
        expected(i, &e);
        ok = read_conv(f, &net->c[i]) && net->c[i].transposed == e.transposed && net->c[i].cin == e.cin
             && net->c[i].cout == e.cout && net->c[i].k == e.k;
    }
    fclose(f);
    if (!ok) { snprintf(err, (size_t)errlen, "the model file is damaged"); prnet_free(net); return NULL; }
    return net;
}

static void finish(const Conv *c, float *x, long n)
{
    for (int o = 0; o < c->cout; o++) {
        float *p = x + (long)o * n, b = c->b[o], s = c->slope;
        if (s == 1.0f) for (long i = 0; i < n; i++) p[i] += b;
        else for (long i = 0; i < n; i++) { float v = p[i] + b; p[i] = v > 0 ? v : v * s; }
    }
}

// x: cin x n^3 -> y: cout x m^3, m = n / stride. Padding 1 for k = 3, 0 for k = 1.
static int conv3(const Conv *c, const float *x, int n, int stride, float *y)
{
    int m = n / stride, k = c->k, r = k / 2;
    long rows = (long)c->cin * k * k * k, plane = (long)m * m, vol = plane * m, in3 = (long)n * n * n;
    float *col = malloc(sizeof(float) * (size_t)(rows * plane));
    if (!col) return -1;
    for (int d = 0; d < m; d++) {                       // one output plane at a time
        float *dst = col;
        for (int ch = 0; ch < c->cin; ch++) {
            const float *src = x + (long)ch * in3;
            for (int a = -r; a <= r; a++) for (int b = -r; b <= r; b++) for (int e = -r; e <= r; e++, dst += plane) {
                int z = d * stride + a;
                if (z < 0 || z >= n) { memset(dst, 0, sizeof(float) * (size_t)plane); continue; }
                for (int i = 0; i < m; i++) {
                    float *row = dst + (long)i * m;
                    int yy = i * stride + b;
                    if (yy < 0 || yy >= n) { memset(row, 0, sizeof(float) * (size_t)m); continue; }
                    const float *s = src + ((long)z * n + yy) * n;
                    if (stride == 1) {
                        int lo = e < 0 ? -e : 0, hi = e > 0 ? n - e : n;
                        for (int j = 0; j < lo; j++) row[j] = 0;
                        memcpy(row + lo, s + lo + e, sizeof(float) * (size_t)(hi - lo));
                        for (int j = hi; j < m; j++) row[j] = 0;
                    } else {
                        for (int j = 0; j < m; j++) { int xx = j * stride + e; row[j] = (xx < 0 || xx >= n) ? 0 : s[xx]; }
                    }
                }
            }
        }
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, c->cout, (int)plane, (int)rows, 1.0f, c->w, (int)rows,
                    col, (int)plane, 0.0f, y + (long)d * plane, (int)vol);
    }
    free(col);
    finish(c, y, vol);
    return 0;
}

// Transposed convolution, stride 2, padding 1, output padding 1: m = 2 n.
static int conv3_up(const Conv *c, const float *x, int n, float *y)
{
    int m = 2 * n;
    long rows = (long)c->cout * 27, plane = (long)n * n, in3 = plane * n, m2 = (long)m * m, vol = m2 * m;
    // weights are stored cout x (cin x 27); the product needs (cout x 27) x cin
    float *wt = malloc(sizeof(float) * (size_t)(rows * c->cin)), *col = malloc(sizeof(float) * (size_t)(rows * plane));
    if (!wt || !col) { free(wt); free(col); return -1; }
    for (int o = 0; o < c->cout; o++) for (int i = 0; i < c->cin; i++) for (int t = 0; t < 27; t++)
        wt[((long)o * 27 + t) * c->cin + i] = c->w[((long)o * c->cin + i) * 27 + t];
    memset(y, 0, sizeof(float) * (size_t)(vol * c->cout));
    for (int d = 0; d < n; d++) {
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, (int)rows, (int)plane, c->cin, 1.0f, wt, c->cin,
                    x + (long)d * plane, (int)in3, 0.0f, col, (int)plane);
        const float *src = col;
        for (int o = 0; o < c->cout; o++) for (int a = -1; a <= 1; a++) for (int b = -1; b <= 1; b++) for (int e = -1; e <= 1; e++, src += plane) {
            int z = 2 * d + a;
            if (z < 0) continue;
            for (int i = 0; i < n; i++) {
                int yy = 2 * i + b;
                if (yy < 0) continue;
                float *row = y + (long)o * vol + (long)z * m2 + (long)yy * m;
                const float *s = src + (long)i * n;
                for (int j = (e < 0 ? 1 : 0); j < n; j++) row[2 * j + e] += s[j];
            }
        }
    }
    free(wt); free(col);
    finish(c, y, vol);
    return 0;
}

static float *channels(int c, int n) { return malloc(sizeof(float) * (size_t)c * (size_t)n * (size_t)n * (size_t)n); }

// 4 convolutions plus the residual one. Returns the new activations (caller frees), NULL on failure.
static float *res_unit(const Conv *c, const float *x, int n, int stride)
{
    int m = n / stride;
    long total = (long)c->cout * m * m * m;
    float *a = channels(c->cout, m), *b = channels(c->cout, m);
    int bad = !a || !b || conv3(&c[0], x, n, stride, a);
    for (int u = 1; !bad && u < 4; u++) {
        bad = conv3(&c[u], a, m, 1, b);
        float *t = a; a = b; b = t;
    }
    if (!bad) bad = conv3(&c[4], x, n, stride, b);
    if (!bad) for (long i = 0; i < total; i++) a[i] += b[i];
    free(b);
    if (bad) { free(a); return NULL; }
    return a;
}

int prnet_run(const PRNet *net, const float *in, float *out)
{
    float *skip[LEVELS] = {0}, *x = NULL;
    int n = PRNET_PATCH, status = -1;
    for (int l = 0; l < LEVELS; l++) {
        skip[l] = res_unit(&net->c[l * 5], l ? skip[l - 1] : in, n, 2);
        if (!skip[l]) goto done;
        n /= 2;
    }
    x = res_unit(&net->c[LEVELS * 5], skip[LEVELS - 1], n, 1);
    if (!x) goto done;
    int width = 512;
    for (int l = LEVELS - 1; l >= 0; l--) {
        const Conv *up = &net->c[LEVELS * 5 + 5 + (LEVELS - 1 - l) * 2];
        long n3 = (long)n * n * n;
        float *cat = channels(kWidth[l] + width, n), *a = channels(up->cout, 2 * n), *b = channels(up->cout, 2 * n);
        int bad = !cat || !a || !b;
        if (!bad) {
            memcpy(cat, skip[l], sizeof(float) * (size_t)(n3 * kWidth[l]));
            memcpy(cat + n3 * kWidth[l], x, sizeof(float) * (size_t)(n3 * width));
            bad = conv3_up(up, cat, n, a) || conv3(up + 1, a, 2 * n, 1, b);
        }
        if (!bad) for (long i = 0; i < n3 * 8 * up->cout; i++) a[i] += b[i];
        free(cat); free(b); free(x);
        x = a;
        if (bad) goto done;
        n *= 2;
        width = up->cout;
    }
    memcpy(out, x, sizeof(float) * 3 * (size_t)n * (size_t)n * (size_t)n);
    status = 0;
done:
    for (int l = 0; l < LEVELS; l++) free(skip[l]);
    free(x);
    return status;
}
