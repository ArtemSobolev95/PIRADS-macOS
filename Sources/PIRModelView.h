//
//  PIRModelView.h — PI-RADS Reporting Tool: the 3D model, a transparent prostate with the lesions in it.
//  Drag to rotate, scroll or pinch to zoom.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
#import <SceneKit/SceneKit.h>

typedef enum { PIRViewAnterior = 0, PIRViewPosterior, PIRViewRight, PIRViewLeft, PIRViewSuperior, PIRViewInferior } PIRViewPoint;

@interface PIRSurface : NSObject                 // built on any thread
@property (strong) SCNGeometry *geometry;
@property (assign) uint32_t colour;
@property (assign) BOOL glass;                   // transparent
@property (copy) NSString *label;                // "1" next to a lesion; nil for none
@property (assign) SCNVector3 centre, low, high; // scene coordinates before centring
@end

@interface PIRModelView : SCNView
@property (assign, nonatomic) double opacity;    // of the prostate, 0.05…1
- (void)setSurfaces:(NSArray<PIRSurface *> *)surfaces;   // the first one is the prostate
- (BOOL)hasModel;
- (void)show:(PIRViewPoint)point;
- (void)resetZoom;
// The model as seen now, turned by `degrees` around its long axis; caption is written in the corner.
- (CGImageRef)newPicture:(CGSize)size turned:(double)degrees white:(BOOL)white caption:(NSString *)caption CF_RETURNS_RETAINED;
- (CGImageRef)newPicture:(CGSize)size from:(PIRViewPoint)point white:(BOOL)white caption:(NSString *)caption CF_RETURNS_RETAINED;
@end
