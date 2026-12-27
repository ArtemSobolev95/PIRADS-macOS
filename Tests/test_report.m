#import "PIRReport.h"
#import <stdio.h>
int main(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    PIRReport *r = [[PIRReport alloc] init];
    r.psa = 6.2; r.tr = 50; r.ap = 38; r.cc = 45; r.segmentedMl = 44.6; r.quality = 1; r.vesicles = 1; r.bundles = 3; r.nodes = 1; r.biopsy = 1;
    PIRLesion *a = [r.lesions objectAtIndex:0], *b = [r.lesions objectAtIndex:1];
    a.greatest = 17.2; a.craniocaudal = 17; a.spacing = 3; b.greatest = 21; b.craniocaudal = 9; b.spacing = 3;
    a.present = YES; a.t2 = 3; a.dwi = 3; a.dce = PR_DCE_POSITIVE; a.sectors = 1ull << pr_sector(PR_MID, PR_PZPL, PR_LEFT); a.longAxis = 11.4; a.shortAxis = 8; a.ml = .61; a.measuredOn = @"ADC"; a.image = 11;
    b.present = YES; b.peripheral = NO; b.t2 = 4; b.dwi = 5; b.dce = PR_DCE_NEGATIVE; b.epe = PIREPEDefinite; b.longAxis = 22; b.shortAxis = 13; b.ml = 1.54; b.image = 8; b.measuredOn = @"T2W";
    b.sectors = 1ull << pr_sector(PR_BASE, PR_TZA, PR_RIGHT) | 1ull << pr_sector(PR_MID, PR_AS, PR_RIGHT);
    for (int l = 0; l < 2; l++) { printf("%s\n\n>> %s\n=======\n", [[r textIn:l] UTF8String], [[[r warningsIn:l] componentsJoinedByString:@"\n>> "] UTF8String]); }
    #define NOTE(ax, d3, score) a.t2 = a.dwi = score; a.longAxis = ax; a.greatest = d3; a.epe = PIREPENone; printf("axial %g 3D %g score %d: %s\n", (double)ax, (double)d3, score, [[[r warningsIn:PIREnglish] objectAtIndex:0] UTF8String]);
    NOTE(11, 20, 4) NOTE(11, 16, 4) NOTE(11, 13, 4) NOTE(11, 13, 5) NOTE(16, 15, 4) NOTE(9, 10, 5) NOTE(9, 10, 4) NOTE(11, 20, 5)
    a.t2 = a.dwi = 3; a.longAxis = 11.4;
    PIRReport *q = [[PIRReport alloc] init];
    [q setState:[r state]];
    PIRLesion *c = [q.lesions objectAtIndex:1];
    printf("roundtrip %s\n", c.sectors == b.sectors && c.t2 == 4 && c.epe == PIREPEDefinite && !c.peripheral && q.psa == 6.2 && q.bundles == 3 ? "ok" : "FAILED");
    PIRReport *n = [[PIRReport alloc] init]; n.noLesionCategory = 2; n.biparametric = YES;
    printf("%s\n", [[n textIn:PIREnglish] UTF8String]);
    [pool release]; return 0;
}
