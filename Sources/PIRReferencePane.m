//
//  PIRReferencePane.m — see PIRReferencePane.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "PIRReferencePane.h"
#import "PIRExport.h"
#import <Quartz/Quartz.h>

static NSString *const kFile = @"PIRADS-v2-1.pdf";
enum { FIGURES = 16 };

static NSString *FigureTitle(int n)
{
    NSArray *en = @[@"Anatomy on T2W", @"T2W, peripheral zone", @"T2W, transition zone", @"DWI, peripheral zone", @"DWI, transition zone", @"DCE",
                    @"Normal central zone", @"Cancer in the central zone", @"Normal anterior fibromuscular stroma", @"Cancer in the anterior fibromuscular stroma",
                    @"Typical BPH", @"Atypical nodule", @"Transition zone nodules: scheme", @"Transition zone scores with DWI: scheme", @"Measuring the prostate", @"Sector map"];
    return [NSString stringWithFormat:@"%d. %@", n, en[(NSUInteger)n - 1]];
}

@interface PIRReferencePane ()
@property (strong) NSPopUpButton *figure;
@property (strong) NSTextField *criteria, *missing, *credit;
@property (strong) NSButton *choose;
@property (strong) PDFView *pages;
@property (strong) PDFDocument *document;
@property (strong) NSDictionary<NSNumber *, NSNumber *> *pageOfFigure;
@property (assign) int sequence, current;
@property (assign) BOOL peripheral;
@end

@implementation PIRReferencePane

- (instancetype)initWithFrame:(NSRect)f
{
    if (!(self = [super initWithFrame:f])) return nil;
    self.peripheral = YES;
    self.figure = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self.figure setTarget:self];
    [self.figure setAction:@selector(figureChosen:)];
    self.criteria = [NSTextField wrappingLabelWithString:@""];
    [self.criteria setFont:[NSFont systemFontOfSize:11]];
    [self.criteria setSelectable:YES];
    self.pages = [[PDFView alloc] initWithFrame:NSZeroRect];
    [self.pages setAutoScales:YES];
    [self.pages setDisplayMode:kPDFDisplaySinglePage];
    self.missing = [NSTextField wrappingLabelWithString:@""];
    [self.missing setAlignment:NSTextAlignmentCenter];
    self.choose = [NSButton buttonWithTitle:@"Choose PI-RADS v2.1 PDF…" target:self action:@selector(choosePDF:)];
    self.credit = [NSTextField wrappingLabelWithString:@"PI-RADS® v2.1 © American College of Radiology, 2019. CC BY-NC-ND 4.0: pages shown whole and unchanged; not for commercial use."];
    [self.credit setFont:[NSFont systemFontOfSize:9]];
    [self.credit setTextColor:[NSColor secondaryLabelColor]];
    for (NSView *v in @[self.figure, self.criteria, self.pages, self.missing, self.choose, self.credit]) {
        [v setTranslatesAutoresizingMaskIntoConstraints:NO];
        [v setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.figure.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
        [self.figure.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [self.figure.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-10],
        [self.criteria.topAnchor constraintEqualToAnchor:self.figure.bottomAnchor constant:8],
        [self.criteria.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [self.criteria.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        [self.pages.topAnchor constraintEqualToAnchor:self.criteria.bottomAnchor constant:8],
        [self.pages.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.pages.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.pages.bottomAnchor constraintEqualToAnchor:self.credit.topAnchor constant:-4],
        [self.credit.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [self.credit.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        [self.credit.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6],
        [self.missing.centerYAnchor constraintEqualToAnchor:self.pages.centerYAnchor constant:-20],
        [self.missing.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:40],
        [self.missing.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-40],
        [self.choose.topAnchor constraintEqualToAnchor:self.missing.bottomAnchor constant:12],
        [self.choose.centerXAnchor constraintEqualToAnchor:self.centerXAnchor]]];
    [self loadDocument];
    [self showSequence:0 peripheral:YES];
    return self;
}

- (void)rebuildMenu
{
    [self.figure removeAllItems];
    for (int n = 1; n <= FIGURES; n++) [self.figure addItemWithTitle:FigureTitle(n)];
    if (self.current >= 1) [self.figure selectItemAtIndex:self.current - 1];
}

// The document comes with the plugin when it was built with it, or is chosen once and copied.
- (void)loadDocument
{
    NSString *own = [PIRSupportFolder(@"References") stringByAppendingPathComponent:kFile];
    NSString *path = [[NSFileManager defaultManager] fileExistsAtPath:own] ? own : [[NSBundle bundleForClass:[self class]] pathForResource:@"PIRADS-v2-1" ofType:@"pdf"];
    PDFDocument *d = path ? [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]] : nil;
    self.pageOfFigure = [self figuresOf:d];
    self.document = [self.pageOfFigure count] ? d : nil;
    [self.pages setDocument:self.document];
    [self rebuildMenu];
    [self refresh];
}

// The page of each figure: the last page that has its caption (the figures stand at the end of the
// document, after the places in the text that mention them).
- (NSDictionary *)figuresOf:(PDFDocument *)d
{
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    if (!d) return found;
    NSRegularExpression *caption = [NSRegularExpression regularExpressionWithPattern:@"Figure\\s*(\\d{1,2})\\s*[:.\\-\\u2010-\\u2015]" options:NSRegularExpressionCaseInsensitive error:NULL];
    BOOL right = NO;
    for (NSUInteger p = 0; p < [d pageCount]; p++) {
        NSString *s = [[d pageAtIndex:p] string] ?: @"";
        if ([s rangeOfString:@"PI-RADS"].location != NSNotFound) right = YES;
        for (NSTextCheckingResult *m in [caption matchesInString:s options:0 range:NSMakeRange(0, [s length])]) {
            int n = [[s substringWithRange:[m rangeAtIndex:1]] intValue];
            if (n >= 1 && n <= FIGURES) found[@(n)] = @(p);
        }
    }
    return right && [found count] >= 12 ? found : @{};
}

- (void)choosePDF:(id)sender
{
    NSOpenPanel *p = [NSOpenPanel openPanel];
    [p setAllowedFileTypes:@[@"pdf"]];
    [p setMessage:@"Choose the PI-RADS v2.1 document (PDF) published by the American College of Radiology."];
    if ([p runModal] != NSModalResponseOK || ![p URL]) return;
    PDFDocument *d = [[PDFDocument alloc] initWithURL:[p URL]];
    if (![[self figuresOf:d] count]) {
        [self.missing setStringValue:@"No PI-RADS figures were found in that file. Choose the full PI-RADS v2.1 document from the ACR."];
        return;
    }
    NSString *own = [PIRSupportFolder(@"References") stringByAppendingPathComponent:kFile];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:own error:NULL];
    [fm copyItemAtURL:[p URL] toURL:[NSURL fileURLWithPath:own] error:NULL];
    [self loadDocument];
}

- (void)showSequence:(int)sequence peripheral:(BOOL)peripheral
{
    self.sequence = sequence;
    self.peripheral = peripheral;
    self.current = sequence == 2 ? 6 : sequence == 1 ? (peripheral ? 4 : 5) : (peripheral ? 2 : 3);
    [self refresh];
}

- (void)figureChosen:(id)sender
{
    self.current = (int)[self.figure indexOfSelectedItem] + 1;
    self.sequence = self.current == 6 ? 2 : self.current == 4 || self.current == 5 ? 1 : self.current == 2 || self.current == 3 ? 0 : -1;
    if (self.sequence == 0 || self.sequence == 1) self.peripheral = self.current == 2 || self.current == 4;
    [self refresh];
}

- (void)refresh
{
    if ([self.figure numberOfItems] == FIGURES && self.current >= 1) [self.figure selectItemAtIndex:self.current - 1];
    [self.criteria setStringValue:self.sequence >= 0 ? PIRCriteria(self.sequence, self.peripheral) : @""];
    BOOL have = self.document != nil;
    [self.pages setHidden:!have];
    [self.credit setHidden:!have];
    [self.missing setHidden:have];
    [self.choose setHidden:have];
    if (!have) {
        [self.missing setStringValue:@"The example images are the figures of the PI-RADS v2.1 document. Choose its PDF once; the plugin keeps a copy and opens the right figure as you score."];
        return;
    }
    NSNumber *page = self.pageOfFigure[@(self.current)];
    if (page) [self.pages goToPage:[self.document pageAtIndex:[page unsignedIntegerValue]]];
}

@end
