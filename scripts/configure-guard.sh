#!/usr/bin/env bash
# Stands in for FFmpeg's ./configure while Media3's build_ffmpeg.sh runs (scripts/build.sh installs it; the real
# script is renamed to configure.real).
#
# Before configure runs, it refuses any licence-widening flag and any ABI outside the lock. After configure, it
# keeps that ABI's config.h, config_components.h and the exact arguments in FFMPEG_EVIDENCE_DIR/<abi>/, so the
# licence and decoder checks read what was really configured for every ABI (make clean keeps neither apart).
set -euo pipefail

evidence_root=${FFMPEG_EVIDENCE_DIR:?FFMPEG_EVIDENCE_DIR must be set}
source_dir=$(cd "$(dirname "$0")" && pwd)

libdir=""
for argument in "$@"; do
  case "$argument" in
    --enable-gpl | --enable-nonfree | --enable-version3)
      echo "configure-guard: refusing $argument (this build is LGPL-2.1-or-later only)" >&2
      exit 1
      ;;
    --libdir=*) libdir=${argument#--libdir=} ;;
  esac
done

abi=$(basename "$libdir")
case "$abi" in
  arm64-v8a | armeabi-v7a | x86_64) ;;
  *)
    echo "configure-guard: unexpected ABI '$abi' (libdir '$libdir')" >&2
    exit 1
    ;;
esac

"$source_dir/configure.real" "$@"

abi_evidence="$evidence_root/$abi"
mkdir -p "$abi_evidence"
cp config.h config_components.h "$abi_evidence/"
printf '%s\n' "$@" > "$abi_evidence/configure-args.txt"
