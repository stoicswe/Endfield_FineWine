# What was taken over from Proton

Status on 2026-11-23: **in progress.** This page lists what Proton has that FineWine now has,
what it has that cannot work on a Mac, and what is still to do.

> [!NOTE]
> **Status (2026-12-10):** runtime 0058–0060, FEX 0015, `GameFixes.swift`, SDL2 and the media
> libraries are in the repo. Changed since: Direct3D 12 can now run on vkd3d-proton (with
> KosmicKrisp, [37](37-kosmickrisp-and-vkd3d-proton.md)), so the "Not possible" line about it is
> out of date; runtime 0083 added the VP9 decoder transform and `.webm` handler listed under
> "Still to do" ([36](36-fixes-from-siliconium-and-macgamefix.md#vp9-and-webm-in-media-foundation-runtime-patch-0083-ogg));
> `media-wm.c` and `media-vp9.c` are now in `scripts/test-finewine-runtime.sh`. The runtime is now
> Wine 12.0-rc1, so "Wine 11.21" below means the version read at the time. Source archives are
> still not attached to releases, and no controller or game video is recorded as tried.

**Contents:** [Can a game be told it is on Proton?](#can-a-game-be-told-it-is-on-proton) ·
[Compatibility switches](#compatibility-switches-runtime-patch-0058) ·
[Known fixes for games](#known-fixes-for-games-the-app) ·
[The processor count](#the-processor-count-fex-patch-0015) · [The Steam helper](#the-steam-helper) ·
[Not possible on a Mac](#not-possible-on-a-mac) ·
[Single-game cases](#single-game-cases-runtime-patch-0059) ·
[Controllers](#controllers-sdl2) · [Media playback](#media-playback-gstreamer-runtime-patch-0060) ·
[Still to do](#still-to-do)

Update 2026-12-04: Valve's changes up to its December 2026 branches (DEATH STRANDING 2's
throttle and runtime 0119-0125) are in [48-proton-update-2026-12.md](48-proton-update-2026-12.md).

## Can a game be told it is on Proton?

No, because Proton has no name of its own that a game asks for. A game finds out where it runs
in one of four ways:

| How | What Proton does | FineWine |
|---|---|---|
| The Steam client | Its `steam.exe` helper and `lsteamclient` connect the game to the real Steam client | The Steam bridge does the same with the Mac's Steam client ([`runtime-extras/steam-bridge`](../../runtime-extras/steam-bridge)); a stand-in covers games not started by Steam (page 24) |
| Environment variables | `SteamGameId`, `SteamAppId`, `STEAM_COMPAT_*` | Passed on from Steam for games Steam starts |
| Looking for Wine | Nothing by default; a per-program option hides Wine's functions | Prefix setting "Hide Wine from programs" (below) |
| Anti-cheat | Easy Anti-Cheat and BattlEye ship Linux libraries that Proton loads | **Not possible.** Those are Linux programs that talk to the Linux kernel |

So "works on Proton" mostly means "works on Wine with Proton's fixes", and the way there is
to have the fixes. A game whose anti-cheat needs Proton's runtime will not run, whatever it is
told.

## Compatibility switches (runtime patch 0058)

Switches for programs that depend on a detail of Windows or of the machine. They are read
from the environment under the names Proton uses, so a setting known to help a game on Proton
can be put in a prefix's or a program's variables as it is.

| Variable | What it does |
|---|---|
| `WINE_HEAP_DELAY_FREE=1` | Freed memory is kept for a while before it is reused, for programs that read memory they have just freed |
| `WINE_HEAP_ZERO_MEMORY=1` | Memory is handed out zeroed, for programs that read memory they never wrote |
| `WINE_HEAP_TOP_DOWN=1` | Heaps are placed from the top of the address space down |
| `WINE_CPU_TOPOLOGY=n` | No more than n processors are reported. Proton also pins the program to chosen processors; macOS has no way to do that, so only the count is used |
| `WINE_RAM_REPORTING_BIAS=n` | n megabytes less memory is reported than there is |
| `WINE_DISABLE_SFN=1` | Files have no 8.3 short names |
| `WINE_BLOCK_HOSTS=a;b` | Host names under `a` or `b` are not found |
| `FINEWINE_HIDE_WINE_EXPORTS=1` | Programs do not find `wine_get_version` and its two siblings in ntdll. Prefix setting "Hide Wine from programs", off by default |

Not taken over: `WINE_SIMULATE_WRITECOPY` (it builds on Proton's tracking of write-copy pages,
which this Wine does not have), `WINE_LARGE_ADDRESS_AWARE` (32-bit programs here already have
the whole 4 GB), and the switches for Linux's synchronisation, window system and NVIDIA
libraries.

Tested by `tests/runtime/compat-switches.c` for ARM64, x64 and 32-bit programs, with the
switches and without.

## Known fixes for games (the app)

Proton's launch script has a table of games that need one of the switches. FineWine has the
same table (`GameFixes.swift`) and applies it by itself when it knows the game's Steam app id:

- for a game Steam started, the id Steam gave;
- otherwise from a `steam_appid.txt` beside the program or up to two folders above, or from
  the Steam library the game is installed in.

What the table holds: 8 games with delayed heap free, 3 with zeroed heap memory, 2 with
top-down heaps, 19 with a processor limit, 56 whose OpenSSL must not use the processor's SHA
instructions, and 8 that need their own copy of a system library used first.

A prefix's or a program's own variables override the table. Prefix setting "Known fixes for
games", on by default.

## The processor count (FEX patch 0015)

Found while testing the processor limit: x64 and 32-bit programs were told of one processor
more than the Mac has (9 on an 8-core Mac). FEX replaced Wine's count with its own plus one.
Programs that pin a thread to the last processor asked for one that does not exist. Fixed;
the count is now Wine's, so it also follows `WINE_CPU_TOPOLOGY`.

## The Steam helper

Proton starts every game through a helper named `steam.exe`. FineWine has two:

- **For games Steam starts**, a port of Proton's helper (in the Steam bridge). It was an older
  version; it now also sets the flag that stops Xbox Game Studios titles running
  `GamingRepair.exe` (about 20 seconds, and it cannot succeed), puts back the EA app's folder
  link when the EA updater left it missing, and gives the game `SteamPath` and
  `ValvePlatformMutex`.
- **For games not started by Steam**, the stand-in (page 24). It now also writes Steam's list of
  game libraries, sets the same `GamingRepair` flag for a numeric id, and answers the
  start-up handshake of programs wrapped in Steam's own copy protection.

## Not possible on a Mac

- Easy Anti-Cheat's and BattlEye's Proton runtimes.
- Proton's synchronisation (fsync, ntsync): Linux kernel features. FineWine has MSync.
- The full-screen and FSR hack: tied to Linux's window system. FineWine has MetalFX upscaling.
- Virtual reality (OpenVR, OpenXR).
- DXVK and vkd3d-proton for Direct3D 10 to 12: FineWine uses DXMT and MoltenVK.

## Single-game cases (runtime patch 0059)

Proton's Wine does something different for one game in about forty places, told by the Steam
app id. Twelve of them, for thirteen games, do not depend on Linux and are now in FineWine's
Wine, each a few lines beside the code it changes:

| Game (Steam app id) | What is different for it |
|---|---|
| VRChat (438100) | Sending on a UDP socket succeeds when the network is unreachable, as on Windows |
| Far Cry 4 (298110), The Witcher 3 (292030) | No new search for controllers on every call about one that is not there |
| TouHou Makuka Sai (882710, 1031480) | GDI+ measures a lone line break as a space |
| 1416260 | Direct2D ignores the text rendering parameters it sets |
| Skyrim Special Edition (489830) | The game and its launcher start DPI aware |
| 1364780 | Cryptographic key containers are not kept between runs |
| 2767030 | Its launcher page has queued messages dispatched before a navigation |
| 3600700 | DirectDraw's gamma ramp is ignored |
| STAR WARS Starfighter (32350) | Direct3D 8 reports multisampling as unavailable |
| Guilty Gear XX Accent Core Plus R (348550) | A change in what the "application activated" message names |
| 563560 | Fonts are not hinted |
| 39210 | Its launcher page gets the newest document mode |

Left out: the cases for Linux's window systems and Proton's full-screen hack, the OpenGL
ones (they are about Linux's drivers), the ones in parts FineWine does not have, and three
that reach deeper than a few lines (Darksiders' audio buffers, .NET assembly search, a fake
network adapter for Forza Horizon 4).

None of these games was run. One case is checked by a test with its id and without
(`tests/runtime/game-cases.c`); the rest were compiled and read against Proton's code.

## Controllers (SDL2)

Proton reads controllers through SDL2. Wine then shows each one to Windows programs in one
standard layout, so a PlayStation or a Switch controller works in a game that only knows the
Xbox one. FineWine's runtime was built without SDL2 and read controllers through macOS's own
HID support, each in its own layout.

The runtime now includes SDL2 2.32.10, built from libsdl.org's source with only its controller
parts (no video, audio or rendering; 1.2 MB), for the same oldest macOS as the rest. Wine's
controller service starts on it.

- **Checked:** the library is in the runtime, Wine finds it, and its controller service runs on
  it; the full test suite passes with it.
- **Not checked:** an actual controller. None was connected when this was done.
- **Not taken over:** Proton's Steam Input handling, which is about the virtual controllers the
  Linux Steam client makes.

## Media playback (GStreamer, runtime patch 0060)

Proton's video and audio support runs on GStreamer with FFmpeg. FineWine's runtime had no
GStreamer at all, so Media Foundation and DirectShow could open nothing.

The runtime now includes GStreamer 1.24.4 and GLib 2.78, built from the sources in CrossOver's
archive. What a Mac can decode is decoded by **macOS itself** (GStreamer's applemedia plugin,
on VideoToolbox and AudioToolbox). What it cannot is decoded by **FFmpeg 6.1.6**, through
GStreamer's libav plugin, built with only the decoders games' videos need (LGPL 2.1, no GPL
parts). ASF files, the container of WMV and WMA, are split by asfdemux from gst-plugins-ugly
(its only plugin that is built). Ogg files, with Vorbis sound and Theora video, go through
GStreamer's own plugins (oggdemux, vorbisdec, theoradec) on **libogg 1.3.6, libvorbis 1.3.7 and
libtheora 1.2.0**, built from Xiph.org's release archives (BSD-style licences). About 36
plugins, plus the libraries; FFmpeg adds about 4.5 MB, the Xiph.org libraries and their three
plugins about 1.8 MB.

The table says which decoder is meant for each format. Only H.264 and AAC have been played
under Wine so far; the rest was checked with the dependencies' GStreamer on its own (see
below), or not at all where it says so.

| Format | Decoded by | Checked |
|---|---|---|
| H.264 video, AAC audio | macOS | under Wine |
| HEVC video, MP3 audio | macOS | no |
| MPEG-2 video | macOS's hardware decoder when the Mac has one, else FFmpeg (inside the media source only, see below) | no: Apple silicon may have no MPEG-2 hardware decoder |
| WMV 8 (WMV2), WMA 2 | FFmpeg | GStreamer alone |
| WMV 7 and 9 (WMV1, WMV3), VC-1, WMA 1, WMA Pro, Lossless and Voice | FFmpeg | WMA 1 with GStreamer alone; the rest no (no encoder to make a clip) |
| VP8 and VP9 video, Opus audio | FFmpeg | GStreamer alone |
| MPEG-1 video, MPEG-4 Part 2 (DivX, Xvid), Microsoft MPEG-4 v1-v3, H.263 | FFmpeg | GStreamer alone (not H.263) |
| Indeo 2-5, Cinepak, Microsoft Video 1, Microsoft RLE (old AVI cutscenes) | FFmpeg | Cinepak and Video 1 with GStreamer alone; Indeo no (no encoder) |
| MS and IMA ADPCM | GStreamer (adpcmdec) | GStreamer alone |
| Vorbis audio, Theora video (`.ogg` music, `.ogv` cutscenes) | GStreamer (vorbisdec, theoradec, on libvorbis and libtheora) | GStreamer alone |
| GSM 6.10, QuickTime IMA ADPCM, PCM, A-law, mu-law | FFmpeg or GStreamer | PCM only |
| Containers: ASF (WMV, WMA), MP4/MOV, Matroska and WebM, AVI, MPEG-TS/PS, FLV, WAV, Ogg | GStreamer | ASF, MP4, WebM, AVI, MPEG-PS and Ogg with GStreamer alone |

| Does not play | Why |
|---|---|
| Bink | Games decode it themselves with RAD's own DLL, not through Windows. |
| AV1 | gst-libav leaves FFmpeg's AV1 decoder out; it was not built. |

In Wine 11.21 there are two ways from a file to a decoder:

- **Inside the media source.** Media Foundation's source reader and Windows Media's
  IWMSyncReader open the file with a parser that puts a GStreamer decodebin behind every
  compressed stream, so what they hand out is already decoded (WMV and WMA as well as VP9 and
  Opus). decodebin tries the decoders in rank order and moves to the next one when a decoder
  refuses the stream.
- **Through a decoder of its own.** A game that builds its own graph uses Media Foundation's
  WMV and WMA decoder transforms or the matching DMOs: DirectShow's ASF reader feeding the WMV
  decoder DMO (Nioh), an IMFTransform made directly, XAudio2's xWMA, a WM reader set to
  compressed samples, and the Video for Windows Indeo codec (ir50_32). These go through Wine's
  wg_transform, which takes the first GStreamer element of rank MARGINAL or above that takes
  the format and has no second choice when that one fails. The WMV decoder checks this when it
  is made: Wine refuses to make it when GStreamer cannot turn WMV3 into I420.

Which decoder a file gets is decided by GStreamer's ranks: FFmpeg has no H.264, HEVC, AAC or
MP3 decoder in this build, so it never competes with macOS for them, and for MPEG-2 macOS's
hardware decoder ranks above FFmpeg's. For Ogg there is no choice to make: oggdemux, vorbisdec
and theoradec have rank primary, and gst-libav has no Vorbis or Theora decoder (it leaves
FFmpeg's out on purpose, for these). The vorbis and theora plugins also carry GStreamer's
encoders (gst-plugins-base builds both halves or neither), so libvorbisenc and libtheoraenc
come along; nothing in Wine uses them. Media Foundation has no handler registered for `.ogg`
or `.ogv`; its resolver should then fall back to the GStreamer media source (read in Wine 11.21's
code, not yet run), and DirectShow's GStreamer source filter should take any file (not
checked). gst-libav offers no FFmpeg demuxer for a container
GStreamer splits itself. The FFmpeg 6.1 series, not a newer one: gst-libav 1.24.4 does not
build against FFmpeg 7 or newer.

Wine's other FFmpeg user, winedmo (a media source on FFmpeg alone, chosen with
`HKCU\Software\Wine\MediaFoundation` `DisableGstByteStreamHandler=1`), finds the same
libraries when Wine is configured after the dependencies are built; FFmpeg's ASF, Matroska,
AVI, MP4, WAV, MPEG and MP3 demuxers are in the build for it. GStreamer stays the default.

The licences of every library the runtime carries from build/finewine-deps (GLib with PCRE2,
libffi, proxy-libintl and gvdb; GStreamer and its plugins; FFmpeg; GnuTLS, Nettle and GMP;
FreeType; SDL2) are in `<runtime>/share/finewine/licenses`, with `SOURCES.txt` naming each
source archive, its address and checksum. FFmpeg's folder also says how it was configured.
The sources are not attached to a release yet (see Still to do).

Packaging (and `archive`) stops when a Mac-side file in the runtime still names a library in
Homebrew or the build folder. The runtime built before FFmpeg was added has a winedmo.so
linked to Homebrew's FFmpeg; Wine has to be configured and built again before it can be
packaged.

Wine is told where the runtime's plugins are by itself (patch 0060), so no variable has to be
set, and a GStreamer the Mac happens to have is not mixed in.

- **Checked:** `tests/runtime/media.c` opens an MP4 with H.264 video and AAC audio through
  Media Foundation's source reader and gets a decoded 320x240 frame and decoded sound, as an
  ARM64 and as an x64 program; and an AAC file alone.
- **Checked outside Wine:** the dependencies' GStreamer, on its own (decodebin), decodes WMV2
  with WMA2 in ASF, VP9 with Opus and VP8 in WebM, MS MPEG-4 v3 and MPEG-4 Part 2 with WMA1 in
  AVI, Cinepak with IMA ADPCM and Microsoft Video 1 with MS ADPCM in AVI, and MPEG-1, each with
  the decoder expected (avdec_wmv2, avdec_vp9, adpcmdec and so on), and an H.264/AAC MP4 still
  through vtdec_hw and atdec. avdec_indeo2-5, avdec_cinepak, avdec_msvideo1 and avdec_msrle
  are registered.
- **Written, not yet run with Wine:** `tests/runtime/media-wm.c` reads a WMV (WMV2 and WMA2)
  and a WebM (VP9 and Opus) through Media Foundation's source reader, the WMV through Windows
  Media's IWMSyncReader as well, and the WMV's compressed samples through the WMV and WMA
  decoder DMOs (the wg_transform way, which Nioh uses).
- **Not checked:** a game's video, a DirectShow graph, 32-bit programs, HEVC, MPEG-2, WMV3 and
  VC-1 and Indeo (no encoder to make a clip with), long files, seeking.

Four small sources GLib needs are not in CrossOver's archive and are fetched when the
dependencies are built: PCRE2 10.42, libffi, proxy-libintl 0.4 and gvdb, each pinned in GLib's
own build files (libffi by branch only).

## Still to do

- Media playback: configure and build Wine again so that winedmo.so links the runtime's
  FFmpeg (packaging refuses the Homebrew-linked one), then run `tests/runtime/media-wm.c` (all
  three modes, and the Ogg files from `tests/runtime/make-ogg.c`) with the runtime, and try a
  game's WMV, VP9, Indeo and Theora videos and its Ogg music.
- Attach the source archives (CrossOver's, FFmpeg's, Nettle's, SDL2's, Xiph.org's) to each runtime
  release, so the sources are offered from the same place as the libraries, as FFmpeg's
  legal checklist advises; today SOURCES.txt points at the upstream addresses only.
- MPEG-2 on Apple silicon: find out whether vtdec_hw takes it. If it refuses, decodebin moves
  on to FFmpeg, but a decoder transform (wg_transform) would not.
- Media Foundation has no VP9 decoder transform registered and no `.webm` handler (MacGameFix
  found both); a game that asks for them before playing still stops. Opening a `.webm` by
  name should work: Wine 11.21's resolver falls back to GStreamer for an extension it has no
  handler for (read in its code; the suite's test checks it once it runs).
- A controller test with real hardware.
- The three single-game cases that reach deeper (Darksiders' audio, .NET assembly search, a
  fake network adapter for Forza Horizon 4).
