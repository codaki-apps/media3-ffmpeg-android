#!/usr/bin/env bash
# Local build of the release AAR, the same two steps as the workflow: build the recipe image, then run
# scripts/build.sh in a container of it.
#
# Usage: scripts/local-build.sh <out dir>
#
# Point <out dir> outside the repository. IMAGE_NAME (default media3-ffmpeg-build:local) and CONTAINER_NAME
# (default media3-ffmpeg-build) name what Docker creates; the container is removed when the build ends, the image
# is kept for the Docker cache (remove it with `docker rmi <IMAGE_NAME>`). Works from Linux bash and Git Bash.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <out dir>" >&2
  exit 2
fi

script_dir=$(cd "$(dirname "$0")" && pwd)
recipe_dir=$(dirname "$script_dir")
# shellcheck source=/dev/null
. "$recipe_dir/ffmpeg.lock"

mkdir -p "$1"
out_dir=$(cd "$1" && pwd)
case "$out_dir/" in
  "$recipe_dir"/*) echo "local-build: <out dir> must be outside the repository" >&2; exit 2 ;;
esac

image_name=${IMAGE_NAME:-media3-ffmpeg-build:local}
container_name=${CONTAINER_NAME:-media3-ffmpeg-build}

# Docker on Windows needs native paths; MSYS must not rewrite the container-side paths.
native_path() {
  if command -v cygpath > /dev/null 2>&1; then cygpath -w "$1"; else printf '%s\n' "$1"; fi
}
export MSYS_NO_PATHCONV=1

grep -qxF "ARG BASE_IMAGE=${BASE_IMAGE}" "$recipe_dir/Dockerfile" \
  || { echo "local-build: the Dockerfile's default BASE_IMAGE differs from ffmpeg.lock" >&2; exit 1; }

started=$(date +%s)
docker build --platform linux/amd64 --progress=plain \
  --build-arg BASE_IMAGE="$BASE_IMAGE" \
  -t "$image_name" \
  "$(native_path "$recipe_dir")"
echo "local-build: image $image_name ready after $(($(date +%s) - started)) s"

docker run --rm --name "$container_name" --platform linux/amd64 \
  -v "$(native_path "$out_dir"):/out" \
  "$image_name" bash /recipe/scripts/build.sh /out

echo "local-build: done in $(($(date +%s) - started)) s; outputs in $out_dir"
