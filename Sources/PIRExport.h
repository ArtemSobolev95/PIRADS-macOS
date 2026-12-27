//
//  PIRExport.h — PI-RADS Reporting Tool: files pictures and report pages as a new series of the study.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
@class ViewerController;

@interface PIRStudy : NSObject           // what a new series needs to land in the same study
@property (copy) NSString *uid, *name, *patientID, *birthDate, *sex, *date, *time, *studyID, *accession, *referring;
+ (PIRStudy *)studyOfViewer:(ViewerController *)viewer;      // nil if there is no Study Instance UID
@end

@interface PIRSeries : NSObject          // pictures saved one after another land in the same series
- (instancetype)initWithStudy:(PIRStudy *)study number:(int)number title:(NSString *)title;
// pages: @{@"rgb": NSData (w*h*3), @"width":, @"height":}. nil, or why they could not be saved.
- (NSString *)addPages:(NSArray<NSDictionary *> *)pages;
@end

NSDictionary *PIRPageFromImage(CGImageRef image);
NSString *PIRSupportFolder(NSString *sub);   // ~/Library/Application Support/PI-RADS Reporting Tool/<sub>, created
