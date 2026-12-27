//
//  PIRModelView.m — see PIRModelView.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "PIRModelView.h"
#import <Metal/Metal.h>
#import <simd/simd.h>

@implementation PIRSurface
@end

static NSColor *Colour(uint32_t c) { return [NSColor colorWithSRGBRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1]; }

@interface PIRModelView ()
@property (strong) SCNNode *turn, *model, *eye;       // turn: the rotation; model: centred in it
@property (strong) NSMutableArray<SCNMaterial *> *glass;
@property (assign) double reach;                     // half the size of the model, mm
@property (assign) simd_quatf attitude;
@end

@implementation PIRModelView

- (instancetype)initWithFrame:(NSRect)frame options:(NSDictionary<NSString *, id> *)options
{
    if ((self = [super initWithFrame:frame options:options])) {
        _opacity = 0.3;
        _reach = 30;
        SCNScene *scene = [SCNScene scene];
        self.turn = [SCNNode node];
        [scene.rootNode addChildNode:self.turn];
        self.eye = [SCNNode node];
        self.eye.camera = [SCNCamera camera];
        self.eye.camera.usesOrthographicProjection = YES;
        self.eye.camera.zNear = 1;
        self.eye.camera.zFar = 1000;
        self.eye.position = SCNVector3Make(0, 0, 400);
        [scene.rootNode addChildNode:self.eye];
        SCNNode *lamp = [SCNNode node];
        lamp.light = [SCNLight light];
        lamp.light.type = SCNLightTypeDirectional;
        lamp.light.intensity = 850;
        lamp.eulerAngles = SCNVector3Make(-0.5, -0.4, 0);        // from the upper left, in front
        [scene.rootNode addChildNode:lamp];
        SCNNode *fill = [SCNNode node];
        fill.light = [SCNLight light];
        fill.light.type = SCNLightTypeAmbient;
        fill.light.intensity = 420;
        [scene.rootNode addChildNode:fill];
        scene.background.contents = [NSColor blackColor];
        self.scene = scene;
        self.pointOfView = self.eye;
        self.allowsCameraControl = NO;
        self.antialiasingMode = SCNAntialiasingModeMultisampling4X;
        self.attitude = simd_quaternion(0.0f, simd_make_float3(0, 1, 0));
        [self resetZoom];
    }
    return self;
}

- (BOOL)hasModel { return self.model != nil; }

- (void)setOpacity:(double)opacity
{
    _opacity = MAX(0.05, MIN(1, opacity));
    for (SCNMaterial *m in self.glass) m.transparency = _opacity;
}

- (SCNNode *)textNode:(NSString *)s at:(SCNVector3)p colour:(NSColor *)colour size:(double)size
{
    SCNText *t = [SCNText textWithString:s extrusionDepth:0];
    t.font = [NSFont boldSystemFontOfSize:20];
    t.flatness = 0.3;
    t.firstMaterial.diffuse.contents = colour;
    t.firstMaterial.lightingModelName = SCNLightingModelConstant;
    t.firstMaterial.readsFromDepthBuffer = NO;               // never hidden inside the model
    SCNNode *n = [SCNNode nodeWithGeometry:t];
    SCNVector3 lo, hi;
    [n getBoundingBoxMin:&lo max:&hi];
    n.pivot = SCNMatrix4MakeTranslation((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, 0);
    n.scale = SCNVector3Make(size / 20, size / 20, size / 20);
    n.position = p;
    n.renderingOrder = 50;
    n.constraints = @[[SCNBillboardConstraint billboardConstraint]];
    return n;
}

- (void)setSurfaces:(NSArray<PIRSurface *> *)surfaces
{
    [self.model removeFromParentNode];
    self.model = nil;
    self.glass = [NSMutableArray array];
    if (![surfaces count]) return;
    SCNNode *model = [SCNNode node];
    PIRSurface *gland = surfaces[0];
    SCNVector3 c = SCNVector3Make((gland.low.x + gland.high.x) / 2, (gland.low.y + gland.high.y) / 2, (gland.low.z + gland.high.z) / 2);
    double hx = (gland.high.x - gland.low.x) / 2, hy = (gland.high.y - gland.low.y) / 2, hz = (gland.high.z - gland.low.z) / 2;
    int order = 10;
    for (PIRSurface *s in surfaces) {
        SCNMaterial *m = [SCNMaterial material];
        m.lightingModelName = SCNLightingModelBlinn;
        m.diffuse.contents = Colour(s.colour);
        m.specular.contents = [NSColor colorWithWhite:s.glass ? 0.25 : 0.35 alpha:1];
        m.shininess = 0.4;
        if (s.glass) {
            m.transparency = self.opacity;
            m.transparencyMode = SCNTransparencyModeDualLayer;   // both walls, without the triangles' own order showing
            m.writesToDepthBuffer = NO;
            [self.glass addObject:m];
        } else m.doubleSided = YES;
        s.geometry.materials = @[m];
        SCNNode *n = [SCNNode nodeWithGeometry:s.geometry];
        n.renderingOrder = s.glass ? order-- + 20 : 0;           // the lesions first, then the glass, the inner one before the outer
        [model addChildNode:n];
        if (s.label) [model addChildNode:[self textNode:s.label at:s.centre colour:[NSColor whiteColor] size:7]];
    }
    // Patient directions around the prostate. Scene axes: x the patient's left, y up (superior), z anterior.
    NSColor *grey = [NSColor colorWithSRGBRed:0.45 green:0.65 blue:0.95 alpha:1];
    double g = 7;
    [model addChildNode:[self textNode:@"L" at:SCNVector3Make(c.x + hx + g, c.y, c.z) colour:grey size:6]];
    [model addChildNode:[self textNode:@"R" at:SCNVector3Make(c.x - hx - g, c.y, c.z) colour:grey size:6]];
    [model addChildNode:[self textNode:@"S" at:SCNVector3Make(c.x, c.y + hy + g, c.z) colour:grey size:6]];
    [model addChildNode:[self textNode:@"I" at:SCNVector3Make(c.x, c.y - hy - g, c.z) colour:grey size:6]];
    [model addChildNode:[self textNode:@"A" at:SCNVector3Make(c.x, c.y, c.z + hz + g) colour:grey size:6]];
    [model addChildNode:[self textNode:@"P" at:SCNVector3Make(c.x, c.y, c.z - hz - g) colour:grey size:6]];
    model.position = SCNVector3Make(-c.x, -c.y, -c.z);
    [self.turn addChildNode:model];
    self.model = model;
    self.reach = sqrt(hx * hx + hy * hy + hz * hz) + 6;
    [self resetZoom];
    [self apply];
}

- (void)apply { self.turn.simdOrientation = self.attitude; }

- (void)resetZoom
{
    self.eye.position = SCNVector3Make(0, 0, 400);
    NSSize s = [self bounds].size;
    self.eye.camera.orthographicScale = self.reach * (s.width > 1 ? MAX(1, s.height / s.width) : 1);
}

static simd_quatf Attitude(PIRViewPoint p)
{
    const float q = (float)M_PI_2;
    simd_float3 x = simd_make_float3(1, 0, 0), y = simd_make_float3(0, 1, 0);
    switch (p) {
        case PIRViewPosterior: return simd_quaternion(2 * q, y);
        case PIRViewRight: return simd_quaternion(q, y);         // the patient's right side towards the viewer
        case PIRViewLeft: return simd_quaternion(-q, y);
        case PIRViewSuperior: return simd_quaternion(q, x);
        case PIRViewInferior: return simd_quaternion(-q, x);
        default: return simd_quaternion(0.0f, y);
    }
}

- (void)show:(PIRViewPoint)point
{
    self.attitude = Attitude(point);
    [self resetZoom];
    [self apply];
}

#pragma mark Mouse

- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)mouseDown:(NSEvent *)e {}
- (void)mouseDragged:(NSEvent *)e
{
    if ([e modifierFlags] & NSEventModifierFlagShift) { [self pan:e]; return; }
    float k = 0.01f;
    simd_quatf dx = simd_quaternion((float)[e deltaX] * k, simd_make_float3(0, 1, 0)), dy = simd_quaternion((float)[e deltaY] * k, simd_make_float3(1, 0, 0));
    self.attitude = simd_normalize(simd_mul(simd_mul(dx, dy), self.attitude));
    [self apply];
}
- (void)rightMouseDragged:(NSEvent *)e { [self pan:e]; }
- (void)pan:(NSEvent *)e
{
    double mm = 2 * self.eye.camera.orthographicScale / MAX(1, NSHeight([self bounds]));
    SCNVector3 p = self.eye.position;
    self.eye.position = SCNVector3Make(p.x - [e deltaX] * mm, p.y + [e deltaY] * mm, p.z);
}
- (void)zoomBy:(double)f { self.eye.camera.orthographicScale = MAX(5, MIN(200, self.eye.camera.orthographicScale * f)); }
- (void)scrollWheel:(NSEvent *)e { [self zoomBy:exp(-[e scrollingDeltaY] * ([e hasPreciseScrollingDeltas] ? 0.005 : 0.05))]; }
- (void)magnifyWithEvent:(NSEvent *)e { [self zoomBy:1 / MAX(0.5, 1 + [e magnification])]; }

#pragma mark Pictures

- (CGImageRef)newPicture:(CGSize)size attitude:(simd_quatf)attitude scale:(double)scale white:(BOOL)white caption:(NSString *)caption
{
    if (!self.model) return NULL;
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    id background = self.scene.background.contents;
    double oldScale = self.eye.camera.orthographicScale;
    self.scene.background.contents = white ? [NSColor whiteColor] : [NSColor blackColor];
    self.turn.simdOrientation = attitude;
    self.eye.camera.orthographicScale = scale;
    [SCNTransaction commit];
    [SCNTransaction flush];
    SCNRenderer *r = [SCNRenderer rendererWithDevice:self.device ?: MTLCreateSystemDefaultDevice() options:nil];
    r.scene = self.scene;
    r.pointOfView = self.eye;
    NSImage *shot = [r snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    self.scene.background.contents = background;
    self.eye.camera.orthographicScale = oldScale;
    [self apply];
    [SCNTransaction commit];
    CGImageRef picture = [shot CGImageForProposedRect:NULL context:nil hints:nil];
    if (!picture) return NULL;
    size_t w = (size_t)size.width, h = (size_t)size.height;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!c) return NULL;
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), picture);
    if ([caption length]) {
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:c flipped:NO]];
        NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:MAX(11, h / 48.0)],
                            NSForegroundColorAttributeName: white ? [NSColor colorWithWhite:0.2 alpha:1] : [NSColor colorWithWhite:0.85 alpha:1]};
        NSSize t = [caption boundingRectWithSize:NSMakeSize(w - 28, h) options:NSStringDrawingUsesLineFragmentOrigin attributes:a].size;
        [caption drawWithRect:NSMakeRect(14, 10, w - 28, ceil(t.height)) options:NSStringDrawingUsesLineFragmentOrigin attributes:a];
        [NSGraphicsContext restoreGraphicsState];
    }
    CGImageRef out = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return out;
}

- (CGImageRef)newPicture:(CGSize)size turned:(double)degrees white:(BOOL)white caption:(NSString *)caption
{
    // Around the patient's craniocaudal axis, before the rotation the user has given the model.
    simd_quatf q = simd_mul(self.attitude, simd_quaternion((float)(degrees * M_PI / 180), simd_make_float3(0, 1, 0)));
    return [self newPicture:size attitude:q scale:self.eye.camera.orthographicScale white:white caption:caption];
}

- (CGImageRef)newPicture:(CGSize)size from:(PIRViewPoint)point white:(BOOL)white caption:(NSString *)caption
{
    return [self newPicture:size attitude:Attitude(point) scale:self.reach white:white caption:caption];
}

@end
