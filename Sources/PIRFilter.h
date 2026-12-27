//
//  PIRFilter.h — PI-RADS Reporting Tool for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Foundation/Foundation.h>
#import "PluginFilter.h"

@interface PIRFilter : PluginFilter
- (long) filterImage:(NSString*) menuName;
@end
