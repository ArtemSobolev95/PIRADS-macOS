//
//  PIRReportPDF.h — PI-RADS Reporting Tool: the report as A4 pages.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
#import "PIRReport.h"
@class PIRStudy;

// The pages as pictures for PIRSeries: text first, then the sector map and the pictures of the model
// (CGImage objects). Pictures rather than a PDF object: the viewer inverts PDF pages in Dark Mode.
NSArray<NSDictionary *> *PIRReportPages(NSString *text, PIRStudy *study, PIRReport *report, const uint32_t *mapColours,
                                        NSArray *pictures, PIRLanguage language);
