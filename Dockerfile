# Build image for the Media3 FFmpeg decoder AAR: the pinned JDK, Android SDK, NDK and CMake, plus this recipe.
# The build itself runs in a container of this image (scripts/build.sh), so the sources are fetched and checked at
# build time, never baked into the image.
#
# Pinning and provenance:
# - base image pinned by digest (BASE_IMAGE from ffmpeg.lock, the only build argument; its default below matches);
# - apt packages pinned through the Ubuntu snapshot service (APT_SNAPSHOT);
# - Android command-line tools checked by sha256; sdkmanager installs the exact NDK, platform, build-tools and CMake
#   versions from ffmpeg.lock and checks each package against Google's repository checksums.
#
# See scripts/local-build.sh and .github/workflows/ffmpeg-build.yml for how it is built and run.

# The default equals BASE_IMAGE in ffmpeg.lock (local-build.sh and the workflow check that and pass it explicitly).
ARG BASE_IMAGE=ubuntu:24.04@sha256:2198e4c65076e9cb0b3d695219df667c0e3b0072da64ca3c2648aca17dcecaf5
FROM --platform=linux/amd64 ${BASE_IMAGE}

COPY ffmpeg.lock /recipe/ffmpeg.lock

# The snapshot service is HTTPS-only and the base image has no CA certificates, so ca-certificates comes from the
# live archive (GPG-signed like every Ubuntu package); every other package comes from the pinned snapshot.
RUN . /recipe/ffmpeg.lock \
 && test -n "${APT_SNAPSHOT}" \
 && apt-get update --error-on=any \
 && DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends ca-certificates \
 && echo "APT::Snapshot \"${APT_SNAPSHOT}\";" > /etc/apt/apt.conf.d/50snapshot \
 && apt-get update --error-on=any \
 && DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends \
      curl gcc libc6-dev make openjdk-21-jdk-headless patch unzip xz-utils \
 && rm -rf /var/lib/apt/lists/*

ENV ANDROID_HOME=/opt/android-sdk
RUN . /recipe/ffmpeg.lock \
 && curl -fsSL --retry 3 -o /tmp/cmdline-tools.zip "${CMDLINE_TOOLS_URL}" \
 && echo "${CMDLINE_TOOLS_SHA256}  /tmp/cmdline-tools.zip" | sha256sum -c - \
 && mkdir -p "${ANDROID_HOME}/cmdline-tools" \
 && unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-tools \
 && mv /tmp/cmdline-tools/cmdline-tools "${ANDROID_HOME}/cmdline-tools/latest" \
 && rm -rf /tmp/cmdline-tools /tmp/cmdline-tools.zip \
 && sdkmanager="${ANDROID_HOME}/cmdline-tools/latest/bin/sdkmanager" \
 && (yes | "${sdkmanager}" --licenses > /dev/null) \
 && "${sdkmanager}" --install \
      "ndk;${ANDROID_NDK_VERSION}" \
      "platforms;${ANDROID_PLATFORM}" \
      "build-tools;${ANDROID_BUILD_TOOLS}" \
      "cmake;${ANDROID_CMAKE}" \
      > /dev/null \
 && test -x "${ANDROID_HOME}/ndk/${ANDROID_NDK_VERSION}/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"

COPY patches/ /recipe/patches/
COPY scripts/ /recipe/scripts/
WORKDIR /work
