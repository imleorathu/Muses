# Smoothness of five interactions on the Redmi 23129RA5FL

Measured on 2026-12-16 on the user's phone (`e13e023d`, Adreno 610, Impeller
OpenGL ES, 120 Hz, 8.3 ms frame budget). The installed app is signed with the
production key, so profile builds were re-signed with that key and updated in
place (`adb install -r`). No uninstall or data clear. First-install time stayed
2026-12-15 14:38:25.

Timelines come from the VM service (`getVMTimeline`) while `adb input` drove
the app. Raster times are `GPURasterizer::Draw`. Identical runs varied by about
50% (the phone was charging), so only large differences are reported.

## Baseline

| Interaction | UI thread | Raster p50 / p95 | Main cost |
| --- | --- | --- | --- |
| Player three-dot menu open/close | p95 2.6 ms | 12 / 77 ms | Glass panel growing over the player; cost rises with its area to ~80 ms |
| Album open/close (card zoom) | layout 11-14 ms on first frames | 75 / 90 ms | 32-41 render passes per frame versus 21 at rest |
| Folder search sheet open, type, close | p95 10.5 ms, layout to 18 ms | 66 / 88 ms | Blurred sheet moving with the keyboard |
| Settings open, Appearance, scroll | p95 2.4 ms | 26 / 49 ms | Glass close button and header over the scrolling page |
| Settings search typing | 32 frames over budget, layout to 16 ms | 11 / 31 ms | Whole Settings page rebuilt on each keyboard frame |

Impeller keeps no raster cache, so every glass surface is drawn again on every
frame while anything on screen moves.

## Fixes kept

1. `lib/widgets/muses_page_sheet.dart`: the sheet's inner `Navigator` is built
   once. The sheet reads all of `MediaQuery`, so it rebuilt on each keyboard
   frame and created a new `Navigator`, whose `didUpdateWidget` calls
   `changedExternalState` on every route and forces a full page rebuild.
   On the phone, `SettingsTab` builds on keyboard frames fell from 14 to 0 and
   UI frames over budget during Settings search from 32 to 6 (UI p95 10.1 to
   5.2 ms). Test: `test/muses_page_sheet_keyboard_test.dart` (fails on the old
   code with 5 page builds, passes with 1).
2. `lib/widgets/folder_search_sheet.dart`: the keyboard padding moved into a
   small widget, so keyboard frames no longer rebuild the result list. Not yet
   measured on the phone.

No shader, glass parameter, curve, duration or layout was changed.

## Tried and not kept

- Snapshot of the zooming album page (`SnapshotWidget`): raster ~80 to ~57 ms in
  one run, inside the noise. The album page loads rows and covers during the
  zoom, so a snapshot would freeze them and pop them in at the end.

## Device limits with full refraction

The menu, album zoom, folder sheet and Settings costs are GPU work for glass
that is moving or has moving content behind it. Earlier shader experiments
(`menu-transition-investigation-2026-12-14.md`) found no pixel-identical
speedup. None of these interactions reaches 60 or 120 Hz on this GPU.

## Not checked

- Folder sheet fix on the phone (USB debugging was revoked before the build was
  installed).
- Sheet behaviour after the Navigator change on the phone: Back on the first
  page closed the sheet; push/pop inside the sheet, the Close button, drag to
  dismiss and re-theming while open were not checked there.
- Light mode and the Material style.

## Follow-up: menu, album zoom and Settings sheet

Measured on the same phone with release builds signed by Gradle, using
per-frame raster times from a temporary log (removed afterwards). Builds A
(before) and B (after) were installed in place and run in alternation. Rounds
where a navigation tap missed were discarded.

| Item | Before p50 | After p50 | Change kept |
| --- | ---: | ---: | --- |
| Album close (Albums grid) | 82 ms | 40 ms | Yes |
| Album open | 82 ms | 84 ms | None |
| Settings sheet scroll | 27 ms | 27 ms | None |
| Three-dot menu over player | up to 80 ms | unchanged | None |

Kept: a closing zoom page (`muses_zoom_route.dart`) is drawn as one picture
taken when the close starts. The picture is scaled with the same low filter
and faded by its painter, so the full-page image filter layer is gone. The
page stays live while opening, during a back swipe, and while a video banner
plays. `muses_zoom_route_test.dart` checks both cases.

Tried and dropped:

- Holding the shell as a picture while the Settings sheet rests saved about
  5 ms over Library. That picture would show stale content above the sheet
  after a theme or language change made inside the sheet, so it was removed.
- Plain buttons instead of the glass close button in the sheet: no measurable
  difference. The remaining cost is the sheet itself, including Android's
  overscroll stretch on a list shorter than the screen.
- The menu: the shell under it is already a picture while it moves. What stays
  live is the full player (progress, lyrics, video), worth at most about 11 ms
  of an 80 ms frame. See `menu-transition-investigation-2026-12-14.md`.

Next step, not done: hold the page under a moving zoom page still as a
picture. It costs about 30 ms a frame by itself on the Albums grid. This needs
help from every route type a tab can show (`MaterialPageRoute` roots,
`SteadyPageRoute`, `MusesZoomPageRoute`).

The phone was restored with a normal release built from this source
(SHA-256 `55ce8f17752399c71ebcee32a66da51fa25e5ff3c650e8e2595d41da65b953c0`),
installed in place.
