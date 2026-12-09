# Roll Call

A floating widget for macOS that shows every Claude Code session you have running, in one place.

Each session gets a card: what it is working on, how far through its to-do list it is, and the
command it is running right now. When a session needs you (a permission prompt, or a question)
its card lights up and you can answer **from the widget**, without hunting for the right terminal
tab.

![The widget listing four sessions](preview/list.png)

| | |
|---|---|
| ![A session's detail view](preview/detail.png) | ![A permission prompt answered in place](preview/permission.png) |

Most of the time you see none of that. While a session is simply working, the widget is a 47 pt
strip — which session, what it is doing, how far along, and how many others are busy:

![The activity strip while a session works](preview/peek-working.png)

## Install

You need a Mac with **Apple Silicon**, **macOS 14 or later**, and **Claude Code** already working.

**1. Run this.**

```sh
git clone https://github.com/jinx1016/Roll-Call.git
cd Roll-Call
./install.sh
```

It builds the app, connects it to Claude Code, and sets it to start at login. About a minute, it
never asks for your password, and it ends with `Roll Call is installed and running.`

**2. Restart any Claude Code session you already had open.** A session connects to Roll Call only
when it starts, so ones already running will not show up until you restart them.

**3. Check it worked.** Press `⌃⇧R` (control-shift-R). The widget opens at the top right of your
screen. Press it again and it shrinks back to its resting face — a small icon about the size of a
menu-bar item, easy to miss on purpose.

Then give a session something to do. The face grows into a strip showing what it is working on,
and that is Roll Call working.

**Keep the `Roll-Call` folder.** The app runs from it. If you move it, run `./install.sh` again
from the new location.

**If something looks wrong,** run `./install.sh check` — it says which parts are in place and
changes nothing. If the installer stopped because Apple's command line tools are missing, run
`xcode-select --install`, finish the window that opens, and run `./install.sh` again.

## Use

Roll Call rests as a **44 pt face** at the top right of your screen and starts by itself when you
log in. It grows only when there is something to show, and shrinks back when there is not.

| What is happening | What you see |
|---|---|
| Nothing running | The face, eyes shut |
| A session is working | A one-line strip: which session, what it is doing, how far along |
| A session needs a decision | That session's card, its prompt, and the buttons to answer |
| You clicked the face, or pressed `⌃⇧R` | The full list |
| Everything went quiet | Back to the face, after a couple of seconds |

It follows the work: when another session starts, the strip switches to that one. Shrink it
yourself with `⌃⇧R` and it stays shrunk until the work finishes — except for a decision, which
always comes back.

| You want to | Do this |
|---|---|
| See what a session is doing | Read its card: status, to-do progress, current step |
| See a session's steps and its last command | Click the card. The back arrow returns to the list |
| Answer a permission prompt | Click **Allow** or **Deny** on the card that lights up |
| Answer a question | Pick an option on the card, then **Send** |
| Answer in the terminal instead | Click **In Terminal** on a permission prompt, or **Type in Terminal** on a question |
| Go to a session's terminal tab | Click the jump button (the arrow in a square) |
| Take a card off the list | Click `✕` on the card, then **Close**. The session keeps running |
| Open the full list | Click the face, or press `⌃⇧R` |
| Find a past session | Press `⌃⇧Space`, type, press `↩` |
| Shrink back to the face | Press `⌃⇧R` again, or the `−` button in the header |
| Keep it out of the way while you work | Shrink it; it will not reopen itself until the work stops |
| Move it | Drag the face anywhere. It grows from wherever you park it |
| See the idle sessions too | Click the filter button (the first one in the header) |
| Mute the sounds | The speaker button in the header |
| Hide it completely | Menu bar icon → **Hide Completely** |
| Quit | Menu bar icon (three people) → **Quit Roll Call** |

If you are already looking at a session's terminal when it asks something, the prompt stays in
the terminal as usual. Roll Call only takes over prompts from sessions you are not looking at.

### Only what is running

`⌃⇧R` lists the sessions that have something going on — working, or waiting on you for a
permission or an answer. A session sitting at **Ready** is hidden, because a terminal tab you
left open two days ago is not news.

Nothing disappears silently. When sessions are hidden the list ends with a row saying how many,
and clicking it shows them. The filter button in the header toggles the same thing, and Roll Call
remembers which way you left it.

### It comes back when you are needed

When a session needs a decision the face grows into a **peek**: that one session, its prompt, and
the buttons to answer it. Nothing else. A permission does not need the whole list, so you do not
get the whole list — the `⌄⌃` button grows it if you want one.

It does not steal focus or interrupt your typing: the window comes forward without becoming the
active window. A session waiting on you is never hidden by the filter, and never sorted below one
that is merely busy.

### The face moves, on purpose

The mascot blinks every few seconds, and its eyes follow your pointer when it is nearby. Those are
constant and cost nothing.

Everything larger is tied to something real, so the movement carries information instead of
becoming wallpaper:

- the head **hops once** each time a session finishes a step, so you can see work happening;
- it **bounces three times** when a decision starts waiting, then stops — the lime glow is what
  persists, because something that bounces until you answer is something you learn to ignore.

Turning on **Reduce Motion** in System Settings keeps the blink and drops the hop and the bounce.

### Finding a session you have already had

`⌃⇧Space` opens a search box over whatever you are doing. It searches every Claude Code session
you have ever run — not just the ones open now — by title, by folder, and by the prompts you
typed in it.

![Searching past sessions](preview/search.png)

Press `↩` on a result. If that session is still running, Roll Call jumps to its terminal tab. If
it finished, Roll Call opens a new tab and resumes it with `claude --resume`, from the folder it
started in. The lime dot marks the ones running right now.

It reads `~/.claude/history.jsonl` for your prompts and the beginning and end of each transcript
for a title, then caches what it found in `~/.rollcall/session-index.json` so it does not read
them twice. That cache is written readable by you alone, because it holds a folder path, a title
and the last prompt of every session you have run. Searching never opens a transcript.

If `⌃⇧Space` does nothing, macOS has given it to another app. The menu bar says so, and
**Search Sessions** in that menu opens the same window.

## The one permission macOS asks for

The first time you click the **jump button**, macOS asks whether Roll Call may control Terminal
(or iTerm). Click **Allow**. That is the only permission Roll Call needs, and you should be asked
**once**.

Why once: macOS remembers a permission against an app's signature. `install.sh` creates a signing
certificate that lives only on your Mac (in `~/.rollcall/`) and signs every build with it, so
macOS sees the same app after each update. It is not an Apple developer certificate and costs
nothing.

If macOS keeps asking, or the jump button does nothing:

1. Run `./install.sh check`. If the line about a fixed identity says `MISSING`, run the command
   shown next to it.
2. Make sure there is only one copy of the app. A second `RollCall.app` somewhere else (for
   example in `~/Applications`) has a different signature and makes macOS ask again. Delete it.
3. If you clicked **Don't Allow** by mistake, open System Settings → Privacy & Security →
   Automation → Roll Call and turn Terminal on.

## Check, update, uninstall

```sh
./install.sh check     # says which parts are in place; changes nothing
git pull && ./install.sh   # update to the latest version
./install.sh remove    # undo everything, then you can delete the folder
```

Removing takes Roll Call's entries out of `~/.claude/settings.json` (the file as it was before is
saved next to it as `settings.json.bak`), stops it starting at login, and deletes `~/.rollcall`.

## For AI agents

If you are an agent installing or changing Roll Call for someone, read [AGENTS.md](AGENTS.md).
It has the exact commands, what success looks like, and the steps only the person can do.

## How it works

1. Claude Code runs a **hook** (a command of your choice) on everything it does: a session
   starting, a prompt you typed, a tool about to run, a permission request.
2. Each hook runs `rollcall-send`, a tiny C program that forwards the event to a Unix socket (a
   file two programs on the same Mac can talk through) at `~/.rollcall/sock`.
3. The app listens on that socket and turns the stream of events into the session cards.
4. For a permission prompt or a question, the hook **holds the connection open**. When you click
   Allow, Deny, or an answer, the decision travels back down that same connection and Claude Code
   acts on it.
5. That same moment grows the face into a peek and puts it back on screen if you had hidden it, so
   a held-open prompt cannot sit unanswered behind a hidden window.

**Nothing leaves your Mac.** There is no network code, no server and no account. The socket is
readable only by you.

**It cannot block your sessions.** If the app is not running, `rollcall-send` exits silently and
Claude Code behaves exactly as if no hook were installed.

## What the installer changes on your Mac

| Where | What |
|---|---|
| `build/` in this folder | The app and the hook program |
| `~/.rollcall/` | The hook program, the socket, and the signing certificate in its own keychain |
| `~/.claude/settings.json` | Roll Call's hook entries, added next to any hooks you already have |
| `~/Library/LaunchAgents/local.rollcall.widget.plist` | Starts the app at login and restarts it if it crashes |

## Layout

| Path | What it is |
|---|---|
| `Sources/main.swift` | App entry point, the floating panel, the menu-bar item |
| `Sources/Server.swift` | The Unix socket the hooks talk to |
| `Sources/Store.swift` | Turns hook events into session cards |
| `Sources/Views.swift` | The cards, the detail view, the prompt and question UI |
| `Sources/Running.swift` | Finds sessions that were already running when the app started |
| `Sources/Jumper.swift` | Brings a session's terminal tab to the front |
| `Sources/HotKeys.swift` | The show / hide keyboard shortcut |
| `Sources/Puck.swift` | The resting face and the one-decision peek |
| `Sources/Mascot.swift` | The mascot and its motion (blink, hop, bounce) |
| `Sources/Index.swift` | Builds and searches the index of past sessions |
| `Sources/Palette.swift` | The search window |
| `Sources/Snapshot.swift` | Renders the demo states used for the screenshots above |
| `hook/rollcall-send.c` | The hook-side sender |
| `install.sh` | Runs the three scripts below in order, then checks the result |
| `build.sh` | Builds and signs the app |
| `install-hooks.sh` | Registers the hooks in `~/.claude/settings.json` |
| `install-background.sh` | Starts the app at login |
| `setup-signing.sh` | Creates the local signing certificate, once |

## Development

No package manager, no Xcode project, no dependencies: only Apple's Swift and C compilers.

```sh
./build.sh                                    # rebuild (restarts the background copy if installed)
build/RollCall.app/Contents/MacOS/RollCall --running      # list sessions it would pick up
build/RollCall.app/Contents/MacOS/RollCall --selftest     # print what each button sends back
build/RollCall.app/Contents/MacOS/RollCall --index        # build the search index (counts only)
build/RollCall.app/Contents/MacOS/RollCall --snapshot peek out.png   # one demo state to a PNG
kill -USR1 $(pgrep -x RollCall)               # dump live state to ~/.rollcall/state.txt
```

Snapshot states are `puck` (the resting face), `puck-waiting` (the face with a session waiting on
you), `peek` (one decision), `peek-working` (the activity strip), `list`, `detail`,
`search` (the session search window),
`permission`, `question`, `question-long` (the worst case the question tool allows — four long
options across two questions), `idle` (active sessions with idle ones hidden), `idle-all` (the
same list unfiltered), `quiet` (nothing running) and `empty` (first launch). Their sessions are
invented and never read your real ones, so the screenshots in this README can be regenerated
without showing anyone's work.

The two puck states render at exactly the size of the puck's own window, with no padding and
nothing behind them. Every other state gets 20 pt of padding so it reads well in this README —
but padding would give the puck room its real window does not have, and that is how a clipped
glow shipped once already.

## Licence

MIT. See [LICENSE](LICENSE).
