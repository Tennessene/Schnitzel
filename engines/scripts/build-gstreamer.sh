#!/bin/bash
#
# build-gstreamer.sh: builds GLib and GStreamer for Wine's winegstreamer, x86_64 (M7). Game
# videos (Media Foundation, DirectShow, WMV/ASF, MP4/H.264) play through it.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: build-gstreamer.sh INPUTS_DIR OUTPUT_DIR
#   Installs into OUTPUT_DIR/gstreamer: lib/*.dylib, lib/gstreamer-1.0/*.dylib (the plugins),
#   include/, lib/pkgconfig/ and licenses/. build-wine.sh configures Wine with it and
#   package-engine.sh copies lib/ into the engine.
#
# What CrossOver 26.3.0 ships in lib64, and so what this builds (both from the source drop,
# unmodified upstream: GLib 2.78.0 and GStreamer 1.24.4):
#   GLib (glib, gobject, gio, gmodule) with libffi, PCRE2 and proxy-libintl as separate
#   libraries, the versions GLib's own wrap files pin (libffi from its upstream release);
#   GStreamer's core, its base/good/bad libraries, and these plugins: coreelements,
#   typefindfunctions, playback, audioconvert, audioresample, videoconvertscale, opengl
#   (base); audioparsers, avi, deinterlace, id3demux, isomp4, videofilter, wavparse (good);
#   applemedia and videoparsersbad (bad); asf (ugly). No software codecs for patented
#   formats: applemedia decodes H.264 and HEVC with macOS's own VideoToolbox. No ORC, no
#   translations in GStreamer, no plugin scanner (plugins are scanned in-process).
# GStreamer finds its plugins in gstreamer-1.0 next to libgstreamer (dladdr), so the engine
# needs no GST_PLUGIN_PATH.

source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/meson-tools.sh"
inputs="$(cd "${1:?usage: build-gstreamer.sh INPUTS_DIR OUTPUT_DIR}" && pwd)"
output="${2:?usage: build-gstreamer.sh INPUTS_DIR OUTPUT_DIR}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
work="$output/work-gstreamer"
prefix="$output/gstreamer"
rm -rf "$work" "$prefix"
mkdir -p "$work" "$prefix/lib" "$prefix/include" "$prefix/licenses"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
# Nothing from Homebrew or the system's pkg-config folders.
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
export CPPFLAGS="-I$prefix/include"
export LDFLAGS="$LDFLAGS -L$prefix/lib -Wl,-rpath,$prefix/lib"
configure_common=(--prefix="$prefix" --host=x86_64-apple-darwin --build=x86_64-apple-darwin)
# Meson takes CFLAGS/LDFLAGS from the environment for the build machine too; the cross file
# isn't needed because everything here is built for this (x86_64) Mac.
meson_common=(--prefix "$prefix" --libdir lib --buildtype release --wrap-mode nodownload
              -Ddefault_library=shared -Db_ndebug=if-release)

# tool_dir NAME: the bin folder of NAME (as in build-wine.sh): build-tools.sh's in CI,
# otherwise Homebrew's keg-only one.
tool_dir() {
    local prefix
    if [[ -n "${SCHNITZEL_BUILD_TOOLS:-}" ]]; then  # build-tools.sh's pinned tools (CI)
        [[ -x "$SCHNITZEL_BUILD_TOOLS/bin/$1" ]] && { echo "$SCHNITZEL_BUILD_TOOLS/bin"; return; }
        echo "error: $1 isn't in SCHNITZEL_BUILD_TOOLS ($SCHNITZEL_BUILD_TOOLS); run build-tools.sh" >&2
        return 1
    fi
    for prefix in /usr/local /opt/homebrew; do
        [[ -x "$prefix/opt/$1/bin/$1" ]] && { echo "$prefix/opt/$1/bin"; return; }
    done
    echo "error: Homebrew's $1 is missing (brew install $1)" >&2
    return 1
}
export PATH="$(tool_dir bison):$(tool_dir flex):$PATH"
echo "bison: $(command -v bison) ($(bison --version | awk 'NR==1 {print $NF}')), flex: $(command -v flex) ($(flex --version | awk '{print $NF}'))"

step "Ninja and Meson"
build_meson_tools "$inputs" "$work"

step "libffi $(input_field libffi version)"
unpack "$(input_archive "$inputs" libffi)" "$work/libffi"
(cd "$work/libffi" && ./configure "${configure_common[@]}" --enable-shared --disable-static \
    --disable-docs --disable-multi-os-directory > "$work/libffi.log" 2>&1 \
    && make -j"$JOBS" >> "$work/libffi.log" 2>&1 && make install >> "$work/libffi.log" 2>&1) \
    || { tail -40 "$work/libffi.log" >&2; exit 1; }
cp "$work/libffi/LICENSE" "$prefix/licenses/libffi-LICENSE"

step "PCRE2 $(input_field pcre2 version)"
unpack "$(input_archive "$inputs" pcre2)" "$work/pcre2"
# Only the 8-bit library, which GLib uses (CrossOver ships libpcre2-8 alone).
(cd "$work/pcre2" && ./configure "${configure_common[@]}" --enable-shared --disable-static \
    --enable-pcre2-8 --disable-pcre2-16 --disable-pcre2-32 --disable-pcre2grep-libz \
    --disable-pcre2grep-libbz2 --disable-pcre2test-libreadline > "$work/pcre2.log" 2>&1 \
    && make -j"$JOBS" >> "$work/pcre2.log" 2>&1 && make install >> "$work/pcre2.log" 2>&1) \
    || { tail -40 "$work/pcre2.log" >&2; exit 1; }
cp "$work/pcre2/LICENCE" "$prefix/licenses/PCRE2-LICENCE"
rm -f "$prefix"/lib/libpcre2-posix*  # Only libpcre2-8 is used and shipped.

step "proxy-libintl $(input_field proxy-libintl version)"
unpack "$(input_archive "$inputs" proxy-libintl)" "$work/proxy-libintl"
(meson setup "$work/proxy-libintl/build" "$work/proxy-libintl" "${meson_common[@]}" > "$work/intl.log" 2>&1 \
    && ninja -C "$work/proxy-libintl/build" install >> "$work/intl.log" 2>&1) \
    || { tail -40 "$work/intl.log" >&2; exit 1; }
cp "$work/proxy-libintl/COPYING" "$prefix/licenses/proxy-libintl-COPYING" 2>/dev/null \
    || cp "$work/proxy-libintl/LICENSE" "$prefix/licenses/proxy-libintl-LICENSE"

step "GLib (from the CrossOver $(input_field crossover-sources version) drop)"
unpack_crossover "$inputs" glib "$work/glib"
# GLib's gvdb subproject is a separate git repository; the drop's checkout has an empty folder.
unpack "$(input_archive "$inputs" gvdb)" "$work/glib/subprojects/gvdb"
for patch in "$ENGINE_REPO"/engines/patches/glib/*.patch; do
    (cd "$work/glib" && patch -p1 --forward --batch --quiet < "$patch") \
        || { echo "error: $(basename "$patch") doesn't apply" >&2; exit 1; }
    echo "ok      $(basename "$patch")"
done
(meson setup "$work/glib/build" "$work/glib" "${meson_common[@]}" \
    -Dtests=false -Dinstalled_tests=false -Dman=false -Dgtk_doc=false -Dsysprof=disabled \
    -Dlibmount=disabled -Dselinux=disabled -Dlibelf=disabled -Ddtrace=false -Dsystemtap=false \
    -Dbsymbolic_functions=false -Doss_fuzz=disabled -Dnls=enabled \
    > "$work/glib.log" 2>&1 \
    && ninja -C "$work/glib/build" -j "$JOBS" install >> "$work/glib.log" 2>&1) \
    || { grep -m20 -B2 -A6 -E "ERROR|error:" "$work/glib.log" >&2 || tail -40 "$work/glib.log" >&2; exit 1; }
cp "$work/glib/COPYING" "$prefix/licenses/GLib-COPYING"

step "GStreamer (from the CrossOver $(input_field crossover-sources version) drop)"
unpack_crossover "$inputs" gstreamer "$work/gstreamer"
# auto_features=disabled turns off every optional plugin and library; only CrossOver's set
# is turned on again. The subprojects are in the drop (no wraps are downloaded).
gst_options=(
    # system: Homebrew's bison and flex (in PATH). The default, "subproject", downloads a
    # prebuilt bison and a static PCRE2 on macOS, which the build must never do.
    -Dbuild-tools-source=system
    -Dauto_features=disabled
    -Dbase=enabled -Dgood=enabled -Dbad=enabled -Dugly=enabled
    -Dlibav=disabled -Ddevtools=disabled -Dges=disabled -Drtsp_server=disabled -Dgst-examples=disabled
    -Dpython=disabled -Dtls=disabled -Dlibnice=disabled -Dqt5=disabled -Dwebrtc=disabled
    -Dgpl=disabled -Dtests=disabled -Dexamples=disabled -Dintrospection=disabled -Dnls=disabled
    -Dorc=disabled -Ddoc=disabled -Dtools=enabled
    -Dgstreamer:ptp-helper=disabled -Dgstreamer:check=disabled -Dgstreamer:libunwind=disabled
    -Dgstreamer:libdw=disabled -Dgstreamer:bash-completion=disabled -Dgstreamer:coretracers=disabled
    -Dgstreamer:benchmarks=disabled
    -Dgst-plugins-base:audioconvert=enabled
    -Dgst-plugins-base:audioresample=enabled -Dgst-plugins-base:playback=enabled
    -Dgst-plugins-base:typefind=enabled -Dgst-plugins-base:videoconvertscale=enabled
    -Dgst-plugins-base:gl=enabled -Dgst-plugins-base:gl_api=opengl
    -Dgst-plugins-base:gl_platform=cgl -Dgst-plugins-base:gl_winsys=cocoa
    -Dgst-plugins-good:audioparsers=enabled -Dgst-plugins-good:avi=enabled
    -Dgst-plugins-good:deinterlace=enabled -Dgst-plugins-good:id3demux=enabled
    -Dgst-plugins-good:isomp4=enabled -Dgst-plugins-good:videofilter=enabled
    -Dgst-plugins-good:wavparse=enabled
    -Dgst-plugins-bad:applemedia=enabled -Dgst-plugins-bad:videoparsers=enabled
    -Dgst-plugins-bad:gl=enabled
    -Dgst-plugins-ugly:asfdemux=enabled
)
(meson setup "$work/gstreamer/build" "$work/gstreamer" "${meson_common[@]}" "${gst_options[@]}" \
    > "$work/gstreamer.log" 2>&1 \
    && ninja -C "$work/gstreamer/build" -j "$JOBS" install >> "$work/gstreamer.log" 2>&1) \
    || { grep -m20 -B2 -A6 -E "ERROR|error:" "$work/gstreamer.log" >&2 || tail -40 "$work/gstreamer.log" >&2; exit 1; }
cp "$work/gstreamer/LICENSE" "$prefix/licenses/GStreamer-LICENSE"

step "Check"
plugins=(coreelements typefindfunctions playback audioconvert audioresample videoconvertscale
         opengl audioparsers avi deinterlace id3demux isomp4 videofilter wavparse applemedia
         videoparsersbad asf)
missing=0
for plugin in "${plugins[@]}"; do
    [[ -f "$prefix/lib/gstreamer-1.0/libgst$plugin.dylib" ]] || { echo "error: plugin $plugin wasn't built" >&2; missing=1; }
done
extra="$(cd "$prefix/lib/gstreamer-1.0" && ls *.dylib | sed 's/^libgst//; s/\.dylib$//' | grep -vxF -f <(printf '%s\n' "${plugins[@]}") || true)"
[[ -z "$extra" ]] || { echo "error: plugins CrossOver doesn't ship: $(tr '\n' ' ' <<< "$extra")" >&2; missing=1; }
# gst-inspect from the build, run against the installed plugins (it isn't packaged).
GST_PLUGIN_SYSTEM_PATH_1_0="$prefix/lib/gstreamer-1.0" GST_REGISTRY_1_0="$work/registry.bin" \
    "$prefix/bin/gst-inspect-1.0" --version | awk 'NR<=2'
for element in decodebin uridecodebin videoconvert audioconvert qtdemux asfdemux avidemux \
               vtdec h264parse wavparse; do
    GST_PLUGIN_SYSTEM_PATH_1_0="$prefix/lib/gstreamer-1.0" GST_REGISTRY_1_0="$work/registry.bin" \
        "$prefix/bin/gst-inspect-1.0" --exists "$element" \
        || { echo "error: element $element isn't available" >&2; missing=1; }
done
[[ $missing == 0 ]] || exit 1
otool -L "$prefix/lib/libglib-2.0.0.dylib" | tail -n +2 | awk '{print "        " $1}'
summary "GLib $(input_field crossover-sources version) drop: GLib and GStreamer built, $(ls "$prefix/lib/gstreamer-1.0" | wc -l | tr -d ' ') plugins"
rm -rf "$work"
