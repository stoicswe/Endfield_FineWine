# 46 — HDR on an EDR Mac screen, for every swapchain path

**Built 2026-12-04. Checked at the layer level in a test runtime, not yet tried in a game.**

> [!NOTE]
> **Status (2026-12-10):** all five patches below were committed in `6e01005` (2026-12-04,
> PR #147); runtime 0116 was carried onto Wine 12.0-rc1 ([doc 54](54-wine-12-rebase.md)). The repo
> records no game test or on-screen check since. The last "Not verified" item (packaged runtime
> not rebuilt) is out of date: runtimes are now built from the committed patches and published
> as release assets ([doc 56](56-runtime-releases-and-upgrades.md)).

Patches:

| Patch | Path it fixes |
|---|---|
| `patches/dxmt/0018-d3d11-dxmt-hdr-keeps-its-brightness-and-is-tone-mapped-to-the-screen.patch` | Direct3D 10/11 through DXMT |
| `patches/moltenvk/0009-hdr-swapchains-get-hdr10-metadata-so-macos-tone-maps-them.patch` | Vulkan and Direct3D 12 (vkd3d) on MoltenVK |
| `patches/kosmickrisp/0039-wsi-metal-kk-hdr10-swapchains-get-edr-and-hdr-metadata-with-the-right-scale.patch` | Vulkan and Direct3D 12 (vkd3d-proton) on KosmicKrisp |
| `patches/vkd3d-proton/0012-vkd3d-the-instance-enables-swapchain-colorspace-so-hdr-swapchains-are-possible.patch` | Direct3D 12 through vkd3d-proton |
| `patches/runtime/0116-dxgi-d3d12-win32u-hdr-swapchains-and-an-hdr-output-on-an-edr-mac-screen.patch` | Direct3D 12 through Wine's DXGI (also `winedxgi.dll`), WineD3D's Direct3D 11, win32u display info |

## The report

With HDR turned on in a game, the picture looked washed out: flat, dim, greyish colours. The developer then asked for HDR to work on every render and swapchain path, not only the one in use.

## How macOS shows HDR

A `CAMetalLayer` shows HDR when it has an HDR `colorspace` (`kCGColorSpaceITUR_2100_PQ` for HDR10, `kCGColorSpaceExtendedLinearSRGB` for scRGB) and `wantsExtendedDynamicRangeContent = YES`. Without EDR, macOS squeezes the PQ signal into SDR, which is exactly a washed-out picture.

- PQ 100 nits, and 1.0 in an extended-linear layer, is shown at the screen's SDR white. The screen can go up to its *current* headroom (`NSScreen.maximumExtendedDynamicRangeColorComponentValue`). That headroom changes with the brightness setting and with what is on screen. On the test Mac (M3, built-in XDR screen) the potential headroom is 16 and the current one was 1.2 in a normal desktop, rising to about 4.0 once an EDR layer was up.
- Without `EDRMetadata`, anything above the current headroom is clipped. With `CAEDRMetadata HDR10MetadataWithDisplayInfo:contentInfo:opticalOutputScale:`, macOS tone-maps it to the screen. Apple's header says `opticalOutputScale` is the nits that a linear 1.0 stands for. It is 10,000 for normalized PQ and 80 for scRGB, whose 1.0 is 80 nits on Windows.
- scRGB's 1.0 is 80 nits on Windows, and Windows' SDR white is 80 nits by default. So a game that puts its paper white at 1.0 expects it to look like SDR white.

## What CrossOver does

CrossOver 26.3's open code does nothing for HDR. D3DMetal (closed) appears only to tag the layer with the PQ or extended-linear colour space and turn EDR on. It sets no metadata and does no rescaling. That supports the approach taken here: tag the layer correctly, keep the game's levels, and let macOS (or a highlight-only tone map) fit them to the screen.

## What was wrong, path by path

| Path | Before | Effect |
|---|---|---|
| DXMT (D3D10/11) | The present shader multiplied every HDR frame by current ÷ potential headroom (1.2 ÷ 16 here). Its tone mapping lifted blacks to 1 nit. SetHDRMetaData returned before using the metadata. | Paper white at a fraction of SDR white, greyish blacks: the washed-out look. |
| MoltenVK | The layer colour space and EDR were right. Metadata from vkSetHdrMetadataEXT was built with `opticalOutputScale: 1` (1.0 = 1 nit) and was applied even to SDR swapchains. Without game metadata it set none at all, so highlights were clipped. | scRGB near black once a game sent metadata. Clipped highlights. |
| KosmicKrisp | EDR was turned on only for float formats. An HDR10 swapchain in A2B10G10R10 got PQ with EDR off. Same 1-nit metadata scale. | HDR10 squeezed into SDR: washed out. |
| vkd3d-proton | The instance never enabled `VK_EXT_swapchain_colorspace`. | KosmicKrisp listed only sRGB, so every HDR CheckColorSpaceSupport said no. No HDR at all. |
| Wine DXGI, D3D12 (vkd3d) | The swapchain accepted only sRGB and always made an sRGB Vulkan swapchain. SetHDRMetaData was a stub. Wine's GetDesc1 always reported SDR. Meanwhile DXMT's factory told games the screen was HDR10. | A game that believed the screen and rendered PQ got it shown as sRGB: washed out. |
| WineD3D, D3D11 | CheckColorSpaceSupport/SetColorSpace1 were stubs that claimed support. | A game would render PQ into an sRGB window. |
| win32u | `DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL` was not answered. | Games that read the SDR white level got an error. |
| Direct3D 9 (WineD3D, DXVK, mtld3d) | No HDR API exists. | Nothing to do. |

## What the patches change

- **DXMT 0018.** HDR frames keep their levels (scale 1; scRGB × 0.8 so its 80-nit 1.0 lands on the Mac's 100-nit white). Only highlights above current headroom × 100 nits are tone-mapped, with the BT.2408 EETF on the brightest channel and the ratio applied to all three, and black stays black. The content peak is the one the game was told (potential headroom × 100 nits), or MaxCLL / max mastering luminance from its HDR10 metadata, which SetHDRMetaData now passes on. MetalFX upscaling of float back buffers uses the HDR colour mode.
- **MoltenVK 0009.** HDR swapchains (PQ, scRGB, BT.2020 linear) get default HDR10 `EDRMetadata` from the start, so macOS tone-maps instead of clipping. Game metadata uses scale 80 for extended-linear layers and 10,000 otherwise, and is ignored for SDR swapchains. MetalFX upscaling of float formats uses the HDR mode.
- **KosmicKrisp 0039.** PQ and HLG get EDR in any format. HDR swapchains get default metadata. The scale is fixed the same way. MetalFX takes float input in HDR mode.
- **vkd3d-proton 0012.** `VK_EXT_swapchain_colorspace` is an optional instance extension.
- **Runtime 0116.**
  - Wine's D3D12 swapchain supports HDR10 (G2084_P2020) and scRGB (G10_709) when the Vulkan surface lists them. A colour-space change recreates the Vulkan swapchain on the present worker thread. SetHDRMetaData reaches `vkSetHdrMetadataEXT`.
  - d3d12 enables `VK_EXT_swapchain_colorspace` and `VK_EXT_hdr_metadata` when present.
  - Wine's GetDesc1 reports HDR10 (P3 primaries, 1000 nits peak, 600 full frame) when win32u says advanced colour is on for that screen. That is the Mac driver's "this screen can show EDR".
  - WineD3D's Direct3D 11 swapchain now says it presents sRGB only, so games stay SDR there instead of sending PQ into an sRGB window.
  - win32u answers the SDR white level: 100 nits on an EDR screen.

## Testing

`FINEWINE_HDR_LOG=1` makes the DXMT, MoltenVK and KosmicKrisp layers print `finewine-hdr: ...` lines with the colour space, pixel format, EDR and metadata they gave the layer.

`tests/runtime/hdr-swapchain.c` (`hdr-swapchain.exe d3d11|d3d12 [seconds]`) reads the output's GetDesc1. Then, for HDR10 (R10G10B10A2 + PQ) and scRGB (RGBA16F + G10), it checks support, sets the colour space and HDR10 metadata, and presents a 100-nit grey ten times. It prints `<mode>: presented hdr|sdr` and `hdr-swapchain: ok`, or `hdr-swapchain: sdr output` on an SDR screen. `scripts/test-finewine-runtime.sh` runs it on every path and checks the log lines. The whole block is skipped when the screen is not HDR. The test is short on purpose: no long GPU runs.

Results in a test copy of the runtime on the M3 (arm64, x64 and 32-bit x86 programs):

| Path | Output reported | Swapchain |
|---|---|---|
| DXMT D3D11 | HDR10, 1600 nits | PQ layer (RGB10A2) and scRGB layer (RGBA16F), EDR on |
| WineD3D D3D11 | HDR10 | says sRGB only, stays SDR (as intended) |
| D3D12, vkd3d + MoltenVK, DXMT or Wine DXGI front | HDR10, 1000 nits | PQ with metadata scale 10,000; scRGB with scale 80 |
| D3D12, vkd3d-proton + KosmicKrisp (macOS 26) | HDR10 | PQ on RGB10A2 with EDR on and metadata |

`d3d12-clear` (builtin, DXMT, KosmicKrisp) and `d3d11-window` still pass.

## Not verified

- Not tried in any game. No one has looked at the picture on screen yet: screen capture was not available during the work.
- Wine's DXGI reports a fixed 1000-nit peak. DXMT reports potential headroom × 100 (1600 here). A D3D12 game on the DXMT front can see 1600 from the factory's output and 1000 from the swapchain's.
- Whether macOS tone-mapping with default metadata looks better than DXMT's own highlight tone map has not been compared by eye.
- HDR with the swapchain switching between windowed and full screen, and on external HDR monitors, is untested.
- The packaged runtime has not been rebuilt with these patches yet.
