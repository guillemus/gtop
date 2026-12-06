#!/usr/bin/env nu
use lib.nu repo

cd $repo
let apps = $env.INSTALL_APPS? | default /Applications
let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

mkdir $apps
let target = $"($apps)/gtop.app"
let staged = $"($apps)/.gtop.app.new"
let old = $"($apps)/.gtop.app.old"

rm -rf $staged $old
^ditto build/gtop.app $staged
if ($target | path exists) { mv $target $old }

mv $staged $target
rm -rf $old

^$lsregister -f $target

print $"installed ($target)"
