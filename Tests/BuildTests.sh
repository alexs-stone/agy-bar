#!/usr/bin/env bash
set -euo pipefail

# Exercise the build contract in isolation, never compiling the live app sources.
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agybar-build-tests.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
FIXTURE="$WORK_DIR/project with spaces"
MOCK_BIN="$WORK_DIR/bin"
LOG="$WORK_DIR/commands.log"
OUTPUT="$WORK_DIR/output.log"
mkdir -p "$FIXTURE/Sources" "$FIXTURE/Tests" "$MOCK_BIN"
cp "$ROOT_DIR/build.sh" "$FIXTURE/build.sh"
for name in AppMain Runtime NewStorage 'Session Support'; do
  touch "$FIXTURE/Sources/$name.swift"
done
touch "$FIXTURE/Tests/ParsersTests.swift" "$FIXTURE/Tests/StateTests.swift"

cat > "$MOCK_BIN/uname" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == "-m" ]] || exit 1
printf '%s\n' "$MOCK_HOST_ARCH"
EOF

cat > "$MOCK_BIN/swiftc" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
target=""
output=""
sources=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    -target) target="$2"; shift ;;
    -o) output="$2"; shift ;;
    *.swift)
      [[ -f "$1" ]] || exit 1
      sources+=("${1##*/}")
      ;;
  esac
  shift
done
[[ "$MACOSX_DEPLOYMENT_TARGET" == "14.0" ]] || exit 1
[[ "$target" == "$EXPECTED_ARCH-apple-macosx14.0" ]] || exit 1
name="${output##*/}"
expected=(NewStorage.swift Runtime.swift 'Session Support.swift')
case "$name" in
  ParsersTests|StateTests) expected+=("$name.swift") ;;
  AgyBar) expected+=(AppMain.swift) ;;
  *) exit 1 ;;
esac
[[ "$(printf '%s\n' "${sources[@]}" | sort)" == "$(printf '%s\n' "${expected[@]}" | sort)" ]] || exit 1
printf 'compile:%s\n' "$name" >> "$BUILD_TEST_LOG"
cat > "$output" <<'RUNNER'
#!/usr/bin/env bash
set -euo pipefail
printf 'run:%s\n' "${0##*/}" >> "$BUILD_TEST_LOG"
[[ "${FAIL_RUN:-}" != "${0##*/}" ]] || exit 1
RUNNER
chmod +x "$output"
EOF

cat > "$MOCK_BIN/xcrun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${FAIL_TOOL:-}" != "$1" ]] || exit 1
case "$1 $2" in
  'lipo -archs') printf '%s\n' "${MOCK_BINARY_ARCH-$EXPECTED_ARCH}" ;;
  'vtool -show-build')
    minos="${MOCK_MINOS-14.0}"
    if [[ "${BAD_APP_MINOS:-}" == "1" && "${3##*/}" == "AgyBar" ]]; then
      minos=27.2
    fi
    printf '%s:\nLoad command 11\n cmd LC_BUILD_VERSION\n platform %s\n minos %s\n sdk 27.2\n' \
      "$3" "${MOCK_PLATFORM-MACOS}" "$minos"
    ;;
  *) exit 1 ;;
esac
EOF

cat > "$MOCK_BIN/codesign" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'codesign:%s\n' "$1" >> "$BUILD_TEST_LOG"
[[ "${FAIL_SIGN:-}" != "$1" ]] || exit 1
EOF
chmod +x "$MOCK_BIN/"*

count=0
check_build() {
  local expectation="$1" label="$2" status=0
  shift 2
  : > "$LOG"
  env -u BUILD_ARCH PATH="$MOCK_BIN:$PATH" MACOSX_DEPLOYMENT_TARGET=27.2 \
    BUILD_TEST_LOG="$LOG" MOCK_HOST_ARCH=arm64 EXPECTED_ARCH=arm64 \
    "$@" bash "$FIXTURE/build.sh" > "$OUTPUT" 2>&1 || status=$?
  if { [[ "$expectation" == pass ]] && [[ "$status" != 0 ]]; } || \
     { [[ "$expectation" == fail ]] && [[ "$status" == 0 ]]; }; then
    cat "$OUTPUT" >&2
    echo "FAIL: $label (exit $status)" >&2
    exit 1
  fi
  if [[ "$expectation" == fail ]] && grep -q 'Done! Built' "$OUTPUT"; then
    echo "FAIL: $label reported build success" >&2
    exit 1
  fi
  count=$((count + 1))
  echo "PASS: $label"
}

check_build pass 'native arm64, fixed target despite inherited 27.2, discovered runtime sources'
expected_log=$'compile:ParsersTests\nrun:ParsersTests\ncompile:StateTests\nrun:StateTests\ncompile:AgyBar\ncodesign:--force\ncodesign:--verify'
[[ "$(cat "$LOG")" == "$expected_log" ]] || { echo 'FAIL: build/run/sign order' >&2; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$FIXTURE/build/AgyBar.app/Contents/Info.plist")" == 14.0 ]] || exit 1
check_build pass 'native x86_64 default' MOCK_HOST_ARCH=x86_64 EXPECTED_ARCH=x86_64
check_build pass 'explicit x86_64 override' BUILD_ARCH=x86_64 EXPECTED_ARCH=x86_64
check_build pass 'explicit arm64 override' BUILD_ARCH=arm64 MOCK_HOST_ARCH=x86_64
for arch in aarch64 universal '' 'arm64 x86_64'; do
  check_build fail "reject invalid architecture '$arch'" "BUILD_ARCH=$arch"
  [[ ! -s "$LOG" ]] || { echo 'FAIL: invalid architecture reached compiler' >&2; exit 1; }
done
check_build fail 'reject unsupported native architecture' MOCK_HOST_ARCH=ppc64
check_build pass 'accept minos 14.0.0' MOCK_MINOS=14.0.0
check_build fail 'reject minos 27.2' MOCK_MINOS=27.2
check_build fail 'reject missing minos' MOCK_MINOS=
check_build fail 'reject non-macOS platform' MOCK_PLATFORM=IOS
check_build fail 'reject wrong architecture' MOCK_BINARY_ARCH=x86_64
check_build fail 'reject universal binary' 'MOCK_BINARY_ARCH=arm64 x86_64'
check_build fail 'propagate lipo failure' FAIL_TOOL=lipo
check_build fail 'propagate vtool failure' FAIL_TOOL=vtool
check_build fail 'verify final app minimum' BAD_APP_MINOS=1
check_build fail 'propagate signing failure' FAIL_SIGN=--force
check_build fail 'propagate signature verification failure' FAIL_SIGN=--verify
check_build fail 'propagate parser test failure' FAIL_RUN=ParsersTests
if grep -Eq 'compile:StateTests|compile:AgyBar' "$LOG"; then
  echo 'FAIL: continued after parser test failure' >&2
  exit 1
fi
check_build fail 'propagate state test failure' FAIL_RUN=StateTests
if grep -q 'compile:AgyBar' "$LOG"; then
  echo 'FAIL: continued after state test failure' >&2
  exit 1
fi
rm "$FIXTURE/Tests/StateTests.swift"
check_build fail 'require the separate state test runner'

# Validate the same gate against real Mach-O files, not just mocked tool output.
# These tiny standalone probes do not read or execute any application source.
NATIVE_ARCH="$(uname -m)"
case "$NATIVE_ARCH" in
  arm64) OTHER_ARCH=x86_64 ;;
  x86_64) OTHER_ARCH=arm64 ;;
  *) echo "Unsupported native architecture: $NATIVE_ARCH" >&2; exit 1 ;;
esac
printf '%s\n' 'print("build contract probe")' > "$WORK_DIR/probe.swift"
MACOSX_DEPLOYMENT_TARGET=14.0 xcrun swiftc -target "$NATIVE_ARCH-apple-macosx14.0" \
  "$WORK_DIR/probe.swift" -o "$WORK_DIR/native14"
MACOSX_DEPLOYMENT_TARGET=14.0 xcrun swiftc -target "$OTHER_ARCH-apple-macosx14.0" \
  "$WORK_DIR/probe.swift" -o "$WORK_DIR/other14"
MACOSX_DEPLOYMENT_TARGET=15.0 xcrun swiftc -target "$NATIVE_ARCH-apple-macosx15.0" \
  "$WORK_DIR/probe.swift" -o "$WORK_DIR/native15"
xcrun lipo -create "$WORK_DIR/native14" "$WORK_DIR/other14" -output "$WORK_DIR/universal14"
BUILD_ARCH="$NATIVE_ARCH" bash "$ROOT_DIR/build.sh" --verify-binary "$WORK_DIR/native14"
BUILD_ARCH="$OTHER_ARCH" bash "$ROOT_DIR/build.sh" --verify-binary "$WORK_DIR/other14"
for binary in native15 other14 universal14 missing; do
  if BUILD_ARCH="$NATIVE_ARCH" bash "$ROOT_DIR/build.sh" --verify-binary "$WORK_DIR/$binary" > "$OUTPUT" 2>&1; then
    echo "FAIL: real binary gate accepted $binary" >&2
    exit 1
  fi
  echo "PASS: real binary gate rejected $binary"
done
echo "==> Build contract: $count isolated build checks and 6 real binary checks passed"
