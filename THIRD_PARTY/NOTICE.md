# Third-party components in the release

| Component | Version | License | Where it is in the AAR |
|---|---|---|---|
| FFmpeg (libavcodec, libavutil, libswresample), decoders `ac3`, `eac3`, `dca` only | 6.1.6 (`FFMPEG_VERSION` in `ffmpeg.lock`) | GNU Lesser General Public License, version 2.1 or later (LGPL-2.1-or-later). Built without `--enable-gpl`, `--enable-nonfree` or `--enable-version3`, so no GPL or nonfree code is compiled in; `build-evidence.txt` in each release shows `CONFIG_GPL 0`, `CONFIG_NONFREE 0` and `CONFIG_VERSION3 0` for every ABI | linked statically into `jni/<abi>/libffmpegJNI.so` |
| AndroidX Media3 `decoder_ffmpeg` (Java classes, JNI glue `ffmpeg_jni.cc`, R8 rules) | 1.11.1 (`MEDIA3_VERSION`) | Apache License 2.0 | `classes.jar`, `jni/<abi>/libffmpegJNI.so`, `proguard.txt` |

License texts:
- FFmpeg: `COPYING.LGPLv2.1` in the FFmpeg source tarball pinned by `FFMPEG_URL` and `FFMPEG_SHA256`, and
  <https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html>. FFmpeg's own licensing notes: `LICENSE.md` in the same
  tarball.
- Media3: `LICENSE` at the root of the Media3 archive pinned by `MEDIA3_URL` and `MEDIA3_SHA256`; the same text is
  this repository's `LICENSE`.

An app that ships this AAR must carry these notices in its licences screen or documentation, name FFmpeg's licence
(LGPL-2.1-or-later) and point to this repository as the source of the FFmpeg build.

The complete corresponding source of the FFmpeg libraries is this repository plus the two pinned upstream archives;
see "LGPL source offer" in `README.md`.

This repository's own files (Dockerfile, scripts, patch, workflow) are under the Apache License 2.0; see `LICENSE` at
the repository root.
