#!/usr/bin/env bash
# The daslang tree the dasllama bundles are built from (.github/workflows/dasllama_server_release.yml):
#   dasllama_tree.sh packages   the system packages the build needs
#   dasllama_tree.sh build      configure with the release modules and build into ./build
#   dasllama_tree.sh build-check  the same for a pull request: Windows links without LTO, which
#                               saves minutes of linking; a release ships the `build` form
# One script, because the job that saves a compiler cache slot and the jobs that restore it have
# to compile with the same flags: an object compiled with another flag never hits.
set -euxo pipefail

case "${1:?packages, build or build-check}" in
  packages)
    case "$RUNNER_OS" in
      Linux)
        sudo bash ci/apt_install.sh --no-install-recommends \
          libatomic-ops-dev libglu1-mesa-dev freeglut3-dev mesa-common-dev libglfw3-dev \
          libfreetype6-dev libudev-dev libopenal-dev libvorbis-dev libflac-dev libx11-dev \
          libdbus-1-dev libxrandr-dev libxcursor-dev libxinerama-dev libxi-dev libssl-dev
        ;;
      macOS)
        brew install bison openssl
        ;;
    esac
    ;;
  build|build-check)
    ACTIVE_MODULES=$(grep -v "^#" ci/release_modules.txt | cut -d':' -f2 | sed 's|^|-D|' | xargs)
    LEAN="-DDAS_TESTS_DISABLED=ON -DDAS_TUTORIAL_DISABLED=ON -DDAS_AOT_EXAMPLES_DISABLED=ON"
    SCCACHE="-DCMAKE_C_COMPILER_LAUNCHER=sccache -DCMAKE_CXX_COMPILER_LAUNCHER=sccache"
    case "$RUNNER_OS" in
      Linux)
        CC=clang-15 CXX=clang++-15 cmake --no-warn-unused-cli -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
          $SCCACHE $ACTIVE_MODULES $LEAN
        ;;
      macOS)
        CC=clang CXX=clang++ cmake --no-warn-unused-cli -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
          $SCCACHE -DCMAKE_OSX_ARCHITECTURES=arm64 $ACTIVE_MODULES $LEAN
        ;;
      Windows)
        export PATH="/c/Strawberry/perl/bin:$PATH"
        # the launcher goes on this configure only: the sub-builds keep plain cl
        unset CMAKE_C_COMPILER_LAUNCHER CMAKE_CXX_COMPILER_LAUNCHER
        LTO=""
        if [ "$1" = build-check ]; then LTO="-DDAS_LTO_DISABLED=ON"; fi
        cmake --no-warn-unused-cli -B build -G Ninja -DCMAKE_BUILD_TYPE=Release $SCCACHE $ACTIVE_MODULES $LEAN $LTO \
          -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake"
        ;;
    esac
    cmake --build build --config Release --parallel
    ;;
  *)
    echo "unknown command: $1" >&2
    exit 2
    ;;
esac
