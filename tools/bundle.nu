#!/usr/bin/env nu
use lib.nu repo

def main [binary = "build/gtop"] {
  cd $repo
  let bundle = "build/gtop.app"
  let contents = $"($bundle)/Contents"

  rm -rf $bundle
  mkdir $"($contents)/MacOS" $"($contents)/Resources"
  cp assets/Info.plist $"($contents)/Info.plist"
  cp assets/Assets.car assets/gtop.icns $"($contents)/Resources/"
  cp -r libs/dui/licenses $"($contents)/Resources/licenses"
  cp $binary $"($contents)/MacOS/gtop"

  ^codesign --force --sign - $bundle
  ^codesign --verify --strict $bundle

  print $"bundled ($bundle)"
}
