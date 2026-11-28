# AutoKam — where it could go

Ideas for making AutoKam the best solo-creator camera there is, roughly in order of payoff.

## 1. Never lose a take, never think about the camera
- **Pre-roll buffer:** keep the last 3–5 s in memory, so a take that starts with a gesture
  still includes the moment before it. Nothing is ever cut off at the start.
- **Instant replay on the Mac:** the moment a take lands, play it back on the Mac (or a
  thumbnail strip) so she can judge it without touching the phone.
- **Auto-retake detection:** flag takes where she stumbles (long pause, "ugh", restarting a
  sentence). On-device speech recognition marks them as likely bad before she even gestures.
- **Battery / storage / heat guard:** warn early, step down from 4K60 automatically if the
  phone is overheating instead of letting iOS cut the camera.

## 2. Editing done before she sits down
- **Script mode:** paste the script, split into segments. The phone shows the next line
  (teleprompter at the top of the screen near the lens), and takes are named after the line.
- **Auto rough cut:** the Mac assembles the Good Takes in segment order into one timeline and
  exports a Final Cut Pro XML / Premiere XML / DaVinci project, ready to open.
- **Silence trimming:** strip dead air at the head and tail of each kept take automatically.
- **Transcripts and captions:** on-device transcription of each take; SRT captions next to
  the file; search all takes by what was said.
- **Best-take picker:** when a segment has several kept takes, rank them by audio level, focus,
  and fluency.

## 3. Pro capture
- **Apple Log / HDR** recording option, with a LUT applied to the preview.
- **Manual exposure, white balance, focus lock** with on-screen sliders, plus zebras and
  focus peaking.
- **Shutter-angle aware 24/25/30/50/60** frame rates and a 180° shutter option.
- **Second camera:** a second iPhone as B-cam, synced by timecode, both streaming to the Mac.
- **Wireless mic support:** proper Bluetooth / Apple wireless mic routing, with per-take audio
  level normalisation and a backup "safety" track from the built-in mic.

## 4. Smarter hands-free control
- **Voice commands** as an alternative to gestures ("cut", "again", "keep").
- **Apple Watch remote:** tap or double-pinch on the Watch to start / cut / keep.
- **Custom gestures:** record your own gesture for each action (a few samples, on-device).
- **Face tracking framing:** keep her centred with a smooth digital crop when using 4K for a
  1080p or vertical output.

## 5. Mac Studio as the control room
- **Big live monitor:** full-quality preview, safe-area guides, rule-of-thirds, audio meters.
- **Take board:** segments × takes grid with thumbnails, star ratings, notes, drag to reorder.
- **One-click export** of the session to a chosen editor, or straight to a shared folder.
- **Several phones at once,** each labelled (A-cam, B-cam).

## 6. Reliability and polish
- **Unit tests** for the gesture classifier with recorded hand-pose samples, so every change
  is checked against real hands before it ships.
- **Developer ID + notarization** for the direct-download Mac build (needs the App Store
  Connect key's Developer ID permission).
- **Crash and diagnostics upload** so issues show up without anyone emailing logs.
