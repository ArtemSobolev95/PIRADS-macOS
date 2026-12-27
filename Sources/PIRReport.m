//
//  PIRReport.m — see PIRReport.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import "PIRReport.h"

static NSString *Pick(PIRLanguage l, NSString *ru, NSString *en) { return l == PIRRussian ? ru : en; }

static NSString *Number(double v, int decimals, PIRLanguage l)
{
    NSString *s = [NSString stringWithFormat:@"%.*f", decimals, v];
    return l == PIRRussian ? [s stringByReplacingOccurrencesOfString:@"." withString:@","] : s;
}

NSString *PIRSectorName(int slot, PIRLanguage l)
{
    if (!pr_sector_valid(slot)) return @"";
    if (slot == PR_SPHINCTER) return Pick(l, @"наружный сфинктер уретры", @"external urethral sphincter");
    int level, part, side;
    pr_sector_split(slot, &level, &part, &side);
    BOOL left = side == PR_LEFT;
    if (level < 0) return l == PIRRussian ? (left ? @"левый семенной пузырёк" : @"правый семенной пузырёк")
                                          : (left ? @"left seminal vesicle" : @"right seminal vesicle");
    NSArray *ru = [NSArray arrayWithObjects:@"передний сектор периферической зоны", @"заднелатеральный сектор периферической зоны",
                   @"заднемедиальный сектор периферической зоны", @"передний сектор транзиторной зоны", @"задний сектор транзиторной зоны",
                   @"передняя фибромускулярная строма", @"центральная зона", nil];
    NSArray *en = [NSArray arrayWithObjects:@"anterior PZ", @"posterolateral PZ", @"posteromedial PZ", @"anterior TZ", @"posterior TZ",
                   @"anterior fibromuscular stroma", @"central zone", nil];
    NSArray *ruLevel = [NSArray arrayWithObjects:@"основание", @"средняя часть", @"верхушка", nil];
    NSArray *enLevel = [NSArray arrayWithObjects:@"base", @"mid-gland", @"apex", nil];
    if (l == PIRRussian)
        return [NSString stringWithFormat:@"%@ %@, %@", [ru objectAtIndex:part], left ? @"слева" : @"справа", [ruLevel objectAtIndex:level]];
    return [NSString stringWithFormat:@"%@ %@, %@", left ? @"left" : @"right", [en objectAtIndex:part], [enLevel objectAtIndex:level]];
}

NSString *PIRSectorCodes(uint64_t sectors)
{
    // Right/left, then base (B), mid-gland (M) or apex (X), then the sector.
    static const char *part[PR_PARTS] = {"PZa", "PZpl", "PZpm", "TZa", "TZp", "AFS", "CZ"};
    NSMutableArray *codes = [NSMutableArray array];
    for (int s = 0; s < PR_SECTOR_SLOTS; s++) {
        if (!((sectors >> s) & 1) || !pr_sector_valid(s)) continue;
        int level, p, side;
        pr_sector_split(s, &level, &p, &side);
        if (s == PR_SPHINCTER) [codes addObject:@"US"];
        else if (level < 0) [codes addObject:side == PR_LEFT ? @"L-SV" : @"R-SV"];
        else [codes addObject:[NSString stringWithFormat:@"%c%c-%s", side == PR_LEFT ? 'L' : 'R', "BMX"[level], part[p]]];
    }
    return [codes componentsJoinedByString:@", "];
}

NSString *PIRSectorList(uint64_t sectors, PIRLanguage l)
{
    NSMutableArray *names = [NSMutableArray array];
    for (int s = 0; s < PR_SECTOR_SLOTS; s++) if ((sectors >> s) & 1 && pr_sector_valid(s)) [names addObject:PIRSectorName(s, l)];
    return [names componentsJoinedByString:@"; "];
}

NSString *PIRCategoryMeaning(int c, PIRLanguage l)
{
    switch (c) {
        case 1: return Pick(l, @"очень низкая вероятность клинически значимого рака", @"very low: clinically significant cancer is highly unlikely");
        case 2: return Pick(l, @"низкая вероятность клинически значимого рака", @"low: clinically significant cancer is unlikely");
        case 3: return Pick(l, @"промежуточная вероятность клинически значимого рака", @"intermediate: the presence of clinically significant cancer is equivocal");
        case 4: return Pick(l, @"высокая вероятность клинически значимого рака", @"high: clinically significant cancer is likely");
        case 5: return Pick(l, @"очень высокая вероятность клинически значимого рака", @"very high: clinically significant cancer is highly likely");
        default: return @"";
    }
}

NSString *PIRCriteria(int sequence, BOOL pz)
{
    if (sequence == 2)
        return @"“+”: focal enhancement, earlier than or together with adjacent normal tissue, matching a finding on T2W and/or DWI.\n"
                       @"“−”: no early enhancement, or diffuse enhancement without a matching T2W/DWI focus, or enhancement of a BPH nodule.\n"
                       @"It changes the category only in the peripheral zone with DWI 3 (3 → 4), or when DWI is inadequate.";
    if (sequence == 1)
        return @"1: normal on ADC and high b-value DWI.\n2: linear or wedge-shaped, low on ADC and/or bright on high b-value.\n"
                       @"3: focal, low on ADC and/or bright on high b-value; marked on one of the two at most.\n"
                       @"4: focal, marked on both, < 15 mm.\n5: as 4, but ≥ 15 mm or definite extraprostatic extension.\n"
                       @"A round encapsulated nodule in the peripheral or central zone (extruded BPH) is category 2.";
    if (pz)
        return @"1: uniformly bright (normal).\n2: linear or wedge-shaped, or diffuse mild darkening, with indistinct margins.\n"
                       @"3: heterogeneous, or rounded moderate darkening without clear margins; anything that does not fit 2, 4 or 5.\n"
                       @"4: circumscribed, homogeneous, moderately dark focus confined to the prostate, < 15 mm.\n5: as 4, but ≥ 15 mm or definite extraprostatic extension.";
    return @"1: normal, or a round, completely encapsulated nodule (typical nodule).\n"
                   @"2: a mostly encapsulated nodule, or a homogeneous circumscribed nodule without a capsule (atypical nodule), or a homogeneous mildly dark area between nodules.\n"
                   @"3: heterogeneous with obscured margins; anything that does not fit 2, 4 or 5.\n"
                   @"4: lenticular or non-circumscribed, homogeneous, moderately dark, < 15 mm.\n5: as 4, but ≥ 15 mm or definite extraprostatic extension.";
}

#pragma mark - Lesion

@implementation PIRLesion
@synthesize present, zoneByUser, sectorsByUser, peripheral, t2, dwi, dce, noDCE, epe, sectors, longAxis, shortAxis, ml, greatest, craniocaudal, spacing, measuredOn, series, image;
- (id)init
{
    if ((self = [super init])) { t2 = dwi = PR_UNSET; dce = PR_DCE_UNSET; peripheral = YES; }
    return self;
}
- (double)size { return MAX(self.longAxis, self.greatest); }
- (int)category { return pr_category(self.peripheral, self.t2, self.dwi, self.noDCE ? PR_DCE_X : self.dce); }
@end

#pragma mark - Report

@interface PIRReport ()
@property (strong, readwrite) NSArray *lesions;
@end

@implementation PIRReport
@synthesize lesions, biparametric, psa, tr, ap, cc, segmentedMl, useEllipsoid, quality, haemorrhage, biopsy, vesicles, bundles, nodes, bones, noLesionCategory, comment;

- (id)init
{
    if ((self = [super init])) [self clear];
    return self;
}

- (void)clear
{
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < PIR_LESIONS; i++) [a addObject:[[PIRLesion alloc] init]];
    self.lesions = a;
    biparametric = useEllipsoid = NO;
    psa = tr = ap = cc = segmentedMl = 0;
    quality = haemorrhage = biopsy = vesicles = bundles = nodes = bones = noLesionCategory = 0;
    self.comment = @"";
}

- (void)setBiparametric:(BOOL)b
{
    biparametric = b;
    for (PIRLesion *l in lesions) l.noDCE = b;
}

- (void)replaceLesions:(NSArray *)a { if ([a count] == PIR_LESIONS) self.lesions = a; }

- (int)numberOf:(PIRLesion *)lesion { return (int)[lesions indexOfObjectIdenticalTo:lesion] + 1; }

- (double)volume
{
    double e = pr_ellipsoid_ml(tr, ap, cc);
    return useEllipsoid || segmentedMl <= 0 ? e : segmentedMl;
}

- (double)psaDensity { double v = [self volume]; return psa > 0 && v > 0 ? psa / v : 0; }

- (NSArray *)orderedLesions
{
    NSMutableArray *a = [NSMutableArray array];
    for (PIRLesion *l in lesions) if (l.present) [a addObject:l];
    return [a sortedArrayUsingComparator:^NSComparisonResult(id x, id y) {
        PIRLesion *p = x, *q = y;
        if ([p category] != [q category]) return [p category] > [q category] ? NSOrderedAscending : NSOrderedDescending;
        BOOL ep = p.epe == PIREPEDefinite, eq = q.epe == PIREPEDefinite;
        if (ep != eq) return ep ? NSOrderedAscending : NSOrderedDescending;
        if ([p size] != [q size]) return [p size] > [q size] ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
}

- (NSArray *)warningsIn:(PIRLanguage)l
{
    NSMutableArray *w = [NSMutableArray array];
    int i = 0;
    for (PIRLesion *x in lesions) {
        i++;
        if (!x.present) continue;
        NSString *name = [NSString stringWithFormat:Pick(l, @"Очаг %d: ", @"Lesion %d: "), i];
        void (^say)(NSString *) = ^(NSString *s) { [w addObject:[name stringByAppendingString:s]]; };
        if ([x category] == PR_UNSET) say(Pick(l, @"не хватает оценок для категории.", @"scores are missing for a category."));
        if ([x category] == PR_X) say(Pick(l, @"без DWI и DCE (или без T2W в транзиторной зоне) категория не определяется, только стадирование.",
                                              @"without DWI and DCE (or without T2W in the transition zone) there is no category, only staging."));
        // "Greatest dimension" is in any direction, but across thick images it is only known to within about an image.
        BOOL large = [x size] >= 15 || x.epe == PIREPEDefinite;
        BOOL along = [x size] > x.longAxis + 1;              // larger in 3D than on any axial image
        BOOL near = along && fabs([x size] - 15) < MAX(x.spacing, 1) && x.epe != PIREPEDefinite;
        BOOL four = x.t2 == 4 || x.dwi == 4, five = x.t2 == 5 || x.dwi == 5;
        if (x.longAxis > 0 && (four || five) && near)
            say([NSString stringWithFormat:Pick(l, @"наибольший размер в 3D %@ мм (аксиально %@ мм), близко к порогу 15 мм между оценками 4 и 5: измерьте на сагиттальных или корональных T2W.",
                                                @"greatest 3D dimension %@ mm (axial %@ mm), close to the 15 mm between scores 4 and 5: measure it on sagittal or coronal T2W."),
                 Number([x size], 0, l), Number(x.longAxis, 0, l)]);
        else if (x.longAxis > 0 && four && large && along && x.epe != PIREPEDefinite)
            say([NSString stringWithFormat:Pick(l, @"оценка 4, но наибольший размер в 3D %@ мм (аксиально %@ мм): по критериям это 5. Подтвердите на сагиттальных или корональных T2W.",
                                                @"scored 4, but the greatest 3D dimension is %@ mm (axial %@ mm): the criteria make it 5. Confirm on sagittal or coronal T2W."),
                 Number([x size], 0, l), Number(x.longAxis, 0, l)]);
        else if (x.longAxis > 0 && four && large) say(Pick(l, @"оценка 4 при размере ≥ 15 мм или явном выходе за пределы железы: по критериям это 5.",
                                                         @"scored 4, but ≥ 15 mm or with definite extraprostatic extension: the criteria make it 5."));
        else if (x.longAxis > 0 && five && !large) say(Pick(l, @"оценка 5 при размере < 15 мм и без явного выхода за пределы железы: по критериям это 4.",
                                                          @"scored 5, but < 15 mm and without definite extraprostatic extension: the criteria make it 4."));
        if (!x.sectors) say(Pick(l, @"не указана локализация на карте секторов.", @"no sector is marked on the map."));
        if (biparametric && x.dce > PR_DCE_X) say(Pick(l, @"указан результат DCE, но протокол бипараметрический: результат не учтён.", @"a DCE result is given, but the protocol is biparametric: it is not used."));
        if (x.epe == PIREPEUnset) say(Pick(l, @"не указано, есть ли экстрапростатическое распространение.", @"extraprostatic extension is not stated."));
    }
    BOOL any = NO;
    for (PIRLesion *x in lesions) any |= x.present;
    if (!any && !noLesionCategory) [w addObject:Pick(l, @"Очагов нет: укажите категорию (без находок выше PI-RADS 1 исследование оценивается как PI-RADS 1).",
                                                        @"No lesion: state the category (an examination without findings above PI-RADS 1 is reported as PI-RADS 1).")];
    return w;
}

static NSString *SideFinding(int v, PIRLanguage l, NSString *ruName, NSString *enName, NSString *ruNone, NSString *enNone, NSString *ruYes, NSString *enYes)
{
    if (v == 1) return [NSString stringWithFormat:@"%@: %@.", Pick(l, ruName, enName), Pick(l, ruNone, enNone)];
    NSArray *ru = [NSArray arrayWithObjects:@"справа", @"слева", @"с обеих сторон", nil], *en = [NSArray arrayWithObjects:@"right", @"left", @"both sides", nil];
    if (v < 2 || v > 4) return nil;
    return [NSString stringWithFormat:l == PIRRussian ? @"%@: %@ %@." : @"%@: %@, %@.", Pick(l, ruName, enName), Pick(l, ruYes, enYes),
            [(l == PIRRussian ? ru : en) objectAtIndex:v - 2]];
}

- (NSString *)score:(int)v in:(PIRLanguage)l { return v == PR_UNSET ? @"—" : v == PR_X ? @"X" : [NSString stringWithFormat:@"%d", v]; }

- (NSString *)describe:(PIRLesion *)x number:(int)n index:(BOOL)isIndex in:(PIRLanguage)l
{
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:Pick(l, @"Очаг %d%@", @"Lesion %d%@"), n, isIndex ? Pick(l, @" (индексный)", @" (index lesion)") : @""];
    NSString *where = PIRSectorList(x.sectors, l);
    if ([where length]) where = [where stringByAppendingFormat:@" (%@)", PIRSectorCodes(x.sectors)];
    [s appendFormat:Pick(l, @". Локализация: %@.", @". Location: %@."), [where length] ? where : Pick(l, @"не указана", @"not stated")];
    if (x.longAxis > 0) {
        [s appendFormat:Pick(l, @" Размер в аксиальной плоскости %@ × %@ мм", @" Axial size %@ × %@ mm"), Number(x.longAxis, 0, l), Number(x.shortAxis, 0, l)];
        if ([x.measuredOn length]) [s appendFormat:Pick(l, @" (%@, изображение %ld)", @" (%@, image %ld)"), x.measuredOn, x.image];
        if (x.craniocaudal > 0) [s appendFormat:Pick(l, @", краниокаудально %@ мм", @", craniocaudal %@ mm"), Number(x.craniocaudal, 0, l)];
        if ([x size] > x.longAxis + 1) [s appendFormat:Pick(l, @", наибольший размер %@ мм (3D)", @", greatest dimension %@ mm (3D)"), Number([x size], 0, l)];
        [s appendFormat:Pick(l, @", объём %@ мл.", @", volume %@ ml."), Number(x.ml, x.ml < 10 ? 2 : 1, l)];
    }
    int dce = x.noDCE ? PR_DCE_X : x.dce;
    NSString *dceText = dce == PR_DCE_POSITIVE ? @"+" : dce == PR_DCE_NEGATIVE ? @"−" : dce == PR_DCE_X ? Pick(l, @"не оценивалось (X)", @"not assessed (X)") : @"—";
    [s appendFormat:Pick(l, @" T2W: %@; DWI/ADC: %@; DCE: %@.", @" T2W: %@; DWI/ADC: %@; DCE: %@."), [self score:x.t2 in:l], [self score:x.dwi in:l], dceText];
    if (x.epe == PIREPENone) [s appendString:Pick(l, @" Признаков экстрапростатического распространения нет.", @" No signs of extraprostatic extension.")];
    if (x.epe == PIREPESuspected) [s appendString:Pick(l, @" Подозрение на экстрапростатическое распространение.", @" Extraprostatic extension is suspected.")];
    if (x.epe == PIREPEDefinite) [s appendString:Pick(l, @" Определяется экстрапростатическое распространение.", @" Definite extraprostatic extension.")];
    int c = [x category];
    if (c >= 1) [s appendFormat:Pick(l, @" Категория PI-RADS: %d.", @" PI-RADS category: %d."), c];
    else [s appendString:c == PR_X ? Pick(l, @" Категория PI-RADS: X (без DWI и DCE оценка ограничена стадированием).", @" PI-RADS category: X (without DWI and DCE, assessment is limited to staging).")
                                   : Pick(l, @" Категория PI-RADS: не определена.", @" PI-RADS category: not determined.")];
    return s;
}

- (NSString *)textIn:(PIRLanguage)l
{
    NSMutableArray *t = [NSMutableArray array];
    [t addObject:Pick(l, @"МРТ предстательной железы (PI-RADS v2.1)", @"Prostate MRI (PI-RADS v2.1)")];
    [t addObject:@""];
    [t addObject:biparametric ? Pick(l, @"Протокол: бипараметрическая МРТ (T2W, DWI/ADC) без DCE.",
                                        @"Technique: biparametric MRI (T2W, DWI/ADC), without dynamic contrast enhancement.")
                              : Pick(l, @"Протокол: мультипараметрическая МРТ (T2W, DWI/ADC, DCE).",
                                        @"Technique: multiparametric MRI (T2W, DWI/ADC, dynamic contrast enhancement).")];
    if (quality) [t addObject:quality == 1 ? Pick(l, @"Качество изображений: достаточное.", @"Image quality: adequate.") : Pick(l, @"Качество изображений: ограниченное.", @"Image quality: limited.")];
    if (biopsy) [t addObject:[[NSArray arrayWithObjects:Pick(l, @"Биопсия ранее не проводилась.", @"No previous biopsy."),
                              Pick(l, @"Предыдущая биопсия: рак не выявлен.", @"Previous biopsy: negative."), Pick(l, @"Предыдущая биопсия: рак выявлен.", @"Previous biopsy: positive."), nil] objectAtIndex:biopsy - 1]];
    if (psa > 0) [t addObject:[NSString stringWithFormat:Pick(l, @"ПСА: %@ нг/мл.", @"PSA: %@ ng/ml."), Number(psa, fabs(psa * 10 - round(psa * 10)) < 1e-6 ? 1 : 2, l)]];
    [t addObject:@""];
    NSMutableString *gland = [NSMutableString string];
    if (tr > 0 && ap > 0 && cc > 0)
        [gland appendFormat:Pick(l, @"Предстательная железа: %@ × %@ × %@ мм (поперечный × переднезадний × краниокаудальный)", @"Prostate: %@ × %@ × %@ mm (transverse × anteroposterior × craniocaudal)"),
         Number(tr, 0, l), Number(ap, 0, l), Number(cc, 0, l)];
    double v = [self volume];
    if (v > 0) {
        [gland appendFormat:@"%@ %@ %@ (%@)", [gland length] ? Pick(l, @", объём", @", volume") : Pick(l, @"Объём предстательной железы:", @"Prostate volume:"),
         Number(v, 0, l), Pick(l, @"мл", @"ml"), useEllipsoid || segmentedMl <= 0 ? Pick(l, @"формула эллипсоида", @"ellipsoid formula") : Pick(l, @"по сегментации", @"by segmentation")];
    }
    if ([gland length]) [t addObject:[gland stringByAppendingString:@"."]];
    if ([self psaDensity] > 0) [t addObject:[NSString stringWithFormat:Pick(l, @"Плотность ПСА: %@ нг/мл².", @"PSA density: %@ ng/ml²."), Number([self psaDensity], 2, l)]];
    if (haemorrhage) [t addObject:haemorrhage == 1 ? Pick(l, @"Геморрагических изменений нет.", @"No haemorrhage.") : Pick(l, @"Есть геморрагические изменения.", @"Haemorrhage is present.")];

    NSArray *found = [self orderedLesions];
    [t addObject:@""];
    if ([found count]) {
        for (PIRLesion *x in found) [t addObject:[self describe:x number:[self numberOf:x] index:x == [found objectAtIndex:0] && [found count] > 1 in:l]];
    } else [t addObject:Pick(l, @"Очагов, подозрительных в отношении клинически значимого рака, не выявлено.", @"No lesion suspicious for clinically significant cancer.")];
    [t addObject:@""];
    NSString *s;
    if ((s = SideFinding(vesicles, l, @"Семенные пузырьки", @"Seminal vesicles", @"признаков инвазии нет", @"no signs of invasion", @"признаки инвазии", @"signs of invasion"))) [t addObject:s];
    if ((s = SideFinding(bundles, l, @"Сосудисто-нервные пучки", @"Neurovascular bundles", @"не вовлечены", @"not involved", @"признаки вовлечения", @"signs of involvement"))) [t addObject:s];
    if (nodes) [t addObject:nodes == 1 ? Pick(l, @"Подозрительных лимфатических узлов в зоне исследования нет.", @"No suspicious lymph nodes in the field of view.")
                                       : Pick(l, @"Есть подозрительные лимфатические узлы.", @"Suspicious lymph nodes are present.")];
    if (bones) [t addObject:bones == 1 ? Pick(l, @"Подозрительных изменений костей в зоне исследования нет.", @"No suspicious bone lesions in the field of view.")
                                       : Pick(l, @"Есть подозрительные изменения костей.", @"Suspicious bone lesions are present.")];
    if ([comment length]) [t addObject:comment];

    if ([[t lastObject] length]) [t addObject:@""];
    [t addObject:Pick(l, @"Заключение", @"Impression")];
    if ([found count]) {
        for (PIRLesion *x in found) {
            int n = [self numberOf:x], c = [x category];
            NSString *where = PIRSectorList(x.sectors, l), *tail = [where length] ? [NSString stringWithFormat:@" (%@)", where] : @"";
            if (c >= 1) [t addObject:[NSString stringWithFormat:Pick(l, @"Очаг %d%@: PI-RADS %d, %@.", @"Lesion %d%@: PI-RADS %d, %@."), n, tail, c, PIRCategoryMeaning(c, l)]];
            else [t addObject:[NSString stringWithFormat:Pick(l, @"Очаг %d%@: категория PI-RADS %@.", @"Lesion %d%@: PI-RADS category %@."), n, tail, c == PR_X ? @"X" : Pick(l, @"не определена", @"not determined")]];
        }
        int best = [[found objectAtIndex:0] category];
        if (best >= 1) [t addObject:[NSString stringWithFormat:Pick(l, @"Общая категория: PI-RADS %d.", @"Overall category: PI-RADS %d."), best]];
        BOOL out = NO;
        for (PIRLesion *x in found) if (x.epe == PIREPEDefinite) out = YES;
        if (out) [t addObject:Pick(l, @"Экстрапростатическое распространение.", @"Extraprostatic extension.")];
    } else if (noLesionCategory) {
        [t addObject:[NSString stringWithFormat:@"PI-RADS %d, %@.", noLesionCategory, PIRCategoryMeaning(noLesionCategory, l)]];
    } else [t addObject:Pick(l, @"Очагов, подозрительных в отношении клинически значимого рака, не выявлено.", @"No lesion suspicious for clinically significant cancer.")];
    if (vesicles > 1) [t addObject:Pick(l, @"Признаки инвазии семенных пузырьков.", @"Signs of seminal vesicle invasion.")];
    if (nodes > 1) [t addObject:Pick(l, @"Подозрительные лимфатические узлы.", @"Suspicious lymph nodes.")];
    if (bones > 1) [t addObject:Pick(l, @"Подозрительные изменения костей.", @"Suspicious bone lesions.")];
    return [t componentsJoinedByString:@"\n"];
}

#pragma mark Storage

static NSArray *ExamKeys(void)
{
    return [NSArray arrayWithObjects:@"biparametric", @"psa", @"tr", @"ap", @"cc", @"useEllipsoid", @"quality", @"haemorrhage", @"biopsy", @"vesicles",
            @"bundles", @"nodes", @"bones", @"noLesionCategory", @"comment", nil];
}
static NSArray *LesionKeys(void) { return [NSArray arrayWithObjects:@"zoneByUser", @"sectorsByUser", @"peripheral", @"t2", @"dwi", @"dce", @"epe",
                                                               @"longAxis", @"shortAxis", @"ml", @"greatest", @"craniocaudal", @"spacing", @"image", nil]; }

- (NSDictionary *)state
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *k in ExamKeys()) { id v = [self valueForKey:k]; if (v) [d setObject:v forKey:k]; }
    NSMutableArray *a = [NSMutableArray array];
    for (PIRLesion *x in lesions) {
        NSMutableDictionary *e = [NSMutableDictionary dictionary];
        for (NSString *k in LesionKeys()) [e setObject:[x valueForKey:k] forKey:k];
        if (x.measuredOn) [e setObject:x.measuredOn forKey:@"measuredOn"];
        if (x.series) [e setObject:x.series forKey:@"series"];
        [e setObject:[NSString stringWithFormat:@"%llu", (unsigned long long)x.sectors] forKey:@"sectors"];
        [a addObject:e];
    }
    [d setObject:a forKey:@"lesions"];
    return d;
}

- (void)setState:(NSDictionary *)d
{
    [self clear];
    if (![d isKindOfClass:[NSDictionary class]]) return;
    for (NSString *k in ExamKeys()) {
        id v = [d objectForKey:k];
        BOOL text = [k isEqualToString:@"comment"];
        if (text ? [v isKindOfClass:[NSString class]] : [v isKindOfClass:[NSNumber class]]) [self setValue:v forKey:k];
    }
    NSArray *a = [d objectForKey:@"lesions"];
    if (![a isKindOfClass:[NSArray class]]) return;
    for (NSUInteger i = 0; i < [a count] && i < PIR_LESIONS; i++) {
        NSDictionary *e = [a objectAtIndex:i];
        PIRLesion *x = [lesions objectAtIndex:i];
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        for (NSString *k in LesionKeys()) if ([[e objectForKey:k] isKindOfClass:[NSNumber class]]) [x setValue:[e objectForKey:k] forKey:k];
        if ([[e objectForKey:@"measuredOn"] isKindOfClass:[NSString class]]) x.measuredOn = [e objectForKey:@"measuredOn"];
        if ([[e objectForKey:@"series"] isKindOfClass:[NSString class]]) x.series = [e objectForKey:@"series"];
        x.present = x.longAxis > 0 || x.t2 != PR_UNSET || x.dwi != PR_UNSET || x.dce != PR_DCE_UNSET || x.sectorsByUser;
        x.sectors = (uint64_t)strtoull([[[e objectForKey:@"sectors"] description] UTF8String] ?: "0", NULL, 10);
    }
}
@end
