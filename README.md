# ChatFix

Autocorrect for the chat box of the Claude desktop app on a Mac. It fixes single
words as you type, and works out whole sentences when you pause:

> can you mak eth e logo biger an dput it onthe left
>
> can you make the logo bigger and put it on the left

This is a personal project. It is not made or endorsed by Anthropic.

## What you need

- A Mac with an Apple chip (M1 or later) and macOS 26 or later
- The Claude desktop app
- Apple Intelligence turned on, for whole sentences. Without it, only single words are fixed.
- Apple's command line tools. If they are missing, run `xcode-select --install`.

## Install

```bash
git clone https://github.com/ReedHarrington/chatfix.git ~/chatfix && ~/chatfix/install.sh
```

Then open System Settings → Privacy & Security → Accessibility (called "Device
Control and Data Access" on newer systems) and turn on ChatFix. **Abc** in the menu
bar shows that it is running.

On a work computer, check that you are allowed to install it. ChatFix reads the
keyboard, and some companies block apps that do.

## Keys

| Key | What it does |
| --- | --- |
| Command-Z | Puts back what you typed, and leaves that message alone |
| Control-Z | The same, and saves the message as a wrong fix. Also works just after sending. |

A word you take back three times is left alone from then on. The **Abc** menu has
Pause, the switch for whole sentences, and your list of words to leave alone, such
as names. Choose Pause and Resume after changing that list.
**Hide this icon** takes Abc off the menu bar while ChatFix keeps working; open
ChatFix from the Applications folder to bring it back.

## Privacy

- ChatFix makes no network connections. Fixes come from the Mac's spell checker and Apple's on-device model.
- macOS shows it every key press, but it only acts on the Claude chat box (and on Notch Hub, an app of mine), not on terminals or code editors.
- What you type stays in memory, with two exceptions, both in `~/Library/Application Support/ChatFix`:
  messages you mark with Control-Z (`wrong.txt`) and single words you take back (`undone.txt`, `ignore.txt`).

## Update or remove

```bash
cd ~/chatfix && git pull && ./install.sh
```

An update with new code needs to be turned on in System Settings again.

```bash
~/chatfix/uninstall.sh
```

## Known limits

Some typos are missed, and a fix is sometimes wrong. Only English is supported.

## Tests

`tests/run.sh` uses a pretend keyboard, so it never types on your screen.
