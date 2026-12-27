//
//  PIRFilter.m — PI-RADS Reporting Tool for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import "PIRFilter.h"
#import "PIRController.h"

@implementation PIRFilter

- (void) initPlugin
{
    [PIRController sharedController];
}

- (long) filterImage:(NSString*) menuName
{
    [[PIRController sharedController] showForViewer:viewerController];
    return 0;
}

@end
