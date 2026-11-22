#!/usr/bin/env bash
# Builds the Media3 FFmpeg audio decoder AAR. Runs INSIDE the recipe image (Dockerfile), where the pinned JDK,
# Android SDK, NDK and CMake live; scripts/local-build.sh and the release workflow both start it the same way.
#
# Usage: bash /recipe/scripts/build.sh <out dir>
#
# Steps:
# 1. Download the Media3 archive and the official FFmpeg release tarball; both must match their sha256 in
#    ffmpeg.lock before anything is unpacked.
# 2. Apply patches/media3-ffmpeg.patch (drops x86 from build_ffmpeg.sh; 16 KB page alignment for libffmpegJNI.so).
# 3. Run Media3's build_ffmpeg.sh with ENABLED_DECODERS=(ac3 eac3 dca) for arm64-v8a, armeabi-v7a and x86_64.
#    scripts/configure-guard.sh stands in for FFmpeg's configure: it refuses licence-widening flags and keeps
#    every ABI's config.h and config_components.h.
# 4. Check that evidence: exactly the ac3, eac3 and dca decoders, CONFIG_GPL 0, CONFIG_NONFREE 0, CONFIG_VERSION3 0.
# 5. Build Media3's decoder_ffmpeg module (:lib-decoder-ffmpeg:assembleRelease) with the pinned NDK and ABIs, and
#    check the AAR with scripts/verify-aar.sh.
#
# Writes to <out dir>: <AAR_NAME>, <AAR_NAME>.sha256, build-evidence.txt, FFmpeg-COPYING.LGPLv2.1.txt, NOTES.md.
set -euo pipefail

# The only decoders this build ever enables. AC-3, E-AC-3 (incl. JOC) and DTS core; all LGPL-2.1-or-later.
readonly ENABLED_DECODERS=(ac3 eac3 dca)
readonly EXPECTED_DECODER_DEFINES="CONFIG_AC3_DECODER CONFIG_DCA_DECODER CONFIG_EAC3_DECODER"

die() {
  echo "build: $*" >&2
  exit 1
}

[ "$#" -eq 1 ] || { echo "usage: $0 <out dir>" >&2; exit 2; }

script_dir=$(cd "$(dirname "$0")" && pwd)
recipe_dir=$(dirname "$script_dir")
# shellcheck source=/dev/null
. "$recipe_dir/ffmpeg.lock"

mkdir -p "$1"
out_dir=$(cd "$1" && pwd)
[ -n "${ANDROID_HOME:-}" ] || die "ANDROID_HOME is not set (run inside the recipe image)"
ndk_dir="$ANDROID_HOME/ndk/$ANDROID_NDK_VERSION"
[ -d "$ndk_dir" ] || die "NDK $ANDROID_NDK_VERSION not found under $ANDROID_HOME/ndk"

case "$RELEASE_TAG" in
  "${MEDIA3_VERSION}-ff${FFMPEG_VERSION}" | "${MEDIA3_VERSION}-ff${FFMPEG_VERSION}"-r[0-9]*) ;;
  *) die "RELEASE_TAG '$RELEASE_TAG' does not start with ${MEDIA3_VERSION}-ff${FFMPEG_VERSION}" ;;
esac
[ "$AAR_NAME" = "media3-ffmpeg-android-${RELEASE_TAG}.aar" ] || die "AAR_NAME '$AAR_NAME' does not match RELEASE_TAG"

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
started=$(date +%s)

# --- 1. Sources, checked by sha256 before use ---
fetch() {
  local url=$1 sha256=$2 dest=$3
  curl -fsSL --retry 3 -o "$dest" "$url" || die "download failed: $url"
  echo "$sha256  $dest" | sha256sum -c --status - || die "sha256 mismatch for $url (expected $sha256)"
  echo "build: $url sha256 OK"
}
fetch "$MEDIA3_URL" "$MEDIA3_SHA256" "$work_dir/media3.tar.gz"
fetch "$FFMPEG_URL" "$FFMPEG_SHA256" "$work_dir/ffmpeg.tar.xz"

media_dir="$work_dir/media"
mkdir -p "$media_dir"
tar -xzf "$work_dir/media3.tar.gz" -C "$media_dir" --strip-components=1
rm -f "$work_dir/media3.tar.gz"
grep -qx "releaseVersion = \"${MEDIA3_VERSION}\"" "$media_dir/gradle/libs.versions.toml" \
  || die "the Media3 archive is not release ${MEDIA3_VERSION}"

module_dir="$media_dir/libraries/decoder_ffmpeg"
jni_dir="$module_dir/src/main/jni"
ffmpeg_dir="$jni_dir/ffmpeg"
mkdir -p "$ffmpeg_dir"
tar -xJf "$work_dir/ffmpeg.tar.xz" -C "$ffmpeg_dir" --strip-components=1
rm -f "$work_dir/ffmpeg.tar.xz"
[ "$(tr -d '[:space:]' < "$ffmpeg_dir/RELEASE")" = "$FFMPEG_VERSION" ] \
  || die "the FFmpeg tarball is not release ${FFMPEG_VERSION}"
# FFmpeg's licence text travels with every release (LGPL-2.1 section 1).
cp "$ffmpeg_dir/COPYING.LGPLv2.1" "$out_dir/FFmpeg-COPYING.LGPLv2.1.txt"

# --- 2. Patch ---
patch -d "$media_dir" -p1 --forward --no-backup-if-mismatch < "$recipe_dir/patches/media3-ffmpeg.patch"
if grep -qF -- "--libdir=android-libs/x86 " "$jni_dir/build_ffmpeg.sh"; then
  die "build_ffmpeg.sh still builds x86 after the patch"
fi
grep -qF -- "max-page-size=16384" "$jni_dir/CMakeLists.txt" || die "CMakeLists.txt lacks the 16 KB link flag"

# --- 3. FFmpeg static libraries for each ABI ---
evidence_dir="$work_dir/evidence"
mv "$ffmpeg_dir/configure" "$ffmpeg_dir/configure.real"
install -m 0755 "$script_dir/configure-guard.sh" "$ffmpeg_dir/configure"
(
  cd "$jni_dir"
  FFMPEG_EVIDENCE_DIR="$evidence_dir" bash ./build_ffmpeg.sh \
    "$module_dir/src/main" "$ndk_dir" linux-x86_64 "$ANDROID_API_LEVEL" "${ENABLED_DECODERS[@]}"
)

# --- 4. Licence and decoder evidence for every ABI ---
evidence_file="$out_dir/build-evidence.txt"
{
  echo "# ${RELEASE_TAG} build evidence"
  echo "media3=${MEDIA3_VERSION} commit=${MEDIA3_COMMIT} sha256=${MEDIA3_SHA256}"
  echo "ffmpeg=${FFMPEG_VERSION} tag=${FFMPEG_TAG} url=${FFMPEG_URL} sha256=${FFMPEG_SHA256}"
  echo "ndk=${ANDROID_NDK_VERSION} api=${ANDROID_API_LEVEL} abis=${ABIS}"
  echo "enabled_decoders=${ENABLED_DECODERS[*]}"
} > "$evidence_file"
for abi in $ABIS; do
  abi_evidence="$evidence_dir/$abi"
  [ -f "$abi_evidence/config.h" ] && [ -f "$abi_evidence/config_components.h" ] \
    || die "$abi: no configure evidence (was the ABI built?)"
  [ -f "$ffmpeg_dir/android-libs/$abi/libavcodec.a" ] || die "$abi: libavcodec.a missing"
  decoders=$(sed -n 's/^#define \(CONFIG_[A-Z0-9_]*_DECODER\) 1$/\1/p' "$abi_evidence/config_components.h" \
    | sort | tr '\n' ' ' | sed 's/ $//')
  [ "$decoders" = "$EXPECTED_DECODER_DEFINES" ] || die "$abi: enabled decoders are '$decoders'"
  for define in CONFIG_GPL CONFIG_NONFREE CONFIG_VERSION3; do
    grep -qx "#define ${define} 0" "$abi_evidence/config.h" || die "$abi: ${define} is not 0"
  done
  configuration=$(grep '^#define FFMPEG_CONFIGURATION ' "$abi_evidence/config.h")
  # The GPL, nonfree and version3 configure flags (configure-guard.sh already refuses them up front).
  if printf '%s\n' "$configuration" | grep -qE -- '--enable-(gpl|nonfree|version3)'; then
    die "$abi: licence-widening flag in $configuration"
  fi
  {
    echo
    echo "## ${abi}"
    echo "${configuration}"
    grep -E '^#define (CONFIG_GPL|CONFIG_NONFREE|CONFIG_VERSION3|CONFIG_LGPLV3|CONFIG_GPLV3) ' "$abi_evidence/config.h"
    grep -E '^#define CONFIG_[A-Z0-9_]+_DECODER 1$' "$abi_evidence/config_components.h"
    echo "enabled_decoder_count=$(echo "$decoders" | wc -w)"
  } >> "$evidence_file"
done
echo "build: configure evidence OK for: $ABIS"

# --- 5. The AAR ---
# Pinned NDK and the three ABIs for the JNI wrapper (CMake via AGP); a checksum for Media3's Gradle wrapper.
abi_list=$(printf '"%s", ' $ABIS | sed 's/, $//')
cat >> "$module_dir/build.gradle.kts" <<EOF

// media3-ffmpeg-android: pinned NDK and ABIs (from ffmpeg.lock).
android.ndkVersion = "${ANDROID_NDK_VERSION}"
android.defaultConfig.ndk.abiFilters += setOf(${abi_list})
EOF
wrapper_properties="$media_dir/gradle/wrapper/gradle-wrapper.properties"
grep -qF "gradle-${GRADLE_VERSION}-all.zip" "$wrapper_properties" || die "Media3's wrapper is not Gradle ${GRADLE_VERSION}"
grep -q '^distributionSha256Sum=' "$wrapper_properties" && die "Media3's wrapper already pins a checksum; review it"
echo "distributionSha256Sum=${GRADLE_DISTRIBUTION_SHA256}" >> "$wrapper_properties"

(
  cd "$media_dir"
  GRADLE_USER_HOME="${GRADLE_USER_HOME:-$work_dir/gradle-home}" ./gradlew --no-daemon --console=plain \
    -Dorg.gradle.jvmargs="-Xmx4g -XX:MaxMetaspaceSize=1g" \
    :lib-decoder-ffmpeg:assembleRelease
)

built_aar=$(find "$module_dir" -path '*/outputs/aar/*' -name '*release.aar' | head -n 1)
[ -n "$built_aar" ] || die "Gradle produced no release AAR"
cp "$built_aar" "$out_dir/$AAR_NAME"
(cd "$out_dir" && sha256sum "$AAR_NAME" > "$AAR_NAME.sha256" && sha256sum -c "$AAR_NAME.sha256")

{
  echo
  echo "## verify-aar"
  bash "$script_dir/verify-aar.sh" "$out_dir/$AAR_NAME"
} >> "$evidence_file"

aar_sha256=$(cut -d ' ' -f 1 "$out_dir/$AAR_NAME.sha256")
{
  echo "# ${RELEASE_TAG}"
  echo
  echo "Media3 ${MEDIA3_VERSION} \`decoder_ffmpeg\` (FfmpegAudioRenderer) with FFmpeg ${FFMPEG_VERSION}, for Android."
  echo
  echo "- Decoders: ${ENABLED_DECODERS[*]} only (AC-3, E-AC-3, DTS). LGPL-2.1-or-later: CONFIG_GPL, CONFIG_NONFREE and CONFIG_VERSION3 are 0."
  echo "- ABIs: ${ABIS}; NDK ${ANDROID_NDK_VERSION}; 16 KB page alignment checked on the 64-bit libraries."
  echo "- Media3 commit \`${MEDIA3_COMMIT}\` (archive sha256 \`${MEDIA3_SHA256}\`)."
  echo "- FFmpeg ${FFMPEG_TAG} from ${FFMPEG_URL} (sha256 \`${FFMPEG_SHA256}\`)."
  echo
  echo "## Assets"
  echo
  echo "- \`${AAR_NAME}\` sha256 \`${aar_sha256}\`"
  echo "- \`${AAR_NAME}.sha256\`"
  echo "- \`build-evidence.txt\`: the configure line, licence flags and enabled decoders of every ABI, and the AAR checks"
  echo "- \`FFmpeg-COPYING.LGPLv2.1.txt\`: FFmpeg's licence, from the pinned tarball"
  echo
  echo "## Verify"
  echo
  echo '```'
  echo "sha256sum -c ${AAR_NAME}.sha256"
  echo "gh attestation verify ${AAR_NAME} --repo <this repository>"
  echo '```'
  echo
  echo "Source: this repository is the recipe and, with the pinned upstream archives above, the complete corresponding"
  echo "source of the FFmpeg libraries in this AAR (LGPL-2.1 source offer)."
} > "$out_dir/NOTES.md"

echo "build: ${AAR_NAME} sha256 ${aar_sha256}; done in $(($(date +%s) - started)) s"
