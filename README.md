<h1 align="center">
  <img src=".github/icon.png" width="128" alt="" /><br />
  Perch
</h1>

<p align="center">
An owl in your menu bar that shows how much of each AI subscription's week is gone, Claude and
the rest, and when each one resets.
</p>

<p align="center">
  <a href="https://github.com/abhaymettu/perch/releases/latest"><img src="https://img.shields.io/github/v/release/abhaymettu/perch?label=release" alt="Latest release" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14 or later" />
  <img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license" />
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/hero-dark.png" />
    <img src=".github/hero-light.png" width="520" alt="The Perch popover under its menu bar owl: four subscriptions as one-line rows, each with a two-letter badge, the week's percent used and when it resets, the first marked DRAIN and one with no usage window marked active, then the No Sleep switch turned on and the Send to switch set to Agent, with a cup beside the number in the menu bar" />
  </picture>
</p>

I run several AI subscriptions and kept opening usage pages to see which one still had room this
week. Perch puts that number next to the clock. Click the owl and you get every subscription, its
plan, how much of the week is used and when it resets.

## Install

Download `Perch-2.4.dmg` from [Releases](https://github.com/abhaymettu/perch/releases/latest) and
drag it to Applications. Perch is not notarized yet (see [Limits](#limits)), so a downloaded copy
needs one command before macOS will open it:

```sh
xattr -dr com.apple.quarantine /Applications/Perch.app
```

Perch draws a usage file it does not write. Until something writes it, the panel says "Usage …".
[Subscriptions](#subscriptions) gives the smallest file that works.

Requires macOS 14 (Sonoma) or later. The build is universal, Apple silicon and Intel.

## What it shows

- **One card or row per subscription.** Up to three get a card: the name, its plan, the share of
  the week used, when it resets, then the 5-hour window, each model's week and any other pool on
  quiet lines underneath. Four or more get one row each, opened in place with a click.
- **The menu bar number.** Beside the owl, the week's percent used for the subscription you
  pick, the way the battery item shows its charge. Click one in the panel to put it there. A
  filled ring marks the one that is. If it leaves the file, the first row takes over.
- **Only what exists.** A window that is not reported is not drawn, never shown as a blank or a
  0. A subscription with no usage window says `active`.
- **Trouble, in words.** `low`, `dry` and `limit` each come with their own glyph. A reading the
  file marks stale says `stale` beside its age, and keeps its `dry` or `limit`. A signed-out
  subscription says so. Colour never carries the meaning on its own.

The popover follows the system's light or dark appearance on the standard popover material. The
footer says when the newest reading landed, and the ⋯ menu holds Start at Login, the usage page
and Quit.

## Subscriptions

Perch shows every subscription in one feed: a JSON file at `~/.local/state/perch-usage/state.json`
that a separate poller writes. Perch reads that file and nothing else. It never sees a token and
makes no network call. It reloads the file whenever it changes.

Every subscription is one row of a table, and a subscription with several pools gets a row per pool:
the 5-hour window, the week and the Fable week, each with its percent, meter and reset time, then the
burn rate and how long until it runs dry, and under it the lanes it holds. Nothing opens or scrolls;
nine subscriptions still fit a 13-inch screen. Click a subscription to show it in the menu bar. Rows
keep the feed's `rank` order.

A window under 70% used is normal. From 70 to 89 it is `low`, with a half ring. At 90 or more it is
`dry`, with a filled triangle, and `limit` once it is spent. Colour is the third channel, never the
only one. A policy chip says how the subscription is routed: `DRAIN`, `SPARE` or `HOLD`. A pool with
no usage window says `active`.

The shape (abridged):

```json
{
  "account": "acct2",
  "source": "remote",
  "accounts": {
    "acct1": {
      "label": "Primary", "plan": "ultra", "status": "live",
      "observed_at": "2026-12-04T15:58:00+00:00",
      "weekly": { "usage_percent": 10, "resets_at": "2026-12-08T00:00:00+00:00" },
      "session": { "usage_percent": 24, "resets_at": null },
      "models": { "fable": { "usage_percent": 38, "resets_at": null } },
      "v2": {
        "short": "A1", "rank": 1, "status": "ok", "headline": "main",
        "pools": [{ "pool": "main", "policy": "drain_first", "policy_why": "spend this one first",
                    "binding": { "left": 90, "resets_at": "2026-12-08T00:00:00Z" },
                    "pace": { "need_per_hour": 0.45, "burn_per_hour": 0.4, "verdict": "on" } }]
      }
    }
  }
}
```

`account` is the default for the menu bar. `source` is `mac-fallback` when the poller could not get
a fresh reading and read this Mac's own logins instead; the footer then says "from this Mac".
`v2.status` is the writer's verdict on each row (`ok`, `stale`, `unreadable`, `signed_out`,
`unmetered`): the writer knows how old each reader's figures may get, so Perch takes its word. If
the file itself stops changing for 15 minutes, every row reads stale.

Perch does not ship a poller; anything that rewrites this file works. The smallest useful file is
one row:

```json
{ "accounts": { "me": { "label": "Claude", "status": "live",
  "observed_at": "2026-12-04T15:58:00Z",
  "weekly": { "usage_percent": 42, "resets_at": "2026-12-08T00:00:00Z" } } } }
```

Missing pieces drop out rather than failing the file. `Perch/Design/Fixtures.swift` holds the
feed's golden fixtures, which the launch check and the screenshots read.

## No Sleep

I close the lid with agents still running, and a sleeping Mac stops them. The No Sleep switch
under the accounts keeps the Mac awake, lid closed included. While it is on, a small cup sits
after the number in the menu bar. Turn it off and the Mac sleeps as usual.

It is the system's own setting, the one `sudo pmset -a disablesleep 1` changes. It stays on after
Perch quits, and a change made in Terminal shows in Perch within a second, because Perch reads
the setting from the power manager instead of remembering what it last set. A `caffeinate`-style
assertion would not be enough: it stops the Mac dozing off, but closing the lid still sleeps it.

Changing it needs root. Perch first tries `sudo -n`, which needs no password when your sudo rules
allow pmset, and otherwise shows the system's administrator prompt each time. To skip the prompt,
add this with `sudo visudo -f /etc/sudoers.d/perch`:

```
%admin ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Turn it off before the Mac goes in a bag. With the lid shut it keeps running, and it warms up.

## Send to

I dictate short messages all day from one key, some to an assistant that texts me and some to an
agent running on this Mac. The Send to switch picks where that key's messages go, so I flip it in
the panel instead of keeping two keys in my head.

Perch has no hotkey or text box of its own. It runs a command you pick. List your targets in
`~/Library/Application Support/Perch/targets.json`:

```json
{
  "targets": [
    { "name": "Phone", "command": ["~/bin/text-my-phone"] },
    { "name": "Agent", "command": ["/usr/local/bin/agent", "send"] }
  ]
}
```

Each command gets the message on stdin and runs directly, never through a shell. Exit 0 means it
went. Any other exit means it did not: the last line the command wrote to stderr becomes the
reason, and the message is saved in an `unsent` folder next to `targets.json`, so nothing you said
is lost.

Then point your hotkey tool (Hammerspoon, Raycast, Keyboard Maestro, a Shortcut) at the app's own
binary:

```sh
PERCH=/Applications/Perch.app/Contents/MacOS/Perch
echo "on my way" | $PERCH send            # to whatever the switch shows
$PERCH send --to Agent "run the tests"    # one message to a named target
$PERCH target                             # print the chosen target
$PERCH target Phone                       # choose one, same as clicking the switch
$PERCH targets                            # list them, the chosen one marked
```

After each send the menu bar says "Sent to Agent" next to a tick for a moment, or "Not sent to
Agent" next to a warning triangle for longer, and the panel row keeps the reason. `send` exits 0
when the message went, 1 when it did not, and 2 for a setup problem (no file, an unknown target,
an empty message).

A tool with its own text box can label it with where the text will go. Perch posts the
distributed notification `com.abhaymettu.perch.messageTargetChanged`, with the new name under
`target`, whenever the choice changes, and `com.abhaymettu.perch.messageSent` after every send.
Messages come in on the command line rather than through a URL scheme, so a link on a web page
cannot send anything. Until `targets.json` exists the row stays hidden.

## The owl

<p align="center">
  <img src=".github/menubar.png" width="264" alt="The Perch status item in the macOS menu bar: the owl beside 65%" />
</p>

The glyph is not an image asset. A status item is a 22 pt bitmap, which rules out Lottie, GIF and
SVG, so the owl is a vector drawing, redrawn for every frame it moves and not at all while it sits
still.

Each part of the pose (the turn of the head, its tilt, the eyelids, the amber tint) rides its own
spring, and a behaviour is a short score that tells the springs where to go. Nothing is a fixed
keyframe, so one behaviour can cut into another and the head carries on from wherever it was. Its
features ride a cylinder inside the head, so a turn foreshortens the eyes and carries the far one
out of sight. Halfway round you are looking at the back of its head.

Mostly it sits still. Every few seconds it does one small thing and goes back to rest: usually a
blink, sometimes a glance to one side, a tilt of the head, a slow sideways sway with the face held
level, a shake of its feathers, and now and then a full turn.

<p align="center">
  <img src=".github/owl.png" width="640" alt="Filmstrips of the owl tilting its head, startling into amber, and cheering a new week" />
</p>

The rest of what it does means something:

| The owl | What happened |
|---|---|
| Sits with its eyes half shut | No reading yet, or the account you picked is signed out |
| Wakes: lids lift, two blinks, a stretch | The first reading arrived |
| Looks at the number | The percent beside it just changed |
| Looks, looks away, looks again with wide eyes | The week crossed into warning |
| Startles and turns amber | A window turned critical, or the reading went stale |
| Shuts its eyes and breathes out | The problem cleared |
| Hops twice, eyes arched | The week rolled over |
| Dips with the click, then looks down | You clicked it, and the panel is open underneath |
| Turns all the way round | You picked another account. Its number lands while the owl's back is turned |
| Follows your pointer | The pointer is over it |

The amber owl is solid, with dark eyes and beak, so it reads as amber on any wallpaper and still
differs from the resting owl if you cannot tell the two colours apart.

Under Reduce Motion nothing moves: the owl goes straight to each state and only the amber fades
in. Idle motion also stops whenever nobody can see the menu bar. `Scripts/owl-clips.sh out` films
every behaviour from the same code the menu bar runs.

## Privacy

| What | How Perch reads it | Where it goes |
|---|---|---|
| Usage, every subscription | `~/.local/state/perch-usage/state.json` | Nowhere |
| No Sleep | Read from the power manager (`SleepDisabled` on `IOPMrootDomain`), changed with `/usr/bin/pmset` | Nowhere |
| Lamp | A local lamp bridge's token at `~/.config/mac499-bridge/token`, read per request; no file, no row | `http://127.0.0.1:8499` on this Mac only, every 2 s while the panel is open, and once per switch or colour |
| Send to | Your `targets.json`; a message is handed to the chosen target's command on stdin | Wherever that command sends it. Perch opens no connection for it |

Perch makes no network call off this Mac and reads no account credential. The lamp's calls stay
on loopback, and Perch refuses a lamp bridge address that is not.

## What it costs

A menu bar app runs all day, so its cost is a feature. `Scripts/bench.py` builds a Release copy
under its own bundle id, runs it with the popover closed, and reports CPU, memory and wakeups.
Measured on an M4 Pro running macOS 26 with about 1,220 processes, two minutes each
(`Scripts/bench.py 120` and `Scripts/bench.py 120 --owl`):

| | CPU, Perch plus what it spawns | CPU, Perch alone | Memory | Wakeups |
|---|---|---|---|---|
| Owl still | 0.19% | 0.07% | 22 MB | 1.2 /s |
| Owl idling | 1.6% | 1.4% | 23 MB | 25 /s |

The idling owl draws at 60 frames a second for the second or so each behaviour lasts, about 1 ms a
frame, and nothing in between. CPU moves with whatever else the Mac is doing: an earlier build read
1.6% and 2.2% an hour apart.

CPU is percent of one core over Perch's whole life, launch included, counting any child process.
Memory is the physical footprint (what Activity Monitor shows) read once at the end of the run and
moves between runs. Wakeups are per second, steady state. Perch only reads the usage file, so the
bench needs no sign-in.

## Limits

- **Not notarized.** There is no Developer ID certificate yet, so the app is ad-hoc signed and
  Gatekeeper blocks a downloaded copy until the quarantine flag is cleared.
- **It needs a writer.** Perch reads the file above and never fetches usage itself, so it shows
  nothing until a poller of your own writes that file.

## Build from source

```sh
git clone https://github.com/abhaymettu/perch.git
cd perch
xcodebuild -scheme Perch -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Perch.app
```

Or open `Perch.xcodeproj` in Xcode 16 or later and run. `Scripts/release.sh 2.4` builds the zip
and DMG for a release. Design work happens in a preview harness rather than the live popover:
`./shot.sh out.png main` renders every state side by side to a PNG (add `PERCH_APPEARANCE=light`
for light), and `PERCH_UI_PREVIEW=hero` renders the staged pictures in this README. See
`Perch/Design/PreviewHarness.swift`. `Scripts/test-targets.sh` runs the Send to command line end to
end against stand-in commands.

Perch 1.3, the single-account build with the full panel (Claude sessions, dev servers,
LaunchAgents, cron, simulators), is still on the [v1.3 tag](https://github.com/abhaymettu/perch/tree/v1.3).

## Credits

Perch started as a fork of [Blink](https://github.com/megootronic/Blink) by
[Mo](https://mo.software). This build keeps the usage limits and the owl.

## License

MIT. See [LICENSE](LICENSE); the original copyright is kept alongside this one.
