#!/usr/bin/env bash
# Cross-build Sonic 3 A.I.R. for the PlayStation 4 on orbsdk (Mesa zink/RADV for GL).
#
#   Oxygen/sonic3air/build/_ps4/build.sh [--deploy] [--tag <text>] [--data <dir>] [--with-remaster]
#                                         [--remaster-bin <audioremaster.bin>] [--no-pkg] [--jobs N]
#
# On the orbsdk branch the build is driven from orbsdk: tests/sonic3air/build.sh configures
# this CMakeLists.txt with cmake/orbsdk.cmake, takes SDL2 and Mesa from orbsdk's portlibs prefix and
# packages title SAIR00002 beside the ps4-support build's SAIR00001.
#
# --data <dir> packages release data (enginedata.bin, gamedata.bin, audiodata.bin, metadata.json,
# scripts.bin) from make-host-data.sh; orbsdk defaults to ~/.cache/sonic3air-hostdata-out, which is
# what the ps4-support build packages. The ROM is never packaged (check-pkg-no-rom.sh fails the pkg step on anything ROM-like).
# The remastered soundtrack is packaged only with --with-remaster; the game also loads it from
# /data/sonic3air/audioremaster.bin.
#
# ORBSDK_ROOT: the orbsdk checkout (default: beside this repository).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
ORBSDK_ROOT="${ORBSDK_ROOT:-$(cd "${ROOT}/.." && pwd)/orbsdk}"
[[ -x ${ORBSDK_ROOT}/tests/sonic3air/build.sh ]] || { echo "!! no orbsdk at ${ORBSDK_ROOT}; set ORBSDK_ROOT" >&2; exit 2; }
export SONIC3AIR_DIR="${ROOT}"
exec "${ORBSDK_ROOT}/tests/sonic3air/build.sh" "$@"
