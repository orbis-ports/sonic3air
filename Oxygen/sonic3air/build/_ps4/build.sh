#!/usr/bin/env bash
# Cross-build Sonic 3 A.I.R. for the PlayStation 4 (OpenOrbis toolchain, Mesa zink/RADV for GL).
#
#   Oxygen/sonic3air/build/_ps4/build.sh [--work <dir>] [--jobs N] [--orbis-compat <dir>]
#                                         [--portlibs <prefix>] [--data <dir>] [--no-pkg] [--clean]
#                                         [--with-remaster [--remaster-bin <audioremaster.bin>]]
#                                         [--mesa-bundle <dir>]
#
# Builds THIS checkout in place; everything the build produces lives under --work
# (default ~/.cache/sonic3air-ps4), nothing under the repository.
#
# Outputs (under <work>/build/sonic3air/):
#   Sonic3AIR.elf              the linked executable
#   eboot.bin                  create-fself output (checked: create-fself exits 0 on failure)
#   IV0000-SAIR00001_00-SONIC3AIR0000000.pkg  (+ SAIR00001.pkg symlink) when PkgTool.Core runs
#
# --data <dir> packages the release data found there into /app0/data/ (enginedata.bin, gamedata.bin,
# audiodata.bin, metadata.json, scripts.bin). Those come from a host build, without a ROM:
# make-host-data.sh (`sonic3air_linux -pack` + `-compilescripts`). The ROM is never packaged
# (check-pkg-no-rom.sh fails the pkg step on anything ROM-like).
#
# The remastered soundtrack (audioremaster.bin, ~126 MB) is NOT packaged by default: the game also loads
# it from /data/sonic3air/audioremaster.bin (FTP upload). --with-remaster ships it at /app0/data/ -
# taken from --remaster-bin, else <data>/audioremaster.bin, else ~/.cache/sonic3air-host/pack/sonic3air/.
# Without --data, --with-remaster ships the repository's unpacked data/audio/remastered instead.
#
# The pkg is its own target (Sonic3AIR_pkg): it is rebuilt whenever eboot.bin, the file list, a packaged
# file or the icon changes, and a second run with nothing changed does nothing.
#
# ⚠ SDL2 AND MESA COME OUT OF A PORTLIBS PREFIX, and the --sdl-orbis-* flags are gone with the
# vendored SDL: which drivers are compiled in is now a property of the installed libSDL2.a, printed
# by the configure step and warned about if one is missing. --portlibs <prefix> (or
# ORBIS_PORTLIBS_DIR) points at it; the default is the one ps4-openorbis.cmake resolves,
# $OO_PS4_TOOLCHAIN/portlibs. orbis-porting-kit/PORTLIBS.md has the two `cmake --install` lines that
# fill it, from mesa-ps4/build-support/orbis/portlib and orbis-ports/SDL2/orbis.
#
# Mesa: the portlib above is what the GAME links. --mesa-bundle / ORBIS_MESA_SRC + ORBIS_MESA_BUILD
# remain for building that portlib and for orbis-env.sh's own checks.
# Release data without a ROM: make-host-data.sh --out <dir>, then --data <dir>.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SRC="${ROOT}/Oxygen/sonic3air/build/_ps4"
WORK="${HOME}/.cache/sonic3air-ps4"
# ⚠ NOT nproc: it is GNU coreutils, a Mac does not have it, and this line runs BEFORE the
# argument loop - so --jobs could not rescue it either, and build.sh exited 1 right here under
# set -e with nothing printed. getconf is POSIX and answers the same number on a runner.
JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
DATA_DIR=""
PORTLIBS="${ORBIS_PORTLIBS_DIR:-}"
BUILD_PKG=ON
CLEAN=0
REMASTER=OFF
REMASTER_BIN=""
# orbis-env.sh only knows mesa-ps4 checkouts and overwrites ORBIS_MESA_BUILD - keep a bundle given by the environment
MESA_BUNDLE_SRC=""
MESA_BUNDLE_BUILD=""
if [[ -n "${ORBIS_MESA_SRC:-}" && -n "${ORBIS_MESA_BUILD:-}" ]]; then
  MESA_BUNDLE_SRC="${ORBIS_MESA_SRC}"
  MESA_BUNDLE_BUILD="${ORBIS_MESA_BUILD}"
fi

# ⚠ The lines that cannot be shared - see orbis-compat/scripts/ps4/orbis-env.sh. Sibling directory of
# this repository first, then the personal default.
# ⚠ TWO REPOSITORIES SINCE 2026-09-18. orbis-compat is include/ and the archive; the porting kit is
# the toolchain file, the loader shim and scripts/ps4/. The overlay is found by a HEADER it owns -
# probing for scripts/ps4/orbis-env.sh would find the KIT and call it the overlay, which is a wrong
# build rather than an error.
for _c in "${ORBIS_COMPAT_DIR:-}" "${ROOT}/../orbis-compat" "${HOME}/src-ps4/orbis-compat"; do
  [[ -n "$_c" && -f "$_c/include/orbis_prefix.h" ]] && { ORBIS_COMPAT_DIR="$_c"; break; }
done
[[ -n "${ORBIS_COMPAT_DIR:-}" ]] || {
  echo "!! orbis-compat not found - clone it next to this repository, or set ORBIS_COMPAT_DIR" >&2
  exit 1
}
export ORBIS_COMPAT_DIR

# The kit. Its last candidate is the overlay, which carried these scripts until that date, so a pin
# older than the move still works - and that is the arm this repository uses until its pin moves.
for _k in "${ORBIS_KIT_DIR:-}" "${ROOT}/../orbis-porting-kit" "${HOME}/src-ps4/orbis-porting-kit" "${ORBIS_COMPAT_DIR}"; do
  [[ -n "$_k" && -f "$_k/scripts/ps4/orbis-env.sh" ]] && { ORBIS_KIT_DIR="$_k"; break; }
done
[[ -n "${ORBIS_KIT_DIR:-}" ]] || {
  echo "!! orbis-porting-kit not found - clone it next to this repository, or set ORBIS_KIT_DIR" >&2
  exit 1
}
export ORBIS_KIT_DIR

while [[ $# -gt 0 ]]; do
  case "$1" in
    --work) WORK="$2"; shift 2 ;;
    --orbis-compat) ORBIS_COMPAT_DIR="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --data) DATA_DIR="$(cd "$2" && pwd)"; shift 2 ;;
    --portlibs) PORTLIBS="$2"; shift 2 ;;
    --no-pkg) BUILD_PKG=OFF; shift ;;
    --with-remaster) REMASTER=ON; shift ;;
    --remaster-bin) REMASTER=ON; REMASTER_BIN="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift 2 ;;
    --mesa-bundle) MESA_BUNDLE_SRC="$(cd "$2" && pwd)"; MESA_BUNDLE_BUILD="${MESA_BUNDLE_SRC}/build-orbis"; shift 2 ;;
    --clean) CLEAN=1; shift ;;
    -h|--help) sed -n '2,39p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

export ORBIS_COMPAT_DIR
. "${ORBIS_KIT_DIR}/scripts/ps4/orbis-env.sh"

if [[ -n "${MESA_BUNDLE_SRC}" ]]; then
  [[ -f "${MESA_BUNDLE_SRC}/include/EGL/egl.h" ]] || orbis_die "Mesa bundle ${MESA_BUNDLE_SRC} has no include/EGL/egl.h"
  [[ -f "${MESA_BUNDLE_BUILD}/src/amd/vulkan/libvulkan_radeon.a" ]] || orbis_die "Mesa bundle has no ${MESA_BUNDLE_BUILD}/src/amd/vulkan/libvulkan_radeon.a"
  export ORBIS_MESA_DIR="${MESA_BUNDLE_SRC}"
  export ORBIS_MESA_BUILD="${MESA_BUNDLE_BUILD}"
  export ORBIS_RADV_ARCHIVE="${MESA_BUNDLE_BUILD}/src/amd/vulkan/libvulkan_radeon.a"
  [[ -f "${MESA_BUNDLE_SRC}/manifest.txt" ]] && orbis_note "Mesa bundle: $(grep -E '^(bundle|mesa-commit)=' "${MESA_BUNDLE_SRC}/manifest.txt" | tr '\n' ' ')"
fi

[[ -f "${ORBIS_COMPAT_DIR}/build/liborbis-compat.a" ]] || \
  orbis_die "no ${ORBIS_COMPAT_DIR}/build/liborbis-compat.a - build orbis-compat first (orbis-compat/build.sh)"

# ⚠ THE PORTLIBS PREFIX IS CHECKED HERE RATHER THAN LEFT TO find_package, because CMake's refusal
# names a package and this can name the two commands that produce it. The default is the one
# ps4-openorbis.cmake resolves on its own, so nothing has to be passed on a machine set up this way.
[[ -n "${PORTLIBS}" ]] || PORTLIBS="${OO_PS4_TOOLCHAIN}/portlibs"
if [[ ! -f "${PORTLIBS}/lib/cmake/SDL2/SDL2Config.cmake" || ! -f "${PORTLIBS}/lib/libEGL.a" ]]; then
  cat >&2 <<EOM
!! the portlibs prefix ${PORTLIBS} has no SDL2 and Mesa package in it.
   This game links SDL2 as a portlib since 2026-09-20 - the vendored copy under
   framework/external/sdl/ is the HOST build's. Fill the prefix once:

     cmake -S <mesa-ps4>/build-support/orbis/portlib -B build-mesa-portlib \\
           -DCMAKE_TOOLCHAIN_FILE=\$ORBIS_KIT_DIR/cmake/ps4-openorbis.cmake \\
           -DCMAKE_INSTALL_PREFIX=${PORTLIBS} && cmake --install build-mesa-portlib
     cmake -S <orbis-ports/SDL2>/orbis -B build-sdl2-portlib \\
           -DCMAKE_TOOLCHAIN_FILE=\$ORBIS_KIT_DIR/cmake/ps4-openorbis.cmake \\
           -DCMAKE_INSTALL_PREFIX=${PORTLIBS} && cmake --build build-sdl2-portlib && cmake --install build-sdl2-portlib

   Mesa first: SDL2's own configure takes its EGL headers from that package. See
   orbis-porting-kit/PORTLIBS.md. Another prefix: --portlibs <dir> or ORBIS_PORTLIBS_DIR.
EOM
  exit 1
fi
export ORBIS_PORTLIBS_DIR="${PORTLIBS}"

# PkgTool.Core links libssl.so.1.1 and refuses OpenSSL 3. make-pkg.sh probes /nix/store itself;
# say up front whether it will find one, so a missing .pkg is not a surprise at the very end.
if [[ "${BUILD_PKG}" == ON && -z "${PS4_PKGTOOL_OPENSSL_LIB:-}" ]]; then
  _ssl=""
  for cand in /nix/store/*-openssl-1.1.1*/lib/libssl.so.1.1; do
    [[ -e "$cand" ]] && { _ssl="$(dirname "$cand")"; break; }
  done
  if [[ -n "$_ssl" ]]; then
    orbis_note "PkgTool OpenSSL 1.1: ${_ssl}"
  else
    echo "!! no OpenSSL 1.1 found for PkgTool.Core (set PS4_PKGTOOL_OPENSSL_LIB) - the .pkg step will likely fail" >&2
  fi
fi

if [[ "${REMASTER}" == ON && -n "${DATA_DIR}" && -z "${REMASTER_BIN}" ]]; then
  for cand in "${DATA_DIR}/audioremaster.bin" "${HOME}/.cache/sonic3air-host/pack/sonic3air/audioremaster.bin"; do
    [[ -f "$cand" ]] && { REMASTER_BIN="$cand"; break; }
  done
  [[ -n "${REMASTER_BIN}" ]] || orbis_die "--with-remaster: no audioremaster.bin in ${DATA_DIR} or ~/.cache/sonic3air-host/pack/sonic3air/ (use --remaster-bin)"
fi

BUILD="${WORK}/build"
[[ "${CLEAN}" == 1 ]] && rm -rf "${BUILD}"
mkdir -p "${BUILD}"

orbis_announce_driver
orbis_note "orbis-compat: ${ORBIS_COMPAT_DIR}"
orbis_note "mesa:         ${ORBIS_MESA_DIR} (${ORBIS_MESA_BUILD})"
orbis_note "portlibs:     ${PORTLIBS} (sdl2 $(sed -n 's/^Version: //p' "${PORTLIBS}/lib/pkgconfig/sdl2.pc" 2>/dev/null))"
orbis_note "remastered soundtrack in pkg: ${REMASTER}${REMASTER_BIN:+ (${REMASTER_BIN})}"

GEN=()
command -v ninja >/dev/null 2>&1 && GEN=(-G Ninja)

echo "== configuring ${BUILD}"
cmake -S "${SRC}" -B "${BUILD}" "${GEN[@]}" \
      -DCMAKE_TOOLCHAIN_FILE="${ORBIS_CMAKE_TOOLCHAIN}" \
      -DORBIS_COMPAT_DIR="${ORBIS_COMPAT_DIR}" \
      -DORBIS_PORTLIBS_DIR="${PORTLIBS}" \
      -DCMAKE_BUILD_TYPE=Release \
      -DPS4_BUILD_PKG="${BUILD_PKG}" \
      -DPS4_DATA_DIR="${DATA_DIR}" \
      -DPS4_PKG_REMASTERED_AUDIO="${REMASTER}" \
      -DPS4_REMASTER_BIN="${REMASTER_BIN}" \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5

echo "== building"
TARGET=Sonic3AIR
[[ "${BUILD_PKG}" == ON ]] && grep -q 'Sonic3AIR_pkg' "${BUILD}/build.ninja" "${BUILD}/Makefile" 2>/dev/null && TARGET=Sonic3AIR_pkg
cmake --build "${BUILD}" --target "${TARGET}" -j "${JOBS}"

OUT="${BUILD}/sonic3air"
[[ -s "${OUT}/Sonic3AIR.elf" ]] || orbis_die "no ELF at ${OUT}/Sonic3AIR.elf"
[[ -s "${OUT}/eboot.bin" ]]     || orbis_die "no eboot.bin at ${OUT}/eboot.bin (create-fself exits 0 on failure)"

echo
# ⚠ NOT stat -c: that is GNU stat, and a Mac's stat refuses the option after a build that succeeded.
_bytes() { wc -c <"$1" | tr -d ' '; }
echo "ELF:   ${OUT}/Sonic3AIR.elf ($(_bytes "${OUT}/Sonic3AIR.elf") bytes)"
echo "eboot: ${OUT}/eboot.bin ($(_bytes "${OUT}/eboot.bin") bytes)"
PKG="$(ls -1 "${OUT}"/IV0000-*.pkg 2>/dev/null | head -n1 || true)"
if [[ -n "${PKG}" ]]; then
  echo "pkg:   ${PKG} ($(du -h "${PKG}" | cut -f1))"
elif [[ "${BUILD_PKG}" == ON ]]; then
  echo "!! no .pkg produced - check the pkg step output above (PkgTool.Core / OpenSSL 1.1)" >&2
  exit 1
fi
