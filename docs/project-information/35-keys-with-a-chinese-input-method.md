# Game keys with a Chinese input method

Status on 2026-11-28: **fixed (runtime patch 0061), checked by a test program; not tried with a
game or with Pinyin selected.**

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

## Not checked

- A game. None of this was tried in Genshin, Zenless Zone Zero or Palworld.
- The Mac input method's own side: Pinyin in Chinese and English modes, candidate selection,
  Japanese and Korean typing in text fields. These need the input source selected, which was
  not done on the development Mac.
- Third-party Chinese input methods (Sogou, WeType, Rime).
- Pinyin's Shift toggle between Chinese and English: Wine does not pass a lone Shift press to
  the input method, so the toggle may still have to be done from the menu bar or with Caps Lock.
