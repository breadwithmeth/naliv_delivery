# Naliv delivery

Flutter delivery app. Production entry: `lib/main.dart` → `AppEntryGate` → `AuthenticationWrapper`. Active feature screens live in `lib/features/`; some reachable checkout/account/product screens still live in `lib/pages/`.

## Setup

Use Flutter **3.50+ / Dart 3.14+** for Android built-in Kotlin support and the Windows VM-profiler crash fix. The local SDK is pinned to Flutter 3.50.1. Check the platform toolchain with `flutter doctor -v`. Windows development and native end-to-end tests require Visual Studio's desktop C++ workload.

```sh
flutter pub get
```

Keep signing keys, Figma credentials and account tokens local. Android signing configuration has an example at `android/key.properties.example`. Do not commit credentials.

Android release versions come from `pubspec.yaml`, not a second Gradle constant. The build uses Gradle 9.5.0, AGP 9.3.3 with built-in Kotlin, and Java/Kotlin target 17. AGP applies optimized resource shrinking to the Flutter release build. Keep `android.newDsl=false` until Flutter supports the new Android DSL; this is separate from built-in Kotlin.

Sentry's Apple SDK resolves through Swift Package Manager. Keep Flutter's SwiftPM support enabled and open `ios/Runner.xcworkspace` so Xcode can resolve the packages for the existing Runner scheme. Keep CocoaPods available for other plugins that need it. The macOS development target is 12.0.

```sh
flutter build apk --release
flutter build apk --release --split-per-abi
```

Recorded Android delivery: **1.2.116** under `build/app/outputs/flutter-apk/`. Use the same ABI as an earlier split install: ARMv7/ARM64/x86_64 splits have version codes **13116/14116/16116**, higher than the universal APK's **12116**. All four signatures were verified against the previous delivery; package `kz.gradusy24.app` and minSdk 24 were unchanged. These numbers describe that delivery, not a promise about today's build outputs: inspect the actual artifacts for each release. A same-signature matching update preserves app data; do not uninstall just to bypass a downgrade. The three existing `build/fixed_apks/FIXED-*` copies were refreshed to 1.2.116 and hash-checked against the standard outputs.

## Safe local development

```sh
flutter run -d windows -t tool/dev_surface.dart
```

The gallery uses synthetic preferences and a strict HTTP fixture. Unexpected requests are rejected, never forwarded to production. Its controls select the surface, theme, width, text scaling and keyboard inset. A fixture web URL may use `?surface=active_route&guest=1` to remove only the synthetic auth token and exercise guest checkout/login continuation. Card/payment scenario names are the existing enums in `test/support/design_surfaces.dart`. VS Code's **Design fixtures (Windows)** launch configuration uses this entry point and supports hot reload.

For the bundled shopping pilot use `--dart-define=SHOPPING_PILOT=true`.
**Пройти покупку** opens the active app routes with the strict fixture transport.
Manual category selection, cart changes and confirmed favorites share the device
haptics preference under Profile, including for guests. **К выбору** ends a trial.
**Открыть вход** accepts `+70000000000`: `000000` simulates a service error, `123456` succeeds.
No WhatsApp message is sent. Desktop can exercise the flow
but not the mobile impact. On a phone use only the separate offline pilot APK
(`kz.gradusy24.app.firstaddpilot`, no `INTERNET` permission), not the production
application ID.

Optional mobile-update fixtures use `?surface=active_route&updates=android` (or
`ios`, `androidOpenFailed`, `iosOpenFailed`; default `off`), or the gallery's Updates
selector. They exercise the real notice with synthetic metadata and visible store
results, never package-info or a native launcher. Other fixture surfaces remain off.

The production API and personal account are read-only during verification: never send SMS, change addresses/cards, create real orders, buy certificates or execute real payments. Fixture checkout/payment is synthetic and does not establish authenticated production or bank/device acceptance.

The `legal` fixture boots the real `Main` admission path with current acceptance
removed; `active_route` deliberately starts at the admitted wrapper and is not
first-launch evidence. `contacts` / `contacts_unknown` intercept external launches,
and `merchandising_store_1` / `merchandising_store_2` exercise scoped category
priorities through the actual adapter, preview and full grid.

## State ownership and recovery


- Admission is intro → independent local offer/privacy revisions → existing city
  onboarding → main navigator. Cart restoration and push startup wait for admission;
  named routes and pending notifications cannot mount commerce early. Bundled
  texts are offline; storage/document failures block with retry. See
  [local acceptance](docs/agreement_system.md); legal owner approval is separate.
- `AuthService` publishes credentials only after checked persistence. Capture an
  immutable token/revision with `captureSession()` for private async work; identity
  binding alone is not a credential change. Optional push startup/login failures
  remain retryable and cannot hold up local login/logout.
  Card consumers wait for their own verified login/profile return; merely publishing
  a new token cannot bypass a cancelled or incomplete reauthentication flow.
- `CartProvider.saveStatus` separates content changes from persistence progress.
  `ensureSaved()` gates checkout on the latest durable revision. Failed writes
  offer explicit retry. Unreadable saved carts remain untouched until explicit
  reload or a confirmed, checked clear; clearing an unknown-store cart leaves it
  unbound for normal store selection. The global notice scrolls independently under
  large text/keyboard constraints; its actions stay outside Navigator route semantics
  blocking, and notice transitions preserve the route and typed input.
- Cart/group pricing is evaluated once per operation with a captured time, never
  cached across promotion expiry. Presentation models carry structural catalogue
  keys for indexed quantity reads; exact bottle allocation preserves minimum
  count and input-order tie preference without microlitre-sized arrays.
- Financial creation reserves an account-owned durable intent before POST.
  Storage refusal sends nothing. Transport/parsing errors, HTTP 408 and 5xx remain
  unresolved across route/app recreation. Known IDs use existing read/status
  recovery; unknown without ID must not issue a second charge/order. An explicit
  server refusal permits a deliberate retry only after checked local settlement.
- Search pages own query generations and continuation; favorites/private address
  caches reject prior-session responses. Failed address drafts retain explicit
  retry/discard. Device-local addresses are distinct from account-derived data.
- Pure catalogue DTOs live in `lib/model/category_items.dart`; shared payload
  normalization lives in `lib/core/json_payload.dart`, not HTTP transport helpers.
- Optional mobile releases are advertised independently in `web/app-update.json`.
  Only a newer numeric marketing version can show a dismissible notice after
  onboarding, on the current foreground route. Later/back/barrier and successful
  store opening snooze the same release for 24 hours without blocking shopping.
  Web/desktop and failed/offline checks show nothing. Publisher rules and first
  mobile-release requirements: [`docs/coolify_static_site.md`](docs/coolify_static_site.md#optional-mobile-update-metadata).

Measured host results and release/device limits are recorded in
[`docs/CLEANUP_PLAN.md`](docs/CLEANUP_PLAN.md) and
[`docs/redesign/STATUS.md`](docs/redesign/STATUS.md).


## Working harness

`tool/design_harness.dart` coordinates the existing tools, not another preview app.
It runs child checks serially, rejects a busy harness lock, keeps logs/status under
`.figma_cache/harness/runs/`, and preserves an existing Android splash registration
without replacing unrelated generated plugins. Stop external Flutter runs too:
the lock cannot coordinate commands launched outside the harness.

```sh
dart run tool/design_harness.dart doctor
dart run tool/design_harness.dart refs --page "Design System (Light)" --frame "Каталог"
```

Frame lookup is offline by default; `refs --refresh` explicitly uses Figma's read-only
API. Use `--node` for duplicate names. Missing/mismatched cache records are reported,
not substituted. Full exporter help: `dart run tool/figma_spec.dart --help`.
Project skills live in [`.agents/skills/`](.agents/skills/). Start with
[naliv-design-loop](.agents/skills/naliv-design-loop/SKILL.md) for UI/harness work;
load other skills only when their trigger matches the task. The Dart/Flutter skills
are locally tailored to this app, not instructions to install another architecture,
preview system or test stack. Longer specialist references load only when needed.
`skills-lock.json` retains upstream installation provenance, not hashes of these local
customizations; review upstream updates before replacing them. Shared conventions
live in [`.omp/AGENTS.md`](.omp/AGENTS.md). Global OMP model/approval preferences
are unchanged. Runtime MCP still requires a running debug fixture app.


## Tests and analysis

- `test/integration/`: multi-component widget/transport flows.
- `test/regression/`: important money, stock, storage, auth and concurrency boundaries.
- `test/support/`, `test/fixtures/`: shared strict fixtures and test data.
- `integration_test/`: native chained shopping journey through the active route.

```sh
dart run tool/design_harness.dart check test/regression/design_harness_test.dart
dart run tool/design_harness.dart check --full --native
```

Run the affected file first, then `check --full --native` for retained tests, LCOV, analysis and the Windows journey. `check --plan --full --native` prints the sequence without running it. Keep Flutter processes serial: default-concurrency coverage previously exhausted memory on this workstation. Every harness test command uses `--concurrency=1`; the Windows journey ignores this setting internally but runs as one native process. It boots the active fixture wrapper with an empty cart, selects a store, browses a category/product, commits quantity two, resumes pickup checkout after synthetic OTP, includes the resolved synthetic bag, pays with a verified fixture card and opens server-confirmed paid history. Configurable-product, gift, mixed-bottle, legacy 3 L and unknown-payment boundaries remain covered by retained regressions.

For low-memory Windows native builds, set
[`CMAKE_BUILD_PARALLEL_LEVEL=1`](https://cmake.org/cmake/help/latest/envvar/CMAKE_BUILD_PARALLEL_LEVEL.html)
and `CL=/MP1` in the invoking shell. Flutter's test concurrency does not constrain
MSBuild/compiler jobs; an unrestricted run here exhausted memory in the C++ task.

## Visual review and release

**Before planning a release, bumping versions, uploading mobile builds or pushing a
web deployment, follow [the release checklist](docs/RELEASING.md).** It records
source/build versions, independent publicly available store versions in
`web/app-update.json`, generated artifacts, the active Coolify configuration and
required live checks. Assistants must follow it through `.omp/AGENTS.md`; it is
project-local, not a global skill.

Optional Figma capture/diff uses the same fixture architecture:

```sh
dart run tool/design_harness.dart capture all --theme both
dart run tool/design_harness.dart capture catalog,checkout_pickup --theme both --capture-only --width 320 --text-scale 2 --keyboard 300
```

The design reference is 375 × 812 logical pixels with 48 px top / 34 px bottom insets and DPR 2. Adaptive captures use isolated variant directories; they cannot overwrite canonical captures or manufacture fixed-reference diff metrics. Completed runs publish JSON evidence with dimensions and any measured differences. A fixture diff measures synthetic content, not usability or production behavior. Review interactions and both themes; preserve inherited text scaling and floating cart-only navigation. Unknown fixture URL scenarios fail visibly rather than falling back to loaded states.

The `startup` surface previews the one-shot [`go.gradusy24.kz`](https://go.gradusy24.kz/)
intro over a loading route. Its four original PNGs ship in `assets/startup/`; startup
never fetches artwork from the website. `AppLaunchIntro` owns Flutter motion and
`web/index.html` owns the pre-Flutter web equivalent. Keep the flight waypoints
and timings together: the three seals start 2750 ms flights at 0/300/500 ms,
with matching smoothed paths and their original echoes. Reveal starts at 1600 ms
and takes 520 ms; the last seal finishes at 3250 ms. There is no progress line.
The route mounts behind the intro. The web shell reveals it only after the real
`flutter-first-frame` event and keeps the logo visible on slow boots. Reduced
motion bypasses the flight and hands off without the reveal animation.

Build the fixture gallery separately from the tracked deployment output:

```sh
dart run tool/design_harness.dart build
dart run tool/design_harness.dart serve --port 8790
```

The server accepts only GET/HEAD, binds loopback, and serves only the fixture-marked `.figma_cache/harness/web` output with caching disabled. OMP browser automation reuses `tool/design/fixture_browser.js`: owned tabs, loopback/CDN allowlist, service-worker/cache bypass, explicit DPR 2 and screenshot dimensions checked. Close owned tabs/services after proof. Build deployment output only after changes settle with `dart run tool/design_harness.dart build --tracked`; smoke tracked `build/web` separately with production mutations blocked. Debug Chrome DDC previously failed on this Windows workstation, so use native fixtures or release web instead.

## Floating material

`FrostedDock` (`lib/ui/frosted_dock.dart`) is a standard translucent bottom bar (like X/YouTube): the page runs
full-bleed behind it in a `RepaintBoundary`, one `BackdropFilter` (the shared `Frost` blur,
sigma 18) covers only the bar's rectangle, and the shared `Frost.tint` (dark `#141414` 72%,
light white 78%) plus a 0.5 px top hairline finish it, so the bar, the scrolled header and
floating controls are one material. The foreground sits in a `FrostedScope`, so controls on
the bar do not blur twice. The cart stamp projects above it through `DockOverhang` and
stays sharp. With `MediaQuery.highContrast` the bar is an opaque surface. There is no
shader, page snapshot, warm-up or loading state, and no native/platform-view path.

Decorative headers/chips are ordinary
`AppSurface`/`AppSectionAction` controls, not imitation glass.

`AppCartButton` is always the 78 px scalloped brand stamp rising 8 px above the bar. With
items, an orange glass pill (`Frost.accent`) grows out from behind the stamp's right side
and hugs the total (SemiBold 20; it scales down only when the dock is too narrow), a 32 px
`brandRed` badge with the count sits on the stamp's top-left shoulder, and stamp plus pill
stay centred together. The pill and text scale with the user's text size. Scroll clearance
(`clearanceFor`) follows it, so the final page content remains reachable above the dock.

Platform views must not be placed under the bar: Flutter cannot blur them.

The catalogue/category/card-space and confirmation cutover is implemented and exercised
in strict Windows and release-web fixtures, including narrow/large-text/keyboard states.
[Current evidence](docs/redesign/STATUS.md) records settled tests, coverage, builds,
calibrated live-canvas captures and guarded release-entry limits; Apple runtime acceptance
remains separate.

## Plans and evidence

- [Repository cleanup](docs/CLEANUP_PLAN.md): scope, decisions and measured reductions.
- [Whole-app redesign plan](docs/redesign/PLAN.md): active-route controls and acceptance gates.
- [Current implementation evidence](docs/redesign/STATUS.md): exercised paths and limitations.
- [Pending integration contracts](docs/client-commerce-integrations.md): catalogue
  ranking, inbox, two ratings and own-courier map. These specifications do not
  declare new production endpoints or enabled client screens.
- [Figma measurements](docs/redesign/FIDELITY.md): diagnostic comparisons, not pixel-parity acceptance.
