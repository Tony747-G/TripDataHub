# Phase 1 implementation and verification

Approved scope: baseline recovery, import completion and canonical identity, then native Duo
adaptation. Work is sequential; each phase must pass its exit gate before the next starts.
Local commits are authorized. Remote push, merge, deployment and release are not authorized.

## Baseline provenance

The implementation worktree starts at `d532e940d885d3b67f4c73611a6025db882a4c88` and
includes the 14 modified tracked files plus the two inbox-cleanup services and their test file
reviewed in Phase 0B. The coupled inbox consume-after-commit, cleanup journal, account binding,
provenance isolation, preview integration and rollback safeguards are retained together.

The original dirty worktree, three stashes and Claude worktrees remain in place. Historical RCA,
Python verification, retired Live Activity, old manifest recovery and local permission artifacts
are excluded from this implementation. Clean HEAD alone was not a self-contained test baseline:
the committed test bundle referenced the uncommitted cleanup implementation.

## Phase 1A — recovered baseline

Verified local baseline commit: `46cff3a386e670194b390b2e3becb1b7de68af7f`.

- Scheduled-only identity reads explicit Scheduled or Original Scheduled observations. Equality
  with Actual is valid and does not authorize an operational/Actual fallback (INV-023).
- The retry regression awaits its existing completion callback, after browser processing flags
  are cleared. Stage-two rejection awaits the registered task instead of a fixed sleep.
- A suspended, failing cleanup-journal insertion verifies rollback and exactly-once replay of
  sync requested during the transaction, without a later explicit sync. Test gates retain early
  releases and release continuations during cleanup.
- Independent source review completed; its test-gate cleanup finding was corrected.

Verification on Xcode 27.2 / iOS Simulator 27.2:

| Check | Result |
|---|---|
| Full app unit suite | 757 reported, one private-fixture skip, zero failures |
| Phone UI suite | Four passed; iPad-only case skipped |
| iPad Calendar UI case | Passed |
| Parser package | 53 passed |
| Retry, stale/replaced popup, failed-journal replay | Ten repetitions each; 30 passed |
| Diff whitespace and original-worktree preservation | Passed |

The first overlapping Simulator test attempts are invalid evidence. A later sequential run found
the new DEBUG wrapper conflicted with the existing retired-diagnostics guard. The guard was kept,
the narrow task-wait accessor remains internal, and the final rebuild/full rerun passed.

Raw local test execution evidence is under
`/var/folders/mv/nv8qmjmx2931d369hss6s81h0000gn/T/tdh-phase1-tests-m8cli1td/`.
Final results, logs and preservation evidence are also retained at
`/Users/tony747/Dev/ios-app/TripDataHub-phase1-evidence-20261125/`.
Run app-hosted tests with local Simulator signing, not `CODE_SIGNING_ALLOWED=NO`; see
`docs/SIMULATOR_TROUBLESHOOTING.md`. Use a disposable, account-free Simulator and synthetic data.

## Phase 1B — import integrity

The canonical source JSON format, filenames and CloudKit record names remain unchanged. Derived
owner containers now use `CA:<BP order>:<normalized Trip ID>` from explicit Scheduled observations
and verified owner domicile. Monthly labels remain display text. Projection covers preview,
source rebuild, cache/device snapshot ingress, and friend merging. Calendar, Timeline, report and
Widget grouping consume the same projected container. Implicit deletion uses exact strict keys;
ambiguous legacy selection fails closed. A Trip spanning a BP boundary retains one initial
Scheduled identity. INV-024 documents this contract.

Legacy friend data does not identify its owner's domicile. Exact Scheduled anchors can align with
one unambiguous owner-projected ID; uncertain changed-anchor observations remain separate. This
preserves information without inventing the friend's BP from the viewer's domicile.

Confirmation owns its preview UUID before any suspension. Import/Replace/Cancel callbacks carry
that UUID, and presenters close from pending state. Verified commit and required journal success
clear the actionable preview and consume its captured fingerprint before post-commit awaits.
The transaction continues through publication. Candidate targets are checked again after history
resolution, before writes. INV-025 records session ownership and completion ordering.

Independent review also exposed two existing paths at the same boundary. Mounted Roster
observers now defer transaction-local Widget publication until commit or rollback (INV-023).
A locally deleted Trip can enter the rollback-safe rebuild only through its explicitly confirmed
strict key; its durable deletion intent remains until verified commit. Full-confirm delete/reimport
and verification/journal-failure tests cover that distinction.

The local Browser regression uses the existing public synthetic sample PDF through a local blob
popup, a new import, and two replacements. Its DEBUG launch fixture injects local CloudKit database
boundaries, local auth/notification/Widget services, disabled inbox I/O, isolated cache/manual-event
files, sync defaults and import directory. Run only on a clean disposable Simulator: existing
standard LogTen metadata and App Group handoff paths still exist in the app. The fixture neither
requires nor establishes authenticated CrewAccess acceptance. Browser update behavior is unchanged;
no forced reload was added.

Source review found no remaining blocker after corrections. Initial combined failures were retained: the new
handoff test used an invalid one-leg PDF fixture; T-27 confirmed before the prior upload ended;
a no-write test had not created its directory; a conditional fault closure required an explicit
type for the Swift compiler. Corrections preserve the production gate and behavioral assertions,
using bounded Published-depth expectations instead of arbitrary yield loops.

Phase 1B verification on the combined tree:

| Check | Result |
|---|---|
| Full app unit suite | 773 reported, one private-fixture skip, zero failures |
| Full phone UI suite | Five passed, including local Browser interaction; one iPad-only skip |
| Parser package | 53 passed |
| Nine controlled async regressions | Ten repetitions each; 90 passed |
| Local Browser sequence (new + two replacements) | Three repeated runs passed, no reload |
| iPad Calendar UI case | Passed |
| Independent source review | Findings corrected; no remaining source blocker |
| Original worktree HEAD/status/index/stashes and 282 file hashes | Unchanged |

The final full result is `Phase1B-Full-v2.xcresult` in the evidence directory above. It also
checks that import summaries retain monthly display labels rather than exposing the new internal
container IDs. The original full result is retained separately as `Phase1B-Full.xcresult`.

## Native presentation and identity-consumer follow-up

The combined V7 tree adds the approved native Duo matrix and stable Calendar/editor ownership,
and completes exact Timeline action selection and Scheduled-context metadata lookups. No source
format, CloudKit schema, duty-overlap policy, orientation or scene declaration changes are made.
The consumer patch, popup observation waiter and three-way integration passed independent source
review. Combined automated verification passed: focused 79 (one private skip), full app units
782 (one private skip), phone UI 11 (four iPad-only skips), parser 53, ordinary iPad smoke and
three Roster continuity cases repeated three times, including fresh-model Cancel/Close checks.
Final native state and visual gates also passed: 80 principal Before/After comparisons,
22 matched extras and 28 additional state captures, including natural Duo long-popup folding,
complete final-leg access and 44-point actions in both appearances. Source stayed frozen V7.
Local consumer follow-up: `ae9e0247592668edb480fdfb7bf135013f983ccc`. Native source: `5f430399932ca4911c15ed918b070a19bb0f80f7`.

See `docs/PHASE1C_NATIVE_LAYOUT.md` for the maintained native contract and
`docs/PHASE1_FINAL_REPORT.md` for the current twelve-part report and acceptance status.

## Remaining acceptance gates

The original authenticated CrewAccess WKWebView freeze remains unconfirmed. Phase 1B’s local
interaction regression does not establish that this reported provider-specific failure is fixed.

Phase 1C preserved orientation/scene configuration, reused the iPad Calendar and 30/70 split,
and verified BP/anchor/selection/data, editable drafts and root/Browser/Preview continuity.
Before/After inspection covers the six approved configurations plus outer/standard-phone
landscape in both appearances. Physical-device and authenticated CrewAccess acceptance remain
open, together with human approval before remote delivery, merge, deployment or release.
