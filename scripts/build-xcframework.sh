#!/bin/bash
#
# Build AliyunpanSDK.xcframework (dynamic) and emit a zip + sha256.
#
#   scripts/build-xcframework.sh [output-dir]
#
# Used by CI (on tag / manual dispatch) to attach the zip to a GitHub Release,
# and usable locally to verify the artifact.
#
# Slices: ios-arm64 / ios-arm64_x86_64-simulator / macos-arm64_x86_64.
# tvOS and visionOS are declared in Package.swift but are not shipped here.
#
# Design notes (each of these is a pitfall we hit on a similar package):
#   1. SwiftPM library products are static by default; archive would produce .o files.
#      The product is switched to `type: .dynamic` in a temporary copy (never committed).
#      This package has both Package.swift and Package@swift-5.9.swift, and the
#      versioned manifest wins, so every Package*.swift is patched.
#   2. The repository ships an AliyunpanSDK.xcodeproj as well. xcodebuild prefers a
#      project over the package manifest, which would bypass note 1 entirely, so the
#      project is removed from the temporary copy and the package is built instead.
#   3. BUILD_LIBRARY_FOR_DISTRIBUTION=YES is required, otherwise no .swiftinterface is
#      emitted and the module cannot be imported by consumers.
#   4. SwiftPM places <Module>.swiftinterface under BuildProductsPath (sibling of the
#      framework), not inside it; it must be copied into Modules/<Module>.swiftmodule/.
#   5. Only the public interface is shipped: .private.swiftinterface pulls in transitive
#      imports that consumers do not have.
#   6. ARCHS must be passed as a single argument ("arm64 x86_64"), otherwise it is
#      word-split and xcodebuild fails with "Unknown build action".
#   7. Normalize mtimes and use `zip -X` so repeated packaging is stable.
#   8. Every slice is typechecked (`swiftc -typecheck`) before publishing: a broken
#      interface must fail here, not in a consumer's build.
#   9. Requires Swift 6.4+ (Xcode 27.x). Older Swift emits `Module.Type`-qualified
#      names in the interface, which is ambiguous when a type shares the module name.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/artifacts}"
WORK="$OUT/.work"
MODULE="AliyunpanSDK"
IOS_DEPLOYMENT_TARGET="${IOS_DEPLOYMENT_TARGET:-17.0}"
MACOS_DEPLOYMENT_TARGET="${MACOS_DEPLOYMENT_TARGET:-14.0}"

# Transitive imports that SwiftPM injects into the public interface but that a
# consumer of the xcframework does not have. AliyunpanSDK only imports Apple
# SDK frameworks, so this list is empty; keep the hook (and the residual check)
# for the day a third-party dependency shows up.
STRIP_IMPORTS=()

log() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[31merror: %s\033[0m\n' "$*" >&2; exit 1; }

command -v xcodebuild >/dev/null || fail "xcodebuild not found"

rm -rf "$WORK"
mkdir -p "$WORK" "$OUT"

# Copy the sources into the work directory and patch the copy
# (the repository itself is left untouched).
SRC="$WORK/src"
mkdir -p "$SRC"
rsync -a --exclude '.git' --exclude 'artifacts' "$ROOT/" "$SRC/"

# The .xcodeproj would take precedence over the package manifest.
rm -rf "$SRC/AliyunpanSDK.xcodeproj"

log "switch the $MODULE library product to dynamic (copy only)"
python3 - "$SRC" "$MODULE" <<'PY'
import glob, re, sys
src_dir, module = sys.argv[1], sys.argv[2]
changed = 0
for path in glob.glob(f"{src_dir}/Package*.swift"):
    src = open(path).read()
    if "type: .dynamic" in src:
        changed += 1
        continue
    pattern = re.compile(r'(\.library\(\s*\n(\s*)name:\s*"%s",\s*\n)' % re.escape(module))
    new, n = pattern.subn(lambda m: m.group(1) + m.group(2) + "type: .dynamic,\n", src, count=1)
    if n:
        open(path, "w").write(new)
        changed += 1
if changed == 0:
    sys.exit("could not rewrite product to dynamic: " + module)
PY
grep -q "type: .dynamic" "$SRC"/Package*.swift || fail "no Package*.swift was rewritten to dynamic"

# assemble_framework <archive> <derived-data> <dest framework>
assemble_framework() {
  local archive="$1" dd="$2" dest="$3"
  local built
  built="$(find "$archive/Products" -maxdepth 4 -name "$MODULE.framework" -type d | head -1)"
  [ -n "$built" ] || fail "framework not found in $archive"
  rm -rf "$dest"; mkdir -p "$(dirname "$dest")"
  cp -R "$built" "$dest"

  local interface_dir
  interface_dir="$(find "$dd" -maxdepth 8 -path "*BuildProductsPath*" -name "$MODULE.swiftmodule" -type d | head -1)"
  [ -n "$interface_dir" ] || fail "swiftmodule not found in $dd"

  local modules="$dest/Modules/$MODULE.swiftmodule"
  mkdir -p "$modules"
  # Ship the public interface only: .private / .package interfaces expose more
  # than a consumer can resolve.
  find "$interface_dir" -maxdepth 1 -name "*.swiftinterface" \
    ! -name "*.package.swiftinterface" ! -name "*.private.swiftinterface" \
    -exec cp {} "$modules"/ \;
  ls "$modules"/*.swiftinterface >/dev/null 2>&1 || fail "no swiftinterface copied"

  # Drop transitive imports the consumer cannot resolve, then make sure none is
  # left behind (the interface would fail to typecheck, and so would the client).
  local name
  for name in "${STRIP_IMPORTS[@]:-}"; do
    [ -n "$name" ] || continue
    find "$modules" -name "*.swiftinterface" -exec sed -i '' "/^import ${name}\$/d" {} +
    if grep -q "^import ${name}\$" "$modules"/*.swiftinterface; then
      fail "import ${name} still present in $modules"
    fi
  done

  local dsym
  dsym="$(find "$archive/dSYMs" -maxdepth 1 -name "$MODULE.framework.dSYM" | head -1)"
  if [ -n "$dsym" ]; then
    mkdir -p "$(dirname "$dest")/dSYMs"
    cp -R "$dsym" "$(dirname "$dest")/dSYMs/"
  fi
}

mkdir -p "$WORK/build"
ARGS=()
for platform in ios iossim macos; do
  case "$platform" in
    ios)      destination="generic/platform=iOS";           extra=(ARCHS=arm64 IPHONEOS_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET") ;;
    iossim)   destination="generic/platform=iOS Simulator"; extra=("ARCHS=arm64 x86_64" IPHONEOS_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET") ;;
    macos)    destination="generic/platform=macOS";         extra=("ARCHS=arm64 x86_64" MACOSX_DEPLOYMENT_TARGET="$MACOS_DEPLOYMENT_TARGET") ;;
  esac
  archive="$WORK/build/$platform.xcarchive"
  dd="$WORK/build/dd-$platform"
  fw="$WORK/build/$platform/$MODULE.framework"
  log "archive $platform"
  if ! ( cd "$SRC" && xcodebuild archive \
      -scheme "$MODULE" -destination "$destination" -configuration Release \
      -archivePath "$archive" -derivedDataPath "$dd" \
      SKIP_INSTALL=NO BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
      "${extra[@]}" > "$WORK/build/$platform.log" 2>&1 ); then
    tail -40 "$WORK/build/$platform.log"; fail "archive failed: $platform"
  fi
  grep -q 'ARCHIVE SUCCEEDED' "$WORK/build/$platform.log" || { tail -40 "$WORK/build/$platform.log"; fail "archive not succeeded: $platform"; }
  assemble_framework "$archive" "$dd" "$fw"
  ARGS+=( -framework "$fw" )
  [ -d "$WORK/build/$platform/dSYMs/$MODULE.framework.dSYM" ] && ARGS+=( -debug-symbols "$WORK/build/$platform/dSYMs/$MODULE.framework.dSYM" )
done

log "create-xcframework"
XCF="$WORK/out/$MODULE.xcframework"
mkdir -p "$(dirname "$XCF")"; rm -rf "$XCF"
xcodebuild -create-xcframework "${ARGS[@]}" -output "$XCF" >/dev/null

# Self check: three slices, each with a binary and a swiftinterface, and each
# binary must be a dynamic library.
slices=0
for slice in "$XCF"/*/; do
  case "$slice" in *dSYMs*) continue ;; esac
  slices=$((slices + 1))
  [ -f "$slice/$MODULE.framework/$MODULE" ] || fail "$slice missing binary"
  compgen -G "$slice/$MODULE.framework/Modules/$MODULE.swiftmodule/*.swiftinterface" >/dev/null || fail "$slice missing swiftinterface"
  otool -hv "$slice/$MODULE.framework/$MODULE" | grep -q DYLIB || fail "$slice is not dynamic"
done
[ "$slices" -eq 3 ] || fail "expected 3 slices, got $slices"

# Type-check every shipped .swiftinterface on its own. This catches interfaces
# that were emitted but cannot be imported by a client, which the archive step
# itself does not notice.
log "verify swiftinterface"
verify_interface() {
  local file="$1" target="$2" sdk="$3"
  local log_file="$WORK/build/interface-check.log"
  xcrun swift-frontend -typecheck-module-from-interface "$file" \
    -module-name "$MODULE" -target "$target" -sdk "$(xcrun --show-sdk-path --sdk "$sdk")" \
    > "$log_file" 2>&1 || { tail -20 "$log_file"; fail "swiftinterface does not typecheck: $file"; }
}

for slice in "$XCF"/*/; do
  case "$slice" in *dSYMs*) continue ;; esac
  for file in "$slice/$MODULE.framework/Modules/$MODULE.swiftmodule"/*.swiftinterface; do
    base="$(basename "$file")"
    arch="${base%%-*}"
    case "$base" in
      *-apple-ios-simulator.*) verify_interface "$file" "$arch-apple-ios$IOS_DEPLOYMENT_TARGET-simulator" iphonesimulator ;;
      *-apple-ios.*)           verify_interface "$file" "$arch-apple-ios$IOS_DEPLOYMENT_TARGET" iphoneos ;;
      *-apple-macos.*)         verify_interface "$file" "$arch-apple-macos$MACOS_DEPLOYMENT_TARGET" macosx ;;
      *) fail "unexpected swiftinterface name: $base" ;;
    esac
  done
done

log "smoke test (typecheck each slice)"
SMOKE_SRC="$WORK/smoke/main.swift"
mkdir -p "$(dirname "$SMOKE_SRC")"
echo "import $MODULE" > "$SMOKE_SRC"
for slice in "$XCF"/*/; do
  case "$slice" in *dSYMs*) continue ;; esac
  slice_name="$(basename "$slice")"
  case "$slice_name" in
    ios-arm64)
      sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
      triple="arm64-apple-ios${IOS_DEPLOYMENT_TARGET}" ;;
    *simulator*)
      sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
      triple="arm64-apple-ios${IOS_DEPLOYMENT_TARGET}-simulator" ;;
    macos*)
      sdk="$(xcrun --sdk macosx --show-sdk-path)"
      triple="arm64-apple-macos${MACOS_DEPLOYMENT_TARGET}" ;;
    *) fail "unknown slice: $slice_name" ;;
  esac
  log_file="$WORK/smoke/$slice_name.log"
  if ! xcrun swiftc -typecheck -F "$slice" -sdk "$sdk" -target "$triple" "$SMOKE_SRC" > "$log_file" 2>&1; then
    tail -20 "$log_file"
    fail "slice $slice_name interface is not importable"
  fi
done

log "zip"
VERSION="$(git -C "$ROOT" describe --tags --always 2>/dev/null || echo dev)"
ZIP="$OUT/$MODULE.xcframework.zip"
rm -f "$ZIP"
find "$XCF" -exec touch -h -t 202001010000 {} +
( cd "$(dirname "$XCF")" && zip -qrX -y "$ZIP" "$MODULE.xcframework" -x '*.DS_Store' )
CHECKSUM="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
printf '%s  %s\n' "$CHECKSUM" "$(basename "$ZIP")" > "$OUT/checksums.txt"

log "done"
echo "version:  $VERSION"
echo "zip:      $ZIP"
echo "checksum: $CHECKSUM"
echo
echo "Use these two values for binaryTarget(url:checksum:):"
echo "  url:      <release asset url>"
echo "  checksum: $CHECKSUM"