//
//  PIRReferencePane.h — PI-RADS Reporting Tool: the scoring criteria and the figures of the PI-RADS v2.1
//  document. The figures are shown as the document's own pages, whole and unchanged.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
#import "PIRReport.h"

@interface PIRReferencePane : NSView
- (void)showSequence:(int)sequence peripheral:(BOOL)peripheral;   // 0 T2W, 1 DWI, 2 DCE
@end
