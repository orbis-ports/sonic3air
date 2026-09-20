# Sonic 3 A.I.R. - PlayStation 4 (OpenOrbis) build.
#
#   Oxygen/sonic3air/build/_ps4/build.sh        <- use this; it passes the toolchain and the paths
#
# Derived from ../_cmake/CMakeLists.txt. What differs, and why:
#
#   * SDL2 is a PORTLIB, not a source tree. find_package(SDL2 CONFIG) resolves it out of
#     ORBIS_PORTLIBS_DIR, which ps4-openorbis.cmake finds on its own; orbis-ports/SDL2 (branch
#     orbis-2.32) builds it, owns the three orbis drivers, and its exported target brings Mesa's
#     EGL/GLES/gallium archive group with it. See orbis-porting-kit/PORTLIBS.md for the two
#     `cmake --install` lines that fill the prefix. framework/external/sdl/ is the HOST build's SDL.
#   * No ImGui, Discord, curl, OxygenApp or server. No find_package(OpenGL/CURL/Threads), no stdc++fs:
#     std::filesystem is in the SDK's libc++.a, pthreads are in its libc.a.
#   * GL: there is no libGL.a. Desktop GL is reached through Mesa's EGL (platform orbis) + zink + RADV,
#     statically linked, and GLEW resolves every gl* entry point with eglGetProcAddress (GLEW_EGL).
#   * The executable also carries orbis-compat's optional log channel (ps4_app.cpp - klog and a file
#     on /data) and the runtime corrections copied from RetroArch into orbis/.
#
# The toolchain file (orbis-compat/cmake/ps4-openorbis.cmake) supplies the target triple, the include
# order (libc++ -> orbis-compat -> SDK), -D__ORBIS__ -D__PS4__, the link script and liborbis-compat.a.

cmake_minimum_required(VERSION 3.16)
set(CMAKE_POLICY_DEFAULT_CMP0077 NEW)

if (NOT CMAKE_BUILD_TYPE)
	set(CMAKE_BUILD_TYPE Release)
endif()

project(Sonic3AIR_PS4 C CXX)

if (NOT PS4)
	message(FATAL_ERROR "This CMakeLists.txt builds only with orbis-compat/cmake/ps4-openorbis.cmake - use build.sh")
endif()

# The one check that cannot live in the toolchain file (it needs a working compiler).
if (COMMAND orbis_compat_verify)
	orbis_compat_verify()
endif()


# ---------------------------------------------------------------- options

# "S3AR00001" was the planned id, but make-pkg.sh (and param.sfo) require 4 LETTERS + 5 digits
set(PS4_TITLE_ID      "SAIR00001"      CACHE STRING "PS4 title id (AAAA00000: 4 letters, 5 digits)")
set(PS4_TITLE         "Sonic 3 A.I.R." CACHE STRING "PS4 title shown on the home screen")
set(PS4_CONTENT_LABEL "SONIC3AIR"      CACHE STRING "content label, <=16 chars [A-Z0-9]")
# Directory holding the packed release data (enginedata.bin, gamedata.bin, audiodata.bin, optionally
# audioremaster.bin, metadata.json, scripts.bin). Each file that exists there goes into the .pkg at
# /app0/data/<name>. Empty: the package carries no game data and it has to be provided another way.
set(PS4_DATA_DIR "" CACHE PATH "directory with enginedata.bin / gamedata.bin / audiodata.bin / scripts.bin to package")

message(STATUS "PS4_DATA_DIR           = ${PS4_DATA_DIR}")


# ---------------------------------------------------------------- portlibs: SDL2, and Mesa's headers
#
# Both packages live in ORBIS_PORTLIBS_DIR, which ps4-openorbis.cmake resolves without being told
# (the SDK's portlibs/, a bundle's, or -DORBIS_PORTLIBS_DIR). So this file names no SDL source, no
# Mesa build directory and no archive: PORTLIBS.md has the two `cmake --install` lines that fill the
# prefix, and find_package(SDL2) refuses with a diagnosis if the Mesa half of it is missing - with
# the orbis video driver compiled in, SDL_video.c's bootstrap array names ORBIS_bootstrap, so
# reaching any SDL function at all reaches Mesa's EGL.
find_package(SDL2 CONFIG REQUIRED)

# ⚠ THE SWITCH MACROS ARE THE PACKAGE'S, SPELLED SDL_ORBIS_ENABLE_*, AND THIS PORT USED TO SPELL THEM
# PS4_SDL_ORBIS_*. SDL_config_orbis.h is gated on them, so a translation unit of THIS GAME that
# includes SDL.h without them gets SDL_VIDEO_DRIVER_ORBIS, SDL_AUDIO_DRIVER_ORBIS and
# SDL_JOYSTICK_ORBIS all undefined: different declarations and different struct layouts from the ones
# libSDL2.a was compiled from, no diagnostic at compile time, and a console that starts and shows
# nothing. They arrive on every consumer of SDL2::SDL2 through INTERFACE_COMPILE_DEFINITIONS, which
# is where EngineMain.cpp reads SDL_VIDEO_DRIVER_ORBIS and SDL_AUDIO_DRIVER_ORBIS from to decide
# whether it has to ask SDL for the dummy drivers by name.
#
# Read off the imported target rather than out of a variable of ours, and printed, because a wrong
# answer here is invisible in the build log otherwise.
get_target_property(PS4_SDL_PORTLIB_DEFS SDL2::SDL2 INTERFACE_COMPILE_DEFINITIONS)
message(STATUS "SDL2 portlib ${SDL2_VERSION}: ${PS4_SDL_PORTLIB_DEFS}")
foreach(_sw AUDIO JOYSTICK VIDEO)
	if (NOT "${PS4_SDL_PORTLIB_DEFS}" MATCHES "SDL_ORBIS_ENABLE_${_sw}=1")
		# Not fatal: a portlib built with a driver off is a legal portlib, and it is what this
		# port's own default used to produce. The engine then asks SDL for its dummy driver.
		message(WARNING "the SDL2 portlib has no orbis ${_sw} driver in it, so this build has no "
		                "${_sw}: rebuild it with -DSDL_ORBIS_${_sw}=ON (PORTLIBS.md)")
	endif()
endforeach()

# Mesa's headers, for the GAME's own translation units - the archives are not named here, they reach
# the link line through SDL2::SDL2, which carries OrbisMesa::GL. librmx's _glew/glew.c is compiled
# with GLEW_EGL and includes EGL/egl.h itself, so the include path is this port's business even
# though the linking is not.
#
# ⚠ AND OrbisMesa::GL MUST NOT BE LINKED A SECOND TIME HERE. It is one --start-group with
# --whole-archive on a 36 MB ICD; a second pass over it is about a thousand duplicate-symbol errors
# that read as a broken driver (PORTLIBS.md).
find_package(OrbisMesa REQUIRED)


set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

get_filename_component(WORKSPACE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../.." ABSOLUTE)
set(PS4_DIR "${CMAKE_CURRENT_SOURCE_DIR}")

add_compile_options(-Wno-unused-function -Wno-unused-command-line-argument)
# Clang 22 against the SDK's libc++ 11 and a decade-old code base: keep the noise down so real errors
# are visible. None of these change code generation.
add_compile_options($<$<COMPILE_LANGUAGE:CXX>:-Wno-deprecated-declarations>
                    $<$<COMPILE_LANGUAGE:CXX>:-Wno-deprecated-builtins>
                    $<$<COMPILE_LANGUAGE:C>:-Wno-implicit-function-declaration>
                    $<$<COMPILE_LANGUAGE:C>:-Wno-int-conversion>)

# Mesa's include/ (GL, EGL, GLES2, KHR) goes AHEAD of the SDK's include directory, which carries
# Piglet's EGL/GLES2 headers of the same names. -I is searched before every -isystem the toolchain
# file adds, so a plain include_directories() is enough to win. The path is the portlib's, which is
# the include/ tree the installed libEGL.a was itself compiled from.
include_directories(BEFORE "${OrbisMesa_INCLUDE_DIR}")


# ---------------------------------------------------------------- zlib, ogg/vorbis, minizip

set(ZLIB_SRC_DIR "${WORKSPACE_DIR}/framework/external/zlib/zlib")
file(GLOB ZLIB_SOURCES ${ZLIB_SRC_DIR}/*.c)
add_library(zlibstatic STATIC ${ZLIB_SOURCES})
target_include_directories(zlibstatic PUBLIC "${ZLIB_SRC_DIR}")
target_compile_definitions(zlibstatic PRIVATE HAVE_UNISTD_H=1 _LARGEFILE64_SOURCE=1)

include_directories(${WORKSPACE_DIR}/framework/external/ogg-vorbis/libogg/include)
include_directories(${WORKSPACE_DIR}/framework/external/ogg-vorbis/libvorbis/include)
include_directories(${WORKSPACE_DIR}/framework/external/ogg-vorbis/libvorbis/lib)
include_directories(${ZLIB_SRC_DIR})
include_directories(${ZLIB_SRC_DIR}/contrib/minizip)
include_directories(${WORKSPACE_DIR}/librmx/source)
include_directories(${WORKSPACE_DIR}/librmx/source/rmxmedia/_glew)
include_directories(${WORKSPACE_DIR}/Oxygen/lemonscript/source)
include_directories(${WORKSPACE_DIR}/Oxygen/oxygenengine/source)
include_directories(${WORKSPACE_DIR}/Oxygen/sonic3air/source)
include_directories(${WORKSPACE_DIR}/Oxygen/sonic3air/source/external)
# orbis-compat's headers are on every TU through the toolchain flags already, ps4_app.h among them.

file(GLOB OGGVORBIS_SOURCES ${WORKSPACE_DIR}/framework/external/ogg-vorbis/libogg/src/*.c
							${WORKSPACE_DIR}/framework/external/ogg-vorbis/libvorbis/lib/*.c)
add_library(oggvorbis STATIC ${OGGVORBIS_SOURCES})

file(GLOB MINIZIP_SOURCES ${ZLIB_SRC_DIR}/contrib/minizip/ioapi.c
						  ${ZLIB_SRC_DIR}/contrib/minizip/unzip.c
						  ${ZLIB_SRC_DIR}/contrib/minizip/zip.c)
add_library(minizip STATIC ${MINIZIP_SOURCES})
# musl has no fopen64 family; minizip's ioapi.c uses the plain calls with this.
target_compile_definitions(minizip PRIVATE USE_FILE32API=1)
target_link_libraries(minizip zlibstatic)


# ---------------------------------------------------------------- rmx

file(GLOB_RECURSE RMXBASE_SOURCES ${WORKSPACE_DIR}/librmx/source/rmxbase/*.cpp)
add_library(rmxbase STATIC ${RMXBASE_SOURCES})
target_precompile_headers(rmxbase PRIVATE ${WORKSPACE_DIR}/librmx/source/rmxbase.h)
target_link_libraries(rmxbase zlibstatic)

file(GLOB_RECURSE RMXMEDIA_SOURCES ${WORKSPACE_DIR}/librmx/source/rmxmedia/*.cpp
								   ${WORKSPACE_DIR}/librmx/source/rmxmedia/_glew/*.c)
add_library(rmxmedia STATIC ${RMXMEDIA_SOURCES})
target_link_libraries(rmxmedia rmxbase SDL2::SDL2)
# GLEW over EGL: glewGetProcAddress == eglGetProcAddress (see _glew/glew.c). glew.c does not include
# rmxmedia_externals.h, so the switches have to be compile definitions and not only #defines there.
target_compile_definitions(rmxmedia PUBLIC GLEW_EGL GLEW_STATIC)
file(GLOB RMXMEDIA_GLEW_C_SOURCES ${WORKSPACE_DIR}/librmx/source/rmxmedia/_glew/*.c)
set_source_files_properties(${RMXMEDIA_GLEW_C_SOURCES} PROPERTIES COMPILE_DEFINITIONS GLEW_NO_GLU)	# rmxmedia_externals.h defines it for the C++ side

file(GLOB RMXEXT_OGGVORBIS_SOURCES ${WORKSPACE_DIR}/librmx/source/rmxext_oggvorbis/*.cpp)
add_library(rmxext_oggvorbis STATIC ${RMXEXT_OGGVORBIS_SOURCES})
target_link_libraries(rmxext_oggvorbis rmxmedia oggvorbis)


# ---------------------------------------------------------------- lemonscript, netcore, oxygen

file(GLOB_RECURSE LEMONSCRIPT_SOURCES ${WORKSPACE_DIR}/Oxygen/lemonscript/source/lemon/*.cpp)
add_library(lemonscript STATIC ${LEMONSCRIPT_SOURCES})
target_precompile_headers(lemonscript PRIVATE ${WORKSPACE_DIR}/Oxygen/lemonscript/source/lemon/pch.h)
target_link_libraries(lemonscript rmxbase)

file(GLOB_RECURSE OXYGEN_NETCORE_SOURCES ${WORKSPACE_DIR}/Oxygen/oxygenengine/source/oxygen_netcore/*.cpp)
add_library(oxygen_netcore STATIC ${OXYGEN_NETCORE_SOURCES})
target_precompile_headers(oxygen_netcore PRIVATE ${WORKSPACE_DIR}/Oxygen/oxygenengine/source/oxygen_netcore/pch.h)
target_link_libraries(oxygen_netcore rmxbase)

file(GLOB_RECURSE OXYGEN_SOURCES ${WORKSPACE_DIR}/Oxygen/oxygenengine/source/oxygen/*.cpp)
add_library(oxygen STATIC ${OXYGEN_SOURCES})
target_link_libraries(oxygen minizip rmxmedia rmxext_oggvorbis lemonscript oxygen_netcore)


# ---------------------------------------------------------------- orbis-compat optional: log channel

# ⚠ THE ps4-netlog TARGET IS GONE FROM orbis-compat/optional AS OF 2026-09-20, with the two files
# it built from: the log is a file on /data now and nothing here links -lSceNet for it. The UDP
# host and port were configure-time knobs of that target and had nowhere left to go - the
# equivalent is ORBIS_APP_LOG in /data/orbis-env.txt, set on the console. Without this removal the
# configure step dies on "Cannot specify compile definitions for target ps4-netlog", whatever else
# it is asked to do.
add_subdirectory("${ORBIS_COMPAT_DIR}/optional" ps4-common)


# ---------------------------------------------------------------- Sonic3AIR

file(GLOB_RECURSE SONIC3AIR_SOURCES ${WORKSPACE_DIR}/Oxygen/sonic3air/source/sonic3air/*.cpp)
# ⚠ FIVE FILES LEFT THIS LIST ON 2026-09-18 and are now in orbis-compat, which every executable
# links with --whole-archive: orbis_cxa_guard.c, orbis_thread_atexit.c, orbis_abort_report.c,
# orbis_wchar32.c and orbis_cv_fix.cpp. Keeping them here as well would be a duplicate definition,
# not a belt-and-braces. Nothing about a 16-bit wchar_t or libc++abi's guards was this game's.
#
# The two that stay are the two that cannot move: orbis_preinit.c has to be the FIRST object of the
# game on the link line, which an archive cannot arrange, and orbis_crash_handlers.cpp is four lines
# of glue over orbis::installCrashHandlers(), which lives in the overlay already.
set(PS4_ORBIS_SOURCES
	${PS4_DIR}/orbis/orbis_preinit.c		# FIRST: its constructor is the first of the game's (.init_array is in link order)
	${PS4_DIR}/orbis/orbis_crash_handlers.cpp)

# ⚠ THE libc16 MACHINERY LEFT WITH orbis_wchar32.c. It extracted regcomp/regexec/vfscanf from the
# SDK's libc.a and renamed their mbtowc/mbrtowc calls, because those members keep a 16-bit wchar_t
# on their stack and the 32-bit replacements would write four bytes into it. orbis-compat builds
# exactly those objects now (build/libc16/) and the toolchain file puts them on every executable's
# link line, so this game does not arrange it any more - and neither does the next port.

# ⚠ NOT find_file(), AND THE REASON IS THE TOOLCHAIN FILE. ps4-openorbis.cmake sets
# CMAKE_FIND_ROOT_PATH to the SDK with CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY, and find_file obeys
# the INCLUDE mode - so it searched inside the sysroot only and could not see a script that lives
# beside the build. It failed on a runner while passing locally, because the local check had no
# toolchain file in it, which is a reproduction of the wrong thing.
set(ORBIS_CHECK_WCHAR "")
foreach(_cand "$ENV{ORBIS_KIT_DIR}/scripts/ps4" "${ORBIS_KIT_DIR}/scripts/ps4"
              "$ENV{ORBIS_COMPAT_DIR}/scripts/ps4" "${ORBIS_COMPAT_DIR}/scripts/ps4")
	if(_cand AND EXISTS "${_cand}/check-wchar-link.sh")
		set(ORBIS_CHECK_WCHAR "${_cand}/check-wchar-link.sh")
		break()
	endif()
endforeach()
if(NOT ORBIS_CHECK_WCHAR)
	message(FATAL_ERROR
		"check-wchar-link.sh not found. Looked in ORBIS_KIT_DIR='$ENV{ORBIS_KIT_DIR}' and "
		"ORBIS_COMPAT_DIR='$ENV{ORBIS_COMPAT_DIR}', under scripts/ps4/.")
endif()
message(STATUS "PS4: wchar link guard ${ORBIS_CHECK_WCHAR}")

set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/sonic3air")
add_executable(Sonic3AIR ${PS4_ORBIS_SOURCES} ${SONIC3AIR_SOURCES})
set_target_properties(Sonic3AIR PROPERTIES SUFFIX ".elf")
target_precompile_headers(Sonic3AIR PRIVATE ${WORKSPACE_DIR}/Oxygen/sonic3air/source/sonic3air/pch.h)
# The C runtime corrections must not pick up the C++ PCH.
set_source_files_properties(${PS4_ORBIS_SOURCES} PROPERTIES SKIP_PRECOMPILE_HEADERS ON)

target_link_libraries(Sonic3AIR oxygen ps4-app)

# ⚠ THE MESA ARCHIVE GROUP IS NOT WRITTEN OUT HERE ANY MORE, AND THAT IS THE WHOLE POINT OF THE
# SWITCH. It used to be thirteen paths into ${ORBIS_MESA_BUILD} with --start-group,
# --whole-archive on the ICD and --allow-multiple-definition, copied from
# mesa-ps4's build-support/orbis/tools/gllinkprobe.sh. Every one of those reasons still holds; they
# are now OrbisMesa::GL's INTERFACE_LINK_LIBRARIES, and SDL2::SDL2 appends that target to its own
# link interface, so the group arrives here through rmxmedia without this file naming Mesa at all.
# Records which archive member was extracted for which symbol; check-wchar-link.sh reads it (POST_BUILD).
set(PS4_WHY_EXTRACT "${CMAKE_BINARY_DIR}/Sonic3AIR.why-extract.txt")
target_link_options(Sonic3AIR PRIVATE "-Wl,--why-extract=${PS4_WHY_EXTRACT}")

# The import stubs that are this game's own. -lScePad, -lSceAudioOut, -lSceUserService,
# -lSceSystemService, -lSceVideoOut and -lSceGnmDriver are NOT here: each SDL driver and Mesa's ICD
# names the stub it needs in its own package, which is where a missing one can be diagnosed near the
# code that needed it rather than at the final link of a title.
target_link_libraries(Sonic3AIR -lSceSysmodule -lSceNet)


# ---------------------------------------------------------------- eboot + pkg

# ⚠ create-fself EXITS 0 WHEN IT FAILS. So the previous eboot.bin is deleted first and its existence
# checked afterwards; otherwise the build would report success and the pkg step would package a stale
# eboot (or fail later with a less useful message). POST_BUILD commands run in the order added.
set(PS4_EBOOT "${CMAKE_BINARY_DIR}/sonic3air/eboot.bin")		# == $<TARGET_FILE_DIR:Sonic3AIR>/eboot.bin
add_custom_command(TARGET Sonic3AIR POST_BUILD
	COMMAND ${CMAKE_COMMAND} -E rm -f "$<TARGET_FILE_DIR:Sonic3AIR>/eboot.bin"
	VERBATIM)
# Before the eboot exists: a 16-bit wchar_t libc member in the ELF must not become a package.
add_custom_command(TARGET Sonic3AIR POST_BUILD
	# The guard moved to the porting kit with the file it guards; ORBIS_KIT_DIR is exported by
	# setup-orbis and by orbis-env.sh, and the overlay is the fallback for a pin older than the move.
	COMMAND /bin/sh "${ORBIS_CHECK_WCHAR}" "${PS4_WHY_EXTRACT}"
	VERBATIM
	COMMENT "checking that no 16-bit wchar_t libc.a member was linked")
ps4_create_eboot(Sonic3AIR)
# BYPRODUCTS: tells the generator that the link step produces eboot.bin, so the pkg command below can
# depend on the FILE (Ninja otherwise has no rule for it).
add_custom_command(TARGET Sonic3AIR POST_BUILD
	COMMAND /bin/sh -c "test -s \"$1\" || { echo \"!! create-fself produced no eboot.bin at $1\" >&2; exit 1; }" sh "$<TARGET_FILE_DIR:Sonic3AIR>/eboot.bin"
	BYPRODUCTS "${PS4_EBOOT}" "${CMAKE_BINARY_DIR}/sonic3air/Sonic3AIR.oelf"
	VERBATIM
	COMMENT "checking eboot.bin")

# What goes into /app0 besides eboot.bin. The ROM never does (check-pkg-no-rom.sh enforces it).
#
#   PS4_DATA_DIR set        packed release data from a host `sonic3air_linux -pack` (+ scripts.bin)
#   PS4_DATA_DIR empty and  the UNPACKED data straight from this repository: Oxygen/sonic3air/data,
#   PS4_PKG_UNPACKED_DATA   Oxygen/oxygenengine/data (merged into /app0/data, like the dev setup mounts
#   (default ON)            it) and the script sources Oxygen/sonic3air/scripts -> /app0/scripts. The
#                           engine accepts missing packages when data/images/icon.png exists unpacked,
#                           and compiles the scripts from source when data/scripts.bin is missing.
#                           No host build needed - this is what makes [KONSOLA T1] testable today.
#
# The remastered soundtrack (~126 MB) is NOT packaged by default, in either mode. The engine also finds
# audioremaster.bin at /data/sonic3air/audioremaster.bin (user upload via FTP, see EngineMain.cpp).
#   PS4_PKG_REMASTERED_AUDIO=ON  packed mode: PS4_REMASTER_BIN (default ${PS4_DATA_DIR}/audioremaster.bin)
#                                -> /app0/data/audioremaster.bin; unpacked mode: data/audio/remastered.
option(PS4_PKG_UNPACKED_DATA     "pkg: ship the repository's unpacked data + script sources when PS4_DATA_DIR is empty" ON)
option(PS4_PKG_REMASTERED_AUDIO  "pkg: also ship the remastered soundtrack (audioremaster.bin / data/audio/remastered, ~126 MB)" OFF)
set(PS4_REMASTER_BIN "" CACHE FILEPATH "audioremaster.bin to package with PS4_PKG_REMASTERED_AUDIO (empty: PS4_DATA_DIR/audioremaster.bin)")

set(PS4_PKG_MANIFEST_LINES "${WORKSPACE_DIR}/Oxygen/sonic3air/_master_image_template/config.json:config.json")
if (PS4_DATA_DIR)
	foreach(_f enginedata.bin gamedata.bin audiodata.bin metadata.json scripts.bin)
		if (EXISTS "${PS4_DATA_DIR}/${_f}")
			list(APPEND PS4_PKG_MANIFEST_LINES "${PS4_DATA_DIR}/${_f}:data/${_f}")
			message(STATUS "pkg: data/${_f}")
		else()
			message(STATUS "pkg: data/${_f} NOT FOUND in ${PS4_DATA_DIR}")
		endif()
	endforeach()
	if (PS4_PKG_REMASTERED_AUDIO)
		set(_remaster "${PS4_REMASTER_BIN}")
		if (NOT _remaster)
			set(_remaster "${PS4_DATA_DIR}/audioremaster.bin")
		endif()
		if (NOT EXISTS "${_remaster}")
			message(FATAL_ERROR "PS4_PKG_REMASTERED_AUDIO=ON, but there is no ${_remaster} (set PS4_REMASTER_BIN)")
		endif()
		list(APPEND PS4_PKG_MANIFEST_LINES "${_remaster}:data/audioremaster.bin")
		message(STATUS "pkg: data/audioremaster.bin <- ${_remaster}")
	else()
		message(STATUS "pkg: data/audioremaster.bin not packaged (upload it to /data/sonic3air/ or use PS4_PKG_REMASTERED_AUDIO)")
	endif()
elseif (PS4_PKG_UNPACKED_DATA)
	set(_count 0)
	foreach(_pair "Oxygen/oxygenengine/data:data" "Oxygen/sonic3air/data:data" "Oxygen/sonic3air/scripts:scripts")
		string(REPLACE ":" ";" _pair "${_pair}")
		list(GET _pair 0 _srcrel)
		list(GET _pair 1 _targ)
		file(GLOB_RECURSE _files CONFIGURE_DEPENDS RELATIVE "${WORKSPACE_DIR}/${_srcrel}" "${WORKSPACE_DIR}/${_srcrel}/*")
		foreach(_f IN LISTS _files)
			if (NOT PS4_PKG_REMASTERED_AUDIO AND _f MATCHES "^audio/remastered/")
				continue()
			endif()
			if (_f MATCHES "(^|/)(\\.|_reference/)")		# dot files, script reference dumps
				continue()
			endif()
			list(APPEND PS4_PKG_MANIFEST_LINES "${WORKSPACE_DIR}/${_srcrel}/${_f}:${_targ}/${_f}")
			math(EXPR _count "${_count} + 1")
		endforeach()
	endforeach()
	message(STATUS "pkg: ${_count} unpacked data/script files from the repository (remastered audio: ${PS4_PKG_REMASTERED_AUDIO})")
endif()

# Every packaged source file is a dependency of the pkg step: touching one rebuilds only the pkg.
set(PS4_PKG_EXTRA_SOURCES)
foreach(_line IN LISTS PS4_PKG_MANIFEST_LINES)
	string(REGEX REPLACE ":[^:]*$" "" _src "${_line}")
	list(APPEND PS4_PKG_EXTRA_SOURCES "${_src}")
endforeach()

# Compare-and-write: the manifest's timestamp only moves when its contents change, so a re-configure
# alone does not rebuild the pkg, but a different --data / remaster choice does.
string(REPLACE ";" "\n" _manifest "${PS4_PKG_MANIFEST_LINES}")
set(PS4_PKG_MANIFEST "${CMAKE_BINARY_DIR}/pkg-assets/extra-files.txt")
file(WRITE "${PS4_PKG_MANIFEST}.tmp" "${_manifest}\n")
file(COPY_FILE "${PS4_PKG_MANIFEST}.tmp" "${PS4_PKG_MANIFEST}" ONLY_IF_DIFFERENT)
file(REMOVE "${PS4_PKG_MANIFEST}.tmp")

# The same steps ps4_create_pkg() (orbis-compat cmake/ps4-package.cmake) adds, but as a real custom
# command + target (Sonic3AIR_pkg) instead of a POST_BUILD step of the executable: the pkg is rebuilt
# when eboot.bin, the manifest, any packaged file or the icon changes - and only then. It goes through
# make-pkg-manifest.sh so the file list does not have to fit into one shell argument.
if (PS4_BUILD_PKG)
	find_program(PS4_PKGTOOL NAMES PkgTool.Core PATHS "${OO_PS4_BINDIR}" NO_DEFAULT_PATH)
	if (NOT PS4_PKGTOOL)
		message(WARNING "PkgTool.Core not found in ${OO_PS4_BINDIR}; no .pkg, the ELF and eboot.bin still build.")
	else()
		# icon0.png: the game's own 512x512 app icon, flattened onto white because the console wants it opaque.
		# Falls back to the generated placeholder when ImageMagick is missing or the conversion fails.
		set(PS4_ICON_SOURCE "${CMAKE_CURRENT_LIST_DIR}/../../___internal/icon/app-no-border.png" CACHE FILEPATH "Source image for sce_sys/icon0.png")
		set(_icon "${CMAKE_BINARY_DIR}/pkg-assets/icon0.png")
		# ⚠ gen-icon0.py --source, NOT ImageMagick. This looked for `magick`/`convert` and quietly
		# took the placeholder when it found neither - which is exactly what happened on an Apple
		# Silicon Mac on 2026-09-20: the .pkg installed on the console had lost the game's icon and
		# no step failed. The kit's gen-icon0.py decodes the PNG, composites it onto white and
		# writes PNG24 with stdlib zlib alone, so the same bytes come out of a Mac and a runner.
		# Measured on this icon: 0.2 s, and at most 3/255 per channel away from what ImageMagick's
		# `-background white -alpha remove` produced, which is JPEG rounding in the comparison
		# rather than a difference in the result.
		set(_icon_depends)
		if (EXISTS "${PS4_ICON_SOURCE}")
			set(_icon_depends "${PS4_ICON_SOURCE}")
		else()
			message(WARNING "icon0.png: no ${PS4_ICON_SOURCE}, using the generated placeholder")
		endif()
		add_custom_command(
			OUTPUT "${_icon}"
			COMMAND python3 "${PS4_PACKAGE_SCRIPT_DIR}/gen-icon0.py"
			        --out "${_icon}" --title-id "${PS4_TITLE_ID}"
			        $<$<BOOL:${_icon_depends}>:--source> $<$<BOOL:${_icon_depends}>:${PS4_ICON_SOURCE}>
			DEPENDS ${_icon_depends}
			VERBATIM
			COMMENT "pkg: sce_sys/icon0.png")

		# Output name exactly as make-pkg.sh derives it: IV0000-<TITLE_ID>_00-<label: A-Z0-9, 0-padded to 16>
		string(TOUPPER "${PS4_CONTENT_LABEL}" _label)
		string(REGEX REPLACE "[^A-Z0-9]" "" _label "${_label}")
		string(SUBSTRING "${_label}0000000000000000" 0 16 _label)
		set(PS4_PKG_FILE "${CMAKE_BINARY_DIR}/sonic3air/IV0000-${PS4_TITLE_ID}_00-${_label}.pkg")

		add_custom_command(
			OUTPUT "${PS4_PKG_FILE}"
			BYPRODUCTS "${CMAKE_BINARY_DIR}/sonic3air/${PS4_TITLE_ID}.pkg"
			COMMAND ${CMAKE_COMMAND} -E rm -f "${PS4_PKG_FILE}"
			COMMAND "${PS4_DIR}/make-pkg-manifest.sh" "${PS4_PACKAGE_SCRIPT_DIR}/make-pkg.sh" "${PS4_PKG_MANIFEST}"
			        --eboot "${PS4_EBOOT}"
			        --out-dir "${CMAKE_BINARY_DIR}/sonic3air"
			        --title-id "${PS4_TITLE_ID}"
			        --title "${PS4_TITLE}"
			        --version "01.00"
			        --content-label "${PS4_CONTENT_LABEL}"
			        --sdk "${OO_PS4_TOOLCHAIN}"
			        --icon "${_icon}"
			COMMAND /bin/sh -c "test -s \"$1\" || { echo \"!! make-pkg.sh produced no $1\" >&2; exit 1; }" sh "${PS4_PKG_FILE}"
			DEPENDS "${PS4_EBOOT}" Sonic3AIR "${PS4_PKG_MANIFEST}" "${_icon}" ${PS4_PKG_EXTRA_SOURCES}
			        "${PS4_DIR}/make-pkg-manifest.sh" "${PS4_DIR}/check-pkg-no-rom.sh" "${PS4_PACKAGE_SCRIPT_DIR}/make-pkg.sh"
			VERBATIM
			COMMENT "pkg: Sonic3AIR -> IV0000-${PS4_TITLE_ID}_00-${_label}.pkg")
		add_custom_target(Sonic3AIR_pkg ALL DEPENDS "${PS4_PKG_FILE}")
	endif()
endif()
