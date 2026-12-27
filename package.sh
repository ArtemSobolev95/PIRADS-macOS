#!/bin/bash
#
# Builds the universal plugin (Apple silicon + Intel) and packs it:
#   TARGET=isix  ./package.sh  ->  dist/PIRADSReportingTool-IsiX-<version>.zip
#   TARGET=horos ./package.sh  ->  dist/PIRADSReportingTool-Horos-<version>.zip
#
set -euo pipefail
cd "$(dirname "$0")"
TARGET="${TARGET:-isix}"
if [ "$TARGET" = "horos" ]; then BUILD=build-horos; HOSTNAME=Horos; else BUILD=build; HOSTNAME=IsiX; fi
TARGET="$TARGET" ./build.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $BUILD/PIRADSReportingTool.osirixplugin/Contents/Info.plist)
NAME="PIRADSReportingTool-$HOSTNAME-$VERSION"
STAGE="dist/$NAME"
rm -rf "$STAGE" "dist/$NAME.zip"
mkdir -p "$STAGE"
cp -R $BUILD/PIRADSReportingTool.osirixplugin "$STAGE/"
cp "Distribution/$HOSTNAME/Install PI-RADS Reporting Tool.command" "$STAGE/"
chmod +x "$STAGE/Install PI-RADS Reporting Tool.command"
sed "s/@VERSION@/$VERSION/g" "Distribution/$HOSTNAME/README.txt" > "$STAGE/README.txt"
cp LICENSE NOTICE "$STAGE/"
codesign --verify --deep "$STAGE/PIRADSReportingTool.osirixplugin"
echo "==> Architectures: $(lipo -archs "$STAGE/PIRADSReportingTool.osirixplugin/Contents/MacOS/PIRADSReportingTool")"
(cd dist && ditto -c -k --sequesterRsrc --keepParent "$NAME" "$NAME.zip")
echo "==> Package: $(pwd)/dist/$NAME.zip"
