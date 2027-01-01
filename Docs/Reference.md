# Reference

Everything about `screenshots.json`, the `screenshots` tool and the `ScreenshotAutomator` test library. The short version is in the [README](../README.md).

- [How it works](#how-it-works)
- [`screenshots.json`](#screenshotsjson)
- [Sizes](#sizes)
- [Frame styles, background, captions](#frame-styles-background-captions)
- [Header and search images](#header-and-search-images)
- [Commands and exit codes](#commands-and-exit-codes)
- [Output](#output)
- [Test library](#test-library)
- [Platform notes](#platform-notes)
- [Coding agents](#coding-agents)
- [Troubleshooting](#troubleshooting)
- [Migrating from 1.x](#migrating-from-1x)

## How it works

1. `screenshots run` plans one **run** per size × language × appearance and picks the newest installed simulator whose display has an accepted pixel size for that size.
2. It builds each target once (`xcodebuild build-for-testing`), then runs your UI tests per run (`test-without-building`, `-testLanguage`/`-testRegion`, `-parallel-testing-enabled NO`, `-collect-test-diagnostics never`). It boots the simulator, sets status bar 9:41 and the appearance, and cleans up afterwards. It only shuts down simulators it started itself.
3. `shot("Name")` attaches the screenshot to the test result as `sa2v2__Name`. The tool exports the attachments from the `.xcresult` into `raw/`.
4. The composer draws background, frame and headline in the exact App Store size; the validator checks the result.

Every test method is its own run: if one fails, the screenshots of the others are still exported and composed, and the command exits with 1; the messages of the failed tests come first in its output.

## `screenshots.json`

Complete example (all options):

```json
{
  "version": 2,
  "project": "Plantner.xcodeproj",
  "targets": [
    {
      "platform": "iOS",
      "scheme": "Plantner",
      "tests": "PlantnerUITests/Screenshots",
      "sizes": ["iphone-6.3", "iphone-6.9", "iphone-duo-outer", "ipad-13"],
      "landscape": []
    },
    {
      "platform": "tvOS",
      "scheme": "PlantnerTV",
      "tests": "PlantnerTVUITests/Screenshots",
      "sizes": ["appletv"]
    }
  ],
  "languages": ["de-DE", "en-US"],
  "appearances": ["light", "dark"],
  "permissions": ["photos"],
  "style": {
    "background": { "gradient": ["#1f881b", "#79b474"], "angle": 135 },
    "frame": "outline",
    "frameColor": "#000000",
    "caption": { "color": "#FFFFFF", "position": "top" }
  },
  "sizeStyles": {
    "appletv": { "background": { "color": "#102a43" }, "frame": "none", "caption": null }
  },
  "shots": {
    "01_Home": {
      "title": { "de-DE": "Alle Pflanzen im Blick", "en-US": "All your plants at a glance" },
      "subtitle": { "de-DE": "Mit Erinnerungen", "en-US": "With reminders" }
    }
  },
  "artwork": {
    "header": {
      "devices": [
        { "size": "ipad-13", "shot": "01_Home", "x": 0.3, "y": 0.6, "height": 1.0, "angle": -6 },
        { "size": "iphone-6.3", "shot": "01_Home", "x": 0.55, "y": 0.75, "height": 1.3 }
      ]
    }
  },
  "macCanvas": { "width": 2880, "height": 1800 },
  "output": "screenshots"
}
```

Paths (`project`, `workspace`, `frameImage`, `image`, `output`) are relative to the folder of `screenshots.json`.

| Field | Default | Meaning |
|---|---|---|
| `version` | required | Must be `2`. |
| `project` / `workspace` | required: exactly one | Xcode project or workspace, with the extension. Spaces are fine. |
| `targets` | required | One entry per scheme that runs UI tests; each has `platform`, `scheme`, `tests`, `sizes` and optionally `landscape`. |
| `targets[].platform` | required | `iOS`, `tvOS`, `watchOS` or `macOS`. Every size in `sizes` must belong to this platform. |
| `targets[].scheme` | required | Scheme to build and test. |
| `targets[].tests` | required | `<UITestTarget>/<TestClass>`, passed to `-only-testing:`. |
| `targets[].sizes` | required | Size IDs, see [Sizes](#sizes). |
| `targets[].landscape` | `[]` | Subset of `sizes` captured in landscape (the device is rotated; the output image is landscape). tvOS and macOS are always landscape. |
| `languages` | required | App Store codes such as `de-DE`, `en-US`, `zh-Hans`. `de-DE` runs as `-testLanguage de -testRegion DE`; a code without a two-letter region (`zh-Hans`) has no region. |
| `appearances` | `["light"]` | `light` and/or `dark`. Dark images get the suffix `_dark`. Not available on tvOS. |
| `permissions` | `[]` | `simctl privacy grant` services (for example `photos`, `camera`) granted for the app before each run. |
| `style` | see below | Look of all images. |
| `sizeStyles` | `{}` | Per size ID; **replaces** `style` completely for that size (missing fields take their defaults, not the values from `style`). |
| `shots` | `{}` | Headline (`title`) and optional `subtitle` per shot name and language. A shot without an entry gets no text. |
| `artwork` | `{}` | Images for the product page header (`header`) and the search results (`search`), see [Header and search images](#header-and-search-images). |
| `macCanvas` | 2880×1800 | Output size for Mac screenshots; use one of the sizes the App Store accepts for Mac (the `mac` row below, landscape). The validator requires every Mac image to have exactly this size. |
| `output` | `screenshots` | Output folder. |

`style` fields:

| Field | Default | Meaning |
|---|---|---|
| `background` | gradient `#2B2B2F` → `#5A5A63`, angle 135 | Either `{ "color": "#RRGGBB" }` or `{ "gradient": [colors…], "angle": 135 }`: `gradient` lists at least two stops, `angle` (default 135) sets the direction, see [Frame styles](#frame-styles-background-captions). Colors are `#RGB` or `#RRGGBB`. |
| `frame` | `outline` | `outline`, `bezel`, `image` or `none`, see [Frame styles](#frame-styles-background-captions). `iphone-duo-tabletop` uses `tabletop3d` (only valid there) unless its own `sizeStyles` entry names a `frame`. |
| `frameColor` | `#000000` | Line / ring color. |
| `frameImage` | none | PNG for `frame: image`; required in that case. |
| `tabletop` | `{"hingeAngle": 105, "yaw": -28, "pitch": 18}` | View of the `tabletop3d` frame in degrees: `hingeAngle` 60–170 (180 = flat), `yaw` −60–60 (turn around the vertical axis; negative shows the device from the right), `pitch` 5–60 (how far the camera looks down). Missing fields keep their default. |
| `caption` | white, top | `color` (default `#FFFFFF`), `position` (`top` or `bottom`, default `top`) and `font` (path to a `.ttf`/`.otf`, default the bold system font). `"caption": null` switches all text off (for example on the Watch). |

Rules the tool enforces (each problem is reported as `path: message`, exit code 2):

- Shot names contain only letters, digits, `_` and `-`.
- Titles and subtitles must exist for **every** language and use exactly the configured language codes (a title under `de` while the language is `de-DE` is an error with the hint to use `de-DE`).
- `frame: image` needs `frameImage`; colors must be valid; `landscape` entries must be in `sizes`.
- `frame: tabletop3d` only in `sizeStyles.iphone-duo-tabletop` (where it is the default anyway: a `sizeStyles.iphone-duo-tabletop` entry without `frame` keeps it); `iphone-duo-tabletop` is always portrait, so it may not appear in `landscape`; `tabletop` angles must lie in the ranges above.
- `artwork` knows only `header` and `search`; every device needs a `size` that is in the `sizes` of a target.
- An iPhone size set needs `iphone-6.3`, an iPad size set needs `ipad-13`, Mac needs `mac`, Apple TV needs `appletv` (App Store requirement). More than one Watch size is an error. A set without iPhone Duo gives a warning (from April 2027 required for apps built with the iOS 27.1 SDK).

## Sizes

The only hand-maintained table is `Sources/ScreenshotCore/StoreSizes.swift`. Verified against <https://developer.apple.com/help/app-store-connect/reference/screenshot-specifications> on 2026-11-14; Apple changes it about once a year. `screenshots sizes` lists the table and the simulator that would be used.

| ID | Platform | Required | Accepted pixel sizes (portrait; Apple TV and Mac are used in landscape) |
|---|---|---|---|
| `iphone-6.3` | iOS | yes | 1206×2622, 1179×2556 |
| `iphone-6.9` | iOS | no | 1320×2868, 1290×2796, 1260×2736 |
| `iphone-duo-outer` | iOS | no | 1398×2034 |
| `iphone-duo-inner` | iOS | no | 2007×2853 |
| `iphone-duo-tabletop` | iOS | no | 2007×2853, portrait only; same App Store slot as `iphone-duo-inner` (at most 10 images for both together) |
| `ipad-13` | iOS | yes | 2064×2752, 2048×2732 |
| `ipad-11` | iOS | no | 1668×2420, 1668×2388, 1640×2360, 1488×2266, 1512×2316 |
| `appletv` | tvOS | yes | 1080×1920, 2160×3840 (images are 1920×1080 or 3840×2160) |
| `mac` | macOS | yes | 1800×2880, 1600×2560, 900×1440, 800×1280 (images are 2880×1800, 2560×1600, 1440×900 or 1280×800) |
| `watch-ultra` | watchOS | no | 422×514, 410×502 |
| `watch-series` | watchOS | no | 416×496, 396×484 |
| `watch-se` | watchOS | no | 368×448 |

A size is chosen like this: among the installed device types with a display of an accepted pixel size (earlier entries in the list win), the one with the newest minimum runtime. Of that device type a **booted** simulator is used (it may have been prepared by hand, like the pose of an iPhone Duo with an Xcode before 27.3); two booted ones of the type are an error naming both. Without a booted one, the highest installed runtime wins. No match installed: error naming the size and the pixel sizes wanted; the tool never uses another size. PNG or JPEG, no alpha channel, at least one image per size and language, and at most 10 per App Store slot and language are checked for every final image. `iphone-duo-tabletop` has no slot of its own: its images go into the slot of `iphone-duo-inner`, so both count together.

## Frame styles, background, captions

| `frame` | Look |
|---|---|
| `outline` | Thin line (0.6 % of the shorter device side) along the screen edge; the screenshot is clipped to the device's corner radii, taken per corner from the simulator profile. On iPhones with a Dynamic Island a black capsule is drawn (simulator screenshots do not contain it). |
| `bezel` | Filled ring (2.2 % of the device width) around the screen, like a stylized case. Same island rule. |
| `image` | Your own PNG with a transparent screen area in its center. The tool finds the area by walking from the image center to the first opaque pixel on each side. The area's aspect ratio must match the screenshot within 1 %, otherwise the run fails. No island is added. |
| `none` | Screenshot with rounded corners straight on the background. |
| `tabletop3d` | Only for `iphone-duo-tabletop`, and its default there. The iPhone Duo half open on the table in 3D: the portrait screenshot is split at the fold (the middle row), the lower half lies flat on the table, the upper half stands in the hinge angle. Bodies with thickness and light shading, round outer corners from the device profile, the hinge as a roller, a soft shadow on the table, outlines in `frameColor`. The device fills the width below the title. Change the view with `tabletop`. |

On macOS the window screenshot is drawn with a soft shadow on the canvas (16:10), whatever `frame` says. Devices with two displays (iPhone Duo) get no drawn island.

**Gradient angle.** Direction in screen coordinates: `0` = left to right, `90` = top to bottom, `45` = top-left to bottom-right, `135` = top-right to bottom-left. (This is not the CSS convention.)

**Captions.** The caption area is 18 % of the canvas height at the top or bottom. The title is bold, starts at 4.2 % of the canvas height (subtitle regular, 2.6 %), wraps to at most 2 title lines and 1 subtitle line, shrinks in 5 % steps down to 60 % and is then shortened with "…". Text never leaves the caption area. Emoji, umlauts and non-Latin scripts are laid out with CoreText font fallback. `font` takes a path to a `.ttf`/`.otf` file.

## Header and search images

From iOS 27 and iPadOS 27 on the App Store can show a separate image above the product page and in the search results. Both are optional: without them the store shows your screenshots in the search results. The tool builds them from the screenshots it has already taken, one image per language, in `screenshots/artwork/<language>/`. They are not part of `final/`, because they are no screenshots; upload them in App Store Connect.

| ID | App Store Connect | Size of the image | Safe area (from the top left) |
|---|---|---|---|
| `header` | Product page header | 3840×1646 | 1646×661 at 1097, 493 |
| `search` | Search results | 3840×2560 | 2168×1030 at 836, 765 |

Verified against <https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications> on 2026-12-27. Apple crops the images differently per device; only the safe area is visible everywhere. `index.html` marks it with a dashed line, so put what matters there and let the rest run off the canvas.

```json
{
  "version": 2,
  "project": "Demo.xcodeproj",
  "targets": [
    { "platform": "iOS", "scheme": "Demo", "tests": "DemoUITests/Screenshots", "sizes": ["iphone-6.3", "ipad-13"] }
  ],
  "languages": ["de-DE", "en-US"],
  "artwork": {
    "header": {
      "devices": [
        { "size": "ipad-13", "shot": "01_Home", "x": 0.3, "y": 0.6, "height": 1.0, "angle": -6 },
        { "size": "iphone-6.3", "shot": "03_Detail", "x": 0.55, "y": 0.75, "height": 1.3 }
      ]
    },
    "search": {
      "background": { "color": "#1f881b" },
      "devices": [{ "size": "iphone-6.3", "shot": "01_Home", "y": 0.7, "height": 1.2 }]
    }
  }
}
```

| Field | Default | Meaning |
|---|---|---|
| `devices` | required | The devices from back to front: later ones cover earlier ones. |
| `devices[].size`, `devices[].shot` | required | Which screenshot: a `size` from `targets` and the name of a `shot`. |
| `devices[].x`, `devices[].y` | 0.5 | Center of the device as fraction of the width and height of the image (`0`, `0` = top left). |
| `devices[].height` | 0.8 | Height of the device as fraction of the height of the image. More than 1 runs off the image. |
| `devices[].angle` | 0 | Rotation in degrees, clockwise. |
| `devices[].frame` | that of the size | `outline`, `bezel` or `none`, only for this device. |
| `background` | that of `style` | As in `style`, or your own picture: `{ "image": "artwork/table.png" }`. |

**Your own picture as background.** With `image` the header can be a drawn scene, a photo or a poster, and the devices with their current screenshots are placed on it. PNG or JPEG, the path is relative to the folder of `screenshots.json`. The picture must be at least as large as the image (see the table above); it fills it, and what does not fit is cut off evenly. If the picture contains text, give one file per language, for every language:

```
"background": { "image": { "de-DE": "artwork/table-de.png", "en-US": "artwork/table-en.png" } }
```

Each device gets the frame of its size (`style` / `sizeStyles`, so `iphone-duo-tabletop` appears in 3D) and a soft shadow. Titles are not drawn. With several `appearances` the first one is used. A run filtered with `--size` or `--scheme` rebuilds an image only if it covers all sizes the image needs; after changing `artwork`, `screenshots compose` is enough.

Apple's [asset best practices](https://developer.apple.com/app-store/asset-best-practices/) ask for a single clear idea and rule out prices, web addresses and Apple awards.

## Commands and exit codes

| Command | Purpose |
|---|---|
| `screenshots init` | Asks for scheme, UI-test target, sizes, languages, frame style and two gradient colors; writes `screenshots.json` and `<UITestTarget>/Screenshots.swift`, offers to add `screenshots/raw/` and `screenshots/.work/` to `.gitignore`. Never overwrites an existing config or test file. The wizard offers iOS sizes and preselects the required ones plus every installed one except `iphone-duo-inner` and `iphone-duo-tabletop` (they need the device unfolded); add tvOS/macOS/watchOS targets by hand. **Without a terminal or with `--yes` it asks nothing**: `--scheme`, `--ui-tests`, `--size` (repeatable), `--language` (repeatable), `--frame`, `--frame-image`, `--gradient` (twice) override the defaults, `--no-gitignore` leaves `.gitignore` alone; invalid values exit with 2. |
| `screenshots run` | Capture, compose, validate, write `index.html`. Filters: `--size`, `--language`, `--scheme` (each repeatable; a scheme no target has is an error). With Xcode 27.3 or later the tests put the iPhone Duo into the pose each size needs. With an older Xcode the run stops before each change of the pose and waits for Enter while you change it (if you cancel, the runs that need it are skipped); without a terminal the tool then stops before capturing and tells you to run the sizes one after another. |
| `screenshots compose` | Rebuild final images and artwork from existing raw images. Starts no simulator. Same filters. |
| `screenshots check` | Config, installed simulators, required sizes, texts without a matching shot (once `raw/` has images). Changes nothing. |
| `screenshots sizes` | All known sizes and the chosen simulator, and the artwork sizes. |

All commands take `--config <path>` (default `./screenshots.json`).

| Exit code | Meaning |
|---|---|
| 0 | Success (warnings are allowed). |
| 1 | An image is missing, a test run failed, a validation error occurred, or no simulator is installed for a size. |
| 2 | Invalid or unreadable configuration. |

Environment: `SCREENSHOTS_COMMAND_TIMEOUT` is the longest time in seconds one `xcodebuild`/`simctl` call may run (default 1200). A test run that times out is tried once more; a second timeout is a failure.

## Output

```
screenshots/
├── raw/<size>/<language>-<appearance>/<shot>.png    raw screenshots, unchanged
├── final/<language>/<size>_<shot>[_dark].png        final images, exact App Store size
├── artwork/<language>/header.png, search.png        product page header and search results
├── index.html                                       overview of the final images
└── .work/                                           derived data and result bundles
```

`final/<language>/` uses App Store language codes, so `fastlane deliver` can read the folder directly. A run replaces all outputs of its scope: old images of the same size and language never stay behind, and a run without exported screenshots deletes its raw folder instead of leaving stale files. Commit `final/` if you like; add `raw/` and `.work/` to `.gitignore`.

## Test library

Add the package product `ScreenshotAutomator` to the UI-test target and subclass `ScreenshotTestCase`:

| API | Meaning |
|---|---|
| `launch(extraArguments:environment:)` | Starts the app with the default arguments **plus** `extraArguments`. |
| `shot(_ name:)` | Takes a screenshot of the right display and attaches it (nothing is written to disk). Waits `settleDelay` first. Invalid names fail the test. |
| `tap(id:timeout:)` | Taps the first element with that `accessibilityIdentifier`. |
| `waitFor(_:timeout:)` | `waitForExistence`, returns `Bool`. |
| `class var launchArguments` | Default `-UITEST -LOAD_MOCK_DATA -DISABLE_ANIMATIONS -SKIP_ONBOARDING`; override to change. |
| `class var settleDelay` | 0.5 s. |
| `isTabletop` | `true` while `iphone-duo-tabletop` is captured. Take tabletop-only shots with `try XCTSkipUnless(isTabletop)` and skip the others with `try XCTSkipIf(isTabletop)`. |

Your app reacts to the launch arguments itself, for example `CommandLine.arguments.contains("-UITEST")`. Other states can be started with your own arguments (`-SCREEN detail`). System permission dialogs are tapped away by an interruption handler (last button), independent of language; for a controlled result grant permissions through `permissions` instead.

On a device with two displays `shot()` captures the display named by the tool (`primary`, `primary-1`) and fails if the app is not running on it, on either display. For `iphone-duo-outer` the Duo must be closed, for `iphone-duo-inner` the app must be landscape (opened flat), for `iphone-duo-tabletop` portrait (tabletop pose); `shot()` waits up to 5 s for that (after folding, the app takes about 3 s to turn) and otherwise fails with what to do. Built with Xcode 27.3 or later, `launch()` sets the hinge and turns the device (upright when opened flat, on its side for the tabletop), and the class `tearDown()` closes it again, also after a failed test; if you override `class func tearDown()`, call `super.tearDown()`.

**Tabs.** SwiftUI's `TabView` ignores an `accessibilityIdentifier` on its tabs (the identifier lands on the tab's content). On iPhone, iPad and iPhone Duo the system exposes the SF Symbol name of each tab as the identifier of the tab button, so give every tab its own symbol and use `tap(id: "list.bullet")` (see `Example/`). On Apple TV navigate with `XCUIRemote`.

## Platform notes

- **iPhone, iPad.** Status bar override and appearance through `simctl`. iPad uses the floating tab bar on iPadOS 18+ (no `TabBar` element); see Tabs above. The iPad also shows the date in its status bar, in the system language of the simulator and not in the language of the run: on a German simulator the `en-US` images read "Freitag 1. Jan.". `screenshots check` cannot see that. Set the language in the simulator's Settings and capture that language again with `--size ipad-13 --language en-US`.
- **iPhone Duo.** The device has three poses. With Xcode 27.3 or later the tests set them themselves (`XCUIHinge`):
  - **Closed** (after booting): the app runs on the outer display, `iphone-duo-outer`. With an older Xcode this is automatic only on a freshly booted Duo; after opening it, close it in DeviceHub again.
  - **Opened flat**: the inner display lights up and shows the app in landscape, `iphone-duo-inner` with `"landscape": ["iphone-duo-inner"]` in the target. The Duo is closed again after each run (one size, language and appearance). If a run dies before that (a crash or a timeout), it stays open until the next `iphone-duo-outer` run closes it or the simulator shuts down.
  - **Tabletop** (half open, standing on the table): the inner display shows the app **in portrait**, with the fold as a horizontal band across the middle (`GeometryProxy.reservedRegions(kind: .division)`; `ArrangementView { … } secondary: { … }.arrangementViewStyle(.split)` splits exactly there). `iphone-duo-tabletop` captures it and draws it in 3D (`tabletop3d`).

  The hinge alone does not make a tabletop: half open and upright the inner display stays in landscape with a vertical fold (like a book), so the tests also turn the device on its side. There is no way to change a pose from the command line (`simctl` and `devicectl` cannot; Xcode 27 has no `Simulator.app` any more). With an Xcode before 27.3 the package still builds, but `iphone-duo-inner` and `iphone-duo-tabletop` fail until you set the pose in **DeviceHub** (hinge slider, or the "Tabletop" preset); then run that size with `--size`. The tool uses the running device (the booted one, if there are several Duo simulators; boot only one) and leaves it running; the pose is lost when the simulator shuts down. The wrong pose fails with a message saying which pose is needed instead of producing a wrong or black image. Both inner sizes are not part of the example configuration; to add the tabletop, extend it like this and give the app a screen of its own for the table (see `TabletopView` and `testTabletop` in `Example/`):

```json
{
  "version": 2,
  "project": "Demo.xcodeproj",
  "targets": [
    {
      "platform": "iOS",
      "scheme": "Demo",
      "tests": "DemoUITests/Screenshots",
      "sizes": ["iphone-6.3", "iphone-duo-outer", "iphone-duo-tabletop", "ipad-13"]
    }
  ],
  "languages": ["de-DE", "en-US"],
  "style": {
    "background": { "gradient": ["#1f881b", "#79b474"], "angle": 135 },
    "tabletop": { "hingeAngle": 105, "yaw": -28, "pitch": 18 }
  },
  "shots": {
    "05_Tabletop": { "title": { "de-DE": "Gießplan auf dem Tisch", "en-US": "Your watering plan on the table" } }
  }
}
```

- **Apple TV.** Landscape, outline without corner radius. No touch: navigate with `XCUIRemote.shared.press(…)` or start in a state with launch arguments. tvOS simulators cannot switch appearance, so only `light` is supported; `dark` fails with a clear message.
- **Mac and Apple Watch.** Implemented and unit-tested but **not verified against a real run yet**; they need local setup (UI automation on the Mac, a watchOS runtime). See [issue #6](https://github.com/matthias-karl/ios-screenshot-automator/issues/6).
- **Landscape.** List sizes in `landscape` to rotate the device (primary display only) and get landscape output. Every other size is turned back to portrait, and a raw image in the wrong orientation is rejected.

## Coding agents

`skills/ios-screenshots/SKILL.md` is an agent skill (the `SKILL.md` format read by Claude Code, Codex and OpenCode): prerequisites, non-interactive setup, rules for writing the test, how to run and how to read failures. `Scripts/install.sh` links it into the global skill folders of the agents it finds (`~/.claude/skills`, `~/.codex/skills`, `~/.config/opencode/skills`); `--no-skill` skips that. Per project, copy it to `.claude/skills/ios-screenshots/` or `.agents/skills/ios-screenshots/`.

## Troubleshooting

| Message | Cause and fix |
|---|---|
| `No installed simulator has a display of …` | Install a matching runtime/device in Xcode ▸ Settings ▸ Components. The tool never substitutes another size. |
| `Unknown size "…"` | Typo; `screenshots sizes` lists the IDs. |
| `Test run … failed` with the end of the `xcodebuild` log | A test failed or the build is broken. Open `screenshots/.work/<run>.xcresult` in Xcode. |
| `xcodebuild timed out, trying once more…` | A simulator or `xcodebuild` hung. A second timeout fails the run; raise `SCREENSHOTS_COMMAND_TIMEOUT` for very slow builds. |
| `finished without any screenshot attachment` | The tests ran but never called `shot("…")`, or the test class is not in `tests`. |
| `produced the shot "…" more than once` | Two `shot` calls with the same name in one run; names must be unique per run. |
| `screenshot protocol version …` | The `ScreenshotAutomator` package in your app and the installed tool are different releases; update both. |
| `raw image … is …; not a valid size for …` | The test ran on the wrong simulator. Plan and run use the same selection; check what is booted. |
| `has texts, but no test produced a shot named "…"` | A title in `shots` without a matching `shot("…")`. Fix the name or remove the entry. Only a run over every size checks this (some shots exist for one size only, such as a tabletop screen). |
| `artwork … no raw image … for …` | `artwork` names a shot that the tests did not take for this size. Fix `shot` or `size`. |
| `artwork … cannot read the background image …` / `… it needs at least …` | The file named in `background.image` is missing or smaller than the image. It is never enlarged, because that would look blurred in the store. |
| `all languages need the same shots` | One language lacks a shot (a failed run); fix the failing run. |
| `The iPhone Duo is not closed` / `is not opened flat` / `is not in tabletop pose` | The Duo is in another pose. The message says what to do: set the pose in DeviceHub (with an Xcode before 27.3), or shut the simulator down if the tests could not fold it. See [Platform notes](#platform-notes). |
| `This run needs the iPhone Duo in 2 poses` | Duo sizes in one run without a terminal and with an Xcode before 27.3, where only you can change the pose. Run them one after another with `--size`, changing the pose in between. |
| `Several iPhone Duo simulators are booted` | Shut down the ones you do not want to use; the tool takes the booted simulator as it is. |
| `No target has the scheme …` | Typo in `--scheme`; the message lists the schemes of the configuration. |
| `raw image … is …; landscape, but … is captured in portrait here` | The simulator was left rotated. Run again: `launch()` turns it back to portrait. |
| `a tabletop shot is portrait` | The raw image of `iphone-duo-tabletop` is landscape: the Duo was opened flat. |
| `Multiple matching elements` / tab not found | Use `tap(id:)` (takes the first match); tabs need distinct SF Symbols, see Tabs. |
| `tvOS simulators cannot switch appearance` | Use `"appearances": ["light"]` for the tvOS target. |
| `Invalid shot name` | Letters, digits, `_` and `-` only. |

## Migrating from 1.x

Version 2.0 is a clean break; 1.x stays available under the tags `1.0.0` to `1.2.0`.

| 1.x | 2.0 |
|---|---|
| `Scripts/run_screenshots.sh` template copied into each app | Gone. `screenshots run` with `screenshots.json`. |
| `ScreenshotTestBase`, `setUp()`, `captureAllScreens()`, `tabLabels`, `tapPlusButton`, `dismissSheet`, device lists | `ScreenshotTestCase` with `launch()`, `shot()`, `tap(id:)`. Give controls an `accessibilityIdentifier`. |
| Frame PNGs and `compose_mockup.swift` | Frames come from simulator data (`outline`, `bezel`); your own PNG via `frame: image`. |
| Device names and pixel sizes in the app or script | Only size IDs in `screenshots.json`. |
| `extraArguments` replaced the default launch arguments | `extraArguments` are **appended** to the defaults. |

Steps: update the package to 2.0 (the product is still called `ScreenshotAutomator`), switch the test to `ScreenshotTestCase`, run `screenshots init`, delete the old script, templates and frame PNGs, and run `screenshots run`.
