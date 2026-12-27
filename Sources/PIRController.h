//
//  PIRController.h — PI-RADS Reporting Tool for IsiX DICOM Viewer and Horos
//
//  One window. Left, the work in three steps: 1. the prostate (automatic zones, corrected with a
//  brush); 2. up to four lesions, painted image by image on T2, ADC or DWI, and their scores;
//  3. the report. Right, the 3D model, the sector map or the reference figures.
//
//  The contours are brush ROIs on the viewer's own images; everything measured is read back from
//  them, so whatever is changed there changes here.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
@class ViewerController;

@interface PIRController : NSObject <NSWindowDelegate, NSTextFieldDelegate, NSTextViewDelegate>
+ (PIRController *)sharedController;
- (void)showForViewer:(ViewerController *)viewer;
@end
