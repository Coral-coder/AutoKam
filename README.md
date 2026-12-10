# AutoKam

One app, two jobs:

- **iPhone — the camera.** Records takes and streams each one to the Mac *while it's recording*
  (no AirDrop, no huge files to move afterwards).
- **Mac — the receiver.** Saves every take straight into a folder, shows a live view of the
  camera, and can start/stop/keep takes remotely.

Bundle ID `com.lightwave.autokam` (one universal app: iOS + macOS).

## Manual

A manual for whoever is filming is built in: the ? button on the iPhone (or Settings > Manual),
and the Help window on the Mac. It covers setting up, filming, showing a product, getting it into
Final Cut, captions, and what to do when something goes wrong.

## Hand gestures (hold it up and still for a moment; Settings → Gestures → Sensitivity)

The cheat sheet at the top of the phone screen shows each sign in its color: orange start or
redo, green next part, blue keep and stop. The Mac and the manual use the same colors.


| Gesture | Not recording | Recording |
|---|---|---|
| ✋ open hand | start (counts in) | goofed — toss this take, count in the same segment again |
| ✌️ peace sign | start the next segment (counts in) | **next part**: keep this take, count in the next segment |
| 👍 thumbs up | keep the last take | stop and **keep** this take |

There's no sign for "stop without keeping" (a plain fist looked too much like a hand holding a
product); use the record button or the Mac's Stop. **Settings → Gestures → "✌️ waits for ✋ before
the next part"** makes the peace sign keep the part and then stop, waiting for an open hand,
instead of counting straight into the next part.

The phone pops up the gesture it recognised and what it did. Retakes and next parts count in
(at least 2 s, with beeps) so there's time to drop the hand. Kept takes are copied to
**Good Takes** with the gesture cut off the end; files are named `Seg 02 - Take 03`.

## On the phone screen

- **Mode chip** — what the camera is really running (default **4K 60**, quality High; Settings → Video).

- **Mic chip** — which mic is recording (green = external), mono/stereo. Stereo mics record stereo.
- **VU meter** (right edge) — L/R levels with peak hold.
- **Sound warnings** — a small yellow note if the external mic isn't connected, or if a take
  has had no sound for 4 s. Tap to hide for 2 minutes.
- **Focus target** — follows autofocus: green on a face, white on the centre/tapped point,
  yellow while adjusting. Tap to focus somewhere; long‑press to go back to automatic.
- **?** — the walkthrough (also on the Mac: toolbar → How it works).
- **Notes** — her script for the part she's on, in big type at the top (one paragraph per part,
  blank line between parts). Typed in the Mac's "Notes to read while filming" box or Settings →
  My notes on the phone; the two stay in step. Size and on/off in Settings.
- **Cheat sheet size** — Small, Large (default) or Extra large, for reading from a distance, or
  icons only.
- **Move things** — drag the notes and the cheat sheet anywhere; they stay put (Settings → On
  screen → Put my notes and cheat sheet back). Notes width keeps the notes off her face.
- **Takes** — takes still on the phone play right there (hand signs are ignored while one plays).

## Where takes go on the Mac

```
~/Movies/AutoKam/<Session>/All Takes/Take 001.mov     every take
~/Movies/AutoKam/<Session>/Good Takes/Take 001.mov    👍 takes only
```

Change the folder or start a new session from the Mac window. Files are regular `.mov`
(HEVC or H.264, no re‑encode on the Mac).

Each session folder also holds `AutoKam Session.json`: every take of that session with its state
(kept or not, captions, product, splits) and its files' paths relative to the folder. AutoKam
reads these at launch, after **Change…**, and with **Sessions → Open Session Folder…**, so a
session can be moved or copied anywhere and picked up again. **Rename** renames the session and
its folder (refused while a take is arriving or Final Cut still uses un-copied files from it).
Folders used before stay reachable, so their takes keep playing and sending.

## Final Cut Pro

**Send rough cut now** on the Mac puts the whole session into Final Cut Pro as one file: every
take (an event named after the session, keyword per segment, kept takes marked Favorite) and a
rough-cut project with one clip per segment, in order, running straight into each other. A
segment with several takes is an audition: the take you kept (otherwise the latest) plays, and
the others stay inside it. Select the clip and press Y to swap one in. Final Cut asks you to
confirm once. Extra clicks while it's sending are ignored. Pick the library in the Mac app.
Final Cut can't edit an existing project from outside, so each send arrives as a new project
version.

Importing each take as it arrives, and rebuilding the rough cut whenever a take is kept, are
off by default (Final Cut asks every time). Both can be turned back on in the Mac window.

Chapters (off unless "Chapter markers in the rough cut" is on in the Final Cut Pro box): each section of the rough cut starts with a chapter marker on its clip (so it moves
with the clip), named from the first line of that part's notes. Ad-break ideas: to-do markers
named "Ad break?" between parts and at long pauses, at least 2.5 minutes apart. Both are listed
with rough-cut times in `<Session>/Chapters and ad breaks.txt` for the YouTube description and
YouTube Studio (YouTube doesn't read ad spots from the file; mid-rolls need a monetized video of
8 minutes or more).

Split into Parts (trial, right-click a take): divides a long take at the pauses in its captions
(as many parts as the notes have, when there are notes). Only the rough cut uses the split; the
file is never cut, and Undo Split removes it.

Captions: every take is transcribed on the Mac (search, split, chapters). .srt files are off by
default; with "Also save caption files (.srt) next to the videos" on, each video gets one .srt next
to it (the take, and the trimmed kept copy).
The rough cut no longer carries hundreds of separate caption pieces. To add a video's captions in
Final Cut, use File > Import > Captions and pick its .srt.

## Recording on both

While filming, the iPhone sends the take to the Mac every couple of seconds, so the Mac records
its own copy as it's made (the same full-quality file, not the small preview). The iPhone keeps
its own copy too, and only deletes it once the Mac has checked the finished take plays to its full
length. If the iPhone app closes mid-take, the Mac already has everything up to a few seconds
before. Sending pauses while the iPhone is hot and catches up after. Turn it off in Settings >
Storage > Send to the Mac while filming.

## Products

- **Product box** (yellow, dashed): only things held up inside it count as products, so
  products in the background are ignored. Drag its label to move it and its corner to resize
  it. Settings → Focus → Only products inside the product box; the same section puts it back
  in the middle. It's locked while recording.
- **Nothing is identified while filming.** Holding something up only makes the phone focus on
  it. Once the take's file reaches the Mac, the Mac reads frames from it (a second after each
  time she held something up, or where she names it) inside the product box, reads any
  barcode or the label, and looks up the ingredients. The phone sends no pictures for this.

## Media controls (back, play/pause, forward)

Like a music player. None of them trim the take; only a hand sign does.

- **Back (Left Arrow):** while filming, stops this try, keeps its file and starts the same part
  again (with the count-in set in Settings); when not filming, starts a take.
- **Play/pause (Return or keypad Enter):** starts filming, or stops (and cancels a count-in).
- **Forward (Right Arrow):** while filming, stops right there with nothing trimmed, keeps the
  take, moves to the next part and counts it in; when not filming, moves to the next part.
- **Up Arrow / Down Arrow:** next part / previous part, only while stopped.

On the Mac: the three buttons under Record, the keys above with no modifier keys (only while
AutoKam is the app in front and you're not typing in a box), Option-Command with Left Arrow, P
or Right Arrow, and the media keys (F7, F8, F9). On the iPhone: the same keys from a Bluetooth
remote or keyboard paired with it, and the volume buttons start and stop filming while AutoKam
is open (iOS 17.2 and later; they don't change the volume then). Each press acts once.

## Project Halcyon (video ideas, Mac)

The **Project Halcyon** window (toolbar button, or Shift-Command-I) lists video ideas from live
sources only: the DealNews Health & Beauty feed (deals, coupon stacks, new shops, sale events) and
follow-ups on products shown in earlier takes. **Film this** puts an idea's outline into the filming
notes, one part per paragraph. **Shop deals** opens Sephora's and Ulta's own sale pages in the
browser; AutoKam doesn't read those sites.

## Repeated lines

The phone sends no separate sound. Once a take's file arrives, the Mac's captions are checked
for a line said again after a pause, and the Mac and the phone say which take has one. It only
suggests a fresh try; nothing is cut. Mac → Final Cut Pro box → Repeated lines.

## What runs where

| On the iPhone (only what has to be instant) | On the Mac |
|---|---|
| Filming and encoding the video | Exposure and white balance reading (from a tiny copy the phone sends every 2 seconds) |
| Hand signs (Vision hand pose, 4 a second with a hand in view, once a second without) | Sideways-face check (from the live view, about once a second) |
| Focus on her face (the camera's own face finder) | Captions, repeated lines, product finding and lookups, from the take's file |
| | The Final Cut files |

Hands are read only inside the gesture box (plus the product box when showing a product is
looked for); in both-hands mode the whole picture is read.

**Mac View** (switch at the top of the Mac window): off means the phone sends no pictures at
all (no live view, no picture copies, no close-ups) and the Mac shows no live picture; the
phone then reads exposure, white balance and a sideways face itself. "Send live view" off on
the phone does the same. With Mac View on, the live view is sent only while the Mac window is
on screen.

With no Mac connected (or a Mac with an older AutoKam), the phone does the exposure,
white balance and sideways-face checks itself, so filming alone still works.

## When the iPhone gets hot

AutoKam watches iOS's thermal state and the camera's own pressure level.

- **Warm:** the live view on the Mac drops to 8 frames a second.
- **Hot:** filming stays at the frame rate you chose. Hands are read less often, the live view
  is small and slow, and transfers wait. A notice says so.
- **Very hot (critical):** the same as hot. Heat never stops or blocks a take.
- **Alert tone:** if the phone reached hot (iOS's "serious" level) or worse at any point during a
  take, the phone plays a low three-note tone when that take ends.
- When it cools down everything goes back to normal and waiting takes are sent.
- iOS can still shut the camera down by itself past critical (Apple's "shutdown" pressure
  level); AutoKam can't prevent that.

## A plain phone screen

The phone's camera screen is drawn flat to keep its drawing work low: solid backgrounds, no
shadows, no see-through panels, no gradients and no animations. The sound meter is one solid
colour (green, yellow from -9 dB, red from -3 dB). The recording timer updates once a second.

**Settings → On screen → Hide the picture while filming** turns the camera picture on the phone's
screen off during each take (its preview connection is switched off; the recording has its own).
The take keeps recording, and the picture comes back when the take stops.

The Mac's status line shows which stabilization the camera is actually using (AutoKam asks for
"auto", and Apple says auto picks a mode based on the format and frame rate).

## Dropped frames

When a take loses 5 frames (the camera dropped them before they reached AutoKam, or the file
couldn't take them in time), the take is stopped and saved (not marked as a keeper), the phone
plays the alert tone, and a notice shows on the phone and on the Mac. Nothing films until you
tap **OK** on either one. The remote's Return doesn't clear it.

## If the app closes while filming or sending

- Takes are written in 2-second fragments, so a take cut off by the app closing still plays up
  to that point. It's marked cut off and sent to the Mac as usual.
- A take that can't be played (cut off by an older build) is kept on the iPhone, never deleted
  after sending, and left out of Final Cut on the Mac. It's in Files → On My iPhone → AutoKam →
  Takes.
- If the app closes twice while sending the same take, that take waits until you tap
  Settings → Send waiting takes now, so the app doesn't keep closing on launch.

## How it works

- The Mac advertises itself over Bonjour (`_autokam._tcp`); the iPhone finds it on its own —
  same Wi‑Fi or direct peer‑to‑peer Wi‑Fi.
- The iPhone encodes fragmented MP4 in 1‑second segments and sends each segment as soon as it
  exists. A local copy is kept until the Mac confirms it saved the take, so if Wi‑Fi drops the
  rest is sent when the Mac is back.
- The Mac rewraps the stream into a normal `.mov` (passthrough) and files it.
- Gestures use Vision hand‑pose detection on the camera frames (~10 checks/s).

## Building

```sh
brew install xcodegen
xcodegen generate
open AutoKam.xcodeproj
```

Pick an iPhone to run the camera, or "My Mac" to run the receiver. Code is in `AutoKam/`
(`Shared/`, `iOS/`, `macOS/`).

## TestFlight

`.github/workflows/ios-testflight.yml` archives and uploads. Put `*u` in a commit
subject on `main` to upload, `*b` to archive only, or run it by hand from Actions. Signing uses
Xcode cloud signing and never revokes certificates. The iOS build uploads first, then the macOS
build of the same version. For the Mac build, the app record in App Store Connect needs the
**macOS platform** added once (the app → Add Platform → macOS).

`.github/workflows/build-check.yml` compiles both platforms (unsigned) on every branch push.

## The Mac window

Each settings group on the Mac (Gestures, Final Cut Pro, Captions, Listening while you film,
Ingredients) folds up and starts closed, with a one-line summary beside its title. Click the
title to open it; each group remembers how you left it. Notes start open. "Send rough cut now"
stays on the Final Cut Pro title, and a missing library warning always shows.
