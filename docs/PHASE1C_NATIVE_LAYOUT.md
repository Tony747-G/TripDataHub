> Follow-up 2 caches generated Calendar sections and prepared week spans at the existing
> layout-cache invalidation boundary. The physical follow-up expands Duo inner Calendar to
> BP −3…+2; ordinary iPad keeps −1…+2 and compact phone keeps −2…+2. Native
> vertical action rails have an opaque black base in Dark Mode and the inner-portrait
> secondary-system background in Light Mode, with a matching toolbar color scheme; foreground
> content drawing is clipped to its existing bounds so row backgrounds cannot bleed into the rail.
> The DEBUG-only `UITEST_APP_STORE_SCREENSHOTS` flag, together with
> `UITEST_NATIVE_LAYOUT_QA`, hides derived company bid/payday markers for screenshot fixtures only.
>
> Physical Duo follow-up: the accepted Phase 1 results below remain historical evidence. The
> authorized targeted refinement uses a native vertical action toolbar where supported and a
> reserved trailing action rail in expanded portrait, preserving ordinary phone navigation.
> Both rail presentations group actions at the bottom with Settings last. The regular Calendar
> header adapts title/date arrangement to preserve single-line BP navigation in the narrower pane.
> Only expanded-phone landscape changes to 40/60; iPad stays 30/70. Parent Calendar/detail state
> ownership is unchanged. Physical Before captures with Rotation Lock off did rotate to Calendar-only
> portrait, so the reported orientation failure was not reproduced and orientation configuration
> is retained. Follow-up focused tests and physical Before/After evidence are recorded in
> `output/duo-ui-followup-20261127T024347Z/` (project-local private evidence).

# Phase 1C native layout contract and verification

## Scope and requirements

Tier 2: native container adaptation and transient presentation-state continuity. The approved
Phase 1B baseline is `f6c40108e2dd2536db47a474ebb5e75da3854436`. Canonical import data,
orientation declarations, Scene Manifest, dependencies, and remote delivery are outside this
layout change. The original dirty worktree remains preserved.

| Surface | Required presentation |
|---|---|
| Duo outer, portrait and landscape | Existing phone Timeline and navigation |
| Duo inner portrait | Existing iPad Calendar only |
| Duo inner landscape | Shared iPad Timeline/Calendar components, widened phone split 40/60 |
| Standard phone portrait and landscape | Existing phone presentation |
| iPad portrait and landscape | Existing iPad presentation |

The native-layout audit covers root sizing, each safe-area edge, backgrounds, navigation and
toolbars, floating menus, content margins, sheets, popovers, main/popup WKWebViews, readable-width
caps, and blank regions. Foreground controls respect the native safe proposal; semantic canvas
backgrounds extend behind reserved regions. System-managed camera/bar space is not an app margin.

Apple confirms trait/container-based sizing, asymmetric safe areas, background extension, and
native bar/presentation adaptation. No orientation or Scene Manifest change is necessary for
this implementation. See [Preparing your app for iPhone Duo](https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo),
[Prepare your app](https://developer.apple.com/videos/play/tech-talks/111461/), and
[Raise the bar](https://developer.apple.com/videos/play/tech-talks/111462/).

## Complete native hierarchy audit

| Area | Finding and scoped treatment |
|---|---|
| Root sizing | Keep the phone root mounted; its adaptive container fills the available native proposal. The iPad shares the existing Roster composition. |
| Safe areas / right edge | Duo outer and inner-landscape native trailing reservation is 84 points in this Simulator. Do not subtract that from an already-safe container. Foreground controls retain native-safe placement. |
| Backgrounds | Explicit semantic backgrounds extend behind reserved edges; no global foreground safe-area override. Calendar and workspace canvases use system semantic colors in both appearances. |
| Navigation / toolbars | Existing native bars and presenters remain. Sampled Browser captures did not show a duplicated visible bar; no speculative nested-navigation refactor. |
| Floating menu / actions | Existing trailing/bottom placement stays within the safe proposal. Verify actual control bounds and the surrounding background on every pose. Header popup actions now have explicit 44-point targets. |
| Tab bars | Phone navigation intentionally uses the expandable menu, not a tab bar. No new tab bar or Calendar/Timeline toggle is introduced. |
| Margins / fixed widths | Existing readable form widths and the 460-point Trip popup cap are intentional. Calendar uses available safe width; no device-width constants, extra Duo inset, arbitrary scaling or artificial side bands. |
| Sheets / popovers | Stable parents retain presentation state. Native form-sheet sizing is preserved. Long-Trip popup body height derives from its current container after header and existing margins. |
| Main WKWebView | Existing embedded main view already follows its native container in sampled poses. Retain navigation/interaction behavior and verify local parent DOM continuity. |
| Popup WKWebView | Replace the fixed 375×812 initial frame with the initiating WebView's bounds. Retain lifecycle, focus, attachment, auto-print and teardown behavior. |
| Unused regions | Classify native camera/bar reservations, centered forms and readable-width caps separately from app defects. Correct the absent expanded Roster rather than stretching controls into reserved space. |
| Outer display | Preserve phone Timeline, text size, navigation and touch behavior; fill the available safe width and extend the background canvas consistently. |
| Inner display | Reuse Calendar-only portrait and simultaneous Sidebar/Calendar landscape at 30/70, including shared menu/presenter ownership. |

## Implementation and ownership

`RootTabView` stays mounted for every phone pose. Both horizontal and vertical size classes must
be regular to use the expanded Roster. This excludes an ordinary large phone's regular/compact
landscape presentation. Only the Roster composition changes; menu flags, sheet presenters,
Browser view-model ownership, and the shared `AppViewModel` remain above that change.

`RosterContentView` reuses the existing iPad Calendar and Sidebar. Local container geometry
selects Calendar-only or 30/70 content. Calendar keeps a stable structural position between inner
orientations. The complete iPad workspace, with its additional presenters and synchronization
task, is not embedded in the phone root.

Each stable parent retains its `CalendarPresentationState` through a non-forwarding
`CalendarPresentationOwner`. Only the Calendar observes scroll publications; the root and
Roster pass the reference without subscribing, so fractional anchor/native-position updates
do not invalidate sibling Timeline rendering. Ownership and native restoration are unchanged.
The optional phone Calendar has a
separate state object, so an invisible Calendar cannot compete with the expanded Roster.
Center BP, visible/header BP, semantic BP/week/fraction anchor, and separate Calendar/Sidebar
selections remain transient state; no storage migration is involved. Caches refresh on remount.

Only the active Calendar instance uses measurements to mutate shared presentation or issue
commands. Raw geometry and phase are cached locally even before activation. Activation/resize
revalidates the retained local sample, including same-size remounts where no further native
geometry event occurs. An inactive instance cannot write shared state. Row measurements must contain the complete
expected BP/week set, matching viewport/window/domicile, current row heights and content end,
and translations that agree with the measured native container and content offset. Captured
render-generation labels are not proof of physical measurement freshness in either measurement
stream. Logical generations signal activation, resizing and navigation; actual geometry proves
layout readiness. Restoration freezes the accepted semantic
anchor, waits for this agreement, and issues a position request once. Current geometry confirms
the attainable clamped position, including an already-satisfied target. Navigation, user input,
and domicile changes supersede obsolete restoration intent. Unique `calendar.bp.<id>` anchors
avoid collisions with section identity. Raw frame measurements stay local to Calendar.

Editable Calendar/Sidebar details route to one item-bound `RosterDetailPresentation` at the
stable Root/iPad workspace. Existing detail and nested editor views remain mounted across
adaptive subtree removal. Duplicate requests cannot replace a live editor; Flight Log Save
captures its presented leg. Legacy and focused-Trip callers retain their local presenter fallback.
The read-only Calendar event-panel selection lives in the parent presentation object and
re-resolves current chip IDs on return. Its panel remains Calendar-scoped: it is temporarily
not visible on the outer Timeline and reappears on the inner Calendar if still valid.

The Calendar Trip popup derives its scroll-body height from the current container, existing
margins, and header controls, retaining the existing 530-point content cap. Header actions have
44-point targets. A new WK popup starts with the initiating WebView's actual bounds. Its focus,
attachment, auto-print, teardown, and navigation lifecycle are unchanged.

## Visual evidence protocol

Evidence root:
`/Users/tony747/Dev/ios-app/TripDataHub-phase1-evidence-20261125/native-layout/`.

Before and after use the same fixed synthetic schedules, 12-leg Trip, Preview, local responsive
HTML, and Light/Dark preferences. Non-current BP26-06 is selected separately for continuity;
principal Calendar images show the fixed launch presentation at BP26-07. A clean local-only service factory supplies
isolated source/cache files and fake provider boundaries. DEBUG launch flags select content and
appearance; they never force geometry, traits, or device pose.

The six required configurations contribute 60 principal screenshots per stage: Roster, menu,
Browser, Import Preview, and Settings in Light and Dark. Outer landscape and standard-phone
landscape add 20 supplemental screenshots per stage. Long-Trip, replacement, popup, and live
transition captures are recorded separately. Timeline/Calendar availability follows the matrix;
Calendar on the outer display is intentionally unavailable.

All 80 valid Before images have been inspected. Native outer trailing reservation is 84 points
on this Simulator; it must not be subtracted a second time from the already-safe proposal.
Standard phone landscape reports regular/compact traits. Existing menu controls fit the sampled
poses. Centered native form sheets and readable-width caps are intentional. No duplicated
visible Browser bar was found, so nested navigation ownership was not refactored speculatively.

`XCUIScreen.main.screenshot()` captured the inactive outer display in an inner-display run.
Those black attachments are retained under `rejected/`; they are not app-rendering evidence.
Accepted Duo images use documented Simulator active-display enumeration and screenshots.
Fresh process IDs, native geometry, safe-area metrics, PNG dimensions, hashes, and exact build
provenance accompany each accepted capture. Stale XCTest application-frame values are excluded
from inner-display sizing conclusions.

The initial popup frame is verified as 375×812 in the baseline. Later presentation can resize
it; one early narrow observation does not establish a permanent width lock.

## Verification results

Final V7 source and integration review passed. All 123 product-source and 41 test-source hashes
match the tested freeze; the full 27-file installed bundle matched on all three QA Simulators.
The debug dylib SHA-256 is `0f6e9f099fbc6d8aaa2a4aec7bdf16f102bbc391dc979eec2726a865cef7d578`.
No application or application-test source changed during final native QA.

| Final automated gate | Recorded result |
|---|---|
| Focused app regressions | 79 reported, one opt-in private skip, zero failures |
| Full app units | 782 reported, one opt-in private skip, zero failures |
| Phone UI | 11 reported, four iPad-only skips, seven passes, zero failures |
| Parser package on macOS | 53 passes, no skips |
| Ordinary iPad Calendar smoke | One pass, 7.580 seconds |
| Repeated Roster continuity | Three cases × three iterations = nine passes; Calendar, manual editor and Flight Log, including fresh-model Cancel/Close |

Native state verification passed on one preserved process, PID `96676`, before fixed-fixture
capture launches. Non-current BP26-06/week4, selected VQA606 and the partial-week anchor survived
folding exactly; portrait rotation preserved the semantic anchor within native pixel rounding.
The actual final Jan17–23 row was inspected. Portrait offset 1972.3333 and landscape 1501.3333
reached their measured limits; further end gestures left the accepted anchor unchanged. Folding
at the landscape limit and returning to portrait produced the expected native clamp and coherent
idle state, with no pending restoration.

Flight Log registration and operational/personal notes/date drafts survived folding, unfolding
and inner rotation. Explicit Close or Cancel/Done, then fresh model-backed detail/editor reopen,
retained original values; Save was never invoked. Root menu and Settings remained presented.
Browser parent clicks survived and advanced 1→2→3 without reload. The continuity popup's initial
frame matched its initiating WebView at 653×697 and retained that literal initial value while its
current viewport adapted. A fresh geometry baseline proved Preview UUID
`7EBF5072-B4FD-4533-9825-18400EA4DBFC` and all three schedules unchanged through folding. Cancel
returned to the interactive Browser; this synthetic Preview was never confirmed.

All 80 principal Before/After comparisons passed in Light/Dark: 30 inspected by the native
operator and 50 by the primary agent, using every per-surface pair sheet. All 22 matched extras
were individually compared by the operator; 28 additional captures document native state and
new expanded-Duo cases without a baseline counterpart. Each image matches its own recorded hash;
paired principal PNG dimensions match. The original Before80+22 hashes remain intact.
The [visual QA index](/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/evidence/native-layout/visual-qa-index-v7.md)
links all configurations, matched extras and review/provenance records.

The outer baseline already uses native-safe width. V7 preserves that width and makes semantic
background coverage explicit. Native reserved edges, centered forms, readable-width caps and
short-content space remain intentional. The principal visible change is Calendar-only inner
portrait and the existing iPad 30/70 inner-landscape composition. No new uncovered band, clipped
or compressed control, or standard-device visual regression was found in the inspected surfaces.
Countdown/current-date and approved source-credit changes are separated from layout findings.

Duo VQA900 long-popup top/bottom and natural folding were inspected in both appearances. Its
inner-landscape body is 460×486 points; folded outer-landscape body is 460×283. The complete final
5X111 route/time/block row remains reachable. Close/Export retain 44-point targets and hittability.
Native wheel input could not scroll that popup, so a separate evidence-only public XCTest runner
attached to the already running app. Earlier public swipes reached the bottom; final V7C Dark
outer/inner checks passed with zero further swipes, validating the retained target and header.
The first helper queried StaticText instead of the actual Button role; its next version exposed
floating-point coordinate rounding (`43.999999999999886` versus 44). Only the selector and an
independently reviewed 1e-6-point comparison tolerance were corrected. Visibility, hittability,
ownership and bounded-gesture assertions remain. All failed tool attempts and versions are
retained; no app install, launch, orientation or source change was introduced by the runner.

Historical failures explain the final guards: stale render-generation labels stalled real
end-of-content restoration; a pre-activation local geometry sample was discarded on Duo remount;
and child-owned sheets lost an unsaved Flight Log when Sidebar disappeared. Final physical
measurement validation, activation-time revalidation and stable-parent presentation corrected
these reproduced cases. V3's 50 preliminary captures, V5 remount failure, V6 editable failure and
rejected inactive-display screenshots remain preserved and are excluded from final acceptance.

Geometry-probe content fields require fresh geometry events; the initial stale empty Preview-ID
sample is diagnostic only. Stale unmounted outer-Calendar metadata is excluded. Accepted UUID
and native layout conclusions use fresh geometry, current controls and active-display images.
The synthetic popup's about:blank/loading label does not establish real provider navigation.

Final evidence is `native-layout/checkpoints/after-v7/final-native-qa-pass.json`, the principal
combined review, matched-extra review, capture manifests and installed-bundle verification.
All six task-created Simulators are Shutdown after QA: three running QA devices were stopped
gracefully and three were already stopped. Devices/data are preserved; the temporary keep-awake
assertion was stopped. Simulator/local verification does not establish
physical Duo acceptance or resolution of the authenticated CrewAccess WKWebView freeze. The
preexisting personal-editor initial End-time discrepancy remains recorded in the final report.
