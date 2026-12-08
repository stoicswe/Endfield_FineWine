# Game keys with a Chinese input method

Status on 2026-12-08: **Genshin still froze with 0061 and 0114. Runtime patch 0140 caps the wait for
the Mac input method at 250 ms (built, uncommitted, not tried with a game).** Earlier fixes (0061,
0114) were checked by a test program only.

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

    FineWine: the Mac input method did not answer within 250 ms (process key, key 0xd); keys go to the program directly until it does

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
