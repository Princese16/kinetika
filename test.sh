#!/bin/sh
# Runs the tests with only the Command Line Tools (without Xcode).
cd "$(dirname "$0")"
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
I=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
exec swift test --no-parallel -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker "$I" "$@"
