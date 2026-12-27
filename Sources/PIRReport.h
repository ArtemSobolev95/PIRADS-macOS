//
//  PIRReport.h — PI-RADS Reporting Tool: the reported findings, their checks and the report text.
//  Foundation only: no viewer, no windows.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Foundation/Foundation.h>
#import "PRCore.h"

#define PIR_LESIONS 4                  // PI-RADS v2.1: up to four lesions are reported

typedef enum { PIRRussian = 0, PIREnglish = 1 } PIRLanguage;
typedef enum { PIREPEUnset = 0, PIREPENone = 1, PIREPESuspected = 2, PIREPEDefinite = 3 } PIREPE;

@interface PIRLesion : NSObject
@property (assign) BOOL present;                 // there is a contour, or a score was given
@property (assign) BOOL zoneByUser, sectorsByUser;
@property (assign) BOOL peripheral;              // the criteria used: peripheral or transition zone
@property (assign) int t2, dwi, dce;             // PR_UNSET, PR_X, 1…5; PR_DCE_…
@property (assign) BOOL noDCE;                   // biparametric protocol: DCE counts as not performed (set by the report)
@property (assign) int epe;
@property (assign) uint64_t sectors;             // one bit per slot
// Measured from the contour. Stored too: the series may be closed when the report is finished.
@property (assign) double longAxis, shortAxis, ml;   // mm on the axial image where it is largest; 0: not measured
@property (assign) double greatest, craniocaudal;    // mm in 3D
@property (assign) double spacing;               // mm between the images it was measured on
@property (copy) NSString *measuredOn;           // "ADC", "T2W", …
@property (copy) NSString *series;               // Series Instance UID of the images it was measured on
@property (assign) long image;                   // 1-based image number of the diameter
- (double)size;                                  // the greatest dimension in any direction
- (int)category;                                 // PR_UNSET, PR_X or 1…5
@end

@interface PIRReport : NSObject
@property (strong, readonly) NSArray *lesions;   // PIR_LESIONS PIRLesion objects
@property (assign, nonatomic) BOOL biparametric;            // no DCE was performed
@property (assign) double psa;                   // ng/ml, 0 = not given
@property (assign) double tr, ap, cc;            // prostate, mm
@property (assign) double segmentedMl;           // 0: not segmented
@property (assign) BOOL useEllipsoid;
@property (assign) int quality;                  // 0 not stated, 1 adequate, 2 limited
@property (assign) int haemorrhage;              // 0 not stated, 1 none, 2 present
@property (assign) int biopsy;                   // 0 not stated, 1 none before, 2 negative, 3 positive
@property (assign) int vesicles;                 // 0 not stated, 1 no invasion, 2 right, 3 left, 4 both
@property (assign) int bundles;                  // the same, neurovascular bundles
@property (assign) int nodes;                    // 0 not stated, 1 none suspicious, 2 suspicious
@property (assign) int bones;                    // the same
@property (assign) int noLesionCategory;         // 0 not stated, 1, 2: when there is no lesion to describe
@property (copy) NSString *comment;

- (void)replaceLesions:(NSArray *)lesions;       // PIR_LESIONS of them
- (double)volume;                                // ml, 0 if unknown
- (double)psaDensity;                            // ng/ml per ml, 0 if unknown
- (NSArray *)orderedLesions;                     // lesions present, by category, then EPE, then size
- (int)numberOf:(PIRLesion *)lesion;              // 1…4: the same number on the images, in 3D and in the text
- (NSArray *)warningsIn:(PIRLanguage)language;   // contradictions to look at before the report is sent
- (NSString *)textIn:(PIRLanguage)language;

- (NSDictionary *)state;                         // for JSON
- (void)setState:(NSDictionary *)state;
- (void)clear;
@end

NSString *PIRSectorName(int slot, PIRLanguage language);       // "left posterolateral PZ, mid-gland"
NSString *PIRSectorCodes(uint64_t sectors);                    // "LM-PZpl, LM-PZpm", as in the PI-RADS template
NSString *PIRSectorList(uint64_t sectors, PIRLanguage language);
NSString *PIRCategoryMeaning(int category, PIRLanguage language);
// The scoring criteria in short, for the reference pane. sequence: 0 T2W, 1 DWI, 2 DCE.
NSString *PIRCriteria(int sequence, BOOL peripheral);
