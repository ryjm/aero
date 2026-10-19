set -uo pipefail
dest="$1"
dd="${RUNNER_TEMP:-/tmp}/dd"
xcodebuild build-for-testing -project App/Aero.xcodeproj -scheme Aero -destination "$dest" -derivedDataPath "$dd" > build.log 2>&1 || { echo "=== BUILD FAILED"; tail -60 build.log; }
for p in baseline mut/*.patch; do
  name=$(basename "$p" .patch)
  if [ "$p" != baseline ]; then
    git apply "$p" || { echo "=== $name APPLY FAILED"; continue; }
  fi
  log="${RUNNER_TEMP:-/tmp}/$name.log"
  xcodebuild test -project App/Aero.xcodeproj -scheme Aero -destination "$dest" -derivedDataPath "$dd" -only-testing:AeroTests > "$log" 2>&1
  rc=$?
  echo "=== $name rc=$rc passed=$(grep -c "Test case '.*' passed" "$log") failed=$(grep -c "Test case '.*' failed" "$log")"
  grep -E "Test case '.*' failed|error: |\*\* TEST" "$log" | sed "s/ on 'Clone.*(/ (/" | sort | uniq -c
  [ "$p" = baseline ] || git checkout -- App
done
exit 0
