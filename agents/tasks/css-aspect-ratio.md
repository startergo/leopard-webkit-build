# Task: css-aspect-ratio - implement the CSS `aspect-ratio` property in WebKit 610 (missing entirely)

## Evidence (2026-12-04, nytimes.com on the 10.6 Mac Pro)
- CSS.supports("aspect-ratio","16/9") === false; CSSProperties.json has no aspect-ratio at all (only the separate
  aspectRatioOfImgFromWidthAndHeightEnabled setting for <img width height>).
- NYT's inline video player: the video sits absolutely positioned in a wrapper (div.css-11kuxu4, position:relative,
  computed height 0px) whose height comes from `aspect-ratio`. The user sees the video/poster overflowing its box and
  the player's controls (fullscreen / mute / share) floating mid-frame instead of on the video's edge, and a grey bar
  under the frame. aspect-ratio is used widely (cards, thumbnails, embeds) on current sites, so this is a general
  layout-compat gap, not NYT-only.

## Goal
Backport `aspect-ratio` from upstream WebKit (Rob Buis' implementation, landed late 2020 - 2021 in trunk; use
`git log -S aspect-ratio` knowledge / the upstream sources copied into .agent/upstream if provided, otherwise
implement from the spec https://drafts.csswg.org/css-sizing-4/#aspect-ratio):
- Parsing: `auto | <ratio> | auto && <ratio>`; <ratio> = <number> [ / <number> ]? ; zero/negative handling per spec;
  computed value + getComputedStyle serialisation ("auto", "16 / 9", "auto 16 / 9"); CSS.supports true; inherit/initial.
- RenderStyle storage (aspectRatioType + width/height doubles in rare non-inherited data) and style builder.
- Layout: RenderBox logical height from width (and width from height) for non-replaced block-level boxes, absolutely
  positioned boxes (including with insets), replaced elements (img/video/canvas/iframe: `auto <ratio>` uses the
  natural ratio when there is one), min-/max- constraints and the "automatic minimum size" rule, box-sizing
  (ratio applies to the box given by box-sizing), percentages resolving against it, and flex items (cross/main size
  from the ratio). Grid items: at least the stretch-less case. Keep it behind no flag (enabled by default).
- Must not change layout for any element that does not specify aspect-ratio.

## Tests (EXCEPTION to the read-only rule: write NEW files straight into the gate)
../../../tests/offline/webcore/css/<next free number>-aspect-ratio.html (look at the existing css pages and the gate
script for how css pages report): parsing/serialisation, block width->height, height->width, abs-pos with insets,
box-sizing border-box, min-height override, flex row item, replaced <video>/<img> with `auto` and with an explicit
ratio, and an NYT-shaped case: relative wrapper with aspect-ratio:16/9 width 334px containing an absolutely positioned
inset:0 <video> and a controls bar at right:0/bottom:0 -> controls' rect must sit on the wrapper's right/bottom edge.
Also add the relevant upstream WPT css/css-sizing/aspect-ratio tests you can run in the harness (subset is fine).

## Hard constraints
All existing gate pages must stay PASS (css suite incl. github-css; js suite incl. 85-89 media 3x). YouTube must not
regress. 10.6 toolchain: no std::optional/variant (use WTF::Optional), no C++20.

## Writable area
Source/WebCore/css/**, Source/WebCore/rendering/**, Source/WebCore/style/**, Source/WebCore/Sources*.txt if a new
file is unavoidable, plus the gate-page exception above. Nothing else; anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all
    ../../../tests/offline/run-webcore-gate.sh . --suite css --no-build
Never run ./build_610.sh yourself. No ssh. Commit with explicit paths only (never git add -A). Do not commit in the
root repo; the supervisor commits your gate page.

## Report
What was implemented (files/functions), spec cases covered and not covered, gate output, limits, MANUAL items.
FINAL reply must start with `FINAL REPORT`.
