//
//  PIRStack.m — see PIRStack.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "PIRStack.h"
#import "ViewerController.h"
#if __has_include("ViewerController+ROI.h")      // IsiX keeps the ROI methods in a category
#import "ViewerController+ROI.h"
#endif
#import "DCMPix.h"
#import "DCMView.h"
#import "ROI.h"
#import "Notifications.h"

NSString *const PIRNamePrefix = @"PI-RADS ";
NSString *const PIRNamePZ = @"PI-RADS PZ";
NSString *const PIRNameTZ = @"PI-RADS TZ";

NSString *PIRLesionName(int index) { return [NSString stringWithFormat:@"PI-RADS lesion %d", index + 1]; }

uint32_t PIRColourOf(NSString *name)
{
    static const uint32_t lesion[4] = {0xE53935, 0xFB8C00, 0x8E24AA, 0x00897B};
    if ([name isEqualToString:PIRNamePZ]) return 0xFFD54F;
    if ([name isEqualToString:PIRNameTZ]) return 0x4FC3F7;
    int n = [[name substringFromIndex:MAX((NSInteger)[name length] - 1, 0)] intValue];
    return lesion[n >= 1 && n <= 4 ? n - 1 : 0];
}

id PIRValue(id object, NSString *key)
{
    @try { return [object valueForKey:key]; }
    @catch (NSException *e) { return nil; }
}

#pragma mark - ROIs on one image

// Removed ROIs are kept for a few seconds, each with the address of its viewer: the viewer may hold
// an unowned pointer to one (under the mouse, or last selected) until its next redraw. An ROI's
// curView is never read: it is unowned too.
static NSMutableArray *Graveyard(void)
{
    static NSMutableArray *g = nil;
    if (!g) g = [NSMutableArray array];
    return g;
}

static void RemoveFromList(NSMutableArray *rois, NSIndexSet *idx, ViewerController *viewer)
{
    if (![idx count]) return;
    NSArray *removed = [rois objectsAtIndexes:idx];
    NSValue *owner = [NSValue valueWithPointer:(__bridge const void *)viewer];
    NSMutableArray *entries = [NSMutableArray array];
    for (ROI *r in removed) [entries addObject:@[r, owner]];
    [Graveyard() addObjectsFromArray:entries];
    [rois removeObjectsAtIndexes:idx];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [Graveyard() removeObjectsInArray:entries];
    });
}

void PIRForgetViewer(ViewerController *v)
{
    const void *key = (__bridge const void *)v;
    for (NSArray *entry in Graveyard()) if ([entry[1] pointerValue] == key) [(ROI *)entry[0] setCurView:nil];
}

static NSIndexSet *IndexesNamed(NSArray *list, NSString *name)
{
    return [list indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) {
        return [r type] == tPlain && [[r name] isEqualToString:name];
    }];
}

static NSMutableArray *ListOf(ViewerController *v, long index, DCMPix **pix)
{
    NSArray *perSlice = [v roiList:[v curMovieIndex]], *pixList = [v pixList:[v curMovieIndex]];
    if (index < 0 || index >= (long)[perSlice count] || index >= (long)[pixList count]) return nil;
    if (pix) *pix = pixList[(NSUInteger)index];
    return perSlice[(NSUInteger)index];
}

// Adds the pixels of a brush ROI (its texture may cover only part of the image) to a mask.
static void AddBrush(ROI *r, uint8_t *mask, long w, long h)
{
    unsigned char *t = [r textureBuffer];
    int tw = [r textureWidth], th = [r textureHeight], ox = [r textureUpLeftCornerX], oy = [r textureUpLeftCornerY];
    if (!t || tw <= 0 || th <= 0) return;
    for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
        long X = x + ox, Y = y + oy;
        if (t[y * tw + x] && X >= 0 && Y >= 0 && X < w && Y < h) mask[Y * w + X] = 1;
    }
}

static ROI *NewBrush(const uint8_t *mask, BOOL fullSize, ViewerController *v, DCMPix *pix, NSString *name)
{
    long w = [pix pwidth], h = [pix pheight], any = 0;
    unsigned char *tex = (unsigned char *)malloc((size_t)(w * h));
    if (!tex) return nil;
    for (long p = 0; p < w * h; p++) { tex[p] = mask[p] ? 255 : 0; any |= mask[p]; }
    if (!any && fullSize) tex[0] = 255;            // an ROI is never created empty; taken out below
    ROI *r = nil;
    if (any || fullSize)
        r = [[ROI alloc] initWithTexture:tex textWidth:(int)w textHeight:(int)h textName:name positionX:0 positionY:0
                                spacingX:[pix pixelSpacingX] spacingY:[pix pixelSpacingY] imageOrigin:NSMakePoint([pix originX], [pix originY])];
    free(tex);
    if (!r) return nil;
    [r setPix:pix];
    [r setCurView:[v imageView]];
    [r setName:name];
    uint32_t c = PIRColourOf(name);
    RGBColor colour = {(unsigned short)(((c >> 16) & 255) * 257), (unsigned short)(((c >> 8) & 255) * 257), (unsigned short)((c & 255) * 257)};
    [r setColor:colour];
    [r setOpacity:[name hasPrefix:@"PI-RADS lesion"] ? 0.45 : 0.22];
    [r setDisplayTextualData:NO];                  // the measurements are in the plugin's window
    if (fullSize) {
        unsigned char *t = (unsigned char *)malloc((size_t)(w * h));
        if (!t) return nil;
        for (long p = 0; p < w * h; p++) t[p] = mask[p] ? 255 : 0;
        [r setTexture:t width:(int)w height:(int)h];   // takes ownership of t
    }
    return r;
}

// Changes the pixels of an ROI without replacing the ROI, when the mask fits its texture.
static BOOL UpdateInPlace(ROI *r, const uint8_t *mask, long w, long h)
{
    int tw = [r textureWidth], th = [r textureHeight], ox = [r textureUpLeftCornerX], oy = [r textureUpLeftCornerY];
    if (tw <= 0 || th <= 0 || ![r textureBuffer]) return NO;
    long any = 0;
    for (long p = 0; p < w * h; p++) {
        if (!mask[p]) continue;
        long x = p % w, y = p / w;
        if (x < ox || y < oy || x >= ox + tw || y >= oy + th) return NO;
        any = 1;
    }
    if (!any) return NO;
    unsigned char *t = (unsigned char *)malloc((size_t)tw * (size_t)th);
    if (!t) return NO;
    for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
        long X = x + ox, Y = y + oy;
        t[y * tw + x] = (X >= 0 && Y >= 0 && X < w && Y < h && mask[Y * w + X]) ? 255 : 0;
    }
    [r setTexture:t width:tw height:th];           // takes ownership of t
    return YES;
}

NSMutableData *PIRMaskOnImage(ViewerController *v, long index, NSString *name, BOOL *found)
{
    if (found) *found = NO;
    DCMPix *pix = nil;
    NSArray *list = ListOf(v, index, &pix);
    if (!list || !pix) return nil;
    long w = [pix pwidth], h = [pix pheight];
    NSMutableData *m = [NSMutableData dataWithLength:(NSUInteger)(w * h)];
    for (ROI *r in list) if ([r type] == tPlain && [[r name] isEqualToString:name]) { AddBrush(r, [m mutableBytes], w, h); if (found) *found = YES; }
    return m;
}

void PIRBeginStroke(ViewerController *v, long index, NSString *name, const uint8_t *mask)
{
    DCMPix *pix = nil;
    NSMutableArray *list = ListOf(v, index, &pix);
    if (!list) return;
    ROI *r = NewBrush(mask, YES, v, pix, name);
    if (!r) return;
    RemoveFromList(list, IndexesNamed(list, name), v);
    [list addObject:r];
}

void PIRPutMaskOnImage(ViewerController *v, long index, NSString *name, const uint8_t *mask)
{
    DCMPix *pix = nil;
    NSMutableArray *list = ListOf(v, index, &pix);
    if (!list) return;
    NSIndexSet *old = IndexesNamed(list, name);
    if ([old count] == 1) {
        ROI *r = list[[old firstIndex]];
        if (UpdateInPlace(r, mask, [pix pwidth], [pix pheight])) {
            [[NSNotificationCenter defaultCenter] postNotificationName:OsirixROIChangeNotification object:r userInfo:nil];
            return;
        }
    }
    RemoveFromList(list, old, v);
    ROI *r = NewBrush(mask, NO, v, pix, name);
    if (r) [list addObject:r];
}

void PIRRemoveNamed(ViewerController *v, NSString *name)
{
    for (NSMutableArray *list in [v roiList:[v curMovieIndex]]) RemoveFromList(list, IndexesNamed(list, name), v);
    [v needsDisplayUpdate];
}

static NSIndexSet *IndexesOfPlugin(NSArray *list)
{
    return [list indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) { return [[r name] hasPrefix:PIRNamePrefix]; }];
}

long PIRRemoveAll(ViewerController *v)
{
    long images = 0;
    for (long m = 0; m < MAX(1, (long)[v maxMovieIndex]); m++)
        for (NSMutableArray *list in [v roiList:m]) {
            NSIndexSet *idx = IndexesOfPlugin(list);
            if (![idx count]) continue;
            images++;
            RemoveFromList(list, idx, v);
        }
    if (images) [v needsDisplayUpdate];
    return images;
}

BOOL PIRHasAny(ViewerController *v)
{
    for (long m = 0; m < MAX(1, (long)[v maxMovieIndex]); m++)
        for (NSArray *list in [v roiList:m]) if ([IndexesOfPlugin(list) count]) return YES;
    return NO;
}

BOOL PIRHasNamed(ViewerController *v, NSString *name)
{
    for (NSArray *list in [v roiList:[v curMovieIndex]]) if ([IndexesNamed(list, name) count]) return YES;
    return NO;
}

#pragma mark - Volume

@interface PIRStack ()
{
    PRGrid _grid;
}
@property (weak, readwrite) ViewerController *viewer;
@property (strong) NSArray *pixels;                    // the DCMPix objects, in the viewer's order
@property (strong) NSArray<NSNumber *> *slices;        // slice of each of them
@end

@implementation PIRStack

- (PRGrid)grid { return _grid; }

+ (PIRStack *)stackOfViewer:(ViewerController *)viewer error:(NSString **)error
{
#define FAIL(s) do { if (error) *error = (s); return nil; } while (0)
    NSArray *pixList = [[viewer pixList:[viewer curMovieIndex]] copy];
    if ([pixList count] < 2) FAIL(@"This series has a single image.");
    DCMPix *first = pixList[0];
    double o[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1};
    [first orientationDouble:o];
    double n[3] = {o[1] * o[5] - o[2] * o[4], o[2] * o[3] - o[0] * o[5], o[0] * o[4] - o[1] * o[3]};
    long w = [first pwidth], h = [first pheight];
    NSMutableArray<NSNumber *> *at = [NSMutableArray array];
    for (DCMPix *p in pixList) {
        double q[9] = {0};
        [p orientationDouble:q];
        double same = q[0] * o[0] + q[1] * o[1] + q[2] * o[2] + q[3] * o[3] + q[4] * o[4] + q[5] * o[5];
        if ([p pwidth] != w || [p pheight] != h || same < 1.99) FAIL(@"The images of this series differ in size or orientation.");
        [at addObject:@([p originX] * n[0] + [p originY] * n[1] + [p originZ] * n[2])];
    }
    NSMutableArray<NSNumber *> *levels = [NSMutableArray array];
    for (NSNumber *t in [at sortedArrayUsingSelector:@selector(compare:)])
        if (![levels count] || [t doubleValue] - [[levels lastObject] doubleValue] > 0.05) [levels addObject:t];
    if ([levels count] < 2) FAIL(@"The images of this series have no distinct positions.");
    double lo = [levels[0] doubleValue], step = ([[levels lastObject] doubleValue] - lo) / ([levels count] - 1);
    for (NSUInteger k = 0; k < [levels count]; k++)
        if (fabs([levels[k] doubleValue] - lo - step * k) > 0.25 * step) FAIL(@"The images of this series are not evenly spaced.");
    PIRStack *s = [[PIRStack alloc] init];
    s.viewer = viewer;
    s.pixels = pixList;
    NSMutableArray *slices = [NSMutableArray array];
    DCMPix *low = nil, *high = nil;
    for (NSUInteger i = 0; i < [pixList count]; i++) {
        long k = lrint(([at[i] doubleValue] - lo) / step);
        [slices addObject:@(k)];
        if (k == 0 && !low) low = pixList[i];
        if (k == (long)[levels count] - 1 && !high) high = pixList[i];
    }
    s.slices = slices;
    double sx = [first pixelSpacingX] > 0 ? [first pixelSpacingX] : 1, sy = [first pixelSpacingY] > 0 ? [first pixelSpacingY] : 1, m = [levels count] - 1;
    PRGrid g;
    g.w = (int)w; g.h = (int)h; g.n = (int)[levels count];
    g.origin = (PRVec){[low originX], [low originY], [low originZ]};
    g.ax = (PRVec){o[0] * sx, o[1] * sx, o[2] * sx};
    g.ay = (PRVec){o[3] * sy, o[4] * sy, o[5] * sy};
    g.az = (PRVec){([high originX] - [low originX]) / m, ([high originY] - [low originY]) / m, ([high originZ] - [low originZ]) / m};
    s->_grid = g;
    return s;
#undef FAIL
}

- (NSData *)images
{
    size_t plane = (size_t)_grid.w * (size_t)_grid.h;
    NSMutableData *d = [NSMutableData dataWithLength:plane * (size_t)_grid.n * sizeof(float)];
    float *dst = [d mutableBytes];
    if (!dst) return nil;
    for (NSUInteger i = 0; i < [self.pixels count]; i++) {
        float *src = [(DCMPix *)self.pixels[i] fImage];
        if (!src || [(DCMPix *)self.pixels[i] isRGB]) return nil;
        memcpy(dst + (size_t)[self.slices[i] longValue] * plane, src, plane * sizeof(float));
    }
    return d;
}

- (NSMutableData *)maskNamed:(NSString *)name
{
    ViewerController *v = self.viewer;
    NSArray *perSlice = [v roiList:[v curMovieIndex]];
    size_t plane = (size_t)_grid.w * (size_t)_grid.h;
    NSMutableData *d = nil;
    for (NSUInteger i = 0; i < [perSlice count] && i < [self.slices count]; i++)
        for (ROI *r in perSlice[i]) {
            if ([r type] != tPlain || ![[r name] isEqualToString:name]) continue;
            if (!d) d = [NSMutableData dataWithLength:plane * (size_t)_grid.n];
            AddBrush(r, (uint8_t *)[d mutableBytes] + (size_t)[self.slices[i] longValue] * plane, _grid.w, _grid.h);
        }
    return d;
}

- (BOOL)putMask:(const uint8_t *)mask named:(NSString *)name
{
    ViewerController *v = self.viewer;
    if (!v) return NO;
    size_t plane = (size_t)_grid.w * (size_t)_grid.h;
    PIRRemoveNamed(v, name);
    NSMutableIndexSet *done = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < [self.slices count]; i++) {
        NSUInteger k = [self.slices[i] unsignedIntegerValue];
        if ([done containsIndex:k]) continue;          // several images at one position: the first of them
        [done addIndex:k];
        PIRPutMaskOnImage(v, (long)i, name, mask + k * plane);
    }
    [v needsDisplayUpdate];
    return YES;
}

- (long)imageNumberOfSlice:(int)slice
{
    NSUInteger i = [self.slices indexOfObject:@(slice)];
    return i == NSNotFound ? 0 : (long)i + 1;
}

- (int)sliceOfImage:(long)index { return index >= 0 && index < (long)[self.slices count] ? [self.slices[(NSUInteger)index] intValue] : -1; }

@end
