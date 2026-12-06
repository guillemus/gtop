#!/usr/bin/env nu
# Compiles assets/gtop.icon (Icon Composer) into assets/Assets.car and assets/gtop.icns. Needs Xcode.
use lib.nu repo

def main [] {
    cd $repo
    mkdir build
    ^xcrun actool assets/gtop.icon --compile assets --app-icon gtop --platform macosx --minimum-deployment-target 15.0 --output-partial-info-plist build/icon-info.plist | ignore
    print "compiled assets/Assets.car and assets/gtop.icns"
}
