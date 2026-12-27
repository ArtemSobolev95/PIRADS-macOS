//
//  PIRReportPDF.m — see PIRReportPDF.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "PIRReportPDF.h"
#import "PIRExport.h"
#import "PIRMapView.h"
#import "PIRStack.h"
#import "VBLPDFRaster.h"
#import <CoreText/CoreText.h>

static const CGFloat W = 595, H = 842, M = 48;

static NSString *Date(NSString *d) { return [d length] == 8 ? [NSString stringWithFormat:@"%@.%@.%@", [d substringFromIndex:6], [d substringWithRange:NSMakeRange(4, 2)], [d substringToIndex:4]] : @"—"; }

static NSDictionary *TextStyle(CGFloat size, BOOL bold, CGFloat grey)
{
    NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
    [p setLineSpacing:2];
    [p setParagraphSpacing:3];
    return @{NSFontAttributeName: bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size],
             NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:grey green:grey blue:grey alpha:1], NSParagraphStyleAttributeName: p};
}

static void Header(PIRStudy *s, PIRLanguage l, int page)
{
    BOOL ru = l == PIRRussian;
    NSString *name = [s.name stringByReplacingOccurrencesOfString:@"^" withString:@" "];
    NSString *t = [NSString stringWithFormat:ru ? @"%@   ID %@   д.р. %@   исследование %@" : @"%@   ID %@   born %@   study %@", name, s.patientID, Date(s.birthDate), Date(s.date)];
    [t drawInRect:NSMakeRect(M, H - 40, W - 2 * M, 14) withAttributes:TextStyle(9, NO, 0.3)];
    [[NSString stringWithFormat:@"%d", page] drawAtPoint:NSMakePoint(W - M, 24) withAttributes:TextStyle(8, NO, 0.5)];
    [(ru ? @"PI-RADS Reporting Tool: контуры и категории должен проверить врач. Не сертифицированное медицинское изделие." : @"PI-RADS Reporting Tool: contours and categories to be verified by the radiologist. Not a certified medical device.")
        drawInRect:NSMakeRect(M, 20, W - 2 * M - 20, 14) withAttributes:TextStyle(7.5, NO, 0.5)];
}

NSArray<NSDictionary *> *PIRReportPages(NSString *text, PIRStudy *study, PIRReport *report, const uint32_t *mapColours, NSArray *pictures, PIRLanguage l)
{
    NSMutableData *pdf = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)pdf);
    CGRect media = CGRectMake(0, 0, W, H);
    CGContextRef c = CGPDFContextCreate(consumer, &media, NULL);
    CGDataConsumerRelease(consumer);
    if (!c) return nil;
    NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithCGContext:c flipped:NO];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:g];
    int page = 0;

    // Text: the title and the word "Impression" stand out; the rest as it is in the window.
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] init];
    NSArray *lines = [text componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < [lines count]; i++) {
        BOOL head = i == 0 || [lines[i] isEqualToString:@"Заключение"] || [lines[i] isEqualToString:@"Impression"];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:[lines[i] stringByAppendingString:@"\n"] attributes:TextStyle(i == 0 ? 15 : 11, head, 0)]];
    }
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)a);
    CFIndex at = 0, end = (CFIndex)[a length];
    while (at < end && page < 20) {
        CGPDFContextBeginPage(c, NULL);
        Header(study, l, ++page);
        CGPathRef path = CGPathCreateWithRect(CGRectMake(M, 48, W - 2 * M, H - 48 - 56), NULL);
        CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(at, 0), path, NULL);
        CGContextSetTextMatrix(c, CGAffineTransformIdentity);
        CTFrameDraw(frame, c);
        CFRange shown = CTFrameGetVisibleStringRange(frame);
        CFRelease(frame);
        CGPathRelease(path);
        CGPDFContextEndPage(c);
        if (shown.length <= 0) break;
        at += shown.length;
    }
    CFRelease(setter);

    // Pictures: the sector map on the left, the model on the right.
    BOOL marked = NO;
    for (int s = 0; s < PR_SECTOR_SLOTS; s++) if (mapColours[s] != 0xFFFFFFFFu) marked = YES;
    if (marked || [pictures count]) {
        CGPDFContextBeginPage(c, NULL);
        Header(study, l, ++page);
        BOOL ru = l == PIRRussian;
        CGFloat y = H - 62;
        [(ru ? @"Локализация очагов" : @"Lesion location") drawAtPoint:NSMakePoint(M, y - 14) withAttributes:TextStyle(13, YES, 0)];
        y -= 24;
        if (marked) {
            CGFloat high = [pictures count] ? 460 : 580;
            NSRect r = PIRDrawMap(NSMakeRect(M, y - high, W - 2 * M, high), mapColours, 4);
            y = NSMinY(r) - 22;
            [PIRMapCredit drawInRect:NSMakeRect(M, y, W - 2 * M, 20) withAttributes:TextStyle(6.5, NO, 0.45)];
            y -= 16;
        }
        CGFloat x = M;                                                  // legend, two in a row
        for (PIRLesion *q in [report orderedLesions]) {
            int n = [report numberOf:q], cat = [q category];
            uint32_t k = PIRColourOf(PIRLesionName(n - 1));
            CGContextSetRGBFillColor(c, ((k >> 16) & 255) / 255.0, ((k >> 8) & 255) / 255.0, (k & 255) / 255.0, 1);
            CGContextFillRect(c, CGRectMake(x, y, 10, 10));
            NSString *t = [NSString stringWithFormat:ru ? @"Очаг %d: PI-RADS %@" : @"Lesion %d: PI-RADS %@", n, cat >= 1 ? [NSString stringWithFormat:@"%d", cat] : cat == PR_X ? @"X" : @"—"];
            if (q.longAxis > 0) t = [t stringByAppendingFormat:ru ? @", %.0f мм" : @", %.0f mm", [q size]];
            [t drawAtPoint:NSMakePoint(x + 16, y - 2) withAttributes:TextStyle(10, NO, 0)];
            if (x > M) { x = M; y -= 16; } else x = M + (W - 2 * M) / 2;
        }
        if (x > M) y -= 16;
        CGFloat side = MIN((W - 2 * M - 20) / 3, y - 44);               // the model below, side by side
        x = M;
        for (id p in pictures) {
            if (side > 40) CGContextDrawImage(c, CGRectMake(x, y - side, side, side), (__bridge CGImageRef)p);
            x += side + 10;
        }
        CGPDFContextEndPage(c);
    }
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextClose(c);
    CGContextRelease(c);
    return VBLPDFPagesAsRGB(pdf, 150, NULL);
}
