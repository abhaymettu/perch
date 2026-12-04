# Changelog

## 2.5 (2026-12-04)

- One table, every pool: each subscription, and each pool of one with several, is a row with its
  5-hour window, its week and its Fable week (percent, meter, reset time), its burn and how long
  until it runs dry. Nothing opens, collapses or scrolls, at any count up to nine.
- Dry in is the row's loudest figure: a triangle and the time when a window will run out before it
  resets, a square and `spent` once it has, `lasts` when it reaches its reset.
- Lanes each subscription holds, by name, under its row, with the policy and how long it holds.
- A click on any subscription puts it in the menu bar again. On 2.4, four or more subscriptions
  turned a click into opening the row, so the menu bar never switched.
- The panel is 470 pt wide.

## 2.4 (2026-12-04)

- Every subscription in one file: Perch reads `~/.local/state/perch-usage/state.json` and makes no
  network call of its own. The direct usage request and its keychain read are gone.
- Rows keep the file's rank order. One to three subscriptions get cards; four or more get 34 pt
  rows in a list capped at 360 pt, each opened in place with a click.
- `low`, `dry` and `limit` each carry a word and a glyph. A stale row keeps its severity word
  beside `stale`. Staleness is the writer's per-row verdict, plus a check that the file is
  still being rewritten.
- Pools, pace and policy in the card: a `DRAIN`, `SPARE` or `HOLD` chip, the pool a meter
  measures named on a row with several, and `active` for a subscription with no usage window.
- A menu bar choice missing from the file follows the first row instead of "Account not found".
- Lamp: a switch and labelled colours for a desk lamp's local bridge, with remembered colour and
  brightness. Its calls stay on loopback, and the row is hidden on a Mac without the bridge.
- Panel hover is one clear glass lens that glides between rows, in place of the old fills and
  tooltips.

## 2.3 (2026-11-23)

- Send to: a switch in the panel picks which message target a send key reaches. Targets are your
  own commands, listed in `~/Library/Application Support/Perch/targets.json`; each gets the
  message on stdin.
- `Perch send`, `Perch target` and `Perch targets` on the app's binary, for Hammerspoon, Raycast
  or any hotkey tool. `send` exits 0 sent, 1 not sent, 2 for a setup problem.
- The menu bar says "Sent to" or "Not sent to" after each send, with a tick or a warning triangle,
  and a message that did not go is kept in an `unsent` folder.
- Distributed notifications when the choice changes and after each send, so a hotkey tool can
  label its text box.

## 2.2 (2026-11-17)

- No Sleep: a switch in the panel keeps the Mac awake with the lid closed. It is the setting
  `pmset -a disablesleep` changes, read from the power manager once a second, so a change made
  in Terminal shows too.
- Turning it on or off uses `sudo -n` when your sudo rules allow it and the administrator prompt
  otherwise. Cancelling the prompt leaves the switch where it was.
- While No Sleep is on, a cup sits after the number in the menu bar.

## 2.1 (2026-11-09)

- The owl moves on springs now. Every behaviour can interrupt any other and carry on from where the
  head was. Idle behaviours draw at 60 frames a second and reactions at the display's own rate.
- New things it does: tilts its head, shakes its feathers, wakes up and dozes off, looks at the
  number when it changes, does a double take at a warning, breathes out when a problem clears,
  cheers a new week, dips when clicked, looks down at the open panel, follows the pointer, and
  turns all the way round when you pick another account.
- A blink closes like an eyelid instead of squeezing the eye flat.
- The amber owl is solid again, with dark eyes and beak. As a thin tint it turned grey over a
  coloured wallpaper and hid its own eyes on a light menu bar.
- A click dips the owl on the same frame, before the panel opens.
- Drawn with Core Graphics instead of a SwiftUI image renderer.
- Reduce Motion stops all movement, the startle included.

## 2.0 (2026-11-03)

- Perch is now a Claude usage app. The full panel (sessions, dev servers, LaunchAgents, cron,
  simulators) is gone; it stays available at the `v1.3` tag.
- Several accounts: one section per account, each with its plan, the week's percent used, the
  reset countdown and the Fable week. Click an account to put it in the menu bar.
- The menu bar shows the picked account's week as a bare percent, like the battery item.
- The 5-hour session window is gone, so there is no session row.
- Stale, spent and signed-out states say so in words, not colour alone.
- The popover follows the system light or dark appearance.

## 1.3 (2026-11-01)

- About 18 times less CPU, light mode, a solid amber alarm owl. Notes on the
  [v1.3 release](https://github.com/abhaymettu/perch/releases/tag/v1.3).
