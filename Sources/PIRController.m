//
//  PIRController.m — PI-RADS Reporting Tool for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "PIRController.h"
#import "PIRStack.h"
#import "PIRReport.h"
#import "PIRExport.h"
#import "PIRModelView.h"
#import "PIRMapView.h"
#import "PIRReferencePane.h"
#import "PIRReportPDF.h"
#import "ViewerController.h"
#if __has_include("ViewerController+ROI.h")
#import "ViewerController+ROI.h"
#endif
#import "DCMPix.h"
#import "DCMView.h"
#if __has_include("DCMView+WindowLevel.h")       // IsiX keeps the coordinate conversions in a category
#import "DCMView+WindowLevel.h"
#endif
#import "ROI.h"
#import "Notifications.h"
#include <stdatomic.h>

static const CGFloat kLeftWidth = 430, kTextWidth = 402, kSideWidth = 560, kHeight = 690;
static NSString *const kKeyLanguage = @"PIRADSReportLanguage", *const kKeyRadius = @"PIRADSBrushRadius", *const kKeySide = @"PIRADSSidePane";
static NSString *const kKeyOpacity = @"PIRADSModelOpacity", *const kKeyZones = @"PIRADSModelZones", *const kKeyFollow = @"PIRADSReferenceFollows";

typedef struct { PRNet *net; atomic_int cancelled; } Job;

@interface PIRController ()
@property (strong) NSPanel *panel;
@property (weak) ViewerController *t2Window;     // use -t2Viewer: the window may show another series by now
@property (copy) NSString *t2Series;
// Series of this study that have contours of the plugin, and those still to be cleared: they were closed
// when everything was reset, and are cleared as soon as they are open again.
@property (strong) NSMutableSet<NSString *> *contourSeries, *toClear;
@property (strong) NSData *lastLabels;           // the prostate as last measured, for the model while T2 is closed
@property (strong) PIRStudy *study;
@property (strong) PIRReport *report;
@property (assign) BOOL sizeByUser, textByUser, busy, refreshPending;
@property (strong) PIRSeries *modelSeries;
// Left
@property (strong) NSSegmentedControl *stepControl, *lesionControl, *sideControl;
@property (strong) NSView *stepHost, *sideHost, *left, *side;
@property (strong) NSArray<NSView *> *steps, *sides;
@property (strong) NSTextField *seriesLabel, *statusLabel, *glandLabel, *lesionLabel, *categoryLabel, *warningLabel, *sectorLabel;
@property (strong) NSButton *segmentButton, *sideButton;
@property (strong) NSProgressIndicator *progress;
@property (strong) NSPopUpButton *zonePopup, *t2Popup, *dwiPopup, *dcePopup, *epePopup;
@property (strong) NSDictionary<NSString *, NSPopUpButton *> *examPopups;
@property (strong) NSPopUpButton *languagePopup, *volumePopup, *protocolPopup;
@property (strong) NSTextField *psaField, *trField, *apField, *ccField, *commentField, *densityLabel, *checksLabel;
@property (strong) NSTextView *textView;
@property (strong) NSMutableArray<NSButton *> *toolButtons;            // drawn by the plugin, blue while active
@property (strong) NSMutableArray<NSSlider *> *radiusSliders;
@property (strong) NSMutableArray<NSTextField *> *radiusLabels;
// Right
@property (strong) PIRModelView *modelView;
@property (strong) PIRMapView *mapView;
@property (strong) PIRReferencePane *reference;
@property (strong) NSTextField *modelHint;
@property (strong) NSButton *zonesBox, *followBox;
@property (strong) NSSlider *opacitySlider;
@property (assign) NSUInteger modelRequest;
// Brush
@property (copy) NSString *tool;                 // "brush TZ", "brush PZ", "erase zones", "brush lesion", "erase lesion"
@property (strong) id mouseMonitor;
@property (assign) BOOL stroking, strokeErases;
@property (weak) ViewerController *strokeViewer;
@property (assign) long strokeImage;
@property (assign) NSPoint lastPoint;
@property (assign) CFAbsoluteTime lastDraw;
@property (strong) NSMutableDictionary<NSString *, NSMutableData *> *strokeMasks;   // name -> mask of the image
@property (strong) NSDictionary *undo;           // viewer, image, masks before the last stroke
@end

@implementation PIRController
{
    PRNet *_net;
    Job *_job;                                   // the running segmentation
    PRGrid _lastGrid;                            // of lastLabels
}

+ (PIRController *)sharedController
{
    static PIRController *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[PIRController alloc] init]; });
    return shared;
}

- (instancetype)init
{
    if ((self = [super init])) {
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{kKeyLanguage: @0, kKeyRadius: @3, kKeySide: @YES, kKeyOpacity: @0.3, kKeyZones: @NO, kKeyFollow: @YES}];
        self.report = [[PIRReport alloc] init];
        self.contourSeries = [NSMutableSet set];
        self.toClear = [NSMutableSet set];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(viewerClosed:) name:OsirixCloseViewerNotification object:nil];
        [nc addObserver:self selector:@selector(roiChanged:) name:OsirixROIChangeNotification object:nil];
        [nc addObserver:self selector:@selector(roiRemoved:) name:OsirixRemoveROINotification object:nil];
        [nc addObserver:self selector:@selector(viewerLoaded:) name:OsirixViewerControllerDidLoadImagesNotification object:nil];
        [nc addObserver:self selector:@selector(appQuits:) name:NSApplicationWillTerminateNotification object:nil];
    }
    return self;
}

- (PIRLanguage)language { return [[NSUserDefaults standardUserDefaults] integerForKey:kKeyLanguage] == 1 ? PIREnglish : PIRRussian; }
- (int)lesionIndex { return (int)MAX(0, [self.lesionControl selectedSegment]); }
- (PIRLesion *)lesion { return self.report.lesions[(NSUInteger)[self lesionIndex]]; }
- (void)say:(NSString *)s { [self.statusLabel setTextColor:[NSColor secondaryLabelColor]]; [self.statusLabel setStringValue:s ?: @""]; }
- (void)refuse:(NSString *)s { [self say:s]; [self.statusLabel setTextColor:[NSColor systemOrangeColor]]; NSBeep(); }

// For a button that could not do what it says: a message that cannot be missed.
- (void)explain:(NSString *)title because:(NSString *)why
{
    [self refuse:why];
    NSAlert *a = [[NSAlert alloc] init];
    [a setMessageText:title];
    [a setInformativeText:why ?: @""];
    [a addButtonWithTitle:@"OK"];
    [a runModal];
}

#pragma mark - Study

static NSString *StudyUID(ViewerController *v)
{
    NSArray *files = [v fileList:[v curMovieIndex]];
    id uid = [files count] ? PIRValue(PIRValue(PIRValue(files[0], @"series"), @"study"), @"studyInstanceUID") : nil;
    return [uid isKindOfClass:[NSString class]] ? uid : nil;
}

static NSString *SeriesUID(ViewerController *v)
{
    NSArray *files = [v fileList:[v curMovieIndex]];
    id series = [files count] ? PIRValue(files[0], @"series") : nil, uid = PIRValue(series, @"seriesInstanceUID") ?: PIRValue(series, @"seriesDICOMUID");
    return [uid isKindOfClass:[NSString class]] ? uid : @"";
}

// The window with the T2 series, as long as it still shows that series.
- (ViewerController *)t2Viewer
{
    ViewerController *v = self.t2Window;
    return v && [SeriesUID(v) isEqualToString:self.t2Series ?: @""] && [StudyUID(v) isEqualToString:self.study.uid ?: @""] ? v : nil;
}

static NSString *SeriesName(ViewerController *v)
{
    NSArray *files = [v fileList:[v curMovieIndex]];
    id name = [files count] ? PIRValue(PIRValue(files[0], @"series"), @"name") : nil;
    return [name isKindOfClass:[NSString class]] ? name : @"";
}

// The viewers that show this study, the T2 one first.
- (NSArray<ViewerController *> *)viewers
{
    NSMutableArray *a = [NSMutableArray array];
    ViewerController *t2 = self.t2Viewer;
    if (t2) [a addObject:t2];
    for (ViewerController *v in [ViewerController getDisplayed2DViewers])
        if (v != t2 && self.study && [StudyUID(v) isEqualToString:self.study.uid]) [a addObject:v];
    return a;
}

static BOOL Has(NSString *s, NSArray *words) { for (NSString *w in words) if ([s containsString:w]) return YES; return NO; }

static BOOL IsDiffusion(ViewerController *v)
{
    return Has([SeriesName(v) lowercaseString], @[@"adc", @"apparent", @"dwi", @"diff", @"trace", @"b=", @"b1000", @"b1400", @"b1500", @"b2000"]);
}

// By its name: "T2", or a usual name of a T2 sequence without one (GE: FRFSE, PROPELLER).
static BOOL LooksLikeT2(ViewerController *v)
{
    NSString *s = [SeriesName(v) lowercaseString];
    return !IsDiffusion(v) && !Has(s, @[@"t1", @"dce", @"lava", @"disco", @"vibe"]) && Has(s, @[@"t2", @"frfse", @"propeller", @"tse", @"fse"]);
}

- (NSString *)kindOf:(ViewerController *)v
{
    if (v == self.t2Viewer) return @"T2W";
    NSString *s = [SeriesName(v) lowercaseString];
    if ([s containsString:@"adc"] || [s containsString:@"apparent"]) return @"ADC";
    if ([s containsString:@"t2"]) return @"T2W";
    for (NSString *k in @[@"dwi", @"diff", @"focus", @"trace", @"b=", @"b1", @"b2"]) if ([s containsString:k]) return @"DWI";
    return [SeriesName(v) length] ? SeriesName(v) : @"—";
}

static BOOL IsAxial(ViewerController *v);

// Finds the T2 series again when its window was closed and reopened, or shows another series now: the same
// series in any window, else the one with the prostate outline, else an axial one that looks like T2.
- (ViewerController *)findT2
{
    ViewerController *known = self.t2Viewer;
    if (known || !self.study) return known;
    NSMutableArray *open = [NSMutableArray array];
    for (ViewerController *v in [ViewerController getDisplayed2DViewers]) if ([StudyUID(v) isEqualToString:self.study.uid]) [open addObject:v];
    ViewerController *pick = nil;
    for (ViewerController *v in open) if (!pick && [self.t2Series length] && [SeriesUID(v) isEqualToString:self.t2Series]) pick = v;
    for (ViewerController *v in open) if (!pick && (PIRHasNamed(v, PIRNamePZ) || PIRHasNamed(v, PIRNameTZ))) pick = v;
    // Not another T2 series while the prostate is known from a closed one: its volume would be lost.
    if (!self.lastLabels) for (ViewerController *v in open) if (!pick && LooksLikeT2(v) && IsAxial(v)) pick = v;
    if (!pick) return nil;
    self.t2Window = pick;
    self.t2Series = SeriesUID(pick);
    return pick;
}

static BOOL IsAxial(ViewerController *v)
{
    PIRStack *s = [PIRStack stackOfViewer:v error:NULL];
    if (!s) return NO;
    PRGrid g = s.grid;
    double l = sqrt(g.az.x * g.az.x + g.az.y * g.az.y + g.az.z * g.az.z);
    return fabs(g.az.z) > 0.6 * l;
}

// t2: NO when v only tells which study it is.
- (void)useViewer:(ViewerController *)v asT2:(BOOL)t2
{
    PIRStudy *study = v ? [PIRStudy studyOfViewer:v] : nil;
    if (!study) { [self refuse:@"This series belongs to no study in the database."]; return; }
    if (![study.uid isEqualToString:self.study.uid]) {
        [self saveState];
        [self stopTool];
        self.study = study;
        self.modelSeries = nil;
        self.lastLabels = nil;
        self.t2Window = nil;
        self.t2Series = nil;
        self.undo = nil;
        self.textByUser = self.sizeByUser = NO;
        [self.modelView setSurfaces:@[]];
        [self loadState];
    }
    if (t2) {
        self.t2Window = v;
        self.t2Series = SeriesUID(v);
    }
    [self showSeries];
    [self showAll];
    [self scheduleRefresh];
}

- (void)showSeries
{
    ViewerController *t2 = self.t2Viewer;
    [self.seriesLabel setStringValue:t2 ? [NSString stringWithFormat:@"T2 series: %@", SeriesName(t2)] : @"T2 series: not open"];
    [self.seriesLabel setTextColor:t2 ? [NSColor labelColor] : [NSColor systemOrangeColor]];
}

- (void)useFrontSeries:(id)sender
{
    ViewerController *v = [ViewerController frontMostDisplayed2DViewer];
    if (!v) { [self refuse:@"Open the axial T2 series first."]; return; }
    if (!IsAxial(v)) { [self refuse:@"The series in front is not axial. Bring the axial T2 series to the front and click again."]; return; }
    if (IsDiffusion(v)) { [self refuse:[NSString stringWithFormat:@"The series in front, “%@”, is diffusion. Bring the axial T2 series to the front and click again.", SeriesName(v)]]; return; }
    [self useViewer:v asT2:YES];
    [self say:@"Click “Segment Prostate”, or paint the lesions straight away."];
}

- (void)showForViewer:(ViewerController *)viewer
{
    if (!self.panel) [self buildPanel];
    ViewerController *current = [self findT2];
    BOOL sameStudy = current && viewer && [StudyUID(viewer) isEqualToString:self.study.uid ?: @""];
    if (viewer && !sameStudy) {
        // The series that already has the contours, else an axial one called T2, else the one in front.
        ViewerController *pick = nil;
        NSString *uid = StudyUID(viewer);
        for (ViewerController *v in [ViewerController getDisplayed2DViewers])
            if (uid && [StudyUID(v) isEqualToString:uid] && (PIRHasNamed(v, PIRNamePZ) || PIRHasNamed(v, PIRNameTZ))) pick = v;
        if (!pick)
            for (ViewerController *v in [@[viewer] arrayByAddingObjectsFromArray:[ViewerController getDisplayed2DViewers]])
                if (!pick && uid && [StudyUID(v) isEqualToString:uid] && LooksLikeT2(v) && IsAxial(v)) pick = v;
        [self useViewer:pick ?: viewer asT2:pick != nil];
        [self say:pick ? @"Click “Segment Prostate”, or paint the lesions straight away." : @"Bring the axial T2 series to the front and click “Use Front Series as T2”."];
    }
    if (![self.panel isVisible]) {
        NSRect vf = viewer ? [[viewer window] frame] : [[NSScreen mainScreen] visibleFrame], screen = [[[viewer window] screen] ?: [NSScreen mainScreen] visibleFrame];
        NSRect f = [self.panel frame];
        f.origin.x = MAX(NSMinX(screen), MIN(NSMaxX(vf), NSMaxX(screen)) - NSWidth(f) - 10);
        f.origin.y = MAX(NSMinY(screen), MIN(NSMaxY(vf), NSMaxY(screen)) - NSHeight(f) - 40);
        [self.panel setFrame:f display:YES];
    }
    [self showSeries];
    [self.panel orderFront:nil];
}

#pragma mark State on disk

- (NSString *)statePath
{
    if (![self.study.uid length]) return nil;
    NSMutableCharacterSet *ok = [NSMutableCharacterSet alphanumericCharacterSet];
    [ok addCharactersInString:@".-"];
    NSString *name = [[self.study.uid componentsSeparatedByCharactersInSet:[ok invertedSet]] componentsJoinedByString:@"_"];
    return [[PIRSupportFolder(@"Reports") stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"json"];
}

- (void)saveState
{
    NSString *path = [self statePath];
    if (!path) return;
    NSMutableDictionary *d = [[self.report state] mutableCopy];
    d[@"sizeByUser"] = @(self.sizeByUser);
    d[@"contourSeries"] = [self.contourSeries allObjects];
    d[@"toClear"] = [self.toClear allObjects];
    if (self.textByUser) d[@"text"] = [[self.textView string] copy];
    NSData *json = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:NULL];
    [json writeToFile:path options:NSDataWritingAtomic error:NULL];
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:path error:NULL];
}

- (void)loadState
{
    NSString *path = [self statePath];
    NSData *json = path ? [NSData dataWithContentsOfFile:path] : nil;
    id d = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL] : nil;
    [self.contourSeries removeAllObjects];
    [self.toClear removeAllObjects];
    if (![d isKindOfClass:[NSDictionary class]]) { [self.report clear]; return; }
    for (NSString *k in @[@"contourSeries", @"toClear"]) {
        id list = d[k];
        if (![list isKindOfClass:[NSArray class]]) continue;
        for (id uid in list) if ([uid isKindOfClass:[NSString class]]) [([k isEqualToString:@"toClear"] ? self.toClear : self.contourSeries) addObject:uid];
    }
    [self.report setState:d];
    self.sizeByUser = [d[@"sizeByUser"] isKindOfClass:[NSNumber class]] && [d[@"sizeByUser"] boolValue];
    if ([d[@"text"] isKindOfClass:[NSString class]]) { [self.textView setString:d[@"text"]]; self.textByUser = YES; }
}

#pragma mark Reset

// Clears the contours of series that were closed at the last reset and are open now.
- (void)clearReopened
{
    if (![self.toClear count] || !self.study) return;
    for (ViewerController *v in [ViewerController getDisplayed2DViewers]) {
        NSString *uid = SeriesUID(v);
        if (![uid length] || ![self.toClear containsObject:uid] || ![StudyUID(v) isEqualToString:self.study.uid]) continue;
        PIRRemoveAll(v);
        [self.toClear removeObject:uid];
        [self saveState];
    }
}

- (void)viewerLoaded:(NSNotification *)n
{
    if (!self.study || !self.panel) return;
    // Once the viewer has put its saved contours on the images.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self clearReopened];
        if ([self.panel isVisible]) [self scheduleRefresh];
    });
}

- (void)resetAll:(id)sender
{
    if (!self.study) { [self refuse:@"No study is open in the plugin."]; return; }
    NSAlert *a = [[NSAlert alloc] init];
    [a setAlertStyle:NSAlertStyleWarning];
    [a setMessageText:@"Reset everything for this study?"];
    [a setInformativeText:@"This removes the prostate outline and all lesions from every series of the study, with their scores, sectors, the exam data and the report text. It cannot be undone.\n\n"
                          @"Screenshots, rotations and reports already saved to the study stay: delete those series in the database if you do not need them. Your own ROIs are not touched."];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Reset All"];
    if ([a runModal] != NSAlertSecondButtonReturn) return;

    if (_job) atomic_store(&_job->cancelled, 1);           // a segmentation that is running adds nothing
    [self stopTool];
    [self.panel makeFirstResponder:nil];                   // ends typing before the fields are cleared
    self.undo = nil;
    NSMutableSet *open = [NSMutableSet set];
    long series = 0;
    for (ViewerController *v in [ViewerController getDisplayed2DViewers]) {
        if (![StudyUID(v) isEqualToString:self.study.uid]) continue;
        if (PIRRemoveAll(v)) series++;
        [open addObject:SeriesUID(v)];
    }
    for (PIRLesion *x in self.report.lesions) if ([x.series length]) [self.contourSeries addObject:x.series];
    [self.toClear unionSet:self.contourSeries];
    [self.toClear minusSet:open];
    [self.contourSeries removeAllObjects];
    [self.report clear];
    self.sizeByUser = self.textByUser = NO;
    self.lastLabels = nil;
    self.modelSeries = nil;
    self.modelRequest++;                                   // a model being built is dropped
    [self.modelView setSurfaces:@[]];
    [self.modelHint setHidden:NO];
    [self.glandLabel setStringValue:@"No outline yet."];
    [self.lesionControl setSelectedSegment:0];
    [self showStep:0];
    [self refresh];
    [self showLesionMeasures];
    [self showAll];
    [self saveState];
    NSUInteger later = [self.toClear count];
    [self say:[NSString stringWithFormat:@"Everything was reset: contours removed from %ld open series.%@", series,
               later ? [NSString stringWithFormat:@" %lu closed series will be cleared when opened.", (unsigned long)later] : @""]];
}

- (void)appQuits:(NSNotification *)n { [self saveState]; }

#pragma mark - Panel

static NSTextField *Label(NSString *s)
{
    NSTextField *f = [NSTextField wrappingLabelWithString:s];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setPreferredMaxLayoutWidth:kTextWidth];
    return f;
}
static NSTextField *Caption(NSString *s, CGFloat width)
{
    NSTextField *f = [NSTextField labelWithString:s];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setAlignment:NSTextAlignmentRight];
    if (width > 0) [[f.widthAnchor constraintEqualToConstant:width] setActive:YES];
    return f;
}
static NSTextField *Heading(NSString *s)
{
    NSTextField *f = [NSTextField labelWithString:s];
    [f setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize] + 1]];
    return f;
}
static NSButton *Button(NSString *title, id target, SEL action)
{
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    [b setControlSize:NSControlSizeSmall];
    [b setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    return b;
}
static NSPopUpButton *Popup(NSArray *titles, id target, SEL action)
{
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [p setControlSize:NSControlSizeSmall];
    [p setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [p addItemsWithTitles:titles];
    [p setTarget:target];
    [p setAction:action];
    return p;
}
static NSStackView *Row(NSArray *views)
{
    NSStackView *s = [NSStackView stackViewWithViews:views];
    [s setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
    [s setSpacing:6];
    return s;
}
static NSStackView *Column(NSArray *views)
{
    NSStackView *s = [NSStackView stackViewWithViews:views];
    [s setOrientation:NSUserInterfaceLayoutOrientationVertical];
    [s setAlignment:NSLayoutAttributeLeading];
    [s setSpacing:8];
    [s setEdgeInsets:NSEdgeInsetsMake(10, 14, 10, 14)];
    [s setTranslatesAutoresizingMaskIntoConstraints:NO];
    return s;
}
static NSBox *Line(void)
{
    NSBox *b = [[NSBox alloc] init];
    [b setBoxType:NSBoxSeparator];
    [[b.widthAnchor constraintEqualToConstant:kTextWidth] setActive:YES];
    return b;
}
static void Fill(NSView *host, NSView *v)
{
    [v setTranslatesAutoresizingMaskIntoConstraints:NO];
    [host addSubview:v];
    [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:host.topAnchor], [v.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
                                              [v.trailingAnchor constraintEqualToAnchor:host.trailingAnchor], [v.bottomAnchor constraintEqualToAnchor:host.bottomAnchor]]];
}

- (NSTextField *)field:(CGFloat)width
{
    NSTextField *f = [NSTextField textFieldWithString:@""];
    [f setControlSize:NSControlSizeSmall];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setDelegate:self];
    [[f.widthAnchor constraintEqualToConstant:width] setActive:YES];
    return f;
}

// Blue while its tool is active. Drawn with a layer: macOS greys a standard button's colour when the
// panel is not the key window, which it rarely is while you paint in the viewer.
- (NSButton *)toolButton:(NSString *)title tool:(NSString *)tool
{
    NSButton *b = Button(title, self, @selector(toolClicked:));
    [b setIdentifier:tool];
    [b setButtonType:NSButtonTypeMomentaryChange];
    [b setBordered:NO];
    [b setWantsLayer:YES];
    b.layer.cornerRadius = 5;
    b.layer.borderWidth = 0.5;
    [[b.widthAnchor constraintEqualToConstant:[b intrinsicContentSize].width + 20] setActive:YES];
    [[b.heightAnchor constraintEqualToConstant:22] setActive:YES];
    [self.toolButtons addObject:b];
    return b;
}

- (void)styleToolButtons
{
    for (NSButton *b in self.toolButtons) {
        BOOL on = [[b identifier] isEqualToString:self.tool ?: @""];
        b.layer.backgroundColor = (on ? [NSColor systemBlueColor] : [NSColor colorWithWhite:0.5 alpha:0.15]).CGColor;
        b.layer.borderColor = (on ? [NSColor systemBlueColor] : [NSColor colorWithWhite:0.5 alpha:0.45]).CGColor;
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        [ps setAlignment:NSTextAlignmentCenter];
        CGFloat size = [NSFont smallSystemFontSize];
        [b setAttributedTitle:[[NSAttributedString alloc] initWithString:[b title] attributes:@{
            NSForegroundColorAttributeName: on ? [NSColor whiteColor] : [NSColor labelColor],
            NSFontAttributeName: on ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size], NSParagraphStyleAttributeName: ps}]];
    }
}

- (NSView *)radiusRow
{
    NSSlider *s = [NSSlider sliderWithValue:[[NSUserDefaults standardUserDefaults] doubleForKey:kKeyRadius] minValue:0.5 maxValue:12 target:self action:@selector(radiusChanged:)];
    [s setControlSize:NSControlSizeSmall];
    [[s.widthAnchor constraintEqualToConstant:140] setActive:YES];
    NSTextField *l = [NSTextField labelWithString:@""];
    [l setFont:[NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular]];
    [self.radiusSliders addObject:s];
    [self.radiusLabels addObject:l];
    return Row(@[Caption(@"Brush radius", 0), s, l]);
}

- (void)radiusChanged:(NSSlider *)sender
{
    if (sender) [[NSUserDefaults standardUserDefaults] setDouble:round([sender doubleValue] * 2) / 2 forKey:kKeyRadius];
    double r = [[NSUserDefaults standardUserDefaults] doubleForKey:kKeyRadius];
    for (NSSlider *s in self.radiusSliders) [s setDoubleValue:r];
    for (NSTextField *l in self.radiusLabels) [l setStringValue:[NSString stringWithFormat:@"%.1f mm", r]];
}

- (NSView *)buildProstateStep
{
    self.seriesLabel = Label(@"T2 series: —");
    [self.seriesLabel setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]]];
    self.segmentButton = Button(@"Segment Prostate", self, @selector(segment:));
    self.progress = [[NSProgressIndicator alloc] init];
    [self.progress setStyle:NSProgressIndicatorStyleBar];
    [self.progress setIndeterminate:NO];
    [self.progress setMaxValue:1];
    [self.progress setHidden:YES];
    [self.progress setControlSize:NSControlSizeSmall];
    [[self.progress.widthAnchor constraintEqualToConstant:180] setActive:YES];
    self.glandLabel = Label(@"");
    [self.glandLabel setSelectable:YES];
    return Column(@[
        Heading(@"Prostate"),
        self.seriesLabel,
        Button(@"Use Front Series as T2", self, @selector(useFrontSeries:)),
        Label(@"The network outlines the peripheral zone (PZ, yellow) and the rest of the gland (TZ, blue: transition and central zones, anterior stroma) on the axial T2 images. It runs on this Mac; nothing is sent anywhere."),
        Row(@[self.segmentButton, self.progress]),
        Line(),
        Heading(@"Correct the outline"),
        Label(@"Paint on the T2 images, image by image. Painting one zone takes the pixels from the other. Hold ⌥ to erase with a brush."),
        Row(@[[self toolButton:@"Brush PZ" tool:@"brush PZ"], [self toolButton:@"Brush TZ" tool:@"brush TZ"], [self toolButton:@"Eraser" tool:@"erase zones"], Button(@"Undo Stroke", self, @selector(undoStroke:))]),
        [self radiusRow],
        Button(@"Delete Prostate Outline…", self, @selector(deleteZones:)),
        Line(),
        Heading(@"Measurements"),
        self.glandLabel]);
}

- (NSPopUpButton *)scorePopup:(NSArray *)titles
{
    NSPopUpButton *p = Popup(titles, self, @selector(scoreChanged:));
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scoreOpens:) name:NSPopUpButtonWillPopUpNotification object:p];
    return p;
}

- (NSView *)buildLesionStep
{
    self.lesionControl = [NSSegmentedControl segmentedControlWithLabels:@[@"Lesion 1", @"Lesion 2", @"Lesion 3", @"Lesion 4"]
                                                           trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(lesionChosen:)];
    [self.lesionControl setSelectedSegment:0];
    self.lesionLabel = Label(@"");
    [self.lesionLabel setSelectable:YES];
    self.zonePopup = Popup(@[@"Peripheral zone: DWI is dominant", @"Transition zone: T2W is dominant"], self, @selector(zoneChanged:));
    NSArray *scores = @[@"—", @"X (inadequate)", @"1", @"2", @"3", @"4", @"5"];
    self.t2Popup = [self scorePopup:scores];
    self.dwiPopup = [self scorePopup:scores];
    self.dcePopup = [self scorePopup:@[@"—", @"X (not performed)", @"− negative", @"+ positive"]];
    self.epePopup = Popup(@[@"— not stated", @"No signs", @"Suspected", @"Definite"], self, @selector(scoreChanged:));
    self.categoryLabel = [NSTextField labelWithString:@"PI-RADS —"];
    [self.categoryLabel setFont:[NSFont boldSystemFontOfSize:20]];
    self.warningLabel = Label(@"");
    [self.warningLabel setTextColor:[NSColor systemOrangeColor]];
    self.sectorLabel = Label(@"");
    self.followBox = [NSButton checkboxWithTitle:@"Open the reference figure when I score" target:self action:@selector(followChanged:)];
    [self.followBox setControlSize:NSControlSizeSmall];
    [self.followBox setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [self.followBox setState:[[NSUserDefaults standardUserDefaults] boolForKey:kKeyFollow] ? NSControlStateValueOn : NSControlStateValueOff];
    return Column(@[
        self.lesionControl,
        Label(@"Paint the lesion on the axial T2, ADC or DWI images of this study, wherever it is seen best, on every image it is on. Hold ⌥ to erase."),
        Row(@[[self toolButton:@"Brush" tool:@"brush lesion"], [self toolButton:@"Eraser" tool:@"erase lesion"], Button(@"Undo Stroke", self, @selector(undoStroke:)),
              Button(@"Copy to T2", self, @selector(copyToT2:)), Button(@"Delete…", self, @selector(deleteLesion:))]),
        [self radiusRow],
        self.lesionLabel,
        Line(),
        Row(@[Caption(@"Criteria", 60), self.zonePopup]),
        Row(@[Caption(@"T2W", 60), self.t2Popup, Caption(@"DWI", 0), self.dwiPopup]),
        Row(@[Caption(@"DCE", 60), self.dcePopup, Caption(@"EPE", 0), self.epePopup]),
        self.followBox,
        self.categoryLabel,
        self.warningLabel,
        Line(),
        self.sectorLabel,
        Row(@[Button(@"Show Sector Map", self, @selector(openMap:)), Button(@"Suggest Again", self, @selector(suggestAgain:))])]);
}

- (NSView *)buildReportStep
{
    self.languagePopup = Popup(@[@"Русский", @"English"], self, @selector(languageChanged:));
    [self.languagePopup selectItemAtIndex:[self language]];
    self.protocolPopup = Popup(@[@"Multiparametric (with DCE)", @"Biparametric (no DCE)"], self, @selector(examChanged:));
    self.psaField = [self field:60];
    self.trField = [self field:40];
    self.apField = [self field:40];
    self.ccField = [self field:40];
    self.volumePopup = Popup(@[@"by segmentation", @"ellipsoid formula"], self, @selector(examChanged:));
    self.densityLabel = Caption(@"", 0);
    NSArray *side = @[@"—", @"no signs", @"right", @"left", @"both sides"], *found = @[@"—", @"none suspicious", @"suspicious"];
    self.examPopups = @{
        @"quality": Popup(@[@"—", @"adequate", @"limited"], self, @selector(examChanged:)),
        @"haemorrhage": Popup(@[@"—", @"none", @"present"], self, @selector(examChanged:)),
        @"biopsy": Popup(@[@"—", @"none before", @"negative", @"positive"], self, @selector(examChanged:)),
        @"vesicles": Popup(side, self, @selector(examChanged:)), @"bundles": Popup(side, self, @selector(examChanged:)),
        @"nodes": Popup(found, self, @selector(examChanged:)), @"bones": Popup(found, self, @selector(examChanged:)),
        @"noLesionCategory": Popup(@[@"—", @"PI-RADS 1", @"PI-RADS 2"], self, @selector(examChanged:))};
    NSDictionary *x = self.examPopups;
    self.commentField = [self field:kTextWidth - 70];
    self.checksLabel = Label(@"");
    [self.checksLabel setTextColor:[NSColor systemOrangeColor]];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kTextWidth, 200)];
    [scroll setHasVerticalScroller:YES];
    [scroll setBorderType:NSBezelBorder];
    self.textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, kTextWidth, 200)];
    [self.textView setRichText:NO];
    [self.textView setFont:[NSFont systemFontOfSize:12]];
    [self.textView setAutoresizingMask:NSViewWidthSizable];
    [self.textView setVerticallyResizable:YES];
    [[self.textView textContainer] setWidthTracksTextView:YES];
    [self.textView setAllowsUndo:YES];
    [self.textView setDelegate:self];
    [scroll setDocumentView:self.textView];
    [[scroll.widthAnchor constraintEqualToConstant:kTextWidth] setActive:YES];
    [[scroll.heightAnchor constraintGreaterThanOrEqualToConstant:140] setActive:YES];
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    const CGFloat c = 78;
    NSStackView *all = Column(@[
        Row(@[Caption(@"Protocol", c), self.protocolPopup]),
        Row(@[Caption(@"PSA, ng/ml", c), self.psaField, Caption(@"Quality", 0), x[@"quality"]]),
        Row(@[Caption(@"Prostate, mm", c), self.trField, Caption(@"×", 0), self.apField, Caption(@"×", 0), self.ccField]),
        Row(@[Caption(@"Volume", c), self.volumePopup, self.densityLabel]),
        Row(@[Caption(@"Biopsy", c), x[@"biopsy"], Caption(@"Haemorrhage", 0), x[@"haemorrhage"]]),
        Row(@[Caption(@"SV invasion", c), x[@"vesicles"], Caption(@"NVB", 0), x[@"bundles"]]),
        Row(@[Caption(@"Lymph nodes", c), x[@"nodes"], Caption(@"Bones", 0), x[@"bones"]]),
        Row(@[Caption(@"If no lesion", c), x[@"noLesionCategory"]]),
        Row(@[Caption(@"Comment", c - 20), self.commentField]),
        Line(),
        self.checksLabel,
        Row(@[Caption(@"Report language", 0), self.languagePopup, Button(@"Regenerate Text", self, @selector(regenerate:))]),
        scroll,
        Row(@[Button(@"Copy Report", self, @selector(copyReport:)), Button(@"Save PDF to Study", self, @selector(savePDF:))])]);
    [all setDistribution:NSStackViewDistributionFill];           // the text takes the height that is left
    return all;
}

- (NSView *)buildModelSide
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSView *v = [[NSView alloc] init];
    self.modelView = [[PIRModelView alloc] initWithFrame:NSMakeRect(0, 0, kSideWidth, 500) options:nil];
    self.modelView.opacity = [d doubleForKey:kKeyOpacity];
    self.modelHint = Label(@"The model appears when the prostate or a lesion has been outlined.");
    [self.modelHint setTextColor:[NSColor whiteColor]];
    NSMutableArray *views = [NSMutableArray array];
    NSArray *names = @[@"Anterior", @"Posterior", @"Right", @"Left", @"Superior", @"Inferior"];
    for (NSUInteger i = 0; i < [names count]; i++) { NSButton *b = Button(names[i], self, @selector(viewPoint:)); [b setTag:(NSInteger)i]; [views addObject:b]; }
    self.opacitySlider = [NSSlider sliderWithValue:self.modelView.opacity minValue:0.05 maxValue:0.8 target:self action:@selector(opacityChanged:)];
    [self.opacitySlider setControlSize:NSControlSizeSmall];
    [[self.opacitySlider.widthAnchor constraintEqualToConstant:110] setActive:YES];
    self.zonesBox = [NSButton checkboxWithTitle:@"Show transition zone" target:self action:@selector(zonesChanged:)];
    [self.zonesBox setControlSize:NSControlSizeSmall];
    [self.zonesBox setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [self.zonesBox setState:[d boolForKey:kKeyZones] ? NSControlStateValueOn : NSControlStateValueOff];
    NSStackView *bar = Column(@[Row(views), Row(@[Caption(@"Prostate opacity", 0), self.opacitySlider, self.zonesBox]),
                                Row(@[Button(@"Save Screenshot to Study", self, @selector(saveShot:)), Button(@"Save Rotation (36 Images)", self, @selector(saveRotation:))])]);
    for (NSView *s in @[self.modelView, self.modelHint, bar]) { [s setTranslatesAutoresizingMaskIntoConstraints:NO]; [v addSubview:s]; }
    [NSLayoutConstraint activateConstraints:@[
        [self.modelView.topAnchor constraintEqualToAnchor:v.topAnchor], [self.modelView.leadingAnchor constraintEqualToAnchor:v.leadingAnchor],
        [self.modelView.trailingAnchor constraintEqualToAnchor:v.trailingAnchor], [self.modelView.bottomAnchor constraintEqualToAnchor:bar.topAnchor],
        [self.modelHint.centerXAnchor constraintEqualToAnchor:self.modelView.centerXAnchor], [self.modelHint.centerYAnchor constraintEqualToAnchor:self.modelView.centerYAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [bar.bottomAnchor constraintEqualToAnchor:v.bottomAnchor]]];
    return v;
}

- (void)buildPanel
{
    self.toolButtons = [NSMutableArray array];
    self.radiusSliders = [NSMutableArray array];
    self.radiusLabels = [NSMutableArray array];
    BOOL wide = [[NSUserDefaults standardUserDefaults] boolForKey:kKeySide];
    self.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, kLeftWidth + (wide ? kSideWidth : 0), kHeight)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                              backing:NSBackingStoreBuffered defer:YES];
    [self.panel setTitle:@"PI-RADS Reporting Tool"];
    [self.panel setReleasedWhenClosed:NO];
    [self.panel setHidesOnDeactivate:NO];
    [self.panel setFloatingPanel:YES];
    [self.panel setBecomesKeyOnlyIfNeeded:YES];
    [self.panel setDelegate:self];

    NSView *prostate = [self buildProstateStep], *lesions = [self buildLesionStep], *reportStep = [self buildReportStep];
    self.steps = @[prostate, lesions, reportStep];
    self.stepControl = [NSSegmentedControl segmentedControlWithLabels:@[@"1. Prostate", @"2. Lesions", @"3. Report"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(stepChosen:)];
    [self.stepControl setSelectedSegment:0];
    self.sideButton = Button(wide ? @"Hide Side ▸" : @"Show Side ▸", self, @selector(toggleSide:));
    self.stepHost = [[NSView alloc] init];
    self.statusLabel = Label(@"");
    [self.statusLabel setTextColor:[NSColor secondaryLabelColor]];
    self.left = [[NSView alloc] init];
    NSButton *reset = Button(@"Reset All…", self, @selector(resetAll:));
    [reset setToolTip:@"Remove all contours of this study and clear the scores and the report"];
    [reset setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.statusLabel setPreferredMaxLayoutWidth:kTextWidth - 100];
    [self.statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    for (NSView *v in @[self.stepControl, self.sideButton, self.stepHost, self.statusLabel, reset]) { [v setTranslatesAutoresizingMaskIntoConstraints:NO]; [self.left addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [self.left.widthAnchor constraintEqualToConstant:kLeftWidth],
        [self.stepControl.topAnchor constraintEqualToAnchor:self.left.topAnchor constant:10], [self.stepControl.leadingAnchor constraintEqualToAnchor:self.left.leadingAnchor constant:14],
        [self.sideButton.centerYAnchor constraintEqualToAnchor:self.stepControl.centerYAnchor], [self.sideButton.trailingAnchor constraintEqualToAnchor:self.left.trailingAnchor constant:-14],
        [self.stepHost.topAnchor constraintEqualToAnchor:self.stepControl.bottomAnchor constant:4],
        [self.stepHost.leadingAnchor constraintEqualToAnchor:self.left.leadingAnchor], [self.stepHost.trailingAnchor constraintEqualToAnchor:self.left.trailingAnchor],
        [self.stepHost.bottomAnchor constraintLessThanOrEqualToAnchor:self.statusLabel.topAnchor constant:-4],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.left.leadingAnchor constant:14], [self.statusLabel.trailingAnchor constraintEqualToAnchor:reset.leadingAnchor constant:-8],
        [reset.trailingAnchor constraintEqualToAnchor:self.left.trailingAnchor constant:-14], [reset.bottomAnchor constraintEqualToAnchor:self.left.bottomAnchor constant:-10],
        [reset.topAnchor constraintGreaterThanOrEqualToAnchor:self.stepHost.bottomAnchor constant:4],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:self.left.bottomAnchor constant:-10]]];

    NSLayoutConstraint *tall = [self.stepHost.bottomAnchor constraintEqualToAnchor:self.statusLabel.topAnchor constant:-4];
    [tall setPriority:NSLayoutPriorityDefaultLow];
    [tall setActive:YES];

    self.mapView = [[PIRMapView alloc] initWithFrame:NSMakeRect(0, 0, kSideWidth, 600)];
    __weak PIRController *weakSelf = self;
    self.mapView.clicked = ^(int slot) { [weakSelf mapClicked:slot]; };
    self.reference = [[PIRReferencePane alloc] initWithFrame:NSMakeRect(0, 0, kSideWidth, 600)];
    self.sides = @[[self buildModelSide], self.mapView, self.reference];
    self.sideControl = [NSSegmentedControl segmentedControlWithLabels:@[@"3D Model", @"Sector Map", @"Reference"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(sideChosen:)];
    [self.sideControl setSelectedSegment:0];
    self.sideHost = [[NSView alloc] init];
    self.side = [[NSView alloc] init];
    for (NSView *v in @[self.sideControl, self.sideHost]) { [v setTranslatesAutoresizingMaskIntoConstraints:NO]; [self.side addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [self.sideControl.topAnchor constraintEqualToAnchor:self.side.topAnchor constant:10], [self.sideControl.centerXAnchor constraintEqualToAnchor:self.side.centerXAnchor],
        [self.sideHost.topAnchor constraintEqualToAnchor:self.sideControl.bottomAnchor constant:8], [self.sideHost.leadingAnchor constraintEqualToAnchor:self.side.leadingAnchor],
        [self.sideHost.trailingAnchor constraintEqualToAnchor:self.side.trailingAnchor], [self.sideHost.bottomAnchor constraintEqualToAnchor:self.side.bottomAnchor]]];

    NSView *content = [self.panel contentView];
    for (NSView *v in @[self.left, self.side]) { [v setTranslatesAutoresizingMaskIntoConstraints:NO]; [content addSubview:v]; }
    NSLayoutConstraint *sideWidth = [self.side.widthAnchor constraintGreaterThanOrEqualToConstant:420];
    [sideWidth setPriority:NSLayoutPriorityDefaultLow];
    [NSLayoutConstraint activateConstraints:@[
        [self.left.topAnchor constraintEqualToAnchor:content.topAnchor], [self.left.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.left.bottomAnchor constraintEqualToAnchor:content.bottomAnchor], [self.side.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.side.leadingAnchor constraintEqualToAnchor:self.left.trailingAnchor], [self.side.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        sideWidth, [content.heightAnchor constraintGreaterThanOrEqualToConstant:620]]];
    NSLayoutConstraint *sideEnd = [self.side.trailingAnchor constraintEqualToAnchor:content.trailingAnchor];
    [sideEnd setPriority:NSLayoutPriorityDefaultHigh];
    [sideEnd setActive:YES];
    [self.side setHidden:!wide];
    [self setWidths:wide];
    [self radiusChanged:nil];
    [self styleToolButtons];
    [self showStep:0];
    [self showSide:0];
    [self showAll];
}

- (void)setWidths:(BOOL)wide
{
    [self.panel setContentMinSize:NSMakeSize(kLeftWidth + (wide ? 530 : 0), 620)];
    [self.panel setContentMaxSize:NSMakeSize(wide ? 4000 : kLeftWidth, 4000)];
}

- (void)toggleSide:(id)sender { [self setSideShown:[self.side isHidden]]; }

- (void)setSideShown:(BOOL)wide
{
    if (wide != [self.side isHidden]) return;
    NSRect f = [self.panel frame];
    CGFloat right = NSMaxX(f), width = wide ? kLeftWidth + kSideWidth : kLeftWidth;
    [[NSUserDefaults standardUserDefaults] setBool:wide forKey:kKeySide];
    [self setWidths:wide];
    [self.side setHidden:!wide];
    [self.sideButton setTitle:wide ? @"Hide Side ▸" : @"Show Side ▸"];
    f.size.width = width;
    NSRect screen = [[self.panel screen] ?: [NSScreen mainScreen] visibleFrame];
    if (NSMaxX(f) > NSMaxX(screen)) f.origin.x = MAX(NSMinX(screen), right - width);
    [self.panel setFrame:f display:YES];
}

- (void)showStep:(NSInteger)i
{
    for (NSView *v in [[self.stepHost subviews] copy]) [v removeFromSuperview];
    Fill(self.stepHost, self.steps[(NSUInteger)i]);
    [self.stepControl setSelectedSegment:i];
}

- (void)showSide:(NSInteger)i
{
    for (NSView *v in [[self.sideHost subviews] copy]) [v removeFromSuperview];
    Fill(self.sideHost, self.sides[(NSUInteger)i]);
    [self.sideControl setSelectedSegment:i];
}

- (void)stepChosen:(id)sender { [self stopTool]; [self showStep:[self.stepControl selectedSegment]]; [self showAll]; }
- (void)sideChosen:(id)sender { [self showSide:[self.sideControl selectedSegment]]; }
- (void)openMap:(id)sender { [self setSideShown:YES]; [self showSide:1]; }

- (void)windowWillClose:(NSNotification *)n
{
    [self stopTool];
    [self saveState];
}

#pragma mark - Showing the report's state

- (void)showAll
{
    if (!self.panel) return;
    PIRLesion *x = [self lesion];
    int i = [self lesionIndex];
    PIRReport *r = self.report;
    // Lesion
    [self.zonePopup selectItemAtIndex:x.peripheral ? 0 : 1];
    [self.t2Popup selectItemAtIndex:x.t2 + 1];
    [self.dwiPopup selectItemAtIndex:x.dwi + 1];
    [self.dcePopup selectItemAtIndex:r.biparametric ? 1 : x.dce + 1];
    [self.dcePopup setEnabled:!r.biparametric];
    [self.epePopup selectItemAtIndex:x.epe];
    int c = x.present ? [x category] : PR_UNSET;
    [self.categoryLabel setStringValue:c == PR_UNSET ? @"PI-RADS —" : c == PR_X ? @"PI-RADS X" : [NSString stringWithFormat:@"PI-RADS %d", c]];
    [self.categoryLabel setTextColor:c >= 4 ? [NSColor systemRedColor] : c == 3 ? [NSColor systemOrangeColor] : [NSColor labelColor]];
    NSString *mine = [NSString stringWithFormat:@"Lesion %d: ", i + 1];
    NSMutableArray *notes = [NSMutableArray array];
    for (NSString *w in [r warningsIn:PIREnglish]) if ([w hasPrefix:mine]) [notes addObject:[w substringFromIndex:[mine length]]];
    [self.warningLabel setStringValue:[notes componentsJoinedByString:@"\n"]];
    NSString *where = PIRSectorList(x.sectors, PIREnglish);
    [self.sectorLabel setStringValue:[NSString stringWithFormat:@"Sectors%@: %@", x.sectorsByUser || !x.sectors ? @"" : @" (suggested, check them)", [where length] ? where : @"none marked"]];
    // Map: the current lesion on top of the others
    uint32_t colours[PR_SECTOR_SLOTS];
    [self mapColours:colours current:i];
    [self.mapView setColours:colours];
    // Exam
    for (NSString *k in self.examPopups) [self.examPopups[k] selectItemAtIndex:[[r valueForKey:k] integerValue]];
    [self.protocolPopup selectItemAtIndex:r.biparametric ? 1 : 0];
    [self.volumePopup selectItemAtIndex:r.useEllipsoid ? 1 : 0];
    void (^put)(NSTextField *, double, int) = ^(NSTextField *f, double v, int decimals) {
        if (![f currentEditor]) [f setStringValue:v > 0 ? [NSString stringWithFormat:@"%.*f", decimals, v] : @""];
    };
    put(self.psaField, r.psa, 2);
    put(self.trField, r.tr, 0);
    put(self.apField, r.ap, 0);
    put(self.ccField, r.cc, 0);
    if (![self.commentField currentEditor]) [self.commentField setStringValue:r.comment ?: @""];
    [self.densityLabel setStringValue:[r volume] > 0 ? [NSString stringWithFormat:@"%.0f ml%@", [r volume],
        [r psaDensity] > 0 ? [NSString stringWithFormat:@", PSA density %.2f", [r psaDensity]] : @""] : @"—"];
    [self.checksLabel setStringValue:[[r warningsIn:PIREnglish] componentsJoinedByString:@"\n"]];
    if (!self.textByUser) [self.textView setString:[r textIn:[self language]]];
}

- (void)mapColours:(uint32_t *)colours current:(int)current
{
    for (int s = 0; s < PR_SECTOR_SLOTS; s++) colours[s] = 0xFFFFFFFFu;
    for (int k = PIR_LESIONS; k >= 0; k--) {                    // lesion 1 over 4, and the current one over all
        int i = k == 0 ? current : k - 1;
        if (i < 0) continue;
        PIRLesion *x = self.report.lesions[(NSUInteger)i];
        if (!x.present && i != current) continue;
        for (int s = 0; s < PR_SECTOR_SLOTS; s++) if ((x.sectors >> s) & 1) colours[s] = PIRColourOf(PIRLesionName(i));
    }
}

// After any change the user makes to the report.
- (void)changed
{
    [self showAll];
    [self saveState];
    if (self.textByUser) [self say:@"The report text was edited by hand, so it was not changed. “Regenerate Text” writes it anew."];
}

- (void)markPresent:(PIRLesion *)x { if (x.t2 != PR_UNSET || x.dwi != PR_UNSET || x.dce != PR_DCE_UNSET || x.sectorsByUser) x.present = YES; }

#pragma mark Actions: lesion scores

- (void)lesionChosen:(id)sender { self.undo = nil; [self showAll]; [self showLesionMeasures]; }

- (void)scoreChanged:(id)sender
{
    PIRLesion *x = [self lesion];
    x.t2 = (int)[self.t2Popup indexOfSelectedItem] - 1;
    x.dwi = (int)[self.dwiPopup indexOfSelectedItem] - 1;
    if (!self.report.biparametric) x.dce = (int)[self.dcePopup indexOfSelectedItem] - 1;
    x.epe = (int)[self.epePopup indexOfSelectedItem];
    BOOL painted = x.longAxis > 0;
    x.present = painted;
    [self markPresent:x];
    [self changed];
}

- (void)zoneChanged:(id)sender
{
    PIRLesion *x = [self lesion];
    x.peripheral = [self.zonePopup indexOfSelectedItem] == 0;
    x.zoneByUser = YES;
    [self scheduleRefresh];                      // PZ lesions are measured on ADC, TZ lesions on T2W
    [self changed];
}

- (void)scoreOpens:(NSNotification *)n
{
    if ([self.followBox state] != NSControlStateValueOn || [self.side isHidden]) return;
    int sequence = [n object] == self.t2Popup ? 0 : [n object] == self.dwiPopup ? 1 : 2;
    [self.reference showSequence:sequence peripheral:[self lesion].peripheral];
    [self showSide:2];
}

- (void)followChanged:(id)sender { [[NSUserDefaults standardUserDefaults] setBool:[self.followBox state] == NSControlStateValueOn forKey:kKeyFollow]; }

- (void)mapClicked:(int)slot
{
    PIRLesion *x = [self lesion];
    x.sectors ^= (uint64_t)1 << slot;
    x.sectorsByUser = YES;
    [self markPresent:x];
    [self say:[NSString stringWithFormat:@"Lesion %d: %@ %@.", [self lesionIndex] + 1, PIRSectorName(slot, PIREnglish), (x.sectors >> slot) & 1 ? @"marked" : @"unmarked"]];
    [self changed];
}

- (void)suggestAgain:(id)sender
{
    [self lesion].sectorsByUser = [self lesion].zoneByUser = NO;
    [self refresh];
    [self changed];
}

#pragma mark Actions: report

static double Typed(NSTextField *f) { double v = [[[f stringValue] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue]; return v > 0 && v < 100000 ? v : 0; }

- (void)examChanged:(id)sender
{
    PIRReport *r = self.report;
    for (NSString *k in self.examPopups) [r setValue:@([self.examPopups[k] indexOfSelectedItem]) forKey:k];
    r.biparametric = [self.protocolPopup indexOfSelectedItem] == 1;
    r.useEllipsoid = [self.volumePopup indexOfSelectedItem] == 1;
    [self changed];
}

- (void)controlTextDidEndEditing:(NSNotification *)n
{
    id f = [n object];
    PIRReport *r = self.report;
    if (f == self.psaField) r.psa = Typed(f);
    if (f == self.trField || f == self.apField || f == self.ccField) {
        double t = Typed(self.trField), a = Typed(self.apField), c = Typed(self.ccField);
        if (fabs(t - r.tr) > 0.5 || fabs(a - r.ap) > 0.5 || fabs(c - r.cc) > 0.5) { self.sizeByUser = t > 0 || a > 0 || c > 0; r.tr = t; r.ap = a; r.cc = c; }
    }
    if (f == self.commentField) r.comment = [f stringValue];
    dispatch_async(dispatch_get_main_queue(), ^{ [self changed]; });      // once the field editor has gone
}

- (void)textDidChange:(NSNotification *)n { if ([n object] == self.textView) self.textByUser = YES; }

- (void)languageChanged:(id)sender
{
    [[NSUserDefaults standardUserDefaults] setInteger:[self.languagePopup indexOfSelectedItem] forKey:kKeyLanguage];
    [self changed];
}

- (void)regenerate:(id)sender { self.textByUser = NO; [self changed]; [self say:@"The report text was written anew."]; }

- (void)copyReport:(id)sender
{
    [self.panel makeFirstResponder:nil];
    NSPasteboard *p = [NSPasteboard generalPasteboard];
    [p clearContents];
    [p setString:[self.textView string] forType:NSPasteboardTypeString];
    NSUInteger w = [[self.report warningsIn:PIREnglish] count];
    [self say:w ? [NSString stringWithFormat:@"Report copied. %lu note%@ above to check.", (unsigned long)w, w == 1 ? @"" : @"s"] : @"Report copied."];
}

- (void)savePDF:(id)sender
{
    if (!self.study) { [self refuse:@"Open a study first."]; return; }
    [self.panel makeFirstResponder:nil];
    uint32_t colours[PR_SECTOR_SLOTS];
    [self mapColours:colours current:-1];
    NSMutableArray *pictures = [NSMutableArray array];
    if ([self.modelView hasModel])
        for (NSNumber *p in @[@(PIRViewAnterior), @(PIRViewLeft), @(PIRViewInferior)]) {
            CGImageRef im = [self.modelView newPicture:CGSizeMake(700, 700) from:(PIRViewPoint)[p intValue] white:YES caption:nil];
            if (im) [pictures addObject:CFBridgingRelease(im)];
        }
    NSArray *pages = PIRReportPages([self.textView string], self.study, self.report, colours, pictures, [self language]);
    PIRSeries *series = [[PIRSeries alloc] initWithStudy:self.study number:9802 title:@"PI-RADS report"];
    NSString *problem = [series addPages:pages];
    if (problem) [self refuse:problem];
    else [self say:[NSString stringWithFormat:@"The report (%lu page%@) was added to the study as the series “PI-RADS report”.", (unsigned long)[pages count], [pages count] == 1 ? @"" : @"s"]];
}

#pragma mark - Segmentation

static int Progress(void *context, double fraction)
{
    Job *job = context;
    dispatch_async(dispatch_get_main_queue(), ^{
        PIRController *c = [PIRController sharedController];
        if (c.busy) [c.progress setDoubleValue:fraction];
    });
    return atomic_load(&job->cancelled);
}

- (void)segment:(id)sender
{
    if (self.busy) { if (_job) atomic_store(&_job->cancelled, 1); [self say:@"Stopping…"]; return; }
    ViewerController *v = [self findT2];
    if (!v) { [self refuse:@"Bring the axial T2 series to the front and click “Use Front Series as T2”."]; return; }
    NSString *problem = nil;
    PIRStack *stack = [PIRStack stackOfViewer:v error:&problem];
    if (!stack) { [self refuse:problem]; return; }
    NSData *images = [stack images];
    if (!images) { [self refuse:@"The images are not loaded yet, or are in colour. Wait until the series has loaded and try again."]; return; }
    if ([stack maskNamed:PIRNamePZ] || [stack maskNamed:PIRNameTZ]) {
        NSAlert *a = [[NSAlert alloc] init];
        [a setMessageText:@"Replace the prostate outline?"];
        [a setInformativeText:@"The outline on this series, with any corrections you made, will be replaced. Lesions are kept."];
        [a addButtonWithTitle:@"Replace"];
        [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] != NSAlertFirstButtonReturn) return;
    }
    [self stopTool];
    [self clearReopened];
    self.busy = YES;
    [self.segmentButton setTitle:@"Stop"];
    [self.progress setDoubleValue:0];
    [self.progress setHidden:NO];
    [self say:@"Segmenting the prostate…"];
    Job *job = calloc(1, sizeof *job);
    atomic_init(&job->cancelled, 0);
    _job = job;
    PRNet *known = _net;
    NSString *model = [[NSBundle bundleForClass:[self class]] pathForResource:@"prostate_zones" ofType:@"prnet"];
    PRGrid g = stack.grid;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        char err[256] = "the model file is missing from the plugin";
        PRNet *net = known ?: (model ? prnet_load([model fileSystemRepresentation], err, sizeof err) : NULL);
        NSMutableData *labels = [NSMutableData dataWithLength:(size_t)g.w * (size_t)g.h * (size_t)g.n];
        int status = net ? pr_segment(net, [images bytes], &g, Progress, job, [labels mutableBytes], err, sizeof err) : -1;
        NSString *why = @(err);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_net = net;
            self->_job = NULL;
            BOOL stopped = status == 1 || atomic_load(&job->cancelled);
            free(job);
            self.busy = NO;
            [self.segmentButton setTitle:@"Segment Prostate"];
            [self.progress setHidden:YES];
            if (stopped) { [self say:@"Stopped. Nothing was changed."]; return; }
            if (status) { [self refuse:[NSString stringWithFormat:@"The prostate could not be segmented: %@.", why]]; return; }
            if (!stack.viewer || ![[ViewerController getDisplayed2DViewers] containsObject:stack.viewer]) { [self say:@"The T2 series was closed before the segmentation finished."]; return; }
            // The viewer may show another series by now.
            PIRStack *now = [PIRStack stackOfViewer:stack.viewer error:NULL];
            PRGrid h = now ? now.grid : (PRGrid){0};
            if (!now || stack.viewer != self.t2Viewer || memcmp(&h, &g, sizeof g)) { [self say:@"That window shows other images now, so the outline was not added."]; return; }
            [self putLabels:labels on:now];
            self.sizeByUser = NO;
            [self refresh];
            [self say:@"Done. Scroll through the images and correct the outline where needed, above all the peripheral zone, the base and the apex."];
        });
    });
}

- (void)putLabels:(NSData *)labels on:(PIRStack *)stack
{
    const uint8_t *l = [labels bytes];
    NSMutableData *m = [NSMutableData dataWithLength:[labels length]];
    uint8_t *p = [m mutableBytes];
    for (NSUInteger i = 0; i < [labels length]; i++) p[i] = l[i] == PR_CENTRAL;
    [stack putMask:p named:PIRNameTZ];
    for (NSUInteger i = 0; i < [labels length]; i++) p[i] = l[i] == PR_PERIPHERAL;
    [stack putMask:p named:PIRNamePZ];
}

- (BOOL)confirm:(NSString *)question button:(NSString *)button
{
    NSAlert *a = [[NSAlert alloc] init];
    [a setMessageText:question];
    [a addButtonWithTitle:button];
    [a addButtonWithTitle:@"Cancel"];
    return [a runModal] == NSAlertFirstButtonReturn;
}

- (void)deleteZones:(id)sender
{
    ViewerController *v = self.t2Viewer;
    if (!v || !(PIRHasNamed(v, PIRNamePZ) || PIRHasNamed(v, PIRNameTZ))) { [self refuse:@"There is no prostate outline."]; return; }
    if (![self confirm:@"Delete the prostate outline?" button:@"Delete"]) return;
    [self stopTool];
    self.undo = nil;
    PIRRemoveNamed(v, PIRNamePZ);
    PIRRemoveNamed(v, PIRNameTZ);
    [self refresh];
}

#pragma mark - Brush

- (void)toolClicked:(NSButton *)b
{
    NSString *tool = [b identifier];
    if ([tool isEqualToString:self.tool ?: @""]) { [self stopTool]; return; }
    if (![self findT2] && ![[self viewers] count]) { [self styleToolButtons]; [self refuse:@"Open the study first."]; return; }
    self.tool = tool;
    if (!self.mouseMonitor) {
        __weak PIRController *weakSelf = self;
        self.mouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
                                                                  handler:^NSEvent *(NSEvent *e) { PIRController *s = weakSelf; return s ? [s mouse:e] : e; }];
    }
    for (ViewerController *v in [self viewers]) [v setROIToolTag:tWL];      // no ROI tool of the viewer under the brush
    [self styleToolButtons];
    [self say:[tool hasSuffix:@"lesion"] ? [NSString stringWithFormat:@"%@ lesion %d on the images. Click the button again to stop.", [tool hasPrefix:@"brush"] ? @"Paint" : @"Erase", [self lesionIndex] + 1]
                                         : @"Drag on the T2 images. Click the button again to stop."];
}

- (void)stopTool
{
    if (self.stroking) [self endStroke];
    if (self.mouseMonitor) [NSEvent removeMonitor:self.mouseMonitor];
    self.mouseMonitor = nil;
    self.tool = nil;
    [self styleToolButtons];
}

- (NSArray<NSString *> *)strokeNames
{
    return [self.tool hasSuffix:@"lesion"] ? @[PIRLesionName([self lesionIndex])] : @[PIRNamePZ, PIRNameTZ];
}

- (NSEvent *)mouse:(NSEvent *)e
{
    if ([e type] == NSEventTypeLeftMouseDown) {
        if (self.stroking) [self endStroke];
        ViewerController *hit = nil;
        BOOL zones = ![self.tool hasSuffix:@"lesion"];
        for (ViewerController *v in [self viewers]) {
            DCMView *view = [v imageView];
            if ([e window] == [view window] && NSPointInRect([view convertPoint:[e locationInWindow] fromView:nil], [view visibleRect])) { hit = v; break; }
        }
        if (!hit) return e;
        if (zones && hit != self.t2Viewer) { [self refuse:@"The prostate outline is on the T2 series: paint there."]; return nil; }
        return [self beginStroke:hit event:e] ? nil : e;
    }
    if (!self.stroking) return e;
    ViewerController *v = self.strokeViewer;
    if (!v) { self.stroking = NO; return e; }
    NSPoint p = [self imagePoint:e in:[v imageView]];
    [self paintFrom:self.lastPoint to:p];
    self.lastPoint = p;
    if ([e type] == NSEventTypeLeftMouseUp) [self endStroke];
    else if (CFAbsoluteTimeGetCurrent() - self.lastDraw > 0.04) [self drawStroke];
    return nil;                                  // the viewer does not see the brush's events
}

- (NSPoint)imagePoint:(NSEvent *)e in:(DCMView *)view { return [view ConvertFromNSView2GL:[view convertPoint:[e locationInWindow] fromView:nil]]; }

- (BOOL)beginStroke:(ViewerController *)v event:(NSEvent *)e
{
    [self clearReopened];                        // never after something new was painted
    long image = [[v imageView] curImage];
    BOOL lesion = [self.tool hasSuffix:@"lesion"], erase = [self.tool hasPrefix:@"erase"] || ([e modifierFlags] & NSEventModifierFlagOption);
    if (lesion && !erase) {
        NSString *problem = nil;
        if (![PIRStack stackOfViewer:v error:&problem]) { [self refuse:problem]; return NO; }
    }
    NSMutableDictionary *masks = [NSMutableDictionary dictionary], *before = [NSMutableDictionary dictionary];
    BOOL any = NO;
    for (NSString *name in [self strokeNames]) {
        BOOL found = NO;
        NSMutableData *m = PIRMaskOnImage(v, image, name, &found);
        if (!m) return NO;
        masks[name] = m;
        before[name] = [m copy];
        any |= found;
    }
    if (erase && !any) { [self say:@"There is nothing to erase on this image."]; return NO; }
    self.strokeMasks = masks;
    self.strokeViewer = v;
    self.strokeImage = image;
    self.strokeErases = erase;
    self.undo = @{@"viewer": [NSValue valueWithNonretainedObject:v], @"image": @(image), @"masks": before, @"pix": [NSValue valueWithNonretainedObject:[v pixList:[v curMovieIndex]][(NSUInteger)image]]};
    self.stroking = YES;
    // The painted ROI gets a texture as large as the image, so that the stroke can change it in place.
    if (!erase) { NSString *name = [self paintName]; PIRBeginStroke(v, image, name, [masks[name] bytes]); }
    self.lastPoint = [self imagePoint:e in:[v imageView]];
    [self paintFrom:self.lastPoint to:self.lastPoint];
    [self drawStroke];
    return YES;
}

- (NSString *)paintName { return [self.tool hasSuffix:@"lesion"] ? PIRLesionName([self lesionIndex]) : [self.tool isEqualToString:@"brush PZ"] ? PIRNamePZ : PIRNameTZ; }

- (void)paintFrom:(NSPoint)a to:(NSPoint)b
{
    ViewerController *v = self.strokeViewer;
    NSArray *pixList = [v pixList:[v curMovieIndex]];
    if (self.strokeImage >= (long)[pixList count]) return;
    DCMPix *pix = pixList[(NSUInteger)self.strokeImage];
    long w = [pix pwidth], h = [pix pheight];
    double sx = [pix pixelSpacingX] > 0 ? [pix pixelSpacingX] : 1, sy = [pix pixelSpacingY] > 0 ? [pix pixelSpacingY] : 1;
    // At least the pixel under the pointer, also with a small brush on coarse ADC pixels.
    double r = MAX([[NSUserDefaults standardUserDefaults] doubleForKey:kKeyRadius], 0.51 * hypot(sx, sy));
    int steps = MAX(1, (int)ceil(hypot((b.x - a.x) * sx, (b.y - a.y) * sy) / (0.3 * MIN(sx, sy))));
    long rx = (long)ceil(r / sx) + 1, ry = (long)ceil(r / sy) + 1;
    NSString *target = self.strokeErases ? nil : [self paintName];
    for (NSString *name in self.strokeMasks) {
        uint8_t *m = [self.strokeMasks[name] mutableBytes], value = [name isEqualToString:target ?: @""];
        if ((long)[self.strokeMasks[name] length] < w * h) return;
        for (int i = 0; i <= steps; i++) {
            double t = (double)i / steps, cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t;
            for (long y = MAX(0, (long)floor(cy) - ry); y <= MIN(h - 1, (long)floor(cy) + ry); y++)
                for (long x = MAX(0, (long)floor(cx) - rx); x <= MIN(w - 1, (long)floor(cx) + rx); x++)
                    if (hypot((x + 0.5 - cx) * sx, (y + 0.5 - cy) * sy) <= r) m[y * w + x] = value;
        }
    }
}

- (void)drawStroke
{
    ViewerController *v = self.strokeViewer;
    for (NSString *name in self.strokeMasks) PIRPutMaskOnImage(v, self.strokeImage, name, [self.strokeMasks[name] bytes]);
    [v needsDisplayUpdate];
    self.lastDraw = CFAbsoluteTimeGetCurrent();
}

- (void)endStroke
{
    if (self.strokeViewer) [self drawStroke];
    self.stroking = NO;
    self.strokeMasks = nil;
    [self scheduleRefresh];
}

- (void)undoStroke:(id)sender
{
    NSDictionary *u = self.undo;
    ViewerController *v = nil;
    for (ViewerController *x in [self viewers]) if (u && [u[@"viewer"] nonretainedObjectValue] == x) v = x;
    long image = [u[@"image"] longValue];
    NSArray *pixList = [v pixList:[v curMovieIndex]];
    if (!v || self.stroking || image >= (long)[pixList count] || [u[@"pix"] nonretainedObjectValue] != pixList[(NSUInteger)image]) { [self refuse:@"There is no stroke to undo."]; return; }
    for (NSString *name in u[@"masks"]) PIRPutMaskOnImage(v, image, name, [u[@"masks"][name] bytes]);
    [v setImageIndex:image];
    [v needsDisplayUpdate];
    self.undo = nil;
    [self say:@"The last stroke was undone."];
    [self scheduleRefresh];
}

- (void)deleteLesion:(id)sender
{
    int i = [self lesionIndex];
    if (![self confirm:[NSString stringWithFormat:@"Delete lesion %d, its contours and scores?", i + 1] button:@"Delete"]) return;
    [self stopTool];
    self.undo = nil;
    for (ViewerController *v in [self viewers]) PIRRemoveNamed(v, PIRLesionName(i));
    NSMutableArray *a = [self.report.lesions mutableCopy];
    PIRLesion *fresh = [[PIRLesion alloc] init];
    fresh.noDCE = self.report.biparametric;
    a[(NSUInteger)i] = fresh;
    [self.report replaceLesions:a];
    [self refresh];
    [self changed];
}

- (void)copyToT2:(id)sender
{
    NSString *const failed = @"The lesion was not copied";
    int number = [self lesionIndex] + 1;
    NSString *name = PIRLesionName(number - 1), *problem = nil;
    ViewerController *t2 = [self findT2];
    if (!t2) { [self explain:failed because:@"No T2 series of this study is open, or the plugin did not recognise it. Bring the axial T2 series to the front, click “Use Front Series as T2” on the Prostate tab, and try again."]; return; }
    PIRStack *to = [PIRStack stackOfViewer:t2 error:&problem], *from = nil;
    if (!to) { [self explain:failed because:[NSString stringWithFormat:@"The T2 series “%@” cannot be used. %@", SeriesName(t2), problem]]; return; }
    NSData *mask = nil;
    NSMutableArray *looked = [NSMutableArray array];
    for (ViewerController *v in [self viewers]) {
        if (v == t2 || mask) continue;
        PIRStack *s = [PIRStack stackOfViewer:v error:&problem];
        [looked addObject:s ? [NSString stringWithFormat:@"“%@”", SeriesName(v)] : [NSString stringWithFormat:@"“%@” (not usable: %@)", SeriesName(v), problem]];
        NSData *m = [s maskNamed:name];
        if (m) { mask = m; from = s; }
    }
    if (!mask) {
        [self explain:failed because:[NSString stringWithFormat:@"Lesion %d was not found on another open series of this study. Looked on: %@. T2 is “%@”.\n\n"
                                      @"Check that lesion %d is the one selected above, and that it was painted with this plugin’s Brush: contours drawn with the viewer’s own tools are not used.",
                                      number, [looked count] ? [looked componentsJoinedByString:@", "] : @"no other series is open", SeriesName(t2), number]];
        return;
    }
    if ([to maskNamed:name] && ![self confirm:[NSString stringWithFormat:@"Replace lesion %d on the T2 images?", number] button:@"Replace"]) return;
    PRGrid a = from.grid, b = to.grid;
    NSMutableData *out = [NSMutableData dataWithLength:(size_t)b.w * (size_t)b.h * (size_t)b.n];
    pr_transfer([mask bytes], &a, &b, [out mutableBytes]);
    PRMeasure m;
    pr_measure([out bytes], &b, &m);
    if (!m.voxels) {
        [self explain:failed because:[NSString stringWithFormat:@"By position, the lesion on “%@” lies outside the images of “%@”. The two series may cover different regions, or have no common position information.",
                                      SeriesName(from.viewer), SeriesName(t2)]];
        return;
    }
    [self stopTool];
    [self clearReopened];
    [to putMask:[out bytes] named:name];
    self.undo = nil;
    [t2 setImageIndex:[to imageNumberOfSlice:m.slice] - 1];      // show it
    [t2 needsDisplayUpdate];
    [self refresh];
    [self say:[NSString stringWithFormat:@"Lesion %d was copied from “%@” to T2, now on image %ld. DWI is often distorted near the rectum: check the contour and correct it with the brush.",
               number, SeriesName(from.viewer), [to imageNumberOfSlice:m.slice]]];
}

#pragma mark - Measuring

- (void)roiChanged:(NSNotification *)n { [self noteROI:[n object]]; }
- (void)roiRemoved:(NSNotification *)n { if (!self.stroking) [self scheduleRefresh]; }
- (void)noteROI:(id)roi
{
    if (self.stroking || ![roi isKindOfClass:[ROI class]]) return;
    if ([[roi name] hasPrefix:PIRNamePrefix]) [self scheduleRefresh];
}

- (void)viewerClosed:(NSNotification *)n
{
    id v = [n object];
    if (![v isKindOfClass:[ViewerController class]]) return;
    PIRForgetViewer(v);
    if (v == self.strokeViewer) { self.stroking = NO; self.strokeViewer = nil; self.strokeMasks = nil; }
    if (self.undo && [self.undo[@"viewer"] nonretainedObjectValue] == v) self.undo = nil;
    if (v == self.t2Window || !self.t2Window) {
        // What was measured stays in the report; the contours are saved with the series by the viewer.
        [self stopTool];
        [self saveState];
        self.t2Window = nil;                     // found again when the series is reopened
        [self showSeries];
    }
}

- (void)scheduleRefresh
{
    if (self.refreshPending || !self.panel) return;
    self.refreshPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.refreshPending = NO;
        if (self.stroking) return;               // the end of the stroke schedules another
        [self refresh];
    });
}

// Reads the contours back, measures them, suggests zone and sectors, rebuilds the model.
- (void)refresh
{
    if (!self.study) return;
    [self clearReopened];
    for (ViewerController *v in [self viewers]) if (PIRHasAny(v) && [SeriesUID(v) length]) [self.contourSeries addObject:SeriesUID(v)];
    ViewerController *t2 = [self findT2];
    [self showSeries];
    PIRReport *r = self.report;
    PIRStack *base = t2 ? [PIRStack stackOfViewer:t2 error:NULL] : nil;
    // While T2 is closed, the lesions on the other series are still measured, against the prostate as it was.
    NSData *labels = self.lastLabels;
    PRGrid g = base ? base.grid : _lastGrid;
    size_t size = (size_t)g.w * (size_t)g.h * (size_t)g.n;
    if (base) {
        NSData *pz = [base maskNamed:PIRNamePZ], *tz = [base maskNamed:PIRNameTZ];
        labels = nil;
        r.segmentedMl = 0;
        if (pz || tz) {
            NSMutableData *both = [NSMutableData dataWithLength:size];
            labels = both;
            uint8_t *l = [both mutableBytes];
            const uint8_t *p = [pz bytes], *t = [tz bytes];
            long np = 0, nt = 0;
            for (size_t i = 0; i < size; i++) { if (t && t[i]) { l[i] = PR_CENTRAL; nt++; } if (p && p[i]) { if (l[i]) nt--; l[i] = PR_PERIPHERAL; np++; } }
            double voxel = pr_voxel_ml(&g);
            PRGlandSize z;
            pr_gland_size([labels bytes], &g, &z);
            r.segmentedMl = (np + nt) * voxel;
            if (!self.sizeByUser) { r.tr = z.tr; r.ap = z.ap; r.cc = z.cc; }
            [self.glandLabel setStringValue:[NSString stringWithFormat:@"Whole gland %.0f ml (TZ %.0f ml, PZ %.0f ml)\n%.0f × %.0f × %.0f mm (transverse × AP × craniocaudal), ellipsoid %.0f ml",
                r.segmentedMl, nt * voxel, np * voxel, z.tr, z.ap, z.cc, pr_ellipsoid_ml(z.tr, z.ap, z.cc)]];
            if (!np && !nt) labels = nil;
        } else [self.glandLabel setStringValue:@"No outline yet."];
        self.lastLabels = labels;
        _lastGrid = g;
    }

    // Lesions
    NSMutableArray<PIRStack *> *stacks = [NSMutableArray array];
    for (ViewerController *v in [self viewers]) { PIRStack *s = base && v == t2 ? base : [PIRStack stackOfViewer:v error:NULL]; if (s) [stacks addObject:s]; }
    NSMutableArray *shapes = [NSMutableArray array];             // for the model: @[mask, grid, index]
    for (int i = 0; i < PIR_LESIONS; i++) {
        PIRLesion *x = r.lesions[(NSUInteger)i];
        NSMutableArray *found = [NSMutableArray array];          // @[stack, mask]
        for (PIRStack *s in stacks) { NSData *m = [s maskNamed:PIRLesionName(i)]; if (m) [found addObject:@[s, m]]; }
        if (![found count] && x.longAxis > 0 && [x.series length]) {
            // Measured on a series that is not open now: the measurement stays. If it is open, the contour was deleted.
            BOOL open = NO;
            for (PIRStack *s in stacks) if ([SeriesUID(s.viewer) isEqualToString:x.series]) open = YES;
            if (!open) { x.present = YES; continue; }
        }
        x.longAxis = x.shortAxis = x.ml = x.greatest = x.craniocaudal = x.spacing = 0;
        x.measuredOn = x.series = nil;
        x.image = 0;
        if (![found count]) { x.present = NO; if (!x.sectorsByUser) x.sectors = 0; [self markPresent:x]; continue; }
        x.present = YES;
        // The model and the location: from T2 if it is painted there, else from the other series.
        PIRStack *place = found[0][0];
        NSData *mask = found[0][1];
        PRGrid lg = place.grid;
        PRLocation where;
        if (labels && pr_locate([mask bytes], &lg, [labels bytes], &g, &where)) {
            // Bulging parts belong to the outer zone, which is the peripheral one but for the anterior stroma.
            if (!x.zoneByUser) x.peripheral = where.peripheral > where.central || (where.peripheral == 0 && where.central == 0);
            if (!x.sectorsByUser) x.sectors = where.sectors;
        }
        [shapes addObject:@[mask, [NSValue valueWithBytes:&lg objCType:@encode(PRGrid)], @(i)]];
        // The size: on ADC for the peripheral zone and on T2W for the transition zone, when painted there.
        NSArray *best = found[0];
        for (NSArray *f in found) {
            BOOL isT2 = [[self kindOf:[f[0] viewer]] isEqualToString:@"T2W"], bestT2 = [[self kindOf:[best[0] viewer]] isEqualToString:@"T2W"];
            if (x.peripheral ? (bestT2 && !isT2) : (!bestT2 && isT2)) best = f;
        }
        PIRStack *on = best[0];
        PRGrid mg = on.grid;
        PRMeasure m;
        pr_measure([(NSData *)best[1] bytes], &mg, &m);
        x.longAxis = m.longAxis;
        x.shortAxis = m.shortAxis;
        x.ml = m.ml;
        double greatest = 0, cc = 0;
        pr_measure3d([(NSData *)best[1] bytes], &mg, &greatest, &cc);
        x.greatest = greatest;
        x.craniocaudal = cc;
        x.spacing = sqrt(mg.az.x * mg.az.x + mg.az.y * mg.az.y + mg.az.z * mg.az.z);
        x.measuredOn = [self kindOf:on.viewer];
        x.series = SeriesUID(on.viewer);
        x.image = [on imageNumberOfSlice:m.slice];
    }
    [self showLesionMeasures];
    [self showAll];
    [self saveState];
    [self buildModelFrom:labels grid:g shapes:shapes];
}

- (void)showLesionMeasures
{
    PIRLesion *x = [self lesion];
    int i = [self lesionIndex];
    [self.lesionLabel setStringValue:x.longAxis > 0
        ? [NSString stringWithFormat:@"Lesion %d: axial %.0f × %.0f mm (%@, image %ld), craniocaudal %.0f mm.\nGreatest dimension %.0f mm (axial or 3D); volume %.2f ml.",
           i + 1, x.longAxis, x.shortAxis, x.measuredOn, x.image, x.craniocaudal, [x size], x.ml]
        : [NSString stringWithFormat:@"Lesion %d is not painted yet.", i + 1]];
}

#pragma mark - Model

static PIRSurface *Surface(const uint8_t *mask, const PRGrid *g, double step, double smooth, uint32_t colour, BOOL glass, NSString *label)
{
    PRMesh m;
    if (!pr_mesh(mask, g, step, smooth, &m)) return nil;
    PIRSurface *s = [[PIRSurface alloc] init];
    SCNVector3 *v = malloc(sizeof(SCNVector3) * (size_t)m.vertices), *n = malloc(sizeof(SCNVector3) * (size_t)m.vertices);
    if (!v || !n) { free(v); free(n); pr_mesh_free(&m); return nil; }
    SCNVector3 lo = SCNVector3Make(1e9, 1e9, 1e9), hi = SCNVector3Make(-1e9, -1e9, -1e9);
    double c[3] = {0, 0, 0};
    for (int i = 0; i < m.vertices; i++) {
        // Patient (left, posterior, superior) -> scene (left, superior, anterior): a rotation, not a mirror.
        v[i] = SCNVector3Make(m.position[3 * i], m.position[3 * i + 2], -m.position[3 * i + 1]);
        n[i] = SCNVector3Make(m.normal[3 * i], m.normal[3 * i + 2], -m.normal[3 * i + 1]);
        lo.x = MIN(lo.x, v[i].x); lo.y = MIN(lo.y, v[i].y); lo.z = MIN(lo.z, v[i].z);
        hi.x = MAX(hi.x, v[i].x); hi.y = MAX(hi.y, v[i].y); hi.z = MAX(hi.z, v[i].z);
        c[0] += v[i].x; c[1] += v[i].y; c[2] += v[i].z;
    }
    s.low = lo;
    s.high = hi;
    s.centre = SCNVector3Make(c[0] / m.vertices, c[1] / m.vertices, c[2] / m.vertices);
    NSData *index = [NSData dataWithBytes:m.index length:sizeof(int32_t) * 3 * (size_t)m.triangles];
    s.geometry = [SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:v count:m.vertices], [SCNGeometrySource geometrySourceWithNormals:n count:m.vertices]]
                                         elements:@[[SCNGeometryElement geometryElementWithData:index primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:m.triangles bytesPerIndex:4]]];
    s.colour = colour;
    s.glass = glass;
    s.label = label;
    free(v); free(n);
    pr_mesh_free(&m);
    return s;
}

- (void)buildModelFrom:(NSData *)labels grid:(PRGrid)g shapes:(NSArray *)shapes
{
    NSUInteger request = ++self.modelRequest;
    BOOL zones = [self.zonesBox state] == NSControlStateValueOn;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *surfaces = [NSMutableArray array];
        if (labels) {
            PIRSurface *s = Surface([labels bytes], &g, 0.8, 1.0, 0xE8C9A0, YES, nil);
            if (s) [surfaces addObject:s];
            if (zones) {
                NSMutableData *t = [labels mutableCopy];
                uint8_t *p = [t mutableBytes];
                for (NSUInteger i = 0; i < [t length]; i++) p[i] = p[i] == PR_CENTRAL;
                PIRSurface *z = Surface(p, &g, 0.8, 1.0, 0x4FC3F7, YES, nil);
                if (z) [surfaces addObject:z];
            }
        }
        for (NSArray *a in shapes) {
            PRGrid lg;
            [a[1] getValue:&lg];
            int i = [a[2] intValue];
            PIRSurface *s = Surface([(NSData *)a[0] bytes], &lg, 0.4, 0.5, PIRColourOf(PIRLesionName(i)), NO, [NSString stringWithFormat:@"%d", i + 1]);
            if (s) [surfaces addObject:s];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (request != self.modelRequest) return;            // a newer one is on its way
            [self.modelView setSurfaces:surfaces];
            [self.modelHint setHidden:[surfaces count] > 0];
        });
    });
}

- (void)viewPoint:(NSButton *)b { [self.modelView show:(PIRViewPoint)[b tag]]; }
- (void)opacityChanged:(id)sender { self.modelView.opacity = [self.opacitySlider doubleValue]; [[NSUserDefaults standardUserDefaults] setDouble:self.modelView.opacity forKey:kKeyOpacity]; }
- (void)zonesChanged:(id)sender { [[NSUserDefaults standardUserDefaults] setBool:[self.zonesBox state] == NSControlStateValueOn forKey:kKeyZones]; [self refresh]; }

- (NSString *)modelCaption
{
    NSMutableArray *a = [NSMutableArray arrayWithObject:@"PI-RADS Reporting Tool, 3D model from contours; not for measurement"];
    for (PIRLesion *x in [self.report orderedLesions]) {
        if (x.longAxis <= 0) continue;
        int c = [x category];
        [a addObject:[NSString stringWithFormat:@"%d: %@, %.0f mm", [self.report numberOf:x], c >= 1 ? [NSString stringWithFormat:@"PI-RADS %d", c] : @"PI-RADS —", [x size]]];
    }
    return [a componentsJoinedByString:@"\n"];
}

- (void)saveShots:(int)count
{
    if (![self.modelView hasModel]) { [self refuse:@"There is no model yet."]; return; }
    if (!self.study) { [self refuse:@"Open the study first."]; return; }
    NSMutableArray *pages = [NSMutableArray array];
    NSString *caption = [self modelCaption];
    for (int i = 0; i < count; i++) @autoreleasepool {
        CGImageRef im = [self.modelView newPicture:CGSizeMake(1024, 1024) turned:360.0 * i / count white:NO caption:caption];
        NSDictionary *p = im ? PIRPageFromImage(im) : nil;
        CGImageRelease(im);
        if (!p) { [self refuse:@"The picture could not be drawn."]; return; }
        [pages addObject:p];
    }
    PIRSeries *series = self.modelSeries;
    if (count > 1) series = [[PIRSeries alloc] initWithStudy:self.study number:9803 title:@"PI-RADS 3D rotation"];
    else if (!series) series = self.modelSeries = [[PIRSeries alloc] initWithStudy:self.study number:9801 title:@"PI-RADS 3D model"];
    NSString *problem = [series addPages:pages];
    if (problem) [self refuse:problem];
    else [self say:count > 1 ? @"The rotation was added to the study as the series “PI-RADS 3D rotation”: scroll or play it like any other."
                             : @"The screenshot was added to the study, in the series “PI-RADS 3D model”."];
}

- (void)saveShot:(id)sender { [self saveShots:1]; }
- (void)saveRotation:(id)sender { [self saveShots:36]; }

@end
