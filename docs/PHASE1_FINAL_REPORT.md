# TDH Phase 1 — implementation and acceptance report

Status: Phase 1 local implementation and Simulator verification are complete at source commit
`5f430399932ca4911c15ed918b070a19bb0f80f7`. Automated gates, native state continuity, all 80
principal Before/After comparisons, 22 matched extras and additional Duo long-popup checks passed.
The 28 additional native state captures and every superseded/failure artifact remain preserved.
Physical Duo, authenticated CrewAccess and human merge/release acceptance remain open.

## 1. Executive summary

The accepted Phase 0B baseline was recovered in a separate worktree. Scheduled-only identity now
accepts valid Scheduled/Actual equality. Import confirmation belongs to one Preview session and
finalizes its actionable state before post-commit awaits. Derived Trip containers distinguish
canonical BP/Trip identities while preserving source formats and the existing overlap policy.

Native Duo adaptation reuses the iPad Calendar and 30/70 composition. The phone root retains
menu, sheet, Browser and application ownership across native display changes. Calendar targets
BP/week/fraction anchor and selection continuity; repeated iPad rotation and the full native
Duo state-continuity and complete visual gates passed. Semantic backgrounds
cover the available canvas; foreground controls use the native safe proposal. Popup sizing uses
local containers and initiating WKWebView bounds. The complete native surface audit and visual
protocol are in [PHASE1C_NATIVE_LAYOUT.md](PHASE1C_NATIVE_LAYOUT.md).

The original authenticated CrewAccess freeze remains open. Simulator verification cannot
establish physical Duo acceptance. Push, merge, deployment and release remain unauthorized.

## 2. Baseline and Git state

| Item | Value |
|---|---|
| Original worktree | `/Users/tony747/Dev/ios-app/TripDataHub` |
| Original branch / HEAD | `feature/crewaccess-auto-print` / `d532e940d885d3b67f4c73611a6025db882a4c88` |
| Implementation worktree | `/Users/tony747/Dev/ios-app/TripDataHub-phase1` |
| Implementation branch | `codex/tdh-phase1-baseline-import-duo` |
| Recovered baseline | `46cff3a386e670194b390b2e3becb1b7de68af7f` |
| Import-integrity checkpoint | `f6c40108e2dd2536db47a474ebb5e75da3854436` |
| Canonical-consumer follow-up | `ae9e0247592668edb480fdfb7bf135013f983ccc` |
| Final native source checkpoint | `5f430399932ca4911c15ed918b070a19bb0f80f7` |
| Documentation HEAD / clean Git status | [Final Git record](/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/evidence/finalization/final-git-state.json) |

The original 14 modified tracked files, 17 untracked files, index, three stashes and Claude
worktrees remain preserved. Final checks matched original HEAD/status/index and all 282 recorded
file hashes; unrelated worktree HEADs/status/snapshots are unchanged. The frozen consumer worker
still matches its approved patch. All preexisting project heads, tags, remote refs and stash refs
are preserved. Generated `refs/codex/turn-diffs` metadata rotated, recorded separately; four task
branches were added and only the authorized primary task branch advanced. No stash was applied
or deleted. Final source and test bytes match frozen V7 exactly. See
`finalization/source-and-preservation-verification.json` and the final Git record above.

## 3. WIP inclusion and exclusion

All 17 reviewed coupled paths were included together: project membership; parser adapter and
canonicalizer; Inbox CloudKit consume logic; the cleanup store and delete client; AppViewModel;
Import Preview and Settings integration; LogTen, deletion-outbox, reimport, external-open,
Inbox CloudKit and cleanup tests; CloudKit and invariant documentation. This retains
consume-after-commit, account binding, provenance isolation, cleanup journaling, rollback and
deferred-sync safeguards as one buildable baseline.

The exact path list is `preservation/included-wip.json` in the evidence directory. Fourteen
untracked historical review/RCA/Python verification artifacts were excluded from the successor:
`CODE_REVIEW_2026-08-29.md`, eight historical RCA documents, and four scripts plus their report
under `docs/verification/qwen_2026-08-29/`. Retired Live Activity, old manifest recovery,
permission changes, superseded designs and unrelated artifacts were not restored. Their
original files and the original stashes remain available.

## 4. Implemented fixes and affected areas

| Area | Result and principal files |
|---|---|
| Scheduled identity | Explicit Scheduled/Original Scheduled observations only; equality with Actual is valid. `CrewAccessParserAdapter.swift`, parser `CrewAccessCanonicalizer.swift`, regression tests. |
| Async baseline | Meaningful retry/task gates replace timing guesses; failed suspended journal insertion verifies rollback and exactly-once deferred replay. Inbox cleanup and external-open/reimport tests. |
| Import completion | UUID-scoped confirm/replace/cancel; early ownership; final target recheck before writes; verified commit/journal clears only its own Preview and fingerprint before awaits. `AppViewModel.swift`, `ImportPreviewView.swift`, phone/iPad presenters and controlled suspension tests. |
| Canonical containers | `CA:<BP order>:<normalized Trip ID>` derived owner identity across preview, cache/device ingress, rebuild and consumers. Monthly labels remain display text. `TripModels.swift`, AppViewModel, friend merging, Calendar/Timeline/report/Widget consumers and tests. |
| Native Trip actions and metadata | Both Timeline delete actions retain owner/container/pairing/anchor and revalidate a singleton immediately before deletion. Phone past state and credit totals stay within one container; Sidebar keeps its existing day-section coloring policy. Scheduled-context credit/hotel/UTC lookups reject ambiguity; valid model UTC remains primary. Source loaders use the injected directory and reject stale publications. |
| Delete/reimport and publication | Exact confirmed strict key bypasses local deletion filtering within the rollback-safe candidate rebuild; deletion intent clears only after commit. Widget publication defers transaction-local candidates. |
| Adaptive Roster | Both native traits gate expanded phone content; local geometry selects Calendar-only or existing 30/70 split. `RootTabView.swift`, `iPadOperationalWorkspaceView.swift`. |
| Calendar continuity | Stable parent-owned presentation state; active instance owns native bindings/callbacks; complete row/native geometry proof; semantic anchors; one-shot clamped restoration; observable completion. `iPadBidPeriodCalendarView.swift`. |
| Native surfaces | Full semantic canvas backgrounds, container-bounded long-Trip popup and 44-point header actions, initiating WebView popup bounds. `RootTabView.swift`, iPad workspace/sidebar, `BrowserWebView.swift`. |
| Editable detail continuity | One item-bound presenter on stable phone/iPad parents reuses existing Flight Log and manual detail/editor views. Calendar/Sidebar callback routes and local fallback are exclusive. No editor initialization, Save or persistence policy change. |
| Verification fixtures | DEBUG-only fixed synthetic schedule/Preview/local HTML fixtures and native metadata; no forced geometry or pose. `AppViewModel+PreviewData.swift`, `TripDataHubApp.swift`, Browser fixture hooks, unit/UI tests. |

Canonical JSON, filenames, CloudKit record names, schema, duty overlap (−90/+30 minutes),
orientation configuration and Scene Manifest remain unchanged. No dependency upgrade was made.
The Browser lifecycle delta is initial popup bounds; no forced refresh or speculative navigation
ownership refactor was introduced.

## 5. Invariants

- **INV-023:** Scheduled-only canonical identity accepts on-time equality; transaction-local
  candidate state cannot publish a Widget snapshot before commit or rollback.
- **INV-024:** Derived CrewAccess containers follow canonical Trip identity, not monthly labels.
  One imported Trip spanning a BP boundary remains one initial-Scheduled container.
- **INV-025:** One Preview UUID owns confirmation, replacement, cancellation and completion;
  a prior completion cannot consume, clear or dismiss a successor Preview.
- **INV-026:** Native adaptive Roster retains one active presentation owner; foreground safe
  areas and semantic backgrounds are separate; physical geometry proves restoration readiness.

The maintained definitions are in [INVARIANTS.md](INVARIANTS.md). Terminology and context-index
routing were updated alongside their affected domains.

## 6. Automated verification and repetitions

App tests ran on isolated, account-free task Simulators. Explicit Browser/Native fixtures and
injected unit harnesses use synthetic data and local provider boundaries; ordinary launch/smoke
tests use default services on those account-free devices. Parser package tests ran on the macOS
host. Xcode 27.2 / Simulator 27.2 builds use ad-hoc Simulator signing; an unsigned hosted
test app fails CloudKit entitlement initialization and is not valid test evidence.

| Gate | Result |
|---|---|
| Phase 1A full unit suite | 757 reported; one opt-in private-integration skip; zero failures |
| Phase 1A UI / parser | Four phone UI passes, one iPad-only skip; iPad Calendar pass; parser 53 passes |
| Phase 1A unstable regressions | Three cases × ten repetitions = 30 passes |
| Phase 1B full unit suite | 773 reported; one private-fixture skip; zero failures |
| Phase 1B UI / parser | Five phone UI passes, one iPad-only skip; iPad Calendar pass; parser 53 passes |
| Phase 1B controlled async regressions | Nine cases × ten repetitions = 90 passes |
| Phase 1B local WK interaction | Three repeated new-import/two-replacement sequences passed without reload |
| Historical V6 strengthened iPad repetitions | Three passes; 40.089 / 39.190 / 38.999 seconds; partial-week/selection and actual content-end rotations, rapid navigation, long popup |
| Historical V6 full app unit suite | 778 reported; one opt-in private-integration skip; zero failures |
| Historical V6 full phone UI suite | Nine reported; two iPad-only skips; seven passes; zero failures |
| Historical V6 ordinary iPad Calendar smoke | One pass; 7.465 seconds |
| Parser suite (unchanged by V6) | 53 passes on macOS |
| Local WK repetitions (Browser unchanged by V6) | Three V5 passes; 35.565 / 33.952 / 33.794 seconds; final V6 full-suite sequence also passed, without reload |
| Isolated identity-consumer follow-up | Worker-reported focused 57 / full units 777 (one opt-in private skip each), phone UI six (one iPad-only skip), parser 53; final zero failures. Doc-only review correction leaves all seven source/test files unchanged. |
| Historical editable-detail checks before suspension | Flight Log targeted pass 23.989 seconds; Calendar editor pass 31.279 seconds. Strengthened fresh-model Cancel/Close assertions subsequently passed in combined V7 below. |
| Popup observation completion | Ten primary repetitions passed; production timeout/lifecycle unchanged. Independent source review approved the event-based waiter. |
| Combined V7 focused | 79 reported; one opt-in private-integration skip; zero failures |
| Combined V7 full app unit suite | 782 reported; one opt-in private-integration skip; zero failures |
| Combined V7 phone UI suite | 11 reported; four iPad-only skips; seven passes; zero failures |
| Combined V7 repeated Roster | Nine passes: Calendar 41.925/39.482/39.267 seconds; manual editor 34.033/33.108/33.059; Flight Log 25.371/26.248/26.445. Includes fresh-model Cancel/Close checks. |
| Combined V7 ordinary iPad Calendar smoke | One pass; 7.580 seconds |
| Combined V7 parser | 53 passes on macOS |
| Combined V7 principal After matrix | All 80 comparisons inspected, own hashes and paired dimensions verified; source unchanged |
| Combined V7 supplemental visual QA | All 22 matched extras inspected; 28 additional native-state captures; Duo Light/Dark complete final-row and short-height checks passed |
| Final evidence-only popup assertions | Light outer V7B pass after one public swipe; Dark outer/inner V7C passes with zero further swipes at the retained bottom |

Initial invalid overlapping baseline runs, failed regression attempts and a cancelled UI-idle
attempt are retained and excluded from passing evidence. Repeated C testing exposed an actual
end-of-content stall: captured render-generation labels stayed stale while physical geometry
changed. Both row and native streams now validate actual geometry instead. All rows must match
the expected BP/week set, context, height, extent and native offset before commands or anchor
capture. Publishing command completion also removes stale observer readouts. Assertions were
strengthened to require the real content limit, current viewport and native-offset agreement;
UI waits were not lengthened to hide failures. The separate popup cleanup regression now awaits
an observable completion through bounded XCTest fulfillment instead of polling; its production
750ms timeout and all cleanup postconditions remain unchanged.

V5's automated passes did not establish Duo fold acceptance. Native folding exposed an empty
extent on Calendar remount: its initial sample could arrive before activation and be dropped.
V6 retains raw local geometry and phase, then revalidates on activation; shared writes still
require the active owner and the full physical proof. The exact same-PID failed fold sequence
is retained under `native-layout/failures/v5-duo-remount/`. V6 passed that exact sequence with
unchanged process, three schedules, selected Trip and BP26-06/week0/fraction0/offset784.6667,
with native geometry agreement and idle commands. Final V7 native state results follow below;
V6 evidence is retained as historical rather than substituted for final acceptance.

## 7. Native visual QA

The complete matrix has five principal surfaces per configuration (Roster, menu, Browser,
Import Preview, Settings), each in Light and Dark Mode. Roster captures cover Timeline and/or
Calendar according to their approved availability. Supplemental outer/standard-phone landscape
captures add regression coverage. Existing app navigation uses floating menus rather than a
phone tab bar.

| Configuration | Approved Roster | Before | Final combined After |
|---|---|---|---|
| Duo outer portrait | Phone Timeline | Reviewed | Reviewed, Light/Dark |
| Duo inner portrait | iPad Calendar only | Reviewed; baseline defect captured | Reviewed, Light/Dark |
| Duo inner landscape | iPad Timeline + Calendar, 30/70 | Reviewed; baseline defect captured | Reviewed, Light/Dark |
| Standard iPhone portrait | Existing phone layout | Reviewed | Reviewed, Light/Dark |
| iPad portrait | Existing Calendar | Reviewed | Reviewed, Light/Dark |
| iPad landscape | Existing 30/70 layout | Reviewed | Reviewed, Light/Dark |
| Duo outer / standard iPhone landscape | Existing phone behavior | Reviewed | Both reviewed, Light/Dark |

Before has 80 accepted reviewed images and 22 supplemental images. V3's 50 preliminary After
images and transition evidence are preserved as superseded; V4 was verified/installed but not
captured. V5 failed the native remount gate before its matrix began. V6 passed the exact native
regression, then failed unsaved Flight Log continuity. V7 passed Flight Log rotation/folding and
fresh Close/reopen. Operational and personal notes/date drafts also passed folding, rotation
and Cancel/Done/fresh model-backed reopen on the same preserved process, PID `96676`.
Save was never invoked. The full V7 Calendar gate subsequently passed on the same process and
three schedules: BP26-06/week4 and selected VQA606 survive folding exactly; portrait rotation
preserves the semantic anchor within native pixel rounding. The actual final Jan17–23 row and
portrait maximum of 1972.3333 were verified, including four additional gestures without drift.
Landscape maximum of 1501.3333 survives folding exactly; return to portrait reaches the expected
native clamp, with coherent measurements and no pending restoration.

Menu and Settings retention, parent/popup Browser interaction, and Preview identity also passed.
The popup's initial frame matched its initiating WebView at 653×697, compared with the baseline's
fixed 375×812. Its current viewport adapted from 586×312 outer landscape to 653×429 inner landscape.
Parent click count survived and advanced from 1 to 2 to 3 without reload. A fresh native geometry
baseline established Preview UUID `7EBF5072-B4FD-4533-9825-18400EA4DBFC`, unchanged through folding;
Cancel returned to the live Browser and preserved all three canonical schedules. This was an
unconfirmed synthetic A00001 Preview, not a committed import. The initial stale empty-ID sample
is retained only as diagnostic evidence: the geometry probe updates on geometry/trait changes,
so content fields require a fresh baseline. All these native state cases used PID96676 without
relaunch/reinstall; the complete 27-file bundle was verified before and after. Separately launched
fixed-fixture visual captures intentionally follow that completed continuity run.

Native gate checkpoints are `checkpoints/after-v7/editable-drafts/completed-fresh-cancel-checks.json`,
`checkpoints/after-v7/terminal-end/portrait-clamped-after-landscape.json` and
`checkpoints/after-v7/browser-preview/completed-state-gate.json` under the native evidence directory.
All 80 principal comparisons passed: the native operator reviewed 30 and the primary agent
reviewed 50, using every per-surface Before/After Light/Dark pair sheet. The combined record
checks all 80 unique expected configuration/appearance/surface keys, each image's own recorded
hash and paired PNG dimensions. The [visual QA index](/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/evidence/native-layout/visual-qa-index-v7.md)
links every surface pair and its full-resolution originals/manifest. No new clipping, compressed
controls, uncovered region or standard-device visual regression was found in these surfaces.
The outer baseline already uses native-safe width; this is preserved with explicit background
coverage. Current-date/countdown and approved source-credit differences are separated from layout.

All 22 matched extras passed individual Before/After inspection, and 28 additional captures
record native state/new expanded-Duo cases without a baseline counterpart. The VQA900 long-popup
body adapts from 460×486 inner landscape to 460×283 folded outer landscape. Its complete final
5X111 route/time/block row remains reachable in both appearances; Close/Export retain 44-point
hittable targets. The selected popup stays naturally above the outer Timeline while folded.

Native wheel input did not scroll that popup, so a public XCTest runner attached to the already
running app. Earlier swipes reached the bottom. Final Dark outer/inner V7C assertions passed with
zero further swipes, verifying the retained target and header. The first helper queried the
wrong accessibility role; its next version hit floating-point coordinate rounding at
`43.999999999999886` versus 44. The evidence-only selector and independently reviewed 1e-6-point
comparison tolerance were corrected without changing visibility, hittability, ownership or
bounded-gesture checks. All failed attempts/versions remain preserved. No application or
application-test source, app launch/install or orientation change was introduced by the runner.
Final results and exact frames are in
`native-layout/checkpoints/after-v7/final-native-qa-pass.json`.

The Duo outer trailing 84-point region is native camera/bar reservation. The safe root already
excludes it; subtracting it again would introduce a real app margin. Native centered form sheets,
readable-width caps and safe-area spacing are intentional. The audit did not reproduce a
duplicated visible Browser bar. Changes therefore retain existing native controls and widths
while making background coverage explicit. No whole-interface scaling or letterboxing is used.

An XCTest screenshot of the inactive Duo outer display produced black images during inner
runs. They are preserved as rejected capture artifacts, not app defects. Accepted evidence
uses documented active-display enumeration, actual PNG dimensions, fresh process/metadata,
safe-area metrics, hashes and exact bundle provenance. Stale XCTest app-frame values are not
used to infer inner-display layout.

Apple guidance was checked against [Preparing your app for iPhone Duo](https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo),
[Prepare your app](https://developer.apple.com/videos/play/tech-talks/111461/),
[Raise the bar](https://developer.apple.com/videos/play/tech-talks/111462/), and
[ScrollGeometry.contentOffset](https://developer.apple.com/documentation/swiftui/scrollgeometry/contentoffset).
The implementation follows native traits, local geometry, independently asymmetric safe areas,
background extension and native presentation. Actual content-end behavior was measured in QA;
no undocumented device dimensions or private pose controls were used.

## 8. TDH-01: confirmed and unconfirmed findings

Confirmed locally: the post-commit actionable Preview ordering defect; canonical monthly-ID
collisions; transaction publication/deletion boundary gaps; and responsive parent WK interaction
after synthetic new/replacement imports without refresh. These have scoped regression coverage.

Unconfirmed: the original authenticated CrewAccess WKWebView freeze, real provider popup/session
behavior and WebContent-process behavior in that failing session. The local responsive HTML/PDF
fixtures do not reproduce the provider or prove this defect fixed. No credentials, tokens or
operational schedules were used for synthetic diagnostics.

## 9. Physical-device acceptance

Tony's physical Duo acceptance must cover cold closed launch; inner/outer fold and rotation;
non-current BP, partial-week, selected Trip, sheet and Browser state; touch reachability,
legibility and edge/background continuity in Light/Dark. Authenticated CrewAccess must separately
cover consecutive new/replacement imports, parent interaction, popup teardown and any reported
freeze. Real CloudKit/provider acceptance and release distribution remain separate gates.

## 10. Local commits and rollback

All delivery remains local:

| Checkpoint | SHA |
|---|---|
| A — recovered baseline | `46cff3a386e670194b390b2e3becb1b7de68af7f` |
| B — import/session and canonical identity | `f6c40108e2dd2536db47a474ebb5e75da3854436` |
| B follow-up — exact native consumers/metadata | `ae9e0247592668edb480fdfb7bf135013f983ccc` |
| C — native Roster/state/layout and verification | `5f430399932ca4911c15ed918b070a19bb0f80f7` |
| Final documentation delivery | [Exact HEAD and clean status](/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/evidence/finalization/final-git-state.json) |

Source checkpoints reproduce the verified frozen V7 bytes. The documentation HEAD is recorded
separately after its commit, avoiding a self-referential commit hash in this report.

To inspect an earlier checkpoint safely, create a new detached worktree, for example:

```sh
git -C /Users/tony747/Dev/ios-app/TripDataHub-phase1 worktree add --detach /Users/tony747/Dev/ios-app/TripDataHub-review-phase1b f6c40108e2dd2536db47a474ebb5e75da3854436
```

Use a new unused destination. Do not reset the original dirty worktree, apply/drop its stashes,
rewrite refs, or remove existing worktrees. Inspection at a checkpoint is not a data migration
or release rollback. The final changes introduce no schema migration to reverse.

## 11. Independent review

Independent source challenge/review covered A/B, native presentation and the later identity
consumers. Corrected findings include test-gate cleanup, transaction publication/deletion
boundaries, physical measurement freshness, activation-time geometry retention, observable
completion, inactive ScrollPosition writes, editable sheet ownership and the precise scope of
Sidebar past-state documentation.

The reviewer approved corrected consumer patch
`7961e29ca8fdbadf6b70304df924e622e9924a039a3f3a9ae4c6ff533e2e592c`,
the popup observation waiter and the primary three-way integration. The reviewer verified that
all unrelated C sections were preserved and ran no tests. The primary agent's combined V7
results are separate behavioral evidence; neither source review nor prior builds accept a new
native product without its final visual/state gates. Those final V7 gates subsequently passed.
The evidence-only coordinate-tolerance correction also received independent review.

The separate native QA operator owns the QA Simulators, captures native images and performs
transition/supplemental checks. Principal comparison inspection is split 30 operator / 50 primary;
the primary agent also runs automated verification. Source review, runtime evidence and human
acceptance are distinct. Final source/bundle hashes and artifacts support Tony's review. All six
task-created Simulators are Shutdown: the three running QA devices were stopped gracefully and
three were already stopped. Devices/data and unrelated devices are preserved; the temporary
keep-awake assertion was stopped. No QA jobs remain active.

## 12. Risks, limits and evidence

Legacy friend data without owner domicile cannot always establish BP identity for a changed
Scheduled anchor. Only exact unambiguous alignment is merged; uncertain observations remain
separate to preserve information. No speculative domicile inference or schema migration occurs.

Native QA also observed a preexisting personal-event editor initialization discrepancy: a fresh
Detail retains 14:00–15:00 LDT, while the fresh Editor initially shows End 00:00. Its existing
auto-end initialization runs for the personal layer as well. `SettingsSections.swift`, after
removing the new Notes accessibility identifier, exactly matches both B and the original
committed baseline. No Save was invoked, and this unrelated editor behavior was not changed.
The source comparison and limited runtime observation are recorded separately in
`native-layout/preexisting-personal-editor-initialization.json`; this is not a fold/rotation
state-loss finding or a claimed old-product runtime retest.

The app integration acceptance test `test_realA70393R_preservesScheduleActualExportAndRelaunch`
is opt-in and its private-fixture paths are not configured; it is skipped, not passed. The parser
package's 53 tests have no skips. Existing Swift 6-mode warnings and
Simulator `UIRequiresFullScreen`/accessibility warnings are not release qualification. Provider,
physical-device and human merge/release gates remain open. Local implementation and Simulator
verification are complete. Synthetic popup about:blank/loading labels are fixture limitations;
real provider navigation/session behavior was not accepted by these tests.

Durable evidence root:
`/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/evidence/`.
The original sibling evidence path remains a compatibility symlink. Suspension snapshots,
temporary artifacts and a verified local Git bundle are preserved in the parent checkpoint.
It retains preservation snapshots, integration provenance, A/B results, final C logs/xcresults,
Before/superseded/final screenshots, review sheets, metrics, transition checkpoints and frozen
build manifests. Frozen V7 code is identified by `native-layout/after-v7-build-provenance.json`
and its 27-file bundle / 123-file product-source manifests. Combined automated gates are in
`native-layout/combined-v7-verification-summary.json`; principal comparisons are indexed in
`native-layout/visual-review-after-v7-combined.json`; matched extras and the final native checkpoint
complete local visual acceptance. `native-layout/after-v7-final-source-commit-provenance.json`
maps the tested product to the source commits. Final Git status and resource cleanup are in
`finalization/`. The final local Git history bundle is retained beside the original suspension bundle.
No remote action has been performed.
