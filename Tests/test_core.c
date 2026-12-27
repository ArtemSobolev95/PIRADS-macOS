// Tests of the plugin's C core that need no images: scoring rules, sectors, measurements, surface.
//   Mac:   clang -O2 -I../Sources test_core.c ../Sources/PRCore.c ../Sources/PRNet.c -framework Accelerate -o /tmp/t && /tmp/t
//   Linux: gcc   -O2 -I../Sources test_core.c ../Sources/PRCore.c ../Sources/PRNet.c -lopenblas -lm -o /tmp/t && /tmp/t
#include "PRCore.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int failed;
#define CHECK(x) do { if (!(x)) { failed++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

static void ball(uint8_t *m, const PRGrid *g, PRVec c, double r, int v)
{
    for (int k = 0; k < g->n; k++) for (int j = 0; j < g->h; j++) for (int i = 0; i < g->w; i++) {
        PRVec p = pr_position(g, i, j, k);
        if (hypot(hypot(p.x - c.x, p.y - c.y), p.z - c.z) <= r) m[(k * g->h + j) * g->w + i] = (uint8_t)v;
    }
}

int main(void)
{
    // PI-RADS v2.1 assessment tables
    CHECK(pr_category(1, 5, 3, PR_DCE_NEGATIVE) == 3); CHECK(pr_category(1, 1, 3, PR_DCE_POSITIVE) == 4);
    CHECK(pr_category(1, 2, 3, PR_DCE_X) == 3);        CHECK(pr_category(1, 2, 4, PR_DCE_NEGATIVE) == 4);
    CHECK(pr_category(0, 2, 3, PR_DCE_X) == 2);        CHECK(pr_category(0, 2, 4, PR_DCE_X) == 3);
    CHECK(pr_category(0, 3, 4, PR_DCE_POSITIVE) == 3); CHECK(pr_category(0, 3, 5, PR_DCE_X) == 4);
    CHECK(pr_category(0, 4, 1, PR_DCE_X) == 4);        CHECK(pr_category(0, 1, 5, PR_DCE_X) == 1);
    CHECK(pr_category(1, 3, PR_X, PR_DCE_POSITIVE) == 4); CHECK(pr_category(1, 3, PR_X, PR_DCE_NEGATIVE) == 3);
    CHECK(pr_category(1, 4, PR_X, PR_DCE_X) == PR_X);  CHECK(pr_category(1, 3, PR_UNSET, PR_DCE_X) == PR_UNSET);
    CHECK(pr_category(1, 3, 3, PR_DCE_UNSET) == PR_UNSET);

    int sectors = 0, prostate = 0;
    for (int s = 0; s < PR_SECTOR_SLOTS; s++) if (pr_sector_valid(s)) {
        sectors++; prostate += s < 42;
        long area = 0;                        // each sector is on the map, on its own side of the figure
        for (int j = 0; j < 400; j++) for (int i = 0; i < 400; i++) if (pr_map_hit((i + 0.5) / 400, (j + 0.5) / 400) == s) {
            area++;
            if (s != PR_SPHINCTER && abs(i - 315) > 2) CHECK((s % 2 == PR_LEFT) == (i > 315));
        }
        CHECK(area > 8);
    }
    CHECK(sectors == 41 && prostate == 38);

    // A gland of 25 mm radius with a 20 mm lesion (diameter) in the left posterior peripheral zone, images
    // running up or down and shown from either side.
    for (int flip = 0; flip < 4; flip++) {
        PRGrid g = {160, 160, 24, {0, 0, 0}, {0.5, 0, 0}, {0, 0.5, 0}, {0, 0, 3}};
        if (flip & 1) g.az.z = -3;
        if (flip & 2) g.ax.x = -0.5;
        PRVec mid = pr_position(&g, 79.5, 79.5, 11.5), at = {mid.x + 15, mid.y + 12, mid.z};
        size_t size = (size_t)g.w * g.h * g.n;
        uint8_t *gland = calloc(size, 1), *lesion = calloc(size, 1);
        ball(gland, &g, mid, 25, PR_PERIPHERAL);
        ball(gland, &g, (PRVec){mid.x, mid.y - 5, mid.z}, 13, PR_CENTRAL);
        ball(lesion, &g, at, 10, 1);
        PRMeasure m;
        pr_measure(lesion, &g, &m);
        CHECK(fabs(m.longAxis - 20) < 1.2 && fabs(m.shortAxis - 20) < 1.2 && fabs(m.ml - 4.19) < 0.25);
        double most, cc;
        CHECK(pr_measure3d(lesion, &g, &most, &cc) && fabs(most - 20) < 1.5 && fabs(cc - 20) < 3);   // the tips fall between two images
        PRLocation l;
        CHECK(pr_locate(lesion, &g, gland, &g, &l));
        CHECK(l.peripheral > 0.5 && (l.sectors >> pr_sector(PR_MID, PR_PZPL, PR_LEFT) & 1));
        for (int s = 0; s < 42; s += 2) CHECK(!(l.sectors >> s & 1));          // nothing on the right
        PRMesh s;
        CHECK(pr_mesh(gland, &g, 0.8, 1.0, &s));
        CHECK(fabs(pr_mesh_ml(&s) - 65.4) < 3);                                // 4/3 pi 25^3
        double out = 0;
        for (int i = 0; i < s.vertices; i++) out += s.normal[3 * i] * (s.position[3 * i] - mid.x) + s.normal[3 * i + 1] * (s.position[3 * i + 1] - mid.y) + s.normal[3 * i + 2] * (s.position[3 * i + 2] - mid.z);
        CHECK(out / s.vertices > 20);                                          // normals point outwards
        pr_mesh_free(&s);
        // A coarse ADC grid, and back
        PRGrid a = {100, 100, 24, pr_position(&g, 0, 0, 0), {0.8, 0, 0}, {0, 0.8, 0}, g.az};
        if (flip & 2) a.ax.x = -0.8;
        uint8_t *onADC = calloc((size_t)a.w * a.h * a.n, 1), *back = calloc(size, 1);
        pr_transfer(lesion, &g, &a, onADC);
        pr_transfer(onADC, &a, &g, back);
        PRMeasure b;
        pr_measure(back, &g, &b);
        CHECK(fabs(b.ml - m.ml) < 0.4 && fabs(b.centre.x - at.x) < 0.7 && fabs(b.centre.y - at.y) < 0.7);
        free(gland); free(lesion); free(onADC); free(back);
    }
    // Edges: empty masks, a single voxel, a region at the border of the images
    PRGrid t = {32, 32, 8, {0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 3}};
    uint8_t *e = calloc(32 * 32 * 8, 1);
    PRMeasure m; PRMesh s; PRLocation l; PRGlandSize z;
    pr_measure(e, &t, &m); CHECK(m.voxels == 0 && m.slice == -1);
    CHECK(!pr_mesh(e, &t, 0.4, 0.5, &s)); CHECK(!pr_locate(e, &t, e, &t, &l));
    pr_gland_size(e, &t, &z); CHECK(z.tr == 0);
    e[0] = 1;
    pr_measure(e, &t, &m); CHECK(m.voxels == 1 && fabs(m.longAxis - sqrt(2)) < 1e-6);
    if (pr_mesh(e, &t, 0.4, 0.5, &s)) pr_mesh_free(&s);
    CHECK(pr_locate(e, &t, e, &t, &l));
    memset(e, 1, 32 * 32 * 8);
    CHECK(pr_mesh(e, &t, 1, 1, &s)); pr_mesh_free(&s);
    free(e);
    char err[100];
    CHECK(!prnet_load("/nonexistent", err, 100));
    printf(failed ? "%d checks failed\n" : "all checks passed\n", failed);
    return failed != 0;
}
