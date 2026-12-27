//
//  PIRMapView.h — PI-RADS Reporting Tool: the sector map of the PI-RADS v2.1 document (Figure 16), drawn from
//  the document itself, whole and unchanged, with the lesions marked over it. Click a sector to mark it.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
#import "PRCore.h"

extern NSString *const PIRMapCredit;

// Draws the figure and the marks in `rect` of the current graphics context (y up), keeping its proportions;
// returns where. colours: one per slot, 0xFFFFFFFF for none. scale: pixels per point for the marks.
NSRect PIRDrawMap(NSRect rect, const uint32_t colours[PR_SECTOR_SLOTS], CGFloat scale);

@interface PIRMapView : NSView
@property (copy) void (^clicked)(int slot);
- (void)setColours:(const uint32_t *)colours;     // PR_SECTOR_SLOTS values
@end
