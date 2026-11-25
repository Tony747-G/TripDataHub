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

Raw local evidence is under
`/var/folders/mv/nv8qmjmx2931d369hss6s81h0000gn/T/tdh-phase1-tests-m8cli1td/`.
Run app-hosted tests with local Simulator signing, not `CODE_SIGNING_ALLOWED=NO`; see
`docs/SIMULATOR_TROUBLESHOOTING.md`. Use a disposable, account-free Simulator and synthetic data.

## Remaining phase gates

Phase 1A does not fix the known pending-preview completion window or monthly schedule-ID alias.
Those are Phase 1B work, including affected file-deletion and friend-deduplication consumers.
The original authenticated CrewAccess WKWebView freeze remains unconfirmed.

Phase 1C must preserve the existing orientation and scene configuration, reuse the iPad Calendar
and 30/70 split, preserve BP/anchor/selection/data, and include full native-layout before/after
visual inspection across the six approved device/pose configurations in Light and Dark Mode.
Simulator evidence does not replace physical-device or authenticated CrewAccess acceptance.
