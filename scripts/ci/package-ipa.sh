#!/bin/bash
# Packs the built app as PrintDeck.ipa for Sideloadly, which signs it again with one's Apple ID.
# The app and its widget are marked with the app group they share first, as Now Feed+'s are: the
# tool takes the groups to ask Apple for from there.
set -euo pipefail
app="build/DerivedData/Build/Products/Release-iphoneos/PrintDeck.app"
widget="$app/PlugIns/PrintLiveWidget.appex"
test -d "$widget"
test -f "$app/Bambu/BambuPrinterCA.pem"
test -d "$app/orca/resources/profiles/BBL"
rm -rf Payload PrintDeck.ipa
mkdir Payload && cp -R "$app" Payload/
app="Payload/PrintDeck.app"; widget="$app/PlugIns/PrintLiveWidget.appex"
for part in "$app"/Frameworks/*; do codesign --force --sign - "$part"; done
codesign --force --sign - --entitlements widget/entitlements.plist "$widget"
codesign --force --sign - --entitlements widget/entitlements.plist "$app"
for part in "$widget" "$app"; do codesign -d --entitlements - --xml "$part" 2>/dev/null | grep -q group.com.gillsaab.printdeck; done
zip -qry PrintDeck.ipa Payload
ls -lh PrintDeck.ipa
