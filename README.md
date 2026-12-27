# PI-RADS Reporting Tool for IsiX and Horos (macOS)

Prostate MRI reading by PI-RADS v2.1 in the viewer: automatic outline of the prostate and its zones, lesions
painted with a brush, a rotating 3D model, the sector map, categories by the v2.1 rules, and a report in
Russian or English.

**Research and reading aid, not a certified medical device. Check every contour, score and sentence.**

## Download

Current version: **1.3.12**. Click the package for your viewer:

| Viewer | Download | macOS | Mac |
|---|---|---|---|
| IsiX DICOM Viewer 6+ (GitHub build) | [**PIRADSReportingTool-IsiX-1.3.12.zip**](https://github.com/ArtemSobolev95/PIRADS-macOS/raw/main/downloads/PIRADSReportingTool-IsiX-1.3.12.zip) | 15 or later | Apple silicon and Intel |
| Horos 3.3/4.0 (untested) | [**PIRADSReportingTool-Horos-1.3.12.zip**](https://github.com/ArtemSobolev95/PIRADS-macOS/raw/main/downloads/PIRADSReportingTool-Horos-1.3.12.zip) | 11 or later | Apple silicon and Intel |

The App Store version of IsiX loads no plugins; use the
[GitHub build of IsiX](https://github.com/ThalesMMS/IsiX-DICOM-Viewer-macOS/releases).

## Install

1. Quit the viewer.
2. Unzip the package and double-click **Install PI-RADS Reporting Tool.command**. If macOS blocks it: System Settings ›
   Privacy & Security › *Open Anyway*, then double-click it again.
3. Open the viewer.

From the source: double-click **Build and install for IsiX.command** (needs Xcode or its command line tools).

No Python and no further download: the network is part of the plugin and runs on the Mac. Nothing is sent anywhere.

Then *Plugins › ROI Tools › PI-RADS Reporting Tool*, or its toolbar button.

## Use

1. **Prostate.** Open the axial T2 series and start the plugin. *Segment Prostate* outlines the peripheral zone
   (PZ, yellow) and the rest of the gland (TZ, blue: transition and central zones, anterior stroma). Correct them
   with *Brush PZ*, *Brush TZ* and *Eraser*; ⌥ turns a brush into an eraser.
2. **Lesions.** Up to four. Paint each one image by image on T2, ADC or DWI of the same study. The plugin measures
   it (PZ lesions on ADC and TZ lesions on T2W, when painted there), suggests the zone and the sectors, and gives the
   category from your T2W, DWI and DCE scores. *Copy to T2* moves a contour from ADC/DWI to T2 by position. Orange notes
   point out contradictions, such as a score of 4 for a lesion of 15 mm or more.
3. **Report.** PSA, volume and PSA density, the other findings, the text (editable). *Copy Report* puts it on the
   clipboard; *Save PDF to Study* adds its pages, the sector map and the model as a series.

On the right: the **3D model** (drag to rotate, scroll to zoom, ⇧-drag to move), with *Save Screenshot to Study* and
*Save Rotation*, which add series to the study; the clickable **sector map** (Figure 16 of the PI-RADS
document, whole, with the lesions marked over it); and the **reference** figures of the
PI-RADS document, which open at the matching figure as you score.

**Reset All…** (bottom of the window) removes the plugin's contours from every series of the study and clears the scores and
the report. Series that are closed at that moment are cleared when they are opened again with the plugin. Series already
saved to the study, and your own ROIs, stay.

A lesion keeps its number on the images, in 3D, on the map and in the text; the report lists them by category.

### Reference figures

They are pages of the PI-RADS v2.1 document (CC BY-NC-ND 4.0), shown whole and unchanged, and included with the plugin.
Because of them, the plugin may be shared only non-commercially and with the ACR's attribution.

## How well the outline works

The network is MONAI's `prostate_mri_anatomy` (trained on Prostate158). Tested here on 20 PROSTATEx patients it had not
been trained on, against expert masks ([PROSTATEx_masks](https://github.com/rcuocolo/PROSTATEx_masks)):

| | Dice, mean | lowest |
|---|---|---|
| Whole gland | 0.90 | 0.87 |
| Transition zone and centre | 0.87 | 0.78 |
| Peripheral zone | 0.71 | 0.43 |

The volume was between 19 % below and 14 % above the expert's, more often below. The peripheral zone is the weak spot, above all when it
is thin beside a large BPH. All these scans came from one centre with Siemens scanners: other scanners are untested.

## How a lesion is measured

- **Axial size**: the greatest diameter on any one axial image and the one at right angles to it, between pixel edges.
- **Craniocaudal and greatest dimension**: on the smooth 3D surface of the contour, interpolated between the images. In
  simulated lesions of 14-18 mm on 3 mm images it was usually within 1.5 mm of the truth and at worst about 3 mm off.
- The check of scores 4 and 5 against 15 mm uses the larger of the two. When the 3D size decides and lies within one image
  spacing of 15 mm, the plugin asks for a measurement on sagittal or coronal T2W. It never changes your score.

## Rules used

PI-RADS v2.1 assessment tables, including those for examinations without adequate DWI or DCE. With neither DWI nor DCE there
is no category (X). Biparametric protocol: DCE counts as not performed, so a PZ lesion with DWI 3 stays 3.

## Files the plugin writes

`~/Library/Application Support/PI-RADS Reporting Tool/`: `Reports/` has the scores, PSA, comment and edited text of each study
(named by Study Instance UID, readable only by your user account), `References/` a PDF you chose yourself, if any. Contours are ordinary brush
ROIs, saved by the viewer.

## Build

```sh
./build.sh install                   # IsiX
TARGET=horos ./build.sh install      # Horos
TARGET=isix ./package.sh             # zip in dist/
```

`Tests/test_core.c` and `Tests/test_report.m` test the core and the report text.

## Credits and licence

Plugin: BSD 3-Clause. Model: MONAI Consortium, Apache 2.0. See `NOTICE`. PI-RADS® is a trademark of the American College of
Radiology, which has not reviewed or endorsed this plugin.
