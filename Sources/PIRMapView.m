//
//  PIRMapView.m — see PIRMapView.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "PIRMapView.h"
#import "PIRReport.h"

NSString *const PIRMapCredit = @"Sector map: PI-RADS® v2.1, Figure 16. © American College of Radiology; diagram by David A. Rini, Johns Hopkins University. "
                               @"CC BY-NC-ND 4.0. The coloured lesion marks are not part of the figure.";

static NSRect Fit(NSRect r)                      // the figure's proportions, centred in r
{
    CGFloat ratio = PR_MAP_HEIGHT / PR_MAP_WIDTH, w = MIN(NSWidth(r), NSHeight(r) / ratio), h = w * ratio;
    return NSMakeRect(NSMidX(r) - w / 2, NSMidY(r) - h / 2, w, h);
}

// The page with the figure. Always from the plugin's own copy: the sector outlines belong to that page.
static CGPDFPageRef FigurePage(void)
{
    static CGPDFDocumentRef document = NULL;
    if (!document) {
        NSString *path = [[NSBundle bundleForClass:[PIRMapView class]] pathForResource:@"PIRADS-v2-1" ofType:@"pdf"];
        NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
        if (!data) return NULL;
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
        document = CGPDFDocumentCreateWithProvider(provider);
        CGDataProviderRelease(provider);
    }
    return document ? CGPDFDocumentGetPage(document, PR_MAP_PAGE) : NULL;
}

NSRect PIRDrawMap(NSRect rect, const uint32_t colours[PR_SECTOR_SLOTS], CGFloat scale)
{
    NSRect r = Fit(rect);
    CGContextRef c = [[NSGraphicsContext currentContext] CGContext];
    CGPDFPageRef page = FigurePage();
    if (!page) {
        [@"The PI-RADS document is missing from the plugin: install it again." drawInRect:r withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12]}];
        return r;
    }
    CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
    CGFloat k = NSWidth(r) / PR_MAP_WIDTH;
    CGContextSaveGState(c);
    CGContextClipToRect(c, NSRectToCGRect(r));
    CGContextTranslateCTM(c, NSMinX(r) - PR_MAP_LEFT * k, NSMaxY(r) + PR_MAP_TOP * k - box.size.height * k);
    CGContextScaleCTM(c, k, k);
    CGContextTranslateCTM(c, -box.origin.x, -box.origin.y);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGContextDrawPDFPage(c, page);
    CGContextRestoreGState(c);

    int w = (int)(NSWidth(r) * scale), h = (int)(NSHeight(r) * scale);
    if (w < 20 || h < 20) return r;
    NSMutableData *px = [NSMutableData dataWithLength:(NSUInteger)w * (NSUInteger)h * 4];
    pr_map_overlay(w, h, colours, [px mutableBytes]);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)px);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate((size_t)w, (size_t)h, 8, 32, (size_t)w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast, provider, NULL, true, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    CGContextDrawImage(c, NSRectToCGRect(r), image);
    CGImageRelease(image);
    return r;
}

@interface PIRMapView ()
{
    uint32_t _colours[PR_SECTOR_SLOTS];
}
@end

@implementation PIRMapView

- (instancetype)initWithFrame:(NSRect)f
{
    if ((self = [super initWithFrame:f])) for (int i = 0; i < PR_SECTOR_SLOTS; i++) _colours[i] = 0xFFFFFFFFu;
    return self;
}

- (void)setColours:(const uint32_t *)colours
{
    memcpy(_colours, colours, sizeof _colours);
    [self setNeedsDisplay:YES];
}

- (NSRect)area { NSRect b = [self bounds]; return NSMakeRect(8, 34, NSWidth(b) - 16, NSHeight(b) - 42); }

- (void)drawRect:(NSRect)dirty
{
    [[NSColor whiteColor] setFill];
    NSRectFill([self bounds]);
    PIRDrawMap([self area], _colours, [[self window] backingScaleFactor] ?: 2);
    [PIRMapCredit drawInRect:NSMakeRect(12, 4, NSWidth([self bounds]) - 24, 26)
              withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:9], NSForegroundColorAttributeName: [NSColor colorWithWhite:0.4 alpha:1]}];
}

- (int)slotAt:(NSPoint)p
{
    NSRect r = Fit([self area]);
    return pr_map_hit((p.x - NSMinX(r)) / NSWidth(r), (NSMaxY(r) - p.y) / NSHeight(r));
}

- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)mouseDown:(NSEvent *)e
{
    int s = [self slotAt:[self convertPoint:[e locationInWindow] fromView:nil]];
    if (s >= 0 && self.clicked) self.clicked(s);
}

@end
