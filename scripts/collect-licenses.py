#!/usr/bin/env python3
"""collect-licenses.py: gather the licence texts the FineWine app shows in Settings > About.

Every upstream project FineWine.app and its runtime are built from is named in
finewine-sources.lock (and, for the libraries the deps script builds, in the SOURCES.txt that
scripts/build-finewine-deps.sh writes). This script takes each project's licence text from
the place the build takes the project itself, at the pinned commit or version, and writes

    finewine-app/Sources/FineWineCore/Licenses/licenses.json   the list (format below)
    finewine-app/Sources/FineWineCore/Licenses/texts/*.txt     the texts, one copy of each

which build-app.sh copies into FineWine.app/Contents/Resources/Licenses, so the About page
works offline. Run it again whenever finewine-sources.lock changes, and commit what it wrote.

Where each text comes from, in order of preference:
  1. a source tree under build/ that has the pinned commit (git show <commit>:<path>), so
     nothing is downloaded: Wine (build/finewine-runtime-src), FEX (build/fex-src) and
     vkd3d-proton (build/vkd3d-proton-src)
  2. the licence folder scripts/build-finewine-deps.sh wrote (build/finewine-deps/share/
     licenses, or a packaged runtime's share/finewine/licenses, the same files): the
     libraries of CrossOver's source archive, FFmpeg, SDL2, Nettle and the Xiph libraries
  3. this repository: FineWine's LICENSE and the notices in runtime-extras
  4. the upstream file at the pinned commit, over HTTPS (raw.githubusercontent.com,
     gitlab.winehq.org, gitlab.freedesktop.org, static.crates.io). Downloads are kept in
     build/license-cache, so a second run is offline.

Every entry records its origin (a path at a commit, or a URL that names the commit), so each
text can be traced to its source. A project whose licence file cannot be found is still
listed, with "files": [] and a note saying why.

Usage:  scripts/collect-licenses.py [--deps-licenses DIR] [--offline] [--check]
        --check   exit 1 if what would be written differs from what is there (for CI)

licenses.json, format 1:
  { "format": 1, "lockSHA256": "...", "projects": [ {
      "id": "wine", "name": "Wine", "group": "wine", "license": "LGPL-2.1-or-later",
      "version": "wine-12.0-rc1", "commit": "42c95e6...", "homepage": "https://...",
      "note": "...",                                   (optional)
      "files": [ { "title": "COPYING.LIB", "path": "texts/wine--COPYING.LIB.txt",
                   "origin": "https://gitlab.winehq.org/wine/wine/-/blob/<commit>/COPYING.LIB" } ]
  } ] }
  Groups: app, wine, emulation, graphics, media, steam, crates.
"""
import argparse
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import tarfile
import urllib.request

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(REPO, "build")
OUT = os.path.join(REPO, "finewine-app", "Sources", "FineWineCore", "Licenses")
CACHE = os.path.join(BUILD, "license-cache")
LOCK_PATH = os.path.join(REPO, "finewine-sources.lock")

OFFLINE = False
WARNINGS = []


def warn(message):
    WARNINGS.append(message)
    print("warning: " + message, file=sys.stderr)


def read_lock():
    lock = {}
    with open(LOCK_PATH, encoding="utf-8") as handle:
        for line in handle:
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            key, _, value = line.partition("=")
            lock[key.strip()] = value.strip()
    return lock


# --- where texts come from -------------------------------------------------------------------

def download(url):
    """The bytes at url, from build/license-cache when they were fetched before."""
    key = hashlib.sha256(url.encode()).hexdigest()[:32]
    cached = os.path.join(CACHE, key)
    if os.path.exists(cached):
        with open(cached, "rb") as handle:
            return handle.read()
    if OFFLINE:
        return None
    request = urllib.request.Request(url, headers={"User-Agent": "finewine-collect-licenses"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            data = response.read()
    except Exception as error:  # noqa: BLE001 - any failure means "not found here"
        print(f"  could not fetch {url}: {error}", file=sys.stderr)
        return None
    os.makedirs(CACHE, exist_ok=True)
    with open(cached, "wb") as handle:
        handle.write(data)
    return data


def git_show(tree, commit, path):
    """path as it is at commit in the git repository tree, or None."""
    if not os.path.isdir(os.path.join(tree, ".git")) and not os.path.isfile(os.path.join(tree, ".git")):
        return None
    try:
        return subprocess.run(["git", "-C", tree, "show", f"{commit}:{path}"], check=True,
                              capture_output=True).stdout
    except (subprocess.CalledProcessError, FileNotFoundError):
        return None


def github_raw(repo, ref, path):
    return f"https://raw.githubusercontent.com/{repo}/{ref}/{path}"


def github_blob(repo, ref, path):
    return f"https://github.com/{repo}/blob/{ref}/{path}"


class Source:
    """One licence file: how to get its bytes and the origin to record."""

    def __init__(self, title, fetch, origin):
        self.title = title
        self.fetch = fetch
        self.origin = origin


def from_github(repo, ref, path, title=None, local=None):
    """path in github.com/repo at ref; read from the local git tree when it has ref."""
    def fetch():
        if local:
            data = git_show(local, ref, path)
            if data is not None:
                return data
        return download(github_raw(repo, ref, path))
    return Source(title or os.path.basename(path), fetch, github_blob(repo, ref, path))


def from_gitlab(host, project, ref, path, title=None, local=None):
    def fetch():
        if local:
            data = git_show(local, ref, path)
            if data is not None:
                return data
        return download(f"https://{host}/{project}/-/raw/{ref}/{path}")
    return Source(title or os.path.basename(path), fetch, f"https://{host}/{project}/-/blob/{ref}/{path}")


def from_file(path, origin, title=None):
    def fetch():
        if not os.path.isfile(path):
            return None
        with open(path, "rb") as handle:
            return handle.read()
    return Source(title or os.path.basename(path), fetch, origin)


def from_repo(relative, title=None):
    """A file of this repository, as it is in the working tree."""
    return from_file(os.path.join(REPO, relative), f"FineWine repository: {relative}", title)


# --- the projects ----------------------------------------------------------------------------

def project(pid, name, group, license_id, sources, version=None, commit=None, homepage=None, note=None):
    return {"id": pid, "name": name, "group": group, "license": license_id, "version": version,
            "commit": commit, "homepage": homepage, "note": note, "sources": sources}


def deps_licence_folder(explicit):
    """The licence folder build-finewine-deps.sh wrote, or a packaged runtime's copy of it."""
    candidates = [explicit] if explicit else [
        os.path.join(BUILD, "finewine-deps", "share", "licenses"),
        os.path.join(BUILD, "finewine-runtime", "share", "finewine", "licenses"),
        os.path.join(BUILD, "finewine-runtime-local", "share", "finewine", "licenses"),
    ]
    for folder in candidates:
        if folder and os.path.isfile(os.path.join(folder, "SOURCES.txt")):
            return folder
    return None


# The libraries build-finewine-deps.sh builds: folder name there -> (id, name, licence, version
# key in the lock or a fixed version, homepage). Versions not in the lock come from CrossOver's
# source archive (or, for what GLib's build pins, from SOURCES.txt).
DEPS = [
    ("FFmpeg", "ffmpeg", "FFmpeg (decoders only)", "LGPL-2.1-or-later", "FFMPEG_VERSION", "https://ffmpeg.org/"),
    ("FreeType", "freetype", "FreeType", "FTL OR GPL-2.0-or-later", "crossover", "https://freetype.org/"),
    ("GLib", "glib", "GLib", "LGPL-2.1-or-later", "crossover", "https://gitlab.gnome.org/GNOME/glib"),
    ("GMP", "gmp", "GMP", "LGPL-3.0-or-later OR GPL-2.0-or-later", "crossover", "https://gmplib.org/"),
    ("GnuTLS", "gnutls", "GnuTLS (with libtasn1 and libunistring)", "LGPL-2.1-or-later", "crossover", "https://www.gnutls.org/"),
    ("Nettle", "nettle", "Nettle", "LGPL-3.0-or-later OR GPL-2.0-or-later", "NETTLE_VERSION", "https://www.lysator.liu.se/~nisse/nettle/"),
    ("PCRE2", "pcre2", "PCRE2 (in GLib)", "BSD-3-Clause WITH PCRE2-exception", "10.42", "https://github.com/PCRE2Project/pcre2"),
    ("SDL2", "sdl2", "SDL2 (game controllers)", "Zlib", "SDL2_VERSION", "https://www.libsdl.org/"),
    ("gstreamer", "gstreamer", "GStreamer", "LGPL-2.1-or-later", "crossover", "https://gstreamer.freedesktop.org/"),
    ("gst-plugins-base", "gst-plugins-base", "GStreamer Base Plugins", "LGPL-2.1-or-later", "crossover", "https://gstreamer.freedesktop.org/"),
    ("gst-plugins-good", "gst-plugins-good", "GStreamer Good Plugins", "LGPL-2.1-or-later", "crossover", "https://gstreamer.freedesktop.org/"),
    ("gst-plugins-bad", "gst-plugins-bad", "GStreamer Bad Plugins", "LGPL-2.1-or-later", "crossover", "https://gstreamer.freedesktop.org/"),
    ("gst-plugins-ugly", "gst-plugins-ugly", "GStreamer Ugly Plugins (asfdemux)", "LGPL-2.1-or-later", "crossover", "https://gstreamer.freedesktop.org/"),
    ("gst-libav", "gst-libav", "GStreamer libav plugin", "LGPL-2.1-or-later", "crossover", "https://gstreamer.freedesktop.org/"),
    ("gvdb", "gvdb", "gvdb (in GLib)", "LGPL-2.1-or-later", "commit 0854af0", "https://gitlab.gnome.org/GNOME/gvdb"),
    ("libffi", "libffi", "libffi (in GLib)", "MIT", "meson port", "https://sourceware.org/libffi/"),
    ("libogg", "libogg", "libogg", "BSD-3-Clause", "LIBOGG_VERSION", "https://xiph.org/ogg/"),
    ("libvorbis", "libvorbis", "libvorbis", "BSD-3-Clause", "LIBVORBIS_VERSION", "https://xiph.org/vorbis/"),
    ("libtheora", "libtheora", "libtheora", "BSD-3-Clause", "LIBTHEORA_VERSION", "https://www.theora.org/"),
    ("proxy-libintl", "proxy-libintl", "proxy-libintl (in GLib)", "LGPL-2.1-or-later", "0.4", "https://github.com/frida/proxy-libintl"),
]

# Wine's own copies of other projects (libs/ in its tree), built into Wine's Windows modules.
WINE_LIBS = [
    ("c++", "libc++", "Apache-2.0 WITH LLVM-exception", ["LICENSE.TXT"]),
    ("c++abi", "libc++abi", "Apache-2.0 WITH LLVM-exception", ["LICENSE.TXT"]),
    ("capstone", "Capstone", "BSD-3-Clause", ["LICENSE.TXT", "LICENSE_LLVM.TXT"]),
    ("compiler-rt", "compiler-rt", "Apache-2.0 WITH LLVM-exception", ["LICENSE.TXT"]),
    ("faudio", "FAudio", "Zlib", ["LICENSE"]),
    ("ffmpeg", "FFmpeg (Wine's copy)", "LGPL-2.1-or-later", ["LICENSE.md"]),
    ("fluidsynth", "FluidSynth", "LGPL-2.1-or-later", ["COPYING.md"]),
    ("gsm", "GSM 06.10", "TU-Berlin-2.0", ["COPYRIGHT"]),
    ("icucommon", "ICU (common)", "Unicode-3.0", ["LICENSE"]),
    ("icui18n", "ICU (i18n)", "Unicode-3.0", ["LICENSE"]),
    ("jpeg", "libjpeg", "IJG", ["LICENSE"]),
    ("jxr", "JPEG XR", "BSD-2-Clause", ["LICENSE"]),
    ("lcms2", "Little CMS", "MIT", ["COPYING"]),
    ("ldap", "OpenLDAP", "OLDAP-2.8", ["COPYRIGHT", "LICENSE"]),
    ("mpg123", "mpg123", "LGPL-2.1-only", ["LICENSE"]),
    ("musl", "musl (maths)", "MIT", ["COPYRIGHT"]),
    ("png", "libpng", "libpng-2.0", ["LICENSE"]),
    ("sqlite3", "SQLite", "blessing", []),
    ("symcrypt", "SymCrypt", "MIT", ["LICENSE.txt"]),
    ("tiff", "LibTIFF", "libtiff", ["COPYRIGHT"]),
    ("unwind", "libunwind", "Apache-2.0 WITH LLVM-exception", ["LICENSE.TXT"]),
    ("vkd3d", "vkd3d (Wine's Direct3D 12)", "LGPL-2.1-or-later", ["COPYING"]),
    ("xml2", "libxml2", "MIT", ["COPYING"]),
    ("xslt", "libxslt", "MIT", ["COPYING"]),
    ("zlib", "zlib", "Zlib", ["LICENSE"]),
]

# FEX's submodules (External/) that its Windows modules are built from. The test binaries,
# the tools for Linux and the headers of Linux interfaces are left out.
FEX_EXTERNALS = [
    ("cephes", "Cephes (in FEX)", "BSD-3-Clause", ["LICENSE"]),
    ("fmt", "{fmt} (in FEX)", "MIT", ["LICENSE"]),
    ("range-v3", "range-v3 (in FEX)", "BSL-1.0", ["LICENSE.txt"]),
    ("rpmalloc", "rpmalloc (in FEX)", "Unlicense OR MIT", ["LICENSE"]),
    ("SoftFloat-3e", "Berkeley SoftFloat 3e (in FEX)", "BSD-3-Clause", []),
    ("tiny-json", "tiny-json (in FEX)", "MIT", ["LICENSE"]),
    ("unordered_dense", "unordered_dense (in FEX)", "MIT", ["LICENSE"]),
    ("vixl", "VIXL (in FEX)", "BSD-3-Clause", ["LICENCE"]),
    ("xxhash", "xxHash (in FEX)", "BSD-2-Clause", ["LICENSE"]),
    ("zydis", "Zydis (in FEX)", "MIT", ["LICENSE"]),
]


def submodule_commit(tree, commit, path):
    """The commit a superproject at commit pins its submodule at path to, from the local tree."""
    try:
        out = subprocess.run(["git", "-C", tree, "ls-tree", commit, path], check=True,
                             capture_output=True, text=True).stdout.split()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return None
    return out[2] if len(out) >= 3 and out[1] == "commit" else None


def github_submodule_commit(repo, ref, path):
    data = download(f"https://api.github.com/repos/{repo}/contents/{path}?ref={ref}")
    if not data:
        return None
    try:
        info = json.loads(data)
    except ValueError:
        return None
    return info.get("sha") if info.get("type") == "submodule" else None


def build_projects(lock, deps_folder):
    P = []
    wine_tree = os.path.join(BUILD, "finewine-runtime-src")
    fex_tree = os.path.join(BUILD, "fex-src")
    v3p_tree = os.path.join(BUILD, "vkd3d-proton-src")
    head = subprocess.run(["git", "-C", REPO, "rev-parse", "--short", "HEAD"], capture_output=True,
                          text=True).stdout.strip() or None

    # FineWine itself.
    P.append(project("finewine", "FineWine", "app", "GPL-3.0-or-later", [from_repo("LICENSE")],
                     homepage="https://github.com/stoicswe/FineWine",
                     note="The app, its runtime patches, build scripts and runtime-extras. The app "
                          "uses no Swift packages besides Apple's own frameworks."))

    # Wine and what it carries.
    wine_commit = lock["WINE_COMMIT"]
    def wine_file(path):
        return from_gitlab("gitlab.winehq.org", "wine/wine", wine_commit, path, local=wine_tree)
    P.append(project("wine", "Wine", "wine", "LGPL-2.1-or-later",
                     [wine_file("LICENSE"), wine_file("COPYING.LIB"), wine_file("AUTHORS")],
                     version=lock["WINE_TAG"], commit=wine_commit, homepage="https://www.winehq.org/"))
    for folder, name, licence, files in WINE_LIBS:
        note = None
        if not files:
            note = ("No licence file in Wine's copy: SQLite is in the public domain, as the "
                    "notice at the top of libs/sqlite3/sqlite3.c says.") if folder == "sqlite3" else "No licence file found."
        P.append(project(f"wine-{folder}", name, "wine", licence,
                         [wine_file(f"libs/{folder}/{f}") for f in files],
                         version=f"in Wine {lock['WINE_TAG'].removeprefix('wine-')}", commit=wine_commit,
                         homepage=f"https://gitlab.winehq.org/wine/wine/-/tree/{wine_commit}/libs/{folder}", note=note))
    mono = lock["WINE_MONO_VERSION"]
    P.append(project("wine-mono", "Wine Mono", "wine", "MIT AND LGPL-2.1 (and others, see text)",
                     [from_gitlab("gitlab.winehq.org", "mono/wine-mono", f"wine-mono-{mono}", "COPYING")],
                     version=mono, homepage="https://gitlab.winehq.org/mono/wine-mono",
                     note=f"From the tag wine-mono-{mono}, the source of the release archive the runtime unpacks."))

    # x64 emulation and the Windows compiler.
    fex = lock["FEX_COMMIT"]
    P.append(project("fex", "FEX", "emulation", "MIT",
                     [from_github("FEX-Emu/FEX", fex, "LICENSE", local=fex_tree)],
                     version="FEX-2612", commit=fex, homepage="https://github.com/FEX-Emu/FEX"))
    fex_modules = gitmodules(fex_tree, fex, "FEX-Emu/FEX")
    for folder, name, licence, files in FEX_EXTERNALS:
        path = f"External/{folder}"
        sources, note, sub = [], None, None
        if path in fex_modules:
            # A submodule: its own repository, at the commit FEX pins.
            sub = submodule_commit(fex_tree, fex, path) or github_submodule_commit("FEX-Emu/FEX", fex, path)
            if sub:
                sources = [from_github(fex_modules[path], sub, f, local=os.path.join(fex_tree, path)) for f in files]
            else:
                note = "The submodule commit could not be read."
            homepage = f"https://github.com/{fex_modules[path]}"
        else:
            # Kept in FEX's own tree.
            sources = [from_github("FEX-Emu/FEX", fex, f"{path}/{f}", local=fex_tree) for f in files]
            homepage = f"https://github.com/FEX-Emu/FEX/tree/{fex}/{path}"
            if not files:
                note = ("FEX's copy has no licence file; the BSD-3-Clause notice of The Regents of the "
                        "University of California is at the top of each source file, shown here from one.")
                sources = [from_github("FEX-Emu/FEX", fex, f"{path}/src/f128_add.c", "f128_add.c (notice at the top)",
                                       local=fex_tree)]
        P.append(project(f"fex-{folder.lower()}", name, "emulation", licence, sources,
                         commit=sub or fex, homepage=homepage, note=note))
    mingw = lock["MINGW_VERSION"]
    P.append(project("llvm-mingw", "llvm-mingw (mingw-w64, compiler-rt, libc++)", "emulation",
                     "Apache-2.0 WITH LLVM-exception AND ZPL-2.1 AND MIT (see text)",
                     [from_github("mstorsjo/llvm-mingw", mingw, "LICENSE.txt")], version=mingw,
                     homepage="https://github.com/mstorsjo/llvm-mingw",
                     note="The Windows compiler; its runtime libraries are linked into FEX, DXMT and DXVK."))

    # Graphics.
    dxmt = lock["DXMT_COMMIT"]
    P.append(project("dxmt", "DXMT", "graphics", "LGPL-2.1-or-later",
                     [from_github("3Shain/dxmt", dxmt, "LICENSE")], commit=dxmt,
                     homepage="https://github.com/3Shain/dxmt"))
    nvapi = github_submodule_commit("3Shain/dxmt", dxmt, "external/nvapi")
    P.append(project("nvapi", "NVIDIA NVAPI headers (in DXMT)", "graphics", "MIT",
                     [from_github("NVIDIA/nvapi", nvapi, "License.txt")] if nvapi else [], commit=nvapi,
                     homepage="https://github.com/NVIDIA/nvapi",
                     note=None if nvapi else "DXMT's submodule commit could not be read."))
    P.append(project("llvm-15", "LLVM 15 (libraries in DXMT)", "graphics", "Apache-2.0 WITH LLVM-exception",
                     [from_github("llvm/llvm-project", lock["DXMT_LLVM_COMMIT"], "llvm/LICENSE.TXT")],
                     version=lock["DXMT_LLVM_TAG"], commit=lock["DXMT_LLVM_COMMIT"],
                     homepage="https://github.com/llvm/llvm-project"))
    mvk = lock["MVK_COMMIT"]
    P.append(project("moltenvk", "MoltenVK", "graphics", "Apache-2.0",
                     [from_github("KhronosGroup/MoltenVK", mvk, "LICENSE")], version=lock["MVK_TAG"],
                     commit=mvk, homepage="https://github.com/KhronosGroup/MoltenVK"))
    for dep, repo, name, licence, file in [
            ("SPIRV-Cross", "KhronosGroup/SPIRV-Cross", "SPIRV-Cross (in MoltenVK)", "Apache-2.0", "LICENSE"),
            ("cereal", "USCiLab/cereal", "cereal (in MoltenVK)", "BSD-3-Clause", "LICENSE"),
            ("Vulkan-Headers", "KhronosGroup/Vulkan-Headers", "Vulkan-Headers (in MoltenVK)", "Apache-2.0 OR MIT", "LICENSE.md")]:
        data = download(github_raw("KhronosGroup/MoltenVK", mvk, f"ExternalRevisions/{dep}_repo_revision"))
        rev = data.decode().split()[0] if data else None
        P.append(project(f"moltenvk-{dep.lower()}", name, "graphics", licence,
                         [from_github(repo, rev, file)] if rev else [], commit=rev,
                         homepage=f"https://github.com/{repo}",
                         note=None if rev else "MoltenVK's ExternalRevisions file could not be read."))
    mesa = lock["MESA_COMMIT"]
    P.append(project("kosmickrisp", "KosmicKrisp (Mesa)", "graphics", "MIT",
                     [from_gitlab("gitlab.freedesktop.org", "mesa/mesa", mesa, "docs/license.rst"),
                      from_gitlab("gitlab.freedesktop.org", "mesa/mesa", mesa, "licenses/MIT")],
                     version=lock["MESA_VERSION"], commit=mesa, homepage="https://gitlab.freedesktop.org/mesa/mesa"))
    P.append(project("kosmickrisp-spirv-tools", "SPIRV-Tools (in KosmicKrisp)", "graphics", "Apache-2.0",
                     [from_github("KhronosGroup/SPIRV-Tools", lock["MESA_SPIRV_TOOLS_COMMIT"], "LICENSE")],
                     version=lock["MESA_SPIRV_TOOLS_TAG"], commit=lock["MESA_SPIRV_TOOLS_COMMIT"],
                     homepage="https://github.com/KhronosGroup/SPIRV-Tools"))
    P.append(project("kosmickrisp-spirv-headers", "SPIRV-Headers (in KosmicKrisp)", "graphics", "MIT",
                     [from_github("KhronosGroup/SPIRV-Headers", lock["MESA_SPIRV_HEADERS_COMMIT"], "LICENSE")],
                     commit=lock["MESA_SPIRV_HEADERS_COMMIT"], homepage="https://github.com/KhronosGroup/SPIRV-Headers"))
    v3p = lock["VKD3D_PROTON_COMMIT"]
    P.append(project("vkd3d-proton", "vkd3d-proton", "graphics", "LGPL-2.1-or-later",
                     [from_github("HansKristian-Work/vkd3d-proton", v3p, f, local=v3p_tree)
                      for f in ("LICENSE", "COPYING", "AUTHORS")],
                     commit=v3p, homepage="https://github.com/HansKristian-Work/vkd3d-proton"))
    # vkd3d-proton's submodules, at the commits its pinned commit names (build-vkd3d-proton.sh
    # ships the same files in lib/vkd3d-proton/licenses).
    for path, name, licence, file in [
            ("subprojects/dxil-spirv", "dxil-spirv (in vkd3d-proton)", "MIT", "LICENSE.MIT"),
            ("subprojects/dxil-spirv/subprojects/dxbc-spirv", "dxbc-spirv (in vkd3d-proton)", "Zlib", "LICENSE"),
            ("subprojects/dxil-spirv/third_party/SPIRV-Cross", "SPIRV-Cross (in vkd3d-proton)", "Apache-2.0", "LICENSE"),
            ("subprojects/dxil-spirv/third_party/SPIRV-Tools", "SPIRV-Tools (in vkd3d-proton)", "Apache-2.0", "LICENSE"),
            ("khronos/SPIRV-Headers", "SPIRV-Headers (in vkd3d-proton)", "MIT", "LICENSE"),
            ("khronos/Vulkan-Headers", "Vulkan-Headers (in vkd3d-proton)", "Apache-2.0 OR MIT", "LICENSE.md")]:
        repo, sub = nested_submodule(v3p_tree, v3p, "HansKristian-Work/vkd3d-proton", path)
        P.append(project("vkd3d-proton-" + os.path.basename(path).lower(), name, "graphics", licence,
                         [from_github(repo, sub, file, local=os.path.join(v3p_tree, path))] if sub else [],
                         commit=sub, homepage=f"https://github.com/{repo}" if repo else None,
                         note=None if sub else "The submodule commit could not be read."))
    crossover = lock["CROSSOVER_SOURCES_VERSION"]
    archive = os.path.join(BUILD, f"crossover-sources-{crossover}.tar.gz")
    dxvk_sources = [from_crossover_archive(archive, "sources/dxvk/LICENSE", crossover)] if os.path.isfile(archive) else \
                   [from_github("doitsujin/dxvk", "v1.10.3", "LICENSE")]
    P.append(project("dxvk", "DXVK (Direct3D 9)", "graphics", "Zlib", dxvk_sources,
                     version=f"1.10.3 (CrossOver {crossover} sources)", homepage="https://github.com/doitsujin/dxvk",
                     note=None if os.path.isfile(archive) else
                     "Built from DXVK 1.10.3 in CrossOver's source archive; the text is upstream DXVK's at tag v1.10.3 "
                     "(the archive was not in build/ when this list was made)."))
    mtl = lock["MTLD3D_COMMIT"]
    P.append(project("mtld3d", "mtld3d (Direct3D 9 on Metal)", "graphics", "Zlib",
                     [from_github("athei/mtld3d", mtl, "LICENSE")], version=lock["MTLD3D_VERSION"], commit=mtl,
                     homepage="https://github.com/athei/mtld3d",
                     note="Its Mac side is built with the Rust crates unix/Cargo.lock names, listed under Rust crates."))
    P.append(project("gldirect", "GLDirect 5 (with Mesa 6.0)", "graphics", "MIT",
                     [from_repo("runtime-extras/gldirect/LICENSE.txt")], commit=lock["GLDIRECT_COMMIT"],
                     homepage="https://github.com/MrRendroc/gldirect",
                     note="The upstream repository has no licence file; FineWine ships the MIT notices of GLDirect, "
                          "Mesa 6.0 and Siliconium's patch in runtime-extras/gldirect/LICENSE.txt."))
    P.append(project("dialog-answerer", "Siliconium (dialog answerer)", "app", "MIT",
                     [from_repo("runtime-extras/dialog-answerer/LICENSE.txt")],
                     homepage="https://github.com/sirdankdabs/siliconium",
                     note="FineWine's dialog answerer is written after Siliconium's tools."))

    # Media and system libraries (build-finewine-deps.sh).
    if deps_folder:
        sources_txt = os.path.join(deps_folder, "SOURCES.txt")
        with open(sources_txt, encoding="utf-8") as handle:
            sources_text = handle.read()
        if f"CrossOver {crossover} source archive" not in sources_text and f"crossover-sources-{crossover}" not in sources_text:
            warn(f"{sources_txt} is not from CrossOver's sources {crossover}: rebuild the deps")
        for folder, pid, name, licence, version_key, homepage in DEPS:
            folder_path = os.path.join(deps_folder, folder)
            if version_key == "crossover":
                version = f"CrossOver {crossover} sources"
            elif version_key in lock:
                version = lock[version_key]
                if version not in sources_text:
                    warn(f"{folder} {version} (lock) is not what {sources_txt} names: rebuild the deps")
            else:
                version = version_key
            files = sorted(f for f in os.listdir(folder_path)) if os.path.isdir(folder_path) else []
            sources = [from_file(os.path.join(folder_path, f),
                                 f"scripts/build-finewine-deps.sh: share/licenses/{folder}/{f}") for f in files]
            sources.append(from_file(sources_txt, "scripts/build-finewine-deps.sh: share/licenses/SOURCES.txt"))
            P.append(project(pid, name, "media", licence, sources, version=version, homepage=homepage,
                             note=None if files else "No licence folder from the deps script."))
    else:
        warn("no licence folder from scripts/build-finewine-deps.sh (build/finewine-deps or a packaged "
             "runtime): the media libraries are listed without texts")
        for folder, pid, name, licence, version_key, homepage in DEPS:
            P.append(project(pid, name, "media", licence, [], version=lock.get(version_key, version_key),
                             homepage=homepage, note="Licence folder from scripts/build-finewine-deps.sh not found."))

    # The Steam bridge.
    proton = lock["STEAM_BRIDGE_PROTON_COMMIT"]
    P.append(project("lsteamclient", "lsteamclient (Steam bridge)", "steam", "Steamworks SDK licence",
                     [from_repo("runtime-extras/steam-bridge/lsteamclient/LICENSE")], commit=proton,
                     homepage="https://github.com/ValveSoftware/Proton/tree/" + proton + "/lsteamclient",
                     note="Valve's lsteamclient from Proton at this commit, with FineWine's changes."))
    P.append(project("proton", "Proton", "steam", "BSD-3-Clause",
                     [from_github("ValveSoftware/Proton", proton, "LICENSE")], commit=proton,
                     homepage="https://github.com/ValveSoftware/Proton"))
    P.append(project("steam-helper", "steam.exe helper (Steam bridge)", "steam", "BSD-3-Clause",
                     [from_repo("runtime-extras/steam-bridge/steam-helper/LICENSE")],
                     homepage="https://github.com/ValveSoftware/Proton",
                     note="From Proton's steam_helper, with the macOS port from NotProton."))
    P.append(project("openvr", "OpenVR headers (Steam bridge)", "steam", "BSD-3-Clause",
                     [from_github("ValveSoftware/openvr", lock["STEAM_BRIDGE_OPENVR_COMMIT"], "LICENSE")],
                     commit=lock["STEAM_BRIDGE_OPENVR_COMMIT"], homepage="https://github.com/ValveSoftware/openvr"))
    P.append(project("valve-wine", "Valve's Wine (heap.h)", "steam", "LGPL-2.1-or-later",
                     [from_github("ValveSoftware/wine", lock["STEAM_BRIDGE_VALVE_WINE_COMMIT"], "COPYING.LIB"),
                      from_github("ValveSoftware/wine", lock["STEAM_BRIDGE_VALVE_WINE_COMMIT"], "LICENSE")],
                     commit=lock["STEAM_BRIDGE_VALVE_WINE_COMMIT"], homepage="https://github.com/ValveSoftware/wine"))

    # mtld3d's Rust crates.
    P.extend(crate_projects(lock))
    return P, head


def gitmodules(tree, commit, repo):
    """{submodule path: "owner/name" on GitHub} from .gitmodules at commit (local tree, else GitHub)."""
    data = git_show(tree, commit, ".gitmodules") if os.path.isdir(tree) else None
    if data is None:
        data = download(github_raw(repo, commit, ".gitmodules"))
    modules, path = {}, None
    for line in (data or b"").decode().splitlines():
        line = line.strip()
        if line.startswith("path"):
            path = line.split("=", 1)[1].strip()
        elif line.startswith("url") and path:
            match = re.search(r"github\.com[/:]([^/]+/[^/.]+?)(?:\.git)?/?$", line.split("=", 1)[1].strip())
            if match:
                modules[path] = match.group(1)
    return modules


def nested_submodule(tree, commit, repo, path):
    """(GitHub repository, commit) of a submodule, possibly inside another submodule, as the
    superproject at commit pins it."""
    while True:
        modules = gitmodules(tree, commit, repo)
        for sub_path in sorted(modules, key=len, reverse=True):
            if path == sub_path or path.startswith(sub_path + "/"):
                sub_repo = modules[sub_path]
                sub = (submodule_commit(tree, commit, sub_path) if os.path.isdir(tree) else None) \
                    or github_submodule_commit(repo, commit, sub_path)
                if not sub:
                    return sub_repo, None
                if path == sub_path:
                    return sub_repo, sub
                tree, commit, repo = os.path.join(tree, sub_path), sub, sub_repo
                path = path[len(sub_path) + 1:]
                break
        else:
            return None, None


def from_crossover_archive(archive, member, version):
    def fetch():
        with tarfile.open(archive, "r:gz") as tar:
            try:
                return tar.extractfile(member).read()
            except KeyError:
                return None
    return Source(os.path.basename(member), fetch,
                  f"https://media.codeweavers.com/pub/crossover/source/crossover-sources-{version}.tar.gz: {member}")


def crate_projects(lock):
    """A project for each crate mtld3d's unix/Cargo.lock pins (its Mac side, mtld3d.so)."""
    commit = lock["MTLD3D_COMMIT"]
    data = download(github_raw("athei/mtld3d", commit, "unix/Cargo.lock"))
    if not data:
        warn("mtld3d's unix/Cargo.lock could not be read: its Rust crates are not listed")
        return []
    crates, current = [], {}
    for line in data.decode().splitlines() + ["[[package]]"]:
        if line.strip() == "[[package]]":
            if current.get("checksum"):
                crates.append(current)
            current = {}
            continue
        match = re.match(r'^(name|version|checksum|source) = "(.*)"$', line.strip())
        if match:
            current[match.group(1)] = match.group(2)
    projects = []
    for crate in crates:
        name, version = crate["name"], crate["version"]
        url = f"https://static.crates.io/crates/{name}/{name}-{version}.crate"
        archive = download(url)
        sources, licence, note = [], "see Cargo.toml", None
        if archive is None:
            note = "The crate could not be downloaded."
        elif hashlib.sha256(archive).hexdigest() != crate["checksum"]:
            note = "The crate downloaded does not have the checksum Cargo.lock pins; left out."
            warn(f"{name} {version}: checksum mismatch")
        else:
            with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
                top = f"{name}-{version}/"
                members = {m.name[len(top):]: m for m in tar.getmembers() if m.name.startswith(top) and m.isfile()}
                toml = members.get("Cargo.toml")
                if toml is not None:
                    text = tar.extractfile(toml).read().decode("utf-8", "replace")
                    found = re.search(r'^license\s*=\s*"([^"]+)"', text, re.M)
                    if found:
                        licence = found.group(1)
                    elif re.search(r'^license-file\s*=', text, re.M):
                        licence = "see licence file"
                for path in sorted(members):
                    if "/" in path:
                        continue
                    if re.match(r"(?i)^(licen[cs]e|copying|unlicense|notice|copyright)", path):
                        sources.append(Source(path, (lambda m=members[path], t=archive: crate_member(t, m)),
                                              f"{url} (sha256 {crate['checksum'][:16]}…): {path}"))
            if not sources:
                note = f"The crate has no licence file; its Cargo.toml says {licence}."
        projects.append(project(f"crate-{name}-{version}", f"{name} {version}", "crates", licence, sources,
                                version=version, homepage=f"https://crates.io/crates/{name}/{version}", note=note))
    return projects


def crate_member(archive, member):
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        return tar.extractfile(member.name).read()


# --- writing ---------------------------------------------------------------------------------

def safe_name(text):
    return re.sub(r"[^A-Za-z0-9._+-]+", "-", text).strip("-")


def render(projects, head, lock_sha):
    """{relative path: bytes} for everything in the Licenses folder."""
    files, by_hash, out_projects = {}, {}, []
    for entry in projects:
        written = []
        for source in entry.pop("sources"):
            data = source.fetch()
            if data is None:
                warn(f"{entry['name']}: {source.title} not found ({source.origin})")
                continue
            digest = hashlib.sha256(data).hexdigest()
            path = by_hash.get(digest)
            if path is None:
                path = f"texts/{safe_name(entry['id'])}--{safe_name(source.title)}.txt"
                files[path] = data
                by_hash[digest] = path
            written.append({"title": source.title, "path": path, "origin": source.origin})
        if not written and not entry.get("note"):
            entry["note"] = "The licence file could not be found."
        entry["files"] = written
        out_projects.append({k: v for k, v in entry.items() if v is not None})
    manifest = {"format": 1, "lockSHA256": lock_sha, "finewineCommit": head, "projects": out_projects}
    files["licenses.json"] = (json.dumps(manifest, indent=2, ensure_ascii=False) + "\n").encode()
    return files


def main():
    global OFFLINE
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--deps-licenses", help="the licence folder build-finewine-deps.sh wrote")
    parser.add_argument("--offline", action="store_true", help="use build/license-cache only")
    parser.add_argument("--check", action="store_true", help="exit 1 if the folder is out of date")
    args = parser.parse_args()
    OFFLINE = args.offline

    lock = read_lock()
    with open(LOCK_PATH, "rb") as handle:
        lock_sha = hashlib.sha256(handle.read()).hexdigest()
    projects, head = build_projects(lock, deps_licence_folder(args.deps_licenses))
    files = render(projects, head, lock_sha)

    existing = {}
    for root, _, names in os.walk(OUT):
        for name in names:
            full = os.path.join(root, name)
            with open(full, "rb") as handle:
                existing[os.path.relpath(full, OUT)] = handle.read()
    if args.check:
        # The commit it was made at changes with every commit; compare without it.
        strip = lambda blob: re.sub(rb'"finewineCommit": "[^"]*"', b"", blob)
        same = existing.keys() == files.keys() and all(strip(existing[k]) == strip(files[k]) for k in files)
        print("licences are up to date" if same else "licences are out of date: run scripts/collect-licenses.py")
        return 0 if same else 1

    for stale in set(existing) - set(files):
        os.remove(os.path.join(OUT, stale))
    for path, data in files.items():
        full = os.path.join(OUT, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "wb") as handle:
            handle.write(data)
    missing = [p["name"] for p in json.loads(files["licenses.json"])["projects"] if not p["files"]]
    print(f"{len(projects)} projects, {len(files) - 1} texts in {os.path.relpath(OUT, REPO)}")
    if missing:
        print("without a licence file: " + ", ".join(missing))
    if WARNINGS:
        print(f"{len(WARNINGS)} warning(s), see above")
    return 0


if __name__ == "__main__":
    sys.exit(main())
