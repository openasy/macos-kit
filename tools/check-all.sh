#!/bin/zsh
# After a change to the kit: the generated files are current, the kit builds and its tests pass, the sample app builds,
# and every OpenAsy Mac app next to the kit (a sibling folder whose project.yml has `path: ../macos-kit`) builds and
# passes its tests.
# Usage: tools/check-all.sh [app folder ...]      DB=1 also runs tools/db-test.sh (needs Docker)
# Build output goes to build/ in the kit and is removed at the end unless KEEP_BUILD=1.
set -e
KIT=${0:A:h:h}
ROOT=${KIT:h}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
cd $KIT
mkdir -p build
[[ -z $KEEP_BUILD ]] && trap 'rm -rf $KIT/build' EXIT
xcb() { # xcodebuild output goes to a log; on failure only the errors are shown
  local log=$KIT/build/xcodebuild-$$.log
  if ! xcodebuild "$@" -quiet >$log 2>&1; then grep -E "error:|failed|Failing" $log | head -20; return 1; fi
}

echo "== generated files"
python3 tools/gen-tokens.py --check
python3 tools/check-strings.py

echo "== macos-kit: swift build + swift test"
swift build --scratch-path build/spm >build/swift-build.log 2>&1 || { grep -E "error:" build/swift-build.log | head -20; exit 1; }
swift test --scratch-path build/spm >build/swift-test.log 2>&1 || { grep -E "error:|failed" build/swift-test.log | head -20; exit 1; }
echo "  $(grep -c "Test Case.*passed" build/swift-test.log) tests passed, $(grep -c "Test Case.*skipped" build/swift-test.log) skipped (server tests: DB=1)"
[[ -n $DB ]] && tools/db-test.sh

echo "== Sample"
(cd Sample && xcodegen generate -q && xcb build -project OpenAsyMacSample.xcodeproj -scheme OpenAsyMacSample -destination 'platform=macOS,arch=arm64' -derivedDataPath ../build/sample)
rm -rf Sample/OpenAsyMacSample.xcodeproj

for y in $ROOT/*/project.yml(N); do
  grep -q 'path: \.\./macos-kit' $y || continue
  d=${y:h}; p=${d:t}
  (( $# )) && [[ ${@[(Ie)$p]} -eq 0 ]] && continue
  echo "== $p"
  [[ -f $d/tools/check-strings.py ]] && python3 $d/tools/check-strings.py
  n=$(awk '/^name:/{print $2}' $y)
  (cd $d && xcodegen generate -q && xcb test -project $n.xcodeproj -scheme $n -destination 'platform=macOS,arch=arm64' -derivedDataPath $KIT/build/app-$p)
done
echo "done"
