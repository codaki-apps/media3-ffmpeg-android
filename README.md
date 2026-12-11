# media3-ffmpeg-android

Reproducible, attested Android builds of the [Media3](https://github.com/androidx/media) FFmpeg audio decoder
(`libraries/decoder_ffmpeg`, `FfmpegAudioRenderer`) with an [FFmpeg](https://ffmpeg.org) that decodes AC-3, E-AC-3
and DTS only, under the LGPL. Media3 does not publish this module to Maven, so apps that need it must build it.

This repository holds only the build recipe: a Dockerfile, the pins, one small visible patch to Media3's build files,
the build and check scripts, the workflow and the licence files. It holds no app code and no secrets.

## What it builds

One release per pin, tagged `<media3 version>-ff<ffmpeg version>[-rN]`, for example `1.11.1-ff6.1.6-r2`:

| Asset | Contents |
|---|---|
| `media3-ffmpeg-android-<tag>.aar` | Media3's `decoder_ffmpeg` classes and `jni/<abi>/libffmpegJNI.so` for arm64-v8a, armeabi-v7a and x86_64 (FFmpeg's libavcodec, libavutil and libswresample linked in statically), with Media3's R8 keep rules |
| `media3-ffmpeg-android-<tag>.aar.sha256` | sha256 of the AAR (`sha256sum -c` format) |
| `media3-ffmpeg-android-<tag>-symbols.zip` | `<abi>/libffmpegJNI.so.debug`: the unstripped libraries of the same build (AGP strips the ones in the AAR), each with the same ELF build ID as its AAR library, for native crash symbolication |
| `media3-ffmpeg-android-<tag>-symbols.zip.sha256` | sha256 of the symbols zip |
| `build-evidence.txt` | per ABI: FFmpeg's configure line, `CONFIG_GPL`/`CONFIG_NONFREE`/`CONFIG_VERSION3` and every enabled decoder, read from the generated `config.h` and `config_components.h`; then the AAR checks and the build ID of every symbols file |
| `FFmpeg-COPYING.LGPLv2.1.txt` | FFmpeg's licence text, copied from the pinned tarball |

The AAR and the symbols zip have a Sigstore build-provenance attestation made by the release workflow.

`1.11.1-ff6.1.6-r2` has the same pins as `1.11.1-ff6.1.6`; it only adds the symbols zip. `1.11.1-ff6.1.6` stays
published unchanged. The `1.11.1-ff6.1.6-r1` tag is a failed attempt that was never released: its build stopped in the
symbols step, before any release was created.

The AAR's Media3 version is in its name: an app must use it with exactly that Media3 version (the JNI glue and the
Java classes come from the same Media3 commit), or it can fail at run time with `UnsatisfiedLinkError`.

## Pins (`ffmpeg.lock`)

| Pin | Value |
|---|---|
| Media3 | 1.11.1, commit `8c6678b657ede1e7883fc164ef73ed483c7796c3`, GitHub archive checked by sha256 |
| FFmpeg | 6.1.6 (tag `n6.1.6`), the official `ffmpeg.org/releases` tarball checked by sha256 (its `.asc` signature verifies with the FFmpeg release signing key `FCF986EA15E6E293A5644F10B4322F04D67658D8`) |
| Decoders | `ac3`, `eac3`, `dca`, and nothing else (`--disable-everything` plus `--enable-decoder=` for each) |
| Android NDK | r28c (`28.2.13676358`) |
| Android API level | 23 (Media3's minSdk) |
| ABIs | arm64-v8a, armeabi-v7a, x86_64 (no x86) |
| SDK | platform `android-36`, build-tools 36.0.0, CMake 3.22.1; command-line tools 19.0 checked by sha256 (in 23.0, sdkmanager is a downloader of the unpinned Android CLI) |
| Gradle | 9.1.0 (Media3's wrapper), distribution checked by sha256 |
| Base image | `ubuntu:24.04` by digest; apt packages from Ubuntu snapshot `20261115T000000Z` |

FFmpeg fallback: the build uses FFmpeg 6.1.x. Only if 6.1.x fails to build against Media3's JNI glue does the lock
switch to 7.1.x, with the reason recorded in `ffmpeg.lock`.

## How it works

1. `Dockerfile`: the toolchain image (pinned base image and apt snapshot, JDK 21, Android command-line tools,
   then the exact NDK, platform, build-tools and CMake through `sdkmanager`).
2. `scripts/build.sh` runs in a container of that image:
   - downloads the Media3 archive and the FFmpeg tarball and checks both sha256 values before unpacking;
   - applies `patches/media3-ffmpeg.patch`: removes the x86 block from Media3's `build_ffmpeg.sh` and adds
     `-Wl,-z,max-page-size=16384` to the `libffmpegJNI.so` link (16 KB pages);
   - runs Media3's `build_ffmpeg.sh` with `ENABLED_DECODERS=(ac3 eac3 dca)`. `scripts/configure-guard.sh` stands in
     for FFmpeg's `configure`: it refuses any GPL, nonfree or version3 flag and keeps every ABI's `config.h` and
     `config_components.h`;
   - checks that evidence: exactly the three decoders, and `CONFIG_GPL`, `CONFIG_NONFREE`, `CONFIG_VERSION3` all 0;
   - builds `:lib-decoder-ffmpeg:assembleRelease` with the pinned NDK and ABIs and runs `scripts/verify-aar.sh`;
   - zips the unstripped libraries Gradle linked before stripping, each matched to the AAR's library by ELF build
     ID, as the symbols zip.
3. `scripts/verify-aar.sh` checks an AAR: exactly the three ABIs, 16 KB-aligned LOAD segments in the 64-bit
   libraries, `FfmpegAudioRenderer.class` in `classes.jar`, the keep rules in `proguard.txt`; it prints the
   Media3 version from the file name.
4. `.github/workflows/ffmpeg-build.yml`: a pushed tag equal to `RELEASE_TAG` builds, attests and publishes the
   release (a tag that already has a release is refused); a manual dispatch only builds.

## Verify a release

```bash
gh release download 1.11.1-ff6.1.6-r2 --repo codaki-apps/media3-ffmpeg-android
sha256sum -c media3-ffmpeg-android-1.11.1-ff6.1.6-r2.aar.sha256 media3-ffmpeg-android-1.11.1-ff6.1.6-r2-symbols.zip.sha256
for asset in media3-ffmpeg-android-1.11.1-ff6.1.6-r2.aar media3-ffmpeg-android-1.11.1-ff6.1.6-r2-symbols.zip; do
  gh attestation verify "$asset" --repo codaki-apps/media3-ffmpeg-android \
    --signer-workflow codaki-apps/media3-ffmpeg-android/.github/workflows/ffmpeg-build.yml
done
bash scripts/verify-aar.sh media3-ffmpeg-android-1.11.1-ff6.1.6-r2.aar
```

## How an app consumes it

The AAR is resolved as an Ivy artifact over GitHub Releases (coordinate
`io.codaki.media3:media3-ffmpeg-android:<tag>`) and pinned by sha256. The app keeps its own Media3 at the version in
the tag. With `DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON`, Media3 finds `FfmpegAudioRenderer` by reflection
and uses it only for audio the platform decoders cannot play.

## Build locally

Needs Docker (BuildKit) and bash.

```bash
scripts/local-build.sh /path/outside/the/repo
```

## LGPL source offer

The FFmpeg libraries in the AAR are licensed under the GNU Lesser General Public License, version 2.1 or later.
This repository is the source offer for every release it publishes: the recipe here, together with the two pinned
upstream archives in `ffmpeg.lock` (Media3 at `MEDIA3_URL`, FFmpeg at `FFMPEG_URL`, each checked by sha256) and the
patch in `patches/`, is the complete corresponding source of the binaries, and `scripts/local-build.sh` rebuilds
them. Anyone may relink an app against a modified FFmpeg by rebuilding the AAR from a changed recipe. If a pinned
upstream URL ever stops working, open an issue in this repository and a copy of that exact archive (same sha256)
will be provided.

## Changing a pin

Every change (Media3, FFmpeg, the NDK, an SDK component or the image digest) goes through a branch and the owner's
explicit yes. A change to `ffmpeg.lock` gets a new `RELEASE_TAG`; rebuilding the same versions with other pins uses
a `-rN` suffix. Releases are never replaced.

## License

The files in this repository are under the Apache License 2.0 (`LICENSE`), like Media3. Third-party components of
the release are listed in `THIRD_PARTY/NOTICE.md`.
