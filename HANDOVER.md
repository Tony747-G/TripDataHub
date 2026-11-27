# TripDataHub — Phase 1 local delivery handover

## Current delivery — 2026-11-26 (America/Anchorage)

Local Phase 1 implementation and Simulator verification are complete. Do not restart completed
Phase 0 audits, implementation, automated testing or native QA. The original suspension text
below is historical, with an unchanged copy at `output/phase1-suspension-20261125T232340Z/HANDOVER.md`.

- Worktree: `/Users/tony747/Dev/ios-app/TripDataHub-phase1`.
- Branch: `codex/tdh-phase1-baseline-import-duo`.
- A baseline: `46cff3a386e670194b390b2e3becb1b7de68af7f`.
- B import integrity: `f6c40108e2dd2536db47a474ebb5e75da3854436`.
- Consumer follow-up: `ae9e0247592668edb480fdfb7bf135013f983ccc`.
- Final native source C: `5f430399932ca4911c15ed918b070a19bb0f80f7`.
- Documentation HEAD and exact final Git status: `evidence/finalization/final-git-state.json`
  under the persistent checkpoint. It is recorded after the documentation commit.

Final V7 verification: focused 79 / one private skip; app units 782 / one private skip; phone UI 11 / four
iPad-only skips (seven passes); parser 53 / no skips; ordinary iPad Calendar smoke; three Roster
continuity cases × three iterations = nine passes, including fresh-model Cancel/Close. Native
Calendar, Flight/operational/personal drafts, root menu/Settings, Browser/popup and Preview UUID
continuity passed. All 80 principal Before/After comparisons and 22 matched extras were inspected;
28 additional state captures remain preserved. Final Dark inner/outer public-gesture assertions
passed; earlier selector/coordinate-rounding helper failures are retained and clearly separated.

All 123 product-source and 41 test-source files match frozen V7. All 27 installed files matched on
all three QA Simulators before shutdown. No app/source changes occurred during final native QA.
The temporary keep-awake assertion was stopped. All six task-created Simulators are Shutdown;
the three running QA devices were shut down gracefully, while three were already stopped.
Devices/data are preserved and unrelated devices are unchanged. No QA jobs remain active.

Original HEAD/status/index, three stashes, 282 files and unrelated worktree snapshots remain
preserved. The consumer worker's approved dirty patch also remains intact. Existing project
refs are preserved; automatic Codex turn-diff metadata rotation is recorded separately. Only
the authorized primary task branch advanced through local commits. No reset/clean/stash use,
remote push, merge, deploy or release occurred.

## Evidence and exact next steps

Persistent checkpoint:
`/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z`.
All previously temporary artifacts remain there; old paths are compatibility symlinks.

1. Read `docs/PHASE1_FINAL_REPORT.md` and `docs/PHASE1C_NATIVE_LAYOUT.md`.
2. Inspect `evidence/finalization/final-git-state.json` and run `git status --short --branch`
   plus `git rev-parse HEAD` in this worktree. Do not switch/reset/stash the original dirty tree.
3. Review `evidence/native-layout/visual-qa-index-v7.md`, the final native QA checkpoint,
   source-commit provenance, combined test summary and preservation records.
4. Remaining acceptance requires Tony's physical Duo verification and authenticated CrewAccess
   TDH-01 testing. The original authenticated freeze is OPEN. A preexisting personal-event
   editor initial End 00:00 discrepancy is recorded in the report; no Save/fix was performed.
5. Proceed with new implementation or remote delivery only under a subsequent explicit request.
   Physical/provider acceptance and human push/merge/release gates remain intact. Use a new
   unused detached review worktree to inspect an earlier source checkpoint, as the report shows.

All historical Before, rejected/superseded captures, failed regressions, helper versions,
xcresults, diagnostics, worktree snapshots, patches and local commits remain available. Source
review and primary-run tests/native-operator evidence are attributed separately. No unperformed
or skipped test is passed. The local-history bundle is supplemental; Git remains canonical.

## Historical suspension checkpoint — retained verbatim

**SUSPENDED at 2026-11-25T23:27:52.052839+00:00. Resume only when Tony asks.**
No new implementation, review, QA, commit, push, merge, deploy or release is running or scheduled.
This is a suspension checkpoint, not Phase 1 completion or release acceptance. Use English.
Do not restart the completed Phase 0A/0B audits or discard any work.

## Current location and Git state

- Primary: `/Users/tony747/Dev/ios-app/TripDataHub-phase1`
- Branch: `codex/tdh-phase1-baseline-import-duo`
- HEAD: `f6c40108e2dd2536db47a474ebb5e75da3854436`
- Verified baseline commit A: `46cff3a386e670194b390b2e3becb1b7de68af7f`
- Verified import checkpoint B: `f6c40108e2dd2536db47a474ebb5e75da3854436`
- C and the later identity-consumer correction are **uncommitted and incomplete**. No checkpoint commit was created.

Exact primary status (HANDOVER itself is the only additional non-evidence file created for suspension):

```text
 M TripDataHub/TripDataHubApp.swift
 M TripDataHub/ViewModels/AppViewModel+PreviewData.swift
 M TripDataHub/ViewModels/AppViewModel.swift
 M TripDataHub/Views/BrowserTabView.swift
 M TripDataHub/Views/BrowserWebView.swift
 M TripDataHub/Views/RootTabView.swift
 M TripDataHub/Views/SettingsSections.swift
 M TripDataHub/Views/iPad/iPadBidPeriodCalendarView.swift
 M TripDataHub/Views/iPad/iPadOperationalWorkspaceView.swift
 M TripDataHub/Views/iPad/iPadTimelineSidebarView.swift
 M TripDataHubTests/ExternalOpenImportCoordinatorTests.swift
 M TripDataHubUITests/LaunchBehaviorUITests.swift
 M docs/AI_CONTEXT_INDEX.md
 M docs/INVARIANTS.md
?? HANDOVER.md
?? docs/PHASE1C_NATIVE_LAYOUT.md
?? docs/PHASE1_FINAL_REPORT.md
```

All worktrees and their pre-handover status are preserved below. Counts are changed/untracked files,
not porcelain lines; the primary count excludes this newly created HANDOVER.md.

| Worktree | Branch | HEAD | Uncommitted files |
|---|---|---|---|
| `/Users/tony747/Dev/ios-app/TripDataHub` | `feature/crewaccess-auto-print` | `d532e940d885d3b67f4c73611a6025db882a4c88` | 31 |
| `/Users/tony747/Dev/ios-app/TripDataHub-bp-export` | `feat/bid-period-json-export` | `26f0f842d46fda550644c522b6f07a5210ae2178` | 0 |
| `/Users/tony747/Dev/ios-app/TripDataHub-phase1` | `codex/tdh-phase1-baseline-import-duo` | `f6c40108e2dd2536db47a474ebb5e75da3854436` | 16 |
| `/Users/tony747/Dev/ios-app/TripDataHub-phase1-consumers` | `codex/tdh-phase1-identity-consumers` | `f6c40108e2dd2536db47a474ebb5e75da3854436` | 8 |
| `/Users/tony747/Dev/ios-app/TripDataHub-phase1-identity` | `codex/tdh-phase1-canonical-identity` | `46cff3a386e670194b390b2e3becb1b7de68af7f` | 9 |
| `/Users/tony747/Dev/ios-app/TripDataHub-phase1-visual-baseline` | `codex/tdh-phase1c-visual-baseline` | `f6c40108e2dd2536db47a474ebb5e75da3854436` | 8 |
| `/Users/tony747/Dev/ios-app/TripDataHub/.claude/worktrees/dazzling-hopper-56f4dd` | `claude/dazzling-hopper-56f4dd` | `b1d37941ed70acf9d2e035ed9068093b432eebf1` | 1 |
| `/Users/tony747/Dev/ios-app/TripDataHub/.claude/worktrees/laughing-aryabhata-f7369a` | `claude/laughing-aryabhata-f7369a` | `8d191827e19fa846eb6d09c244ffc4492fe64b98` | 1 |
| `/Users/tony747/Dev/ios-app/TripDataHub/.claude/worktrees/sad-babbage-c05c38` | `claude/sad-babbage-c05c38` | `ce4d69786fd349af74fe357b1f374fca753329eb` | 16 |

Exact status, raw porcelain, staged/working patches and complete changed/untracked file copies for
all nine worktrees are in `/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/snapshots/` and `git-state-before-handover.json`.
The original dirty worktree is NOT the implementation location. Its HEAD/status/index, three
stashes, all 282 baseline file hashes and all 32 pre-existing refs matched the original snapshot.
See `original-preservation-at-suspension.json`. Four task branches were added; original refs were not rewritten.
`local-history.bundle` was created with `--all --reflog` and verified; the actual repository remains canonical.

## Persistent evidence — do not clean or delete

Checkpoint: `/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z`

- All previously persistent evidence, screenshots, frozen builds, xcresults and diagnostics:
  `/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/evidence` (original sibling path remains a compatibility symlink).
- Every current `tdh-phase1*` temporary artifact directory from `/private/tmp` and the task's
  `/var/folders/.../T` is now under `/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/temporary-evidence/`.
- `evidence-locations.json` maps every old path to its persistent location. Old paths are symlinks,
  so recorded scripts/results still resolve. Resumption should use the persistent paths explicitly.
- Consumer worker artifacts: `/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/temporary-evidence/0/tdh-phase1-consumers-3qNOqb/`.
- Earlier identity-worker artifacts: `/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/temporary-evidence/0/tdh-phase1-identity-tttx654w/`.
- Primary test logs, xcresults and DerivedData: `/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/temporary-evidence/1/tdh-phase1-tests-m8cli1td/`.
- Original preservation and earlier three-way integration directories are retained alongside them.
- The entire checkpoint is inside the existing ignored `output/` directory. Do not use cleanup commands
  on it, and do not stage/publish it accidentally. Root source patches are also backed up separately.

## Completed gates — exact scope

| Gate | Recorded result and scope |
|---|---|
| Phase 1A at commit A | 757 app unit tests, one opt-in private skip, zero failures; phone UI four passes/one iPad skip; iPad Calendar pass; parser 53 passes; three asynchronous cases x10 = 30 passes. |
| Phase 1B at commit B | 773 app unit tests, one private skip, zero failures; phone UI five passes/one iPad skip; iPad Calendar pass; parser 53; nine async cases x10 = 90; local Browser new+two-replacement sequence x3 passed without reload. Later consumer findings below reopen the affected final identity gate. |
| Historical C V6 automation | 778 app unit tests/one opt-in private skip; phone UI nine reported/two iPad skips; ordinary iPad smoke pass; Calendar continuity x3 passed (40.089/39.190/38.999 seconds). These precede current modal/test changes and are NOT final combined verification. |
| Native V6 Duo Calendar | Exact V5 failed fold scenario now passes; partial-week+selected Trip rotation/fold passes; actual terminal folding passes, with verified attainable portrait clamp. Same process and three schedules retained. |
| Native V6 editable detail | **FAILED**: unsaved Flight Log registration disappears when Sidebar unmounts in portrait. Independently reproduced on native Duo; no Save and no claim of stored-data deletion. |
| Current hosted Flight Log correction | Targeted iPad test passed 23.989 seconds; existing editor initialization/Save logic unchanged. |
| Current hosted Calendar editor | Targeted rotation/draft test passed 31.279 seconds. Initial attempts were accessibility selector/type failures, retained. Stable `manual.event.notes` identifier fixes the query. |
| Strengthened Cancel/Close assertions | **NOT RUN YET**: after those passes, tests were strengthened to close and reopen a fresh model-backed detail/Flight Log before checking unchanged values. Do not report those new assertions as passed. |
| Popup timeout test stabilization | Existing T31 poll-based test flaked once in worker full suite. Same old class17/full777 reruns passed. Primary test-only observation-based completion waiter then passed x10 (8.561 seconds total); production 750ms timeout/lifecycle unchanged. New waiter independent review remains pending. |
| Isolated later consumer correction | Worker-reported focused57/one private skip; full units777/one skip; parser53; phone UI6/one iPad-only skip, final zero failures. First full run's one popup timeout test/7 assertions failed and is retained. Worker patch not integrated or independently approved yet. |
| Before visual QA | 80 accepted inspected principal/supplemental images plus22 extras, complete. |
| Final After visual QA | **NOT COMPLETE / NOT STARTED on final corrected product**. V3's50 preliminary captures are superseded; V4 had no captures; V5 failed native remount before matrix; V6 failed editable draft gate before matrix. Preserve all failure/superseded evidence. |

Parser tests run on the macOS host. Browser/Native explicit fixtures and injected unit harnesses
use local synthetic provider boundaries; ordinary launch tests use default services on account-free
Simulators. The private integration acceptance test is opt-in with paths not configured, not a passed
or proven-missing parser fixture. No authenticated CrewAccess/provider acceptance was performed.

## Current source and unfinished integration

Primary uncommitted C includes native trait/local-geometry Roster adaptation, stable Calendar
presentation/semantic anchors, full physical row/native-offset validation, pre-activation local
geometry retention, safe semantic backgrounds, bounded Trip popup/44-point actions and parent-sized
WK popup. Root/iPad now own one `RosterDetailSelection` and existing detail/editor sheets through
`RosterDetailPresentation`; child callbacks OR legacy fallback are exclusive. Read-only event panel
selection survives remount, is Calendar-scoped (hidden on outer Timeline), and re-resolves chip IDs.
QA-only `UITEST_LAYOUT_EDITABLE_DRAFTS` seeds an isolated manual store with RSV-A UUID ending1 and
personal Other UUID ending2, in addition to normal three synthetic Trips. Ordinary80 fixture data
is unchanged. Both flags are required. Current C has NOT had a final full/combined rerun.

Later B consumer work is isolated at `/Users/tony747/Dev/ios-app/TripDataHub-phase1-consumers`,
branch `codex/tdh-phase1-identity-consumers`, HEAD still B, eight uncommitted paths. Exact frozen patch:

`/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z/evidence/identity-consumer-integration/consumer-d737c46.patch`

SHA-256: `d737c46a8b8626d3fe5fa09ae335b9ff9b2dfed1aa5ee15ba5cfe7c5197e0766`.

It corrects both UI delete actions expanding a single selection across same-pairing BPs; captures
owner/container/pairing/anchor and resolves a canonical singleton inside the deletion Task; preserves
legacy read-only export but fails closed for destructive ambiguity. It also scopes phone Trip credit,
past state and highlighting, shares Scheduled-context source credit/hotel/UTC indexes, gives valid
model UTC priority (INV-012), rejects ambiguous legacy fallback, captures injected source directories
and rejects stale detached loader publications. It changes no source schema, filenames, canonical
stored data, owner-domicile assumptions or duty-overlap policy. No C modal code was copied into it.

Independent review is **INCOMPLETE / NOT APPROVED** despite no deletion/UTC blocker found in inspected
paths. Open finding: worker INV-024 universally promises per-container past state, but Sidebar still
uses existing `section.isPast` across day entries. Narrow documentation to changed phone behavior
and explicitly preserve Sidebar's existing policy; do not silently change that policy. Final review
synthesis, the new popup observation waiter review, and integrated-diff review are pending.

Source snapshots before integration are in `identity-consumer-integration/` and the newer suspension
`snapshots/`. No consumer integration or new local commit has happened. The two final-report/native
layout documents are DRAFTS and contain historical/pending text; this HANDOVER is the suspension truth.

## Exact resumption order

1. Read this file, AGENTS.md, CLAUDE.md and docs/AI_CONTEXT_INDEX.md. Recheck branch/HEAD/status and
   snapshot hashes. Work only in the primary and explicitly assigned consumer worktree. Preserve the
   original dirty tree, all stashes, old identity/baseline/Claude worktrees and all evidence.
2. Finish independent review of patch d737c46 and the observation-based popup waiter; address the
   INV-024 wording conflict. Preserve a new versioned patch/hash if anything changes. Do not approve
   or commit merely from prior passing tests. Do not repeat the original broad audits.
3. Integrate the reviewed eight-file consumer delta carefully against base B, keeping the current
   primary C changes. AppViewModel, Sidebar and INVARIANTS overlap: use saved base/ours/theirs with
   `git merge-file -p` in an evidence scratch directory, inspect every conflict, then apply the reviewed
   result. Do NOT blindly overwrite/apply across C, stash/reset/clean, rebase or merge branches.
4. Run focused consumer regressions and all three RosterContinuityUITests, including the fresh
   Cancel/Close checks. Repeat the class three times, then run full app units/phone UI, ordinary iPad
   Calendar smoke, parser checks and git diff --check. Record actual counts/skips. No concurrent jobs
   may share a DerivedData path or Simulator. Existing results do not establish final combined pass.
5. Freeze the final combined product (next intended version V7) only after source corrections/review.
   Record exact source hashes, full27-file bundle manifest/debug dylib hash, patch and build provenance.
   Preserve all older products. Final Visual QA must use that exact product.
6. Resume native QA state gate BEFORE mass screenshots: cold Closed, unfold/rotate, non-current BP,
   partial anchor/selection/data, actual boundary/clamp, unsaved Flight registration and Calendar
   manual operational/personal editor notes through fold/unfold, fresh Cancel/Close checks, Settings,
   pending Preview UUID/data, Browser and popup DOM counters without refresh. Then all80 Before/After
   pairs in Light/Dark plus extras. Six required configurations plus outer/standard phone landscape.
   Use native Device Hub controls; no private pose hacks, orientation or Scene Manifest changes.
   Native Duo screenshots must use active-display enumeration/capture, not inactive XCUIScreen.main.
7. Finish the12-part English Phase1 report/native contract/invariants, final source review and original
   preservation checks. Only then create authorized verified local commits and leave the primary
   branch clean. Stop before push/merge/deploy/release. Physical Duo and authenticated TDH-01 freeze
   acceptance remain OPEN even after Simulator/local verification.

### Test resources and commands (DO NOT RUN while suspended)

All six task-created Simulators were stopped gracefully without deleting their devices/data.
Before/after inventory, installed hashes/processes and shutdown results are in the checkpoint.

- Primary phone: `A2033BB6-21E0-4248-AC4E-6BDBCBFC1984`
- Primary iPad: `B5AF774D-32F7-45A7-8B15-5030E7390E1E`
- Native QA Duo: `CA06411C-FD24-48A8-BE8A-EB5CC353E626`
- Native QA iPhone: `BC32FE96-FAD0-4B6C-86DD-67D020A13708`
- Native QA iPad: `C14ACDA8-001D-4C33-9DBD-A2144032380F`
- Consumer worker phone: `0C2499AD-AD2D-4605-A8BB-3CC877E059C2`

When resuming, assign one native operator to the QA devices. Parent/worker tests use only their own
separate devices. Latest QA installed app is historical V6 (check captured installed hashes), not
current corrected source. Boot only needed task devices. Prefer a fresh persistent DerivedData path.
Example targeted command after integration (choose a new result path if it already exists):

```sh
cd /Users/tony747/Dev/ios-app/TripDataHub-phase1
TDH_CHECKPOINT='/Users/tony747/Dev/ios-app/TripDataHub-phase1/output/phase1-suspension-20261125T232340Z'
xcodebuild -project TripDataHub.xcodeproj -scheme TripDataHub -destination 'platform=iOS Simulator,id=B5AF774D-32F7-45A7-8B15-5030E7390E1E' -derivedDataPath "$TDH_CHECKPOINT/ResumeDerivedData" -resultBundlePath "$TDH_CHECKPOINT/evidence/native-layout/CombinedV7-iPadRepeated.xcresult" -disableAutomaticPackageResolution -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test '-only-testing:TripDataHubUITests/RosterContinuityUITests' -test-iterations 3
```

Use local ad-hoc Simulator signing; unsigned hosted tests fail CloudKit entitlement initialization.
Full app checks use the same command on the primary phone without `-only-testing`; parser uses
`swift test --package-path TripDataHubParser --scratch-path "$TDH_CHECKPOINT/ResumeParserBuild"`.
All exact previous commands and failed/passed result bundles are retained. None should be confused
with authenticated provider QA or release qualification.
