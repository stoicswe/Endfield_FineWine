# Game keys with a Chinese input method

Status on 2026-12-08: **Genshin still froze with 0061 and 0114. Runtime patch 0140 caps the wait for
the Mac input method at 250 ms (built, uncommitted, not tried with a game).** Earlier fixes (0061,
0114) were checked by a test program only.

> [!NOTE]
> **Status (2026-12-10):** all of these are committed: 0061 (2026-11-28), 0114 (2026-12-04),
> 0140–0143 (2026-12-08), 0144–0146 (2026-12-10, commit c64b1fe). None is confirmed with a game;
> `tests/runtime/raw-mouse.c` needs the Accessibility permission and was not run on 2026-12-10.

## What was reported

Keyboard controls did not work in HoYoverse games (Genshin Impact, Zenless Zone Zero) or in
Palworld. Typing into login and chat fields failed as well. The main reporter's Mac is in
Chinese.

## What it was

The keyboard layout itself was fine: W, A, S and D map to the right keys under U.S., ABC,
Pinyin, AZERTY and QWERTZ, and the system language plays no part. The problem was the **input
method**.

1. When the selected macOS input source is a Chinese input method (Pinyin, Shuangpin, Wubi,
   Sogou, WeType…), the Mac driver tells Windows programs the keyboard layout is Chinese, which
   Windows treats as an input-method layout (`dlls/winemac.drv/keyboard.c`).
2. Wine's built-in input method then claimed every key except the modifiers, releases included.
   It did not check whether the program had switched the input method off, and never asked the
   Mac whether its input method wanted the key (`dlls/imm32/ime.c`, the "TODO: should be
   ctx->fOpen").
3. The game's key messages carried `VK_PROCESSKEY` (0xE5) instead of the key. The real key only
   came back if the game called `TranslateMessage` and Pinyin did not keep the letter.

This was upstream Wine 11.21 behaviour, not a FineWine change. CrossOver does not have it: it
asks the Mac first.

## The fix

As on Windows, a key goes to the input method only when the input method takes it:

- imm32 asks only while the input method is open, and never for modifiers.
- The Mac driver hands the key to macOS's input method **before the game sees it** and reports:
  not taken (the game gets the key), taken (the game gets `VK_PROCESSKEY` and the text follows),
  or "typed as it is", which is what Pinyin does in its English mode (the game gets the key).
- A key the input method takes without changing its text leaves the game's composition alone,
  and text committed on a key the input method passes on (Korean input on Return) reaches the
  game before the key.

Two other bugs were fixed at the same time:

- An operator-precedence mistake made any keyboard-layout change a program asked for select the
  Mac's first input source (`macdrv_ActivateKeyboardLayout`).
- FineWine's Command shortcuts (patch 0022) swallowed the release of A, Z, X, C or V when it
  came while Command was held, so a key pressed before Command stayed held in the game.

## Tests

`tests/runtime/ime-keys.c` presses W and A in a window with the Chinese layout forced inside
Wine and no display driver, so the Mac's input sources are never touched. It is part of
`scripts/test-finewine-runtime.sh`.

| How the program handles keys | Before | Now |
|---|---|---|
| passes them to `TranslateMessage` | 0xE5 first, then the key | the key |
| reads key messages directly | only 0xE5; the keys were lost | the key |
| switches the input method off | 0xE5 first, then the key | the key |
| detaches the window from the input method | the key | the key |

## Follow-up: Genshin froze on a key press (runtime patch 0114)

Reported 2026-12-03 with 0061 in place, on a Mac in Chinese with a Chinese input method: Genshin
froze for good on the first key press (music went on, then stopped; Force Quit needed), and in
Petit Planet keys turned the character but it did not walk. The game's log stops a moment after
macOS logged `error messaging the mach port for IMKCFRunLoopWakeUpReliable` (it could not reach
the input method), and the voice library's audio timed out about 15 s later.

Comparing with CrossOver 26.3: both decide which keys the input method takes the same way. The
difference is how its text gets back. In Wine 11.21 (and so in 0061) the Mac driver's
`insertText`/`setMarkedText` run on the macOS main thread and call into win32u from there. That
thread is not a Wine thread. When the input method answers late, outside the key hand-over,
win32u posted a window message from it. CrossOver instead posts an `IM_SET_TEXT` event to the
window's thread and handles it right after the key. Patch 0114 does the same; the suspected
freeze cannot happen any more, but this was not confirmed with the reporter's setup.

Petit Planet's symptom fits Pinyin's Chinese mode taking W/A/S/D for its own typing, which is
how Windows and CrossOver behave too: switch to English mode (or ABC) while playing. Not
confirmed either.

## Second follow-up: still frozen with 0114 (runtime patch 0140)

A log bundle of 2026-12-08 (nightly-8861a18, which has 0061 and 0114; same Mac) showed the freeze
again, and showed that the reading above was wrong. The `IMKCFRunLoopWakeUpReliable` line does
not mark a key press. It also appears in launcher processes that never froze, Genshin kept
loading for 28 s after it, and macOS rebuilt the app's menu 35 ms later. It marks the app
becoming active. The real hang came after the game entered its world (23:55:14): the game's
input library loaded its keyboard maps at 23:55:16.9, the game's log stops at 23:55:18.9, and its
voice library's audio threads kept logging until at least 23:55:51. So the process was alive and
the game's thread was stuck.

In the key path, the one place a game thread can wait without limit is the hand-over to the
Mac input method. 0061 runs it on the macOS main thread and waits for the answer, and 0114 did
not change that wait. Patch 0140 gives that wait a limit (`OnMainThreadTimed`, 250 ms) in both
key paths. When it runs out, the key goes to the game as it is, and later keys skip the input
method until the late answer has come, so they are not queued behind it. It also logs:

```text
FineWine: the Mac input method did not answer within 250 ms (process key, key 0xd); keys go to the program directly until it does
```

That line is logged even with debug logging off. If a frozen game's log has it, the input method
was the hang; if the game still freezes and the line is missing, the cause is elsewhere. One
possibility is the game detaching the window from the input method, in which case the key never
reaches this path. The timed wait's ownership rules (a late answer must not touch freed memory)
were checked by a standalone program under AddressSanitizer: a fast answer, a 1.5 s stall, a key
during the stall and a key afterwards.

Side effect: if the input method answers late but does take the key, the game gets the key as
well, and the input method's text arrives with the next key.

## Not checked

- A game. None of this was tried in Genshin, Zenless Zone Zero or Palworld.
- The Mac input method's own side: Pinyin in Chinese and English modes, candidate selection,
  Japanese and Korean typing in text fields. These need the input source selected, which was
  not done on the development Mac.
- Third-party Chinese input methods (Sogou, WeType, Rime).
- Pinyin's Shift toggle between Chinese and English: Wine does not pass a lone Shift press to
  the input method, so the toggle may still have to be done from the menu bar or with Caps Lock.

## The launcher after a force-quit (runtime patch 0141)

The same report said the HoYoverse launcher disappeared when the game started, and that after
the game was closed its menu-bar icon stayed but did nothing. The launcher hides to the system
tray by its own setting ("keep the launcher open" avoids it), and the tray is the menu-bar icon.
The dead icon came from the force-quit of the frozen game. The game runs in the launcher's
job, and ending that job made wineserver stop on
`Assertion failed: (process->job == job), function terminate_job, file process.c, line 336`,
which took every program in the prefix with it.

The cause is upstream Wine's `terminate_job`. Ending one process closes its handles, and when
one of them was the last reference to an ended process further down the job's list, that process
was freed while the list was being walked. Patch 0141 takes a reference to every process and
child job before ending any of them. `tests/runtime/job-terminate.c` (part of
`scripts/test-finewine-runtime.sh`) reproduces it. The old wineserver hit the exact assertion on
every run with `MallocScribble=1`; the fixed one passes. Note for the test: wineserver's kill
timer holds an ended process for up to about a second, so the test waits 2 s before ending the
job, or the bug would not show.

## Games switch to the English layout on their own (runtime patch 0142)

The reporter's Mac is in Simplified Chinese and normally uses Pinyin. They switch to ABC to play
and back afterwards, and sometimes forget. With ABC selected, Wine gives programs an English
layout (`0x0409`, whatever the system language), so 0061, 0114 and 0140 never come into play.
With Pinyin left on, W, A, S and D go to Pinyin, as on Windows.

Patch 0142 makes the switch automatic, with nothing for the player to do:

| Situation | What FineWine does |
|---|---|
| A game window comes to the front, Mac on an input method (Pinyin, either mode; any other input method) | Switches to the English layout the user used last (normally ABC). Every Wine thread is told at once, so the game's next key is already plain English |
| Already on ABC (or any keyboard layout) | Nothing |
| The game leaves the front (Command-Tab, another window, quits) | Switches back to the input method the user had |
| The user picks Pinyin themselves in the game (chat) | Their choice stands while the game is in front. Keys go through Pinyin as on Windows, and 0140 keeps that from freezing the game |
| …then back to ABC by hand, then leaves the game | Their original Pinyin comes back |
| …or leaves the game while still on their own pick | Left as it is |
| The game is force-quit while switched | The next FineWine program to become active switches back, if the English layout is still selected |
| Launchers, installers, other windows without GPU drawing | Keep the user's input method, so typing Chinese there works as usual |

### Every language, not only Pinyin

The switch is not tied to Chinese. It happens for any input method that composes text:

- the Chinese ones: Pinyin, Shuangpin, Wubi, Zhuyin, Cangjie, Cantonese, and third-party ones
  such as Sogou, WeType and Rime;
- Japanese, Korean, Vietnamese (Telex, VNI), and Indic transliteration;
- any other input method.

What is never switched:

- An input method's own Roman mode (Japanese has one), which types letters as they are.
- Plain keyboard layouts of any language: U.S., British, AZERTY, QWERTZ, Dvorak, Russian, Greek,
  Arabic, Hebrew, Thai, Persian and so on. Games get those as on Windows, and W/A/S/D still go
  by key position.

The game gets the English layout the user actually uses, so a French player gets AZERTY and a
German player QWERTZ. That is the ASCII-capable layout they used last, if it is enabled. If it
is not, FineWine tries the layout the input method types with, then any enabled ASCII-capable
layout, then an input method's Roman mode. When none of those is enabled (say, only Russian and
Korean), nothing is switched. Restoring also finds an input mode that is missing from the
enabled list.

Runtime patch 0143 fixes a related upstream Wine behaviour. A plain keyboard layout of a
language Windows has input methods for (Vietnamese, Hindi/Devanagari, Bengali, Tamil, Amharic…)
was given that language's input-method keyboard layout, so every game key went through the
input-method path. It now gets an ordinary layout of its own, as on Windows.

`tests/winemac/run-game-input-source.sh` runs 77 checks over all of the above. A copy with the
second restore lookup removed fails, so the check catches that regression.

A "game window" is one that a game draws into with the GPU: a Metal view made for DXMT, MoltenVK or
KosmicKrisp, or an OpenGL context. In the 2026-12-08 logs the Metal HUD (which appears with a
process's first Metal layer) showed up only in Genshin's process, never in the launcher's.
`FINEWINE_GAME_INPUT_SOURCE=0` turns this off. The restore record is
`$TMPDIR/org.finewine.game-input-source.plist`.

0142 also stops Wine threads from waiting on the macOS main thread (`dispatch_sync`, no time limit)
every time the input source changes. The new state comes with the `KEYBOARD_CHANGED` event
instead, worked out on the main thread.

Checked: `tests/winemac/run-game-input-source.sh` builds the switching code from the patched tree
against a fake input-source system (77 checks, AddressSanitizer). Not checked: a real switch
with Pinyin selected, which this development Mac must not do programmatically; a game;
Command-Tab and full-screen Space transitions on screen.

## Input that works only after switching away and back (2026-12-10)

Tester report on nightly-958b15f (Wine 12.0-rc1 runtime): in Star Rail, Zenless Zone Zero and
Petit Planet the camera and hotkeys worked only after switching to another full-screen app or
the desktop and back. Two findings, one fixed, one made visible:

- **Raw mouse input (runtime patch 0144).** Wine 12 takes raw mouse movement from GameController
  (GCMouse) once a GCMouse is set up, and gives ordinary mouse moves a raw movement of zero
  (server/queue.c queue_mouse_message, SEND_HWMSG_RAWINPUT). macOS gives GameController's moves
  only to the active app, so a game that was not active had a camera that did not move. Raw
  movement now comes from GameController only while it has delivered a move in the last second,
  else from the ordinary mouse events (Wine 11's behaviour). Upstream has no later change to
  cocoa_gcmouse.m (checked against the GitHub mirror, 2026-12-10).
- **Activation (runtime patch 0146).** Since macOS 14 an app becomes active only if the active
  one yields. Wine's apps of one prefix yield to each other, but only while active; a launcher that
  has hidden itself yields to nobody. Reproduced on macOS 27.3: a Wine program started in the
  background by LaunchServices (another app in front) stayed inactive with its window in front;
  a plain test app showed [NSApp activate] refused and activateIgnoringOtherApps:YES honoured. A
  program that has never been active and is still inactive 1 s after asking now activates itself
  once that way (FINEWINE_FORCE_ACTIVATION=0 turns it off); ERR lines name the app that was active
  and how long it took. Patch 0142's English layout waits for activation, so this should also
  cover the hotkey half of the report. Unconfirmed with the games themselves.
- **GameController once active.** A real mouse over the active test program: GameController gave
  moves on the old and new winemac alike. Whether it gives an inactive app anything was not
  settled (the test program got activated during the run); 0144 covers that case either way.

Check: tests/runtime/raw-mouse.c with tests/runtime/mouse-moves.swift (in
test-finewine-runtime.sh; needs the Accessibility permission, so not run on 2026-12-10).
