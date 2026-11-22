#!/usr/bin/env bash
# Checks a media3-ffmpeg-android AAR.
#
# Usage: bash scripts/verify-aar.sh <path>/media3-ffmpeg-android-<media3>-ff<ffmpeg>[-rN].aar
#
# Checks:
# - jni/ holds exactly arm64-v8a, armeabi-v7a and x86_64, each with libffmpegJNI.so (no x86);
# - every LOAD segment of the 64-bit libraries is aligned to at least 0x4000 (16 KB pages); 32-bit is reported only;
# - classes.jar holds androidx/media3/decoder/ffmpeg/FfmpegAudioRenderer.class (DefaultRenderersFactory loads it
#   by that name);
# - proguard.txt keeps the androidx.media3.decoder.ffmpeg native methods.
# Then prints MEDIA3_TAG=<media3 version from the file name> and VERIFY_AAR_OK.
#
# llvm-readelf comes from $READELF, else the NDK under $ANDROID_NDK_HOME or $ANDROID_HOME/ndk/*, else PATH.
# Works in the recipe image and in Git Bash on Windows. Needs unzip.
set -euo pipefail

readonly EXPECTED_ABIS="arm64-v8a armeabi-v7a x86_64"
readonly MIN_ALIGNMENT=16384
readonly RENDERER_CLASS="androidx/media3/decoder/ffmpeg/FfmpegAudioRenderer.class"

die() {
  echo "verify-aar: $*" >&2
  exit 2
}

[ "$#" -eq 1 ] || die "usage: verify-aar.sh <aar>"
aar=$1
[ -f "$aar" ] || die "AAR not found: $aar"

aar_name=$(basename "$aar")
if [[ "$aar_name" =~ ^media3-ffmpeg-android-([0-9]+\.[0-9]+\.[0-9]+)-ff([0-9.]+)(-r[0-9]+)?\.aar$ ]]; then
  media3_tag=${BASH_REMATCH[1]}
  ffmpeg_version=${BASH_REMATCH[2]}
else
  die "file name '$aar_name' is not media3-ffmpeg-android-<media3>-ff<ffmpeg>[-rN].aar"
fi

to_posix() {
  if command -v cygpath > /dev/null 2>&1; then cygpath -u "$1"; else printf '%s\n' "$1"; fi
}
to_native() {
  if command -v cygpath > /dev/null 2>&1; then cygpath -w "$1"; else printf '%s\n' "$1"; fi
}

find_readelf() {
  local candidate dir
  if [ -n "${READELF:-}" ]; then
    echo "$READELF"
    return 0
  fi
  for dir in ${ANDROID_NDK_HOME:+"$(to_posix "$ANDROID_NDK_HOME")"} \
      ${ANDROID_HOME:+"$(to_posix "$ANDROID_HOME")"/ndk/*}; do
    for candidate in "$dir"/toolchains/llvm/prebuilt/*/bin/llvm-readelf "$dir"/toolchains/llvm/prebuilt/*/bin/llvm-readelf.exe; do
      if [ -x "$candidate" ]; then
        echo "$candidate"
        return 0
      fi
    done
  done
  for candidate in llvm-readelf readelf; do
    if command -v "$candidate" > /dev/null 2>&1; then
      command -v "$candidate"
      return 0
    fi
  done
  return 1
}
readelf=$(find_readelf) || die "llvm-readelf not found (set READELF, ANDROID_NDK_HOME or ANDROID_HOME)"

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
unzip -qq "$aar" -d "$work_dir/aar" || die "cannot unzip $aar_name"

failures=0
pass() { echo "PASS $*"; }
fail() {
  echo "FAIL $*"
  failures=$((failures + 1))
}

# --- ABIs ---
[ -d "$work_dir/aar/jni" ] || die "$aar_name has no jni/ directory"
found_abis=$(ls -A "$work_dir/aar/jni" | sort | tr '\n' ' ' | sed 's/ $//')
if [ "$found_abis" = "$EXPECTED_ABIS" ]; then
  pass "abis $found_abis"
else
  fail "abis are '$found_abis', expected '$EXPECTED_ABIS'"
fi

for abi in $EXPECTED_ABIS; do
  library="$work_dir/aar/jni/$abi/libffmpegJNI.so"
  if [ ! -f "$library" ]; then
    fail "$abi: libffmpegJNI.so missing"
    continue
  fi
  # The Align column is the last field; the Flg column can contain spaces ("R E").
  alignments=$("$readelf" -lW "$(to_native "$library")" | tr -d '\r' | awk '$1 == "LOAD" { print $NF }')
  if [ -z "$alignments" ]; then
    fail "$abi: libffmpegJNI.so has no LOAD segments"
    continue
  fi
  case "$abi" in
    arm64-v8a | x86_64)
      abi_ok=1
      while read -r alignment; do
        if [ "$((alignment))" -lt "$MIN_ALIGNMENT" ]; then
          fail "$abi: libffmpegJNI.so LOAD segment Align $alignment < 0x4000"
          abi_ok=0
        fi
      done <<< "$alignments"
      if [ "$abi_ok" -eq 1 ]; then
        pass "$abi: libffmpegJNI.so every LOAD segment Align >= 0x4000 ($(echo "$alignments" | sort -u | tr '\n' ' ' | sed 's/ $//'))"
      fi
      ;;
    *)
      pass "$abi: libffmpegJNI.so present (32-bit, 16 KB not required; Align $(echo "$alignments" | sort -u | tr '\n' ' ' | sed 's/ $//'))"
      ;;
  esac
done

# --- classes ---
classes_jar="$work_dir/aar/classes.jar"
if [ -f "$classes_jar" ] && unzip -Z1 "$classes_jar" | tr -d '\r' | grep -qx "$RENDERER_CLASS"; then
  pass "classes.jar holds $RENDERER_CLASS"
else
  fail "classes.jar lacks $RENDERER_CLASS"
fi

# --- R8 consumer rules ---
if [ -f "$work_dir/aar/proguard.txt" ] && grep -q 'androidx\.media3\.decoder\.ffmpeg' "$work_dir/aar/proguard.txt"; then
  pass "proguard.txt keeps androidx.media3.decoder.ffmpeg"
else
  fail "proguard.txt has no androidx.media3.decoder.ffmpeg keep rule"
fi

echo "FFMPEG_VERSION=$ffmpeg_version"
echo "MEDIA3_TAG=$media3_tag"
if [ "$failures" -gt 0 ]; then
  echo "verify-aar: $failures check(s) failed" >&2
  exit 1
fi
echo "VERIFY_AAR_OK"
