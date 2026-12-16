# 59 — Signing FineWine.app with a Developer ID and notarizing it

> **Status (2026-12-13).** Scripts and CI steps written. Signing the whole bundle with the
> hardened runtime was checked locally with an *Apple Development* certificate (the only one on
> the build Mac): the runtime test suite runs on the signed runtime, results below.
> Notarization itself is untested: it needs a *Developer ID Application* certificate, which
> does not exist yet. Uncommitted.

## Why

Builds have been signed ad hoc. macOS opens such an app only after right-click → Open (or
System Settings › Privacy & Security › Open Anyway), and every rebuild is a new app to TCC,
so folder permissions (Documents, Downloads) are asked for again. A Developer ID signature plus
notarization fixes both for anyone who downloads the app; a stable Apple Development signature
fixes the second on your own Macs.

## What signs what

| Piece | Script | Notes |
|---|---|---|
| Ad-hoc build (default) | `build-app.sh` | Unchanged: `codesign --sign -` on the app; the runtime keeps its ad-hoc signatures. |
| Real identity (`CODESIGN_ID` set) | `finewine-app/scripts/sign-app.sh` | Signs every Mach-O file inside out, with the hardened runtime and a secure timestamp. |
| Notarization (`NOTARIZE=1`) | `finewine-app/scripts/notarize-app.sh` | Zips, `notarytool submit --wait`, prints Apple's log if refused, staples, checks with `spctl`. |

`sign-app.sh` order: libraries (`.so`, `.dylib`) → plain executables (`wine`, `wineserver`,
`bin/*`, `finewine-presence`) → nested bundles deepest first (`FineWine Game.app`,
`FineWine Notifications.app`) → FineWine.app. It clears extended attributes first (codesign
refuses "detritus") and runs codesign eight at a time (each timestamp is a round trip to Apple).

Notarization rejects a bundle if any Mach-O inside it is unsigned, ad-hoc signed, missing a
timestamp, or (for executables) missing the hardened runtime, which is why signing the outer app
alone, as `build-app.sh` used to, is not enough.

## Entitlements

`finewine-app/Resources/Entitlements/wine.entitlements` goes on every executable of the runtime.
FineWine.app gets the hardened runtime and **no** entitlements (it sends no Apple Events: the
Steam tool's `osascript display alert` runs in osascript itself).

| Entitlement | Why Wine needs it |
|---|---|
| `cs.allow-unsigned-executable-memory` | PE images, FEX's translated code and programs that generate code are made executable without a Mac signature (runtime patch 0003 flips such pages RW ↔ RX). |
| `cs.allow-jit` | MAP_JIT memory. |
| `cs.disable-library-validation` | Mac-side libraries not signed by the same team (anything added to a runtime after it was signed). |
| `cs.allow-dyld-environment-variables` | FineWine sets `DYLD_FALLBACK_LIBRARY_PATH` for every program (`LaunchPlan.swift`). |

None of these is a restricted entitlement: they need no provisioning profile and are accepted
by the notary service. (CrossOver's `com.apple.developer.cross-architecture-support` is
restricted, and FineWine does not use it; see 20.)

## Things that keep working, and why

- **Per-program bundles** (runtime 0024/0147) are folders in the prefix with their own Info.plist
  and a *symbolic link* to the loader, so the loader's signature is the signed file's.
- **Shortcut apps** and **copies of the presence helper** are made on the user's Mac: no
  quarantine, so an ad-hoc signature (shortcuts) or a copied Developer ID one (presence helper)
  is enough.
- **Runtimes downloaded in Settings** stay ad-hoc signed. They are separate executables, not
  loaded into FineWine, and URLSession downloads are not quarantined.
- **The self-update check** runs `codesign --verify --deep --strict` on the new app; a
  Developer ID build passes it.

## Things that change

- The first Developer ID build is a new app to TCC: folder access is asked for once more. After
  that the permissions survive updates.
- `sample` still attaches to a hardened Wine process (checked), so `capture-hang.sh` and testers'
  samples keep working. A debugger (lldb) needs `get-task-allow`, which notarization forbids:
  debug with an ad-hoc build.
- The release notes in beta.yml, nightly.yml and release.yml still say the app is ad-hoc signed
  and needs right-click → Open. Change them once signed builds are published.

## Setting it up

### On your own Mac

1. Create a **Developer ID Application** certificate (needs the paid Apple Developer Program):
   Xcode › Settings › Accounts › your team › Manage Certificates › + › Developer ID Application.
   An Apple Development certificate signs and runs fine on your own Macs but cannot be notarized.
2. Save notary credentials once (an app-specific password from account.apple.com):
   ```bash
   xcrun notarytool store-credentials finewine-notary --apple-id <apple id> --team-id <team id>
   ```
3. Build:
   ```bash
   CODESIGN_ID="Developer ID Application" NOTARIZE=1 NOTARY_PROFILE=finewine-notary scripts/build-finewine.sh app
   ```
   `CODESIGN_ID` may be any unambiguous part of the certificate's name, or its SHA-1 from
   `security find-identity -v -p codesigning`. `sign-app.sh` and `notarize-app.sh` can also be
   run on their own on an already built app.

### In CI (beta, nightly, release)

Add these repository secrets (Settings › Secrets and variables › Actions). With none of them a
build is ad-hoc as before; with only the first two it is signed but not notarized (the job
warns). If the certificate secret holds no Developer ID Application identity (an Apple
Development certificate, say), the build is ad hoc and not notarized too, and the job warns,
naming the identities it did find: such a signature would not pass Gatekeeper.

| Secret | What |
|---|---|
| `MACOS_SIGNING_CERTIFICATE` | Keychain Access › the Developer ID Application certificate *with its private key* › Export… as .p12, then `base64 -i cert.p12 \| pbcopy`. |
| `MACOS_SIGNING_CERTIFICATE_PASSWORD` | The password chosen at export. |
| `NOTARY_KEY` | App Store Connect › Users and Access › Integrations › Team Keys › + (role Developer): the downloaded `AuthKey_….p8` file's text. |
| `NOTARY_KEY_ID` | That key's id. |
| `NOTARY_ISSUER` | The issuer id shown above the key list. |

`build-finewine-full.yml` imports the certificate into a keychain of its own, builds with its
SHA-1 as `CODESIGN_ID` (so the smoke check starts the signed runtime), notarizes after the smoke
check, zips, and deletes the keychain. The callers pass the five secrets explicitly rather than
`secrets: inherit`, so the build job never sees the Discord/Bluesky tokens.

## Verified (2026-12-13, Apple Development certificate, hardened runtime)

Signed a copy of the built app with `sign-app.sh` (31 s for the whole bundle), then ran
`scripts/test-finewine-runtime.sh` on its runtime: **146 checks pass, 13 fail, none because of
the signature**:

- 10 shader-overlay checks: the overlay is switched off in the FineWine settings on the test Mac
  (`ShaderOverlayDetail = off`), which makes them fail with any signature.
- "the runtime has no DXVK": this local runtime was built without `build-dxvk.sh`.
- "a program's bundle has an identifier of its own": the suite read `NULL` 5 s after the first
  start in a fresh prefix; checked by hand on the same signed runtime, the process runs as
  `org.finewine.program.Cool-Game-Deluxe-…` from its own bundle. Timing, not the signature.

Among the passes: wineboot, ARM64 and 32-bit console programs, generated code (written then
executable, RWX, rewritten in place), x64 under FEX (threads, exceptions, self-modifying code),
suspending a spinning x64 thread and reading its registers, the hang snapshot reading another
process, Vulkan/D3D12 through MoltenVK and KosmicKrisp, D3D11 through DXMT, MSync, the game
loader bundle, per-program bundles and the Steam stand-in.

Not checked: FineWine.app itself started from the signed bundle and running a game, a real
game under the hardened runtime, notarization and stapling, and the CI steps (they run only
once the secrets exist).
