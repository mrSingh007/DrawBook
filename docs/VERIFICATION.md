# Release verification

The initial release review took place on 7 November 2026 using Xcode 27.2, before Drawing AI was integrated.

## Source and privacy review

- Reviewed application source, project settings, tests, assets, and documentation.
- Removed the preconfigured Apple development team from both app build configurations.
- Moved local Xcode user state out of the source project; it is excluded from public packaging.
- Replaced personal device/setup notes and historical development logs with public installation instructions.
- No passwords, API tokens, private-key material, or third-party dependencies were found in the reviewed source. See the [Drawing AI privacy notes](../README.md#drawing-ai) for the current app’s optional provider requests.
- Added a repeatable source scanner and an allowlisted, staged source ZIP builder. Generated builds, signing artifacts, logs, personal notebooks, and Xcode user state are excluded.
- There was no `.git` directory in the reviewed workspace, so no commit history was available to audit.

## Fixes

- Import now rejects remote URLs and nonregular files before document parsing.
- Backup export refuses corrupt PDF backgrounds instead of producing an unrestorable backup.
- Regression coverage verifies path-traversal rejection without changing existing notebooks.
- Deferred teardown of an old drawing canvas no longer clears a newly attached page's shape selection.
- The library heading and create button adapt to narrow windows, and the PDF filter has a relevant empty state.

## Executed checks

- Project references, target membership, plists, shared scheme, icon assets, and Swift syntax: passed.
- Unsigned generic iOS simulator builds of the renamed DrawBook project, Debug and Release configurations: passed.
- All 51 XCTest regression cases: passed on the iPad (A16), iOS 27.2 simulator. The suite also passed after renaming the project, alongside one additional documentation screenshot test (52 total).

On 8 November 2026, all 106 current regression cases and the documentation screenshot test passed on the iPad (A16) simulator with iOS 27.2. The suite includes Drawing AI coverage for provider protocols, handwriting recognition, page tools, patch validation, and grouped undo.

The library, editor, and Drawing AI screenshots in `docs/screenshots/` were captured from native SwiftUI views using an isolated notebook store. The Drawing AI example used a fictional conversation without a network request or saved API key.

## Version 1.0.1

Version 1.0.1 (5) fixes moving and resizing shapes with a finger while Touch drawing is on (#4). Checked on 1 December 2026:

- CI on #4: 119 regression cases passed on the iPad (A16) simulator; the handwriting recognition case skipped on the runner, as it did before.
- On an iPad Air 11-inch (M4) with iPadOS 27.2.1, XCUITest finger drags in Pencil mode and with Touch drawing on: a 180 x 140 point drag moved a rectangle 180 x 140 points, and a 120 x 100 point drag on the resize handle grew it by 120 x 100 points. Version 1.0 moved it only 44 x 34 points and did not resize it with Touch drawing on.
- With Touch drawing on, a finger laser trail starts where the finger touches down.

## Version 1.1

Version 1.1 (7) adds Default, Dark, and Light appearance (#6) and image import (#7). Checked on 1 and 2 December 2026:

- In dark mode, PencilKit rendered black ink as white in PNG and PDF exports, page thumbnails, and AI page images once the light-only lock was gone. Rendering now uses light traits; a regression test covers all four outputs. Version 1.0.1 was not affected.
- Drawing AI permission moved to a new version. After the update the chat stays off, and the library shows Confirm Drawing AI again until the user reviews the updated notice, which mentions images, and taps Activate.
- Backup restore accepts only single JPEG or PNG images up to 2048 pixels on the longest side.
- 131 regression cases passed on the iPad (A16) simulator with iPadOS 27.2 in dark mode, including restoring a backup with a transparent PNG picture.
- In Shapes mode with Touch drawing off, a finger on an unselected picture now moves the page instead of the picture, and so does a finger on a selected picture that fills the page, which can't move anyway; its corner still resizes it. A drag inside the box of a selected shape, line, path, or text box above a picture moves it instead of the picture beneath, while a tap there still selects the picture. A regression test covers these rules and fails with each one reverted. XCUITest in dark mode: a finger drag on an unselected photo scrolled the page where 1.1 (6) moved the photo, and a tap on the photo followed by a finger drag moved it.
- Pen nibs get a light outline and color swatches a ring on the dark toolbar, and the toolbar popovers have an opaque background, so they stay readable over photos. Compared on screenshots of 1.1 (6) and 1.1 (7) in Dark and Light.
- XCUITest on the same simulator in dark mode, with the app set to Dark and to Light: library, editor, page thumbnails, adding a photo from the Photo Library without a permission prompt, the photo beneath ink, and rotating it from the Shapes popup. With permission from 1.0.1 and a saved key, the library and AI configuration show Confirm Drawing AI again in light and dark appearance.

## Version 1.2

Version 1.2 (8) adds dark pages, a Touch to Scroll button, and text that adjusts to its box. Checked on 24 December 2026:

- Dark pages change only the display. Regression tests cover unchanged ink and shape data, black shown as white, picked colors surviving the conversion in both directions, and white paper for PNG, PDF, and AI page images. Drawing AI is told how colors appear on a dark page and can edit and clear it.
- With Touch to Scroll on, a finger moves only an object that a tap has selected; before, scrolling over a shape or text box moved it. XCUITest finger drags: on a fresh installation the button is on and a drag draws nothing; a drag across an unselected text box left it in place, and after a tap the same drag moved it; with the button off, the finger draws.
- Dragging the corner of a text box changed its font size from 24 to 93 points in XCUITest. Regression tests cover growing, shrinking, long text, long links, text without spaces, small text, rotated boxes, cancelled drags, and undo.
- XCUITest on the iPad Pro 11-inch and iPad Air 13-inch simulators: switching dark pages on an open page with ink, highlighter, and a shape; drawing and erasing on it; color picker and page thumbnails.
- 142 regression cases passed on iPad simulators with iPadOS 27.2. No physical iPad was used for this version.

## Version 1.3

Version 1.3 (9) remembers the pen settings, puts navigation and tools in one bar, and opens the options beneath the selected tool. Checked on 25 December 2026:

- The last pen, the color, opacity, and size of each pen, the eraser size, and the shape settings are kept on the device for all notebooks. Regression tests cover saving, reading back, and damaged values, and fail with saving removed, with the eraser remembered as a pen, or with one damaged pen resetting the others. In XCUITest a pen set to 12 points and 50% opacity kept both in a new notebook and after a restart.
- XCUITest on the iPad Air 11-inch simulator: the first tap selects a tool and the second opens its options beneath it; a new color keeps the opacity.
- In portrait on the iPad mini simulator, an arrow at the edge of the bar shows that more tools follow and pages through them. Edit Text and Delete for a selected object stay in sight.
- In a 375-point-wide window the bar has two rows, and the back button lies beside the window controls and works. The remembered pen is in clear sight after resizing and reopening, and paging from one end to the other showed all nine tools checked, in both directions. XCUITest could not set a window width between that and full screen, so none was checked.
- Opening a toolbar menu raised the on-screen keyboard over the page, in 1.2 as well. The canvas no longer asks for a keyboard: XCUITest counted one keyboard in 1.2 and none in 1.3, and typing in Add Text still works. A regression test covers it.
- 146 regression cases passed on an iPad simulator. No physical iPad was used for this version.
- The editor and Drawing AI screenshots were captured again in the simulator with fictional content, without a network request or saved API key.

## Version 1.3.1

Version 1.3.1 (10) fixes ink missing on dark pages. A user reported that part of a dark page sometimes hides the ink, until dark pages are turned off and on. Checked on 25 December 2026:

- With Appearance set to Default on a dark iPad, iPadOS switches the app to light and back in the background for its app switcher pictures, and the page switched along. A PencilKit canvas that changes style while it renders can keep outdated tiles: in the simulator, 10 of 47 pages switched during rendering had a rectangle in which black ink stayed black on dark paper. The saved ink was never affected.
- The page now keeps its look in the background and catches up when the app returns. In the simulator, it switched four times during two trips to the background before the change and not at all after it; it still follows when the iPad itself turned light in the meantime. Switching a page that has finished rendering left no such rectangle in 69 runs.
- In the user's picture the rectangle was empty instead of black. That exact look was not reproduced in the simulator, so the fix still needs a check on a physical iPad.
- A regression test covers which appearance a page follows. 147 regression cases passed on an iPad simulator.

## Version 1.4

Version 1.4 (11) makes the pen icons match light mode, turns handwriting into text, and searches for words on pages.

The pen icons in the toolbar follow light and dark appearance. A user reported dark pen icons in light mode that also look larger than the other tools. Checked on 27 December 2026:

- The bodies of five pens had one fixed dark color. They are now light on the light toolbar and stay dark on the dark one, and all pen icons are 26 instead of 34 points tall, close to the symbols beside them. The tap area is unchanged.
- Compared on screenshots of the whole bar in light and dark appearance on the iPad (A16) simulator with iPadOS 27.3.
- A regression test covers the body color of these pens in both appearances and fails with the fixed color.
- The color band of the monoline and reed pens has an edge, so white ink shows on the light body and black ink on the dark one.

Handwriting as text and search for words on pages, both recognized on the device. Checked on 27 December 2026:

- Both features were used in the app on two simulators with iPadOS 27.3, in light and dark appearance, landscape and portrait: turning a page into text and adding it as a text box, and finding a written word and opening its page.
- Measured on an iPad (iPadOS 27.2.1) with pen strokes of real people from the public data set PluColl under CC BY 4.0: of 1,032 mostly cursive English and Dutch words, 521 were read exactly and 638 are found by the search, which also uses less likely readings. German sentences and writing with Apple Pencil in the app were not part of this measurement.
- Reading some 300 pages in a row ended the app on the iPad, because Vision kept the memory of each image mapped. With pixel buffers, 800 pages in a row were read.
- 152 regression cases passed on the same simulator, including the order of recognized lines, search in typed and handwritten text, the saved search text, its removal when the ink changes or the page is deleted, and results from a copied notebook.
- On 28 December 2026 the same 152 cases passed on an iPad Air 11-inch (M4) with iPadOS 27.2.1. They do not cover writing with Apple Pencil in the app.

## Remaining hardware checks

Before distributing a signed release, check on a physical iPad:

1. Stylus alignment, pressure/tilt where supported, palm rejection, and fast erasing.
2. Drawing, zooming, two-finger page turns, undo/redo, and background/resume with saved notes intact.
   Move and resize a shape with a finger with Touch to Scroll on (after tapping it) and off. With it off, a finger
   laser trail starts where the finger touches down; with it on, the laser follows only the pencil.
   With dark pages on and Appearance set to Default on a dark iPad, leave the app and return several times; all ink
   stays visible and new strokes show everywhere.
3. Handwriting as text and page search with real handwriting, in several sizes and languages.
4. PDF import, image import from Photos and Files, PNG/PDF export, and editable backup/restore through Files, in light and dark appearance.
5. Reinstalling over an existing installation with its original signing team and Bundle Identifier.
6. Compact layouts and larger accessibility text sizes on the devices you intend to support.

No physical-device installation or App Store submission was performed in the initial review. Passing tests does not imply the absence of all bugs. The selected name, DrawBook, is intentionally not claimed to be unique or trademark-cleared.
