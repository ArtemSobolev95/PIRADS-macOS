//
//  PIRStack.h — PI-RADS Reporting Tool: the images of a viewer as a volume, and the plugin's
//  brush ROIs on them as masks.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
#import "PRCore.h"

@class ViewerController, DCMPix, ROI;

extern NSString *const PIRNamePrefix;            // every ROI of the plugin starts with it
extern NSString *const PIRNamePZ, *const PIRNameTZ;
NSString *PIRLesionName(int index);              // index 0…3
uint32_t PIRColourOf(NSString *name);            // 0xRRGGBB
id PIRValue(id object, NSString *key);           // valueForKey:, nil instead of an exception

// Positions of the images are sorted and merged, so that a DWI series with several b-values, or one
// shown in reverse, still gives one volume.
@interface PIRStack : NSObject
@property (readonly) PRGrid grid;
@property (weak, readonly) ViewerController *viewer;
+ (PIRStack *)stackOfViewer:(ViewerController *)viewer error:(NSString **)error;
- (NSData *)images;                              // float, w*h*n; nil if not loaded
- (NSMutableData *)maskNamed:(NSString *)name;   // w*h*n bytes; nil if there is no such ROI
- (BOOL)putMask:(const uint8_t *)mask named:(NSString *)name;   // replaces the ROIs of that name
- (long)imageNumberOfSlice:(int)slice;           // 1-based, as the viewer counts
- (int)sliceOfImage:(long)index;                 // slice of the image at `index` in the viewer, -1 if none
@end

// Single images, for the brush.
NSMutableData *PIRMaskOnImage(ViewerController *v, long index, NSString *name, BOOL *found);
void PIRPutMaskOnImage(ViewerController *v, long index, NSString *name, const uint8_t *mask);
void PIRBeginStroke(ViewerController *v, long index, NSString *name, const uint8_t *mask);  // full-size texture
void PIRRemoveNamed(ViewerController *v, NSString *name);
long PIRRemoveAll(ViewerController *v);           // every contour of the plugin; how many images had one
BOOL PIRHasAny(ViewerController *v);
BOOL PIRHasNamed(ViewerController *v, NSString *name);
void PIRForgetViewer(ViewerController *v);       // call when a viewer closes
