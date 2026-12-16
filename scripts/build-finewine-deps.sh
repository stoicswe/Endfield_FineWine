#!/usr/bin/env bash
# build-finewine-deps.sh — the third-party libraries FineWine's runtime bundles, built for the
# runtime's oldest macOS.
#
# Wine opens FreeType (fonts) and GnuTLS (TLS, for anything that talks HTTPS through Windows'
# own APIs) at run time, and the runtime carries its own copies. Homebrew's copies are built for
# the macOS they are installed on, and macOS refuses to load a library built for a newer
# version than its own, so they cannot be shipped. These are built from the sources in
# CrossOver's source archive, except Nettle, which comes from GNU's release archive (CrossOver's
# copy lacks its Makefile.in). Both are pinned by version and checksum in finewine-sources.lock:
#
#   GMP · Nettle (with hogweed) · GnuTLS, without p11-kit, IDN or its tools · FreeType
#   SDL2 (controllers only) · GLib · GStreamer (playback through macOS's own decoders)
#   FFmpeg (only the decoders macOS lacks) with GStreamer's libav plugin, and ASF from -ugly
#   libogg, libvorbis and libtheora (Ogg, Vorbis and Theora, through GStreamer's own plugins)
#
# into build/finewine-deps, arm64, for macOS $MACOS_MIN, with install names under @rpath so
# that build-finewine-runtime.sh packages them in place of Homebrew's. SDL2 (controllers only)
# is downloaded from libsdl.org, FFmpeg from ffmpeg.org and the Xiph.org libraries from
# downloads.xiph.org, and built the same way.
#
# Usage:  scripts/build-finewine-deps.sh            build what is missing
#         scripts/build-finewine-deps.sh clean      start again
# Needs:  Xcode's command line tools, cmake, ninja and meson. About 25 minutes.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load   # CROSSOVER_SOURCES_*, NETTLE_*, SDL2_*, FFMPEG_*, LIBOGG_*, LIBVORBIS_*, LIBTHEORA_*
BUILD_DIR="${BUILD_DIR:-$REPO/build}"
MACOS_MIN="26.0"
export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN"
PREFIX="$BUILD_DIR/finewine-deps"
SRC="$BUILD_DIR/finewine-deps-src"
ARCHIVE="$BUILD_DIR/crossover-sources-$CROSSOVER_SOURCES_VERSION.tar.gz"
URL="https://media.codeweavers.com/pub/crossover/source/crossover-sources-$CROSSOVER_SOURCES_VERSION.tar.gz"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
export CC="/usr/bin/clang -arch arm64" CXX="/usr/bin/clang++ -arch arm64"
export CFLAGS="-O2" LDFLAGS="-L$PREFIX/lib -Wl,-headerpad_max_install_names" CPPFLAGS="-I$PREFIX/include"
# Only what is built here; Homebrew's own .pc files must not be picked up instead.
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig" PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
NETTLE_ARCHIVE="$BUILD_DIR/nettle-download/nettle-$NETTLE_VERSION.tar.gz"
NETTLE_URL="https://ftp.gnu.org/gnu/nettle/nettle-$NETTLE_VERSION.tar.gz"
LOG="$BUILD_DIR/finewine-deps.log"

log(){ printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die(){ echo "ERROR: $*" >&2; exit 1; }

[ "${1:-}" = "clean" ] && { rm -rf "$PREFIX" "$SRC"; echo "removed $PREFIX and $SRC"; exit 0; }
# FFmpeg's configure refuses a source folder with a space in its path, and says so only in
# words about its own options; stop here with a plain reason instead.
case "$BUILD_DIR" in *[[:space:]]*) die "the build folder's path has a space in it ($BUILD_DIR); FFmpeg cannot be built there" ;; esac
mkdir -p "$BUILD_DIR"; : > "$LOG"

# The libraries' text files (pkg-config .pc files, libtool .la files, scripts) name the folder
# they were built into. A built folder that has moved since (a moved checkout, or CI's cache
# restored after the repository was renamed, which moves the runner's workspace) would send a
# later build, such as gst-libav after FFmpeg is rebuilt, to headers that are no longer there.
# So the old path is replaced by the current one in every text file that has it.
if [ -d "$PREFIX/lib/pkgconfig" ]; then
  old_prefix="$(cat "$PREFIX/.prefix" 2>/dev/null || true)"
  if [ -z "$old_prefix" ]; then
    for pc in "$PREFIX"/lib/pkgconfig/*.pc; do
      [ -f "$pc" ] && old_prefix="$(sed -n 's/^prefix=//p' "$pc")"; break
    done
  fi
  if [ -n "$old_prefix" ] && [ "$old_prefix" != "$PREFIX" ]; then
    log "Moving the built libraries from $old_prefix to $PREFIX"
    { grep -rlIF -- "$old_prefix" "$PREFIX" || true; } | while IFS= read -r f; do
      OLD="$old_prefix" NEW="$PREFIX" perl -pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/g' "$f"
    done
    # The libraries name themselves and each other by full path too (see "Install names" below),
    # and the tools in bin, which later builds may run, load them by those paths.
    for f in "$PREFIX"/lib/*.dylib "$PREFIX"/lib/gstreamer-1.0/*.dylib "$PREFIX"/bin/*; do
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      file -b "$f" | grep -q Mach-O || continue
      id="$(otool -D "$f" | sed -n 2p)"
      case "$id" in "$old_prefix"/*) install_name_tool -id "$PREFIX${id#"$old_prefix"}" "$f" 2>/dev/null ;; esac
      { otool -L "$f" | awk 'NR>1{print $1}' | grep -F -- "$old_prefix/" || true; } | while IFS= read -r dep; do
        install_name_tool -change "$dep" "$PREFIX${dep#"$old_prefix"}" "$f" 2>/dev/null
      done
      codesign --force --sign - "$f" 2>/dev/null
    done
  fi
  printf '%s' "$PREFIX" > "$PREFIX/.prefix"
fi

if [ ! -f "$ARCHIVE" ]; then
  log "Downloading CrossOver's source archive $CROSSOVER_SOURCES_VERSION"
  curl -fsSL -o "$ARCHIVE.part" "$URL" || die "download failed: $URL"
  mv "$ARCHIVE.part" "$ARCHIVE"
fi
got="$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)"
[ "$got" = "$CROSSOVER_SOURCES_SHA256" ] || lock_fail "$ARCHIVE has checksum $got, but finewine-sources.lock pins $CROSSOVER_SOURCES_SHA256"

if [ ! -f "$NETTLE_ARCHIVE" ]; then
  log "Downloading Nettle $NETTLE_VERSION"
  mkdir -p "$(dirname "$NETTLE_ARCHIVE")"
  curl -fsSL -o "$NETTLE_ARCHIVE.part" "$NETTLE_URL" || die "download failed: $NETTLE_URL"
  mv "$NETTLE_ARCHIVE.part" "$NETTLE_ARCHIVE"
fi
got="$(shasum -a 256 "$NETTLE_ARCHIVE" | cut -d' ' -f1)"
[ "$got" = "$NETTLE_SHA256" ] || lock_fail "$NETTLE_ARCHIVE has checksum $got, but finewine-sources.lock pins $NETTLE_SHA256"

if [ ! -d "$SRC/sources/gnutls" ] || [ ! -d "$SRC/sources/freetype" ] || [ ! -d "$SRC/nettle-$NETTLE_VERSION" ]; then
  log "Unpacking GnuTLS, Nettle, GMP and FreeType"
  rm -rf "$SRC"; mkdir -p "$SRC"
  tar xzf "$ARCHIVE" -C "$SRC" sources/gnutls/gmp sources/gnutls/gnutls sources/freetype
  tar xzf "$NETTLE_ARCHIVE" -C "$SRC"
fi

# On a failure the end of the log is shown too: on CI the log file is gone with the runner.
run(){ local what="$1"; shift; echo "  $what"; "$@" >>"$LOG" 2>&1 || { tail -n 60 "$LOG" >&2; die "$what failed, see $LOG"; }; }

build_autotools(){   # <name> <source folder> <configure arguments...>
  local name="$1" dir="$2"; shift 2
  [ -f "$PREFIX/.built-$name" ] && { echo "$name: already built"; return; }
  log "$name"
  local obj="$SRC/build-$name"; rm -rf "$obj"; mkdir -p "$obj"
  ( cd "$obj" && run "configure" "$dir/configure" --prefix="$PREFIX" --enable-shared --disable-static "$@" \
      && run "build" make -j"$JOBS" && run "install" make install )
  touch "$PREFIX/.built-$name"
}

build_autotools gmp "$SRC/sources/gnutls/gmp" --host=aarch64-apple-darwin --build=aarch64-apple-darwin

build_autotools nettle "$SRC/nettle-$NETTLE_VERSION" --disable-documentation --disable-openssl \
  --with-include-path="$PREFIX/include" --with-lib-path="$PREFIX/lib"

# --disable-gost: GnuTLS 3.8.3 carries its own copy of Nettle's GOST code, which clashes with
# Nettle 3.10's ("redefinition of 'streebog512_ctx'"); Windows has no GOST ciphers to ask for.
# Nettle's flags given outright: GnuTLS's configure otherwise leaves libnettle off the link.
# One word each: configure tests them unquoted (`test x$NETTLE_LIBS != x`), and a value with a
# space quietly turns its Nettle backend off. The folder comes from LDFLAGS and CPPFLAGS.
export NETTLE_CFLAGS="-DFINEWINE_DEPS" NETTLE_LIBS="-lnettle"
export HOGWEED_CFLAGS="-DFINEWINE_DEPS" HOGWEED_LIBS="-lhogweed"
export GMP_CFLAGS="-DFINEWINE_DEPS" GMP_LIBS="-lgmp"
build_autotools gnutls "$SRC/sources/gnutls/gnutls" \
  --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-idn --disable-gost \
  --without-brotli --without-zstd --without-tpm --without-tpm2 --without-zlib \
  --disable-doc --disable-manpages --disable-tools --disable-tests --disable-cxx --disable-nls \
  --disable-guile --disable-full-test-suite --disable-libdane --disable-openssl-compatibility

if [ ! -f "$PREFIX/.built-freetype" ]; then
  log "freetype"
  run "configure" cmake -S "$SRC/sources/freetype" -B "$SRC/build-freetype" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" \
    -DFT_DISABLE_PNG=ON -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON -DFT_DISABLE_BZIP2=ON -DFT_DISABLE_ZLIB=ON
  run "build" cmake --build "$SRC/build-freetype"
  run "install" cmake --install "$SRC/build-freetype"
  touch "$PREFIX/.built-freetype"
fi

# SDL2, for game controllers. Wine's winebus reads controllers through it when it is there and
# presents each one to Windows programs in one standard layout, so that a PlayStation or a
# Switch controller works where a program only knows the Xbox one (as on Proton). Only the
# controller parts are built: no video, audio or rendering, which Wine has its own of.
SDL2_ARCHIVE="$BUILD_DIR/sdl2-download/SDL2-$SDL2_VERSION.tar.gz"
SDL2_URL="https://www.libsdl.org/release/SDL2-$SDL2_VERSION.tar.gz"
if [ ! -f "$PREFIX/.built-sdl2" ]; then
  log "SDL2 $SDL2_VERSION"
  if [ ! -f "$SDL2_ARCHIVE" ]; then
    mkdir -p "$(dirname "$SDL2_ARCHIVE")"
    curl -fsSL -o "$SDL2_ARCHIVE.part" "$SDL2_URL" || die "download failed: $SDL2_URL"
    mv "$SDL2_ARCHIVE.part" "$SDL2_ARCHIVE"
  fi
  got="$(shasum -a 256 "$SDL2_ARCHIVE" | cut -d' ' -f1)"
  [ "$got" = "$SDL2_SHA256" ] || lock_fail "$SDL2_ARCHIVE has checksum $got, but finewine-sources.lock pins $SDL2_SHA256"
  rm -rf "$SRC/SDL2-$SDL2_VERSION" "$SRC/build-sdl2"
  tar xzf "$SDL2_ARCHIVE" -C "$SRC"
  run "configure" cmake -S "$SRC/SDL2-$SDL2_VERSION" -B "$SRC/build-sdl2" -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" \
      -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_INSTALL_NAME_DIR=@rpath \
      -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST=OFF -DSDL_VIDEO=OFF -DSDL_RENDER=OFF -DSDL_AUDIO=OFF \
      -DSDL_CAMERA=OFF -DSDL_POWER=OFF -DSDL_FILESYSTEM=OFF -DSDL_LOCALE=OFF -DSDL_MISC=OFF \
      -DSDL_JOYSTICK=ON -DSDL_HAPTIC=ON -DSDL_HIDAPI=ON -DSDL_SENSOR=ON
  run "build" cmake --build "$SRC/build-sdl2"
  run "install" cmake --install "$SRC/build-sdl2"
  touch "$PREFIX/.built-sdl2"
fi

# GLib and GStreamer, for video and audio in games (Wine's winegstreamer), from CrossOver's
# source archive. What a Mac can decode is decoded by macOS itself through the applemedia
# plugin (VideoToolbox, AudioToolbox): H.264, HEVC, AAC, MP3 and the like. FFmpeg (below)
# decodes only what macOS cannot: Windows Media, VP8/VP9, Opus and the old MPEG-4 Part 2
# codecs. Only the plugins that playback needs are built.
#
# Three small things are not in the archive and are fetched by meson as GLib's own build files
# name them, each pinned there by checksum or commit: PCRE2 10.42 (github.com/PhilipHazel),
# proxy-libintl 0.4 (github.com/frida) and gvdb (gitlab.gnome.org/GNOME).
#
# GLib 2.78's code generator imports a Python module newer Pythons no longer have; a stand-in
# for the one class it uses is in scripts/lib/glib-pyshim.
MESON="$(command -v meson || true)"
GST="$SRC/sources/gstreamer/subprojects"
build_meson(){   # <name> <source folder> <meson options...>
  local name="$1" dir="$2"; shift 2
  [ -f "$PREFIX/.built-$name" ] && { echo "$name: already built"; return; }
  log "$name"
  rm -rf "$SRC/build-$name"
  run "configure" "$MESON" setup "$SRC/build-$name" "$dir" --prefix="$PREFIX" --libdir=lib --buildtype=release \
      -Ddefault_library=shared "$@"
  run "build" "$MESON" compile -C "$SRC/build-$name"
  run "install" "$MESON" install -C "$SRC/build-$name"
  touch "$PREFIX/.built-$name"
}

# FFmpeg, for the formats macOS has no decoder for, used through GStreamer's libav plugin
# (gst-libav, below). LGPL 2.1 or later: no --enable-gpl, no --enable-nonfree, nothing found by
# itself (--disable-autodetect), no programs, no network. Shared libraries, so that the runtime
# carries the LGPL parts as separate, replaceable files.
#   Decoders: what games' videos use. WMV 1/2/3 and VC-1 with WMA 1/2, Pro, Lossless and Voice
#   (Windows Media, in ASF files); VP8 and VP9 with Opus (WebM); MPEG-4 Part 2 and Microsoft's
#   MPEG-4 v1-v3 (DivX, Xvid and older AVI cutscenes) with H.263, which they are built on;
#   MPEG-1 and MPEG-2 video (one decoder; macOS's is tried first for MPEG-2); Indeo 2-5,
#   Cinepak, Microsoft Video 1 and Microsoft RLE (late-1990s and early-2000s AVI cutscenes:
#   Wine's winegstreamer is asked for Indeo, and Media Foundation's and DirectShow's GStreamer
#   paths have no other decoder for any of them); and the ADPCM, GSM and PCM variants these
#   files carry. No H.264, HEVC, AAC or MP3: macOS decodes those, and an
#   FFmpeg decoder for them would compete with it. No Vorbis or Theora either: gst-libav leaves
#   FFmpeg's out on purpose. GStreamer's own plugins decode them, on libvorbis and libtheora
#   (built below from Xiph.org's releases, as CrossOver's archive does not have them).
#   Demuxers: GStreamer splits these files itself (asfdemux, matroskademux, avidemux, qtdemux)
#   and gst-libav does not offer FFmpeg's demuxers for them. They are here for Wine's winedmo,
#   the FFmpeg-based media source that HKCU\Software\Wine\MediaFoundation
#   DisableGstByteStreamHandler=1 selects, so that it can open what it is asked for.
#   libavfilter only because gst-libav requires it (its deinterlacer), with no filters in it.
#   libswresample because FFmpeg's Opus decoder resamples with it. No libswscale: GStreamer
#   converts video itself.
# The version and configure line are written into the marker, so a change to either builds
# FFmpeg again, and gst-libav with it.
FFMPEG_ARCHIVE="$BUILD_DIR/ffmpeg-$FFMPEG_VERSION-download/ffmpeg-$FFMPEG_VERSION.tar.xz"
FFMPEG_URL="https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
FFMPEG_DECODERS="wmv1,wmv2,wmv3,vc1,wmav1,wmav2,wmapro,wmalossless,wmavoice,vp8,vp9,opus"
FFMPEG_DECODERS="$FFMPEG_DECODERS,mpeg4,msmpeg4v1,msmpeg4v2,msmpeg4v3,h263,mpeg2video"
FFMPEG_DECODERS="$FFMPEG_DECODERS,indeo2,indeo3,indeo4,indeo5,cinepak,msvideo1,msrle"
FFMPEG_DECODERS="$FFMPEG_DECODERS,adpcm_ms,adpcm_ima_wav,adpcm_ima_qt,gsm_ms,pcm_alaw,pcm_mulaw,pcm_u8,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s32le,pcm_f32le"
FFMPEG_PARSERS="vc1,vp8,vp9,mpeg4video,mpegvideo,h263,opus"
FFMPEG_DEMUXERS="asf,matroska,avi,mov,wav,mpegps,mp3"
FFMPEG_BSFS="vp9_superframe_split,h264_mp4toannexb"
FFMPEG_CONFIGURE=(--prefix="$PREFIX" --enable-shared --disable-static --arch=aarch64 --target-os=darwin
  --cc=/usr/bin/clang --extra-cflags="-arch arm64 -mmacosx-version-min=$MACOS_MIN"
  --extra-ldflags="-arch arm64 -mmacosx-version-min=$MACOS_MIN -Wl,-headerpad_max_install_names"
  --disable-everything --disable-programs --disable-doc --disable-network --disable-autodetect --disable-debug
  --disable-avdevice --disable-swscale
  --enable-decoder="$FFMPEG_DECODERS" --enable-parser="$FFMPEG_PARSERS" --enable-demuxer="$FFMPEG_DEMUXERS"
  --enable-bsf="$FFMPEG_BSFS")
# A missing source folder builds it again too: its licence text is copied from there.
if [ "$(cat "$PREFIX/.built-ffmpeg" 2>/dev/null)" != "$FFMPEG_VERSION ${FFMPEG_CONFIGURE[*]}" ] \
   || [ ! -f "$SRC/ffmpeg-$FFMPEG_VERSION/COPYING.LGPLv2.1" ]; then
  log "FFmpeg $FFMPEG_VERSION"
  if [ ! -f "$FFMPEG_ARCHIVE" ]; then
    mkdir -p "$(dirname "$FFMPEG_ARCHIVE")"
    curl -fsSL -o "$FFMPEG_ARCHIVE.part" "$FFMPEG_URL" || die "download failed: $FFMPEG_URL"
    mv "$FFMPEG_ARCHIVE.part" "$FFMPEG_ARCHIVE"
  fi
  got="$(shasum -a 256 "$FFMPEG_ARCHIVE" | cut -d' ' -f1)"
  [ "$got" = "$FFMPEG_SHA256" ] || lock_fail "$FFMPEG_ARCHIVE has checksum $got, but finewine-sources.lock pins $FFMPEG_SHA256"
  # A build of another version or configuration takes its files out of the folder first: two
  # libavcodecs side by side would leave the wrong one for the packaging to find.
  if [ -f "$SRC/build-ffmpeg/Makefile" ]; then make -C "$SRC/build-ffmpeg" uninstall >>"$LOG" 2>&1 || true; fi
  rm -rf "$SRC/ffmpeg-$FFMPEG_VERSION" "$SRC/build-ffmpeg"
  tar xJf "$FFMPEG_ARCHIVE" -C "$SRC"
  mkdir -p "$SRC/build-ffmpeg"
  # FFmpeg takes its compiler flags from its own options; the ones set above for the other
  # libraries are left out of its way.
  ( cd "$SRC/build-ffmpeg" && unset CC CXX CFLAGS CPPFLAGS LDFLAGS \
      && run "configure" "$SRC/ffmpeg-$FFMPEG_VERSION/configure" "${FFMPEG_CONFIGURE[@]}" \
      && run "build" make -j"$JOBS" && run "install" make install ) || exit 1
  grep -q '"LGPL version 2.1 or later"' "$SRC/build-ffmpeg/config.h" || die "FFmpeg was not configured as LGPL 2.1 or later"
  printf '%s' "$FFMPEG_VERSION ${FFMPEG_CONFIGURE[*]}" > "$PREFIX/.built-ffmpeg"
  rm -f "$PREFIX/.built-gst-libav"
fi
# What the runtime has to say about the FFmpeg it carries (LGPL 2.1, section 6): its licence,
# where its source is, and how it was built. Written on every run, so that a lost licences
# folder comes back without a rebuild.
mkdir -p "$PREFIX/share/licenses/FFmpeg"
cp "$SRC/ffmpeg-$FFMPEG_VERSION/COPYING.LGPLv2.1" "$PREFIX/share/licenses/FFmpeg/COPYING.LGPLv2.1"
{
  echo "FineWine's runtime carries FFmpeg $FFMPEG_VERSION: libavcodec, libavformat, libavfilter,"
  echo "libavutil and libswresample, under the GNU Lesser General Public License 2.1 or later"
  echo "(COPYING.LGPLv2.1). It is not modified. Its source is the release archive"
  echo "  ffmpeg-$FFMPEG_VERSION.tar.xz"
  echo "  $FFMPEG_URL"
  echo "  sha256 $FFMPEG_SHA256"
  echo "configured with"
  # The build folder's path is replaced by <prefix> as plain text (a sed pattern would read the
  # path as a regular expression).
  line="  ./configure"
  for arg in "${FFMPEG_CONFIGURE[@]}"; do
    case "$arg" in *" "*) line="$line '$arg'" ;; *) line="$line $arg" ;; esac
  done
  echo "${line//"$PREFIX"/<prefix>}"
  echo "and built with make. The libraries are separate files in the runtime's lib folder, and a"
  echo "build of the same FFmpeg version can be put in their place."
} > "$PREFIX/share/licenses/FFmpeg/SOURCE.txt"

# libogg, libvorbis and libtheora, for the Ogg container and its Vorbis sound and Theora video
# (older games' .ogg music and .ogv cutscenes), decoded by GStreamer's own plugins in
# gst-plugins-base (oggdemux, vorbisdec, theoradec). CrossOver's archive does not have them, so
# they come from Xiph.org's release archives, checked against finewine-sources.lock. BSD-style
# licences. Shared libraries in lib, like the others; the packaging copies the ones the plugins
# link to. The plugins also need the encoders' libraries (libvorbisenc, libtheoraenc) to be
# there: gst-plugins-base's vorbis and theora options ask for both halves. libtheora has
# assembly only for 32-bit ARM and x86; on arm64 it is plain C.
# Each marker holds its version, so moving to another one in the lock builds it again, and
# what links to it after it (libogg: libvorbis and libtheora; all three: gst-plugins-base).
build_xiph(){   # <name> <version> <sha256> <folder under releases/> <configure arguments...>
  local name="$1" version="$2" sha="$3" rel="$4"; shift 4
  local archive="$BUILD_DIR/xiph-$rel-download/$name-$version.tar.xz"
  local url="https://downloads.xiph.org/releases/$rel/$name-$version.tar.xz"
  # Built when the marker names this version and the licence copy is there. The copy in
  # share/licenses, not the unpacked source, so a deps folder kept on its own (CI caches it
  # without the sources or the archives) counts as built and nothing is downloaded again.
  if [ "$(cat "$PREFIX/.built-$name" 2>/dev/null)" = "$version" ] && [ -f "$PREFIX/share/licenses/$name/COPYING" ]; then
    echo "$name: already built"; return
  fi
  log "$name $version"
  if [ ! -f "$archive" ]; then
    mkdir -p "$(dirname "$archive")"
    curl -fsSL -o "$archive.part" "$url" || die "download failed: $url"
    mv "$archive.part" "$archive"
  fi
  local got; got="$(shasum -a 256 "$archive" | cut -d' ' -f1)"
  [ "$got" = "$sha" ] || lock_fail "$archive has checksum $got, but finewine-sources.lock pins $sha"
  rm -rf "$SRC/$name-$version"
  tar xJf "$archive" -C "$SRC"
  # libvorbis's configure adds -force_cpusubtype_ALL on macOS, an option for PowerPC-era
  # linkers that today's ld refuses ("unknown options"). Taken out of the unpacked configure
  # only, as Homebrew does; the source files are not touched.
  [ "$name" = libvorbis ] && sed -i '' 's/ -force_cpusubtype_ALL//g' "$SRC/$name-$version/configure"
  rm -f "$PREFIX/.built-$name"
  build_autotools "$name" "$SRC/$name-$version" "$@"
  mkdir -p "$PREFIX/share/licenses/$name"
  cp "$SRC/$name-$version/COPYING" "$PREFIX/share/licenses/$name/COPYING"
  printf '%s' "$version" > "$PREFIX/.built-$name"
  case "$name" in libogg) rm -f "$PREFIX/.built-libvorbis" "$PREFIX/.built-libtheora" ;; esac
  rm -f "$PREFIX/.built-gst-plugins-base"
}
build_xiph libogg "$LIBOGG_VERSION" "$LIBOGG_SHA256" ogg
build_xiph libvorbis "$LIBVORBIS_VERSION" "$LIBVORBIS_SHA256" vorbis --disable-docs --disable-examples
build_xiph libtheora "$LIBTHEORA_VERSION" "$LIBTHEORA_SHA256" theora \
  --disable-doc --disable-spec --disable-examples --disable-telemetry

# Each part has its own marker, so only what is missing is built.
gst_missing=""
for part in glib gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-libav; do
  [ -f "$PREFIX/.built-$part" ] || gst_missing="$gst_missing $part"
done
if [ -n "$gst_missing" ]; then
  [ -n "$MESON" ] || die "meson is needed for GLib and GStreamer (brew install meson)"
  if [ ! -d "$SRC/sources/glib" ] || [ ! -d "$GST/gstreamer" ] || [ ! -d "$GST/gst-libav" ] || [ ! -d "$GST/gst-plugins-ugly" ]; then
    log "Unpacking GLib and GStreamer"
    tar xzf "$ARCHIVE" -C "$SRC" sources/glib sources/gstreamer
    # An empty folder where a subproject belongs stops meson fetching it.
    rmdir "$SRC/sources/glib/subprojects/gvdb" 2>/dev/null || true
  fi
  # GStreamer's parser needs bison 2.4 or newer; macOS's own /usr/bin/bison is 2.3. Homebrew's
  # bison (installed by build-finewine-runtime.sh deps) is keg-only, so not on PATH by itself.
  BISON_BIN=""
  if command -v brew >/dev/null 2>&1 && [ -x "$(brew --prefix bison 2>/dev/null)/bin/bison" ]; then
    BISON_BIN="$(brew --prefix bison)/bin"
  fi
  bison_version="$(PATH="${BISON_BIN:+$BISON_BIN:}$PATH" bison --version 2>/dev/null | head -n 1 | sed -E 's/.* ([0-9]+\.[0-9]+).*/\1/')"
  case "$bison_version" in
    ""|1.*|2.[0-3]|2.[0-3].*) die "GStreamer needs bison 2.4 or newer, found '${bison_version:-none}' (brew install bison)" ;;
  esac
  (
    export PYTHONPATH="$REPO/scripts/lib/glib-pyshim" PATH="$PREFIX/bin${BISON_BIN:+:$BISON_BIN}:$PATH"
    export OBJC="/usr/bin/clang -arch arm64" OBJCXX="/usr/bin/clang++ -arch arm64"
    build_meson glib "$SRC/sources/glib" -Dtests=false -Dnls=disabled -Dman=false -Dgtk_doc=false -Ddtrace=false \
        -Dsystemtap=false -Dglib_debug=disabled -Dselinux=disabled -Dxattr=false -Dlibmount=disabled -Dlibelf=disabled \
        -Dsysprof=disabled -Dbsymbolic_functions=false
    common=(--wrap-mode=nodownload -Dauto_features=disabled -Dtests=disabled -Dexamples=disabled -Dnls=disabled -Ddoc=disabled)
    build_meson gstreamer "$GST/gstreamer" "${common[@]}" -Dintrospection=disabled -Dcoretracers=disabled -Dcheck=disabled \
        -Dbenchmarks=disabled -Dtools=disabled
    build_meson gst-plugins-base "$GST/gst-plugins-base" "${common[@]}" -Dintrospection=disabled -Dorc=disabled -Dtools=disabled \
        -Dplayback=enabled -Dtypefind=enabled -Dapp=enabled -Daudioconvert=enabled -Daudioresample=enabled \
        -Dvideoconvertscale=enabled -Dvolume=enabled -Drawparse=enabled -Dpbtypes=enabled -Dsubparse=enabled \
        -Dvideorate=enabled -Daudiorate=enabled -Dgl=enabled -Dgl_api=opengl -Dgl_platform=cgl -Dgl_winsys=cocoa \
        -Dogg=enabled -Dvorbis=enabled -Dtheora=enabled
    build_meson gst-plugins-good "$GST/gst-plugins-good" "${common[@]}" -Dorc=disabled -Disomp4=enabled -Dmatroska=enabled \
        -Davi=enabled -Dwavparse=enabled -Daudioparsers=enabled -Did3demux=enabled -Dapetag=enabled -Dicydemux=enabled \
        -Ddeinterlace=enabled -Dflv=enabled -Dvideofilter=enabled
    # adpcmdec: GStreamer's own MS and IMA ADPCM decoder, the sound of many AVI cutscenes. FFmpeg's
    # IMA one cannot open what avidemux hands it (no bits per sample in the caps).
    build_meson gst-plugins-bad "$GST/gst-plugins-bad" "${common[@]}" -Dintrospection=disabled -Dorc=disabled -Dgl=enabled \
        -Dapplemedia=enabled -Dvideoparsers=enabled -Dmpegtsdemux=enabled -Dmpegdemux=enabled -Did3tag=enabled \
        -Dadpcmdec=enabled
    # ASF, the container of WMV and WMA files. Nothing else from -ugly, and none of its GPL parts.
    build_meson gst-plugins-ugly "$GST/gst-plugins-ugly" --wrap-mode=nodownload -Dauto_features=disabled \
        -Dtests=disabled -Dnls=disabled -Ddoc=disabled -Dorc=disabled -Dgpl=disabled -Dasfdemux=enabled
    # The FFmpeg decoders as GStreamer elements (avdec_*). Their ranks keep macOS first: FFmpeg
    # has no H.264, HEVC or AAC decoder here, and for MPEG-2 vtdec_hw (primary + 1) outranks
    # avdec_mpeg2video (primary). gst-libav offers no FFmpeg demuxer for a container GStreamer
    # handles itself, so asfdemux, matroskademux and the others are what split the files.
    build_meson gst-libav "$GST/gst-libav" --wrap-mode=nodownload -Dauto_features=disabled -Dtests=disabled -Ddoc=disabled
  ) || exit 1
fi

# The licences of everything the runtime carries from here, and where each source came from,
# in share/licenses (the runtime's packaging copies the folder to share/finewine/licenses).
# The LGPL (GLib, GStreamer, FFmpeg, GnuTLS, Nettle, GMP, proxy-libintl, gvdb) asks for its text
# and the way to the source to go with the libraries; PCRE2's, libffi's, FreeType's and SDL2's
# licences ask for their notice to go with the binaries. Copied on every run from the unpacked
# sources, so a lost folder comes back without a rebuild. GLib's subprojects (PCRE2, libffi,
# proxy-libintl, gvdb) are only there after meson fetched them for GLib's build; when they are
# gone, the copies made then are kept.
log "Licences"
LICENSES="$PREFIX/share/licenses"
GLIB_SUB="$SRC/sources/glib/subprojects"
licence(){   # <component> <licence file...>: copies each file that exists into share/licenses/<component>
  local name="$1" f; shift
  mkdir -p "$LICENSES/$name"
  for f in "$@"; do [ -f "$f" ] && cp "$f" "$LICENSES/$name/$(basename "$f")"; done
  [ -n "$(ls -A "$LICENSES/$name")" ] || echo "note: no licence text found for $name (its source folder is gone; rebuild it to bring it back)"
}
licence GMP "$SRC/sources/gnutls/gmp/COPYING.LESSERv3" "$SRC/sources/gnutls/gmp/COPYINGv2" "$SRC/sources/gnutls/gmp/COPYINGv3"
licence Nettle "$SRC/nettle-$NETTLE_VERSION/COPYING.LESSERv3" "$SRC/nettle-$NETTLE_VERSION/COPYINGv2" "$SRC/nettle-$NETTLE_VERSION/COPYINGv3"
licence GnuTLS "$SRC/sources/gnutls/gnutls/LICENSE" "$SRC/sources/gnutls/gnutls/doc/COPYING.LESSER"
licence FreeType "$SRC/sources/freetype/LICENSE.TXT" "$SRC/sources/freetype/docs/FTL.TXT" "$SRC/sources/freetype/docs/GPLv2.TXT"
licence GLib "$SRC/sources/glib/COPYING" "$SRC/sources/glib/LICENSES/LGPL-2.1-or-later.txt"
licence PCRE2 "$GLIB_SUB/pcre2-10.42/LICENCE"
licence libffi "$GLIB_SUB/libffi/LICENSE"
licence libogg "$SRC/libogg-$LIBOGG_VERSION/COPYING"
licence libvorbis "$SRC/libvorbis-$LIBVORBIS_VERSION/COPYING"
# libtheora's LICENSE carries On2's statement about the VP3 technology Theora is built on.
licence libtheora "$SRC/libtheora-$LIBTHEORA_VERSION/COPYING" "$SRC/libtheora-$LIBTHEORA_VERSION/LICENSE"
licence proxy-libintl "$GLIB_SUB/proxy-libintl/COPYING"
licence gvdb "$GLIB_SUB/gvdb/COPYING"
for part in gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-libav; do
  licence "$part" "$GST/$part/COPYING"
done
# SDL2's own install puts its licence in share/licenses/SDL2.
{
  echo "Where the sources of the libraries in FineWine's runtime come from. None of them is"
  echo "modified. Each folder beside this file holds that library's licence. FFmpeg has its own"
  echo "SOURCE.txt, with the way it was configured."
  echo
  echo "CodeWeavers' CrossOver $CROSSOVER_SOURCES_VERSION source archive:"
  echo "  crossover-sources-$CROSSOVER_SOURCES_VERSION.tar.gz"
  echo "  $URL"
  echo "  sha256 $CROSSOVER_SOURCES_SHA256"
  echo "  GLib            sources/glib"
  echo "  GStreamer       sources/gstreamer/subprojects/gstreamer, gst-plugins-base, gst-plugins-good,"
  echo "                  gst-plugins-bad, gst-plugins-ugly (asfdemux only) and gst-libav"
  echo "  GnuTLS          sources/gnutls/gnutls (with its own copies of libtasn1 and libunistring)"
  echo "  GMP             sources/gnutls/gmp"
  echo "  FreeType        sources/freetype"
  echo
  echo "Nettle $NETTLE_VERSION, GNU's release archive:"
  echo "  $NETTLE_URL"
  echo "  sha256 $NETTLE_SHA256"
  echo
  echo "SDL2 $SDL2_VERSION, libsdl.org's release archive:"
  echo "  $SDL2_URL"
  echo "  sha256 $SDL2_SHA256"
  echo
  echo "FFmpeg $FFMPEG_VERSION, ffmpeg.org's release archive:"
  echo "  $FFMPEG_URL"
  echo "  sha256 $FFMPEG_SHA256"
  echo
  echo "libogg $LIBOGG_VERSION, libvorbis $LIBVORBIS_VERSION and libtheora $LIBTHEORA_VERSION, Xiph.org's release archives:"
  echo "  https://downloads.xiph.org/releases/ogg/libogg-$LIBOGG_VERSION.tar.xz"
  echo "                  sha256 $LIBOGG_SHA256"
  echo "  https://downloads.xiph.org/releases/vorbis/libvorbis-$LIBVORBIS_VERSION.tar.xz"
  echo "                  sha256 $LIBVORBIS_SHA256"
  echo "  https://downloads.xiph.org/releases/theora/libtheora-$LIBTHEORA_VERSION.tar.xz"
  echo "                  sha256 $LIBTHEORA_SHA256"
  echo "  libvorbis's configure is run with -force_cpusubtype_ALL taken out (an option for old"
  echo "  linkers that today's refuses); no source file is changed."
  echo
  echo "Built into GLib, as GLib's own build files pin them:"
  echo "  PCRE2 10.42     https://github.com/PhilipHazel/pcre2/releases/download/pcre2-10.42/pcre2-10.42.tar.bz2"
  echo "                  sha256 8d36cd8cb6ea2a4c2bb358ff6411b0c788633a2a45dabbf1aeb4b701d1b5e840"
  echo "  proxy-libintl   https://github.com/frida/proxy-libintl.git, tag 0.4"
  echo "  gvdb            https://gitlab.gnome.org/GNOME/gvdb.git, commit 0854af0fdb6d527a8d1999835ac2c5059976c210"
  echo "  libffi          https://gitlab.freedesktop.org/gstreamer/meson-ports/libffi.git, branch meson"
} > "$LICENSES/SOURCES.txt"

# Install names: the library's usual name (libfreetype.6.dylib, libgnutls.30.dylib) in this
# folder, as an absolute path, and references between them likewise. Wine's build runs tools
# against them (sfnt2fon uses FreeType), which needs a path that works as it is; the runtime's
# packaging rewrites them for the runtime when it copies them.
log "Install names"
# The file a library name in this folder stands for: links (libglib-2.0.dylib) are followed to
# the library itself (libglib-2.0.0.dylib), so that everything names one library one way. Two
# names for one library would load it twice.
real_name(){
  local f="$PREFIX/lib/$1"
  if [ -e "$f" ]; then basename "$(readlink -f "$f" 2>/dev/null || echo "$f")"; else echo "$1"; fi
}
for lib in "$PREFIX"/lib/*.dylib "$PREFIX"/lib/gstreamer-1.0/*.dylib; do
  [ -f "$lib" ] || continue
  [ -L "$lib" ] && continue
  case "$lib" in
    */gstreamer-1.0/*) ;;   # a plugin: loaded by path, its own name does not matter
    *)
      id="$(basename "$lib")"
      # Nettle names itself by its full version (libnettle.8.9.dylib), but what links to it asks
      # for the major one (libnettle.8.dylib); use the latter, so the runtime carries one copy.
      case "$id" in libnettle.*|libhogweed.*)
        short="$(printf '%s' "$id" | sed -E 's/^(lib[^.]+\.[0-9]+)\.[0-9.]+\.dylib$/\1.dylib/')"
        [ -e "$PREFIX/lib/$short" ] && id="$short" ;;
      esac
      install_name_tool -id "$PREFIX/lib/$id" "$lib" 2>/dev/null ;;
  esac
  { otool -L "$lib" | awk 'NR>1{print $1}' | grep -E "^($PREFIX/lib/[^/]+$|@rpath/)" || true; } | while IFS= read -r dep; do
    name="$(basename "$dep")"
    case "$name" in libnettle.*|libhogweed.*) want="$name" ;; *) want="$(real_name "$name")" ;; esac
    [ -e "$PREFIX/lib/$want" ] || continue
    [ "$dep" = "$PREFIX/lib/$want" ] || install_name_tool -change "$dep" "$PREFIX/lib/$want" "$lib"
  done
  codesign --force --sign - "$lib" 2>/dev/null
done
"$REPO/scripts/lib/check-macos-compat.sh" "$MACOS_MIN" "$PREFIX/lib"
ls "$PREFIX"/lib/libgnutls.30.dylib "$PREFIX"/lib/libfreetype.6.dylib >/dev/null || die "the build is missing a library"
echo "built: $PREFIX"
