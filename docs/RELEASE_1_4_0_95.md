# TripDataHub 1.4.0 (95)

Accepted release: native CrewAccess main-page focus handoff after popup/Preview dismissal, UIKit transition-completion retry, F-12 pending Preview swipe protection, and expanded-phone Dark Mode Calendar boundary contrast. No Timeline startup optimization, persistence/schema, import/auto-print policy or calendar arithmetic change.

Tony reported all requested physical Duo scenarios passed on 1.4.0 (94.3), and subsequently confirmed successful physical TestFlight installation of 1.4.0 (95). These are user-reported acceptance results. App Store Connect accepted Build 95 upload with no errors. No App Store review submission or main merge is part of this release.

## Exact source and packaging

Base: 23436f0c13e905666255ff6233a1a9ebec84d4e6. Exact distributed source snapshot SHA-256: 7081c0a4c6b7f56873d2e788c668fef2ca8d2a707a407e645352fe25bddbdf7d. The original snapshot, archive, signature audits and source manifests are preserved locally outside Git.

All 146 application/project/parser/extension inputs matched the accepted physical 94.3 source, with build metadata only changed for 95. This commit omits inactive TDH_BROWSER diagnostic/experimental branches and their historical local reports. Selecting those disabled branches in the preserved snapshot yields the same ordinary Release Swift code (ignoring trailing blank lines). Build 95 is aligned across the three Info.plists, project.yml and generated project; this makes explicit the CURRENT_PROJECT_VERSION=95 archive override. Plist formatting normalization has no semantic change. Synthetic DEBUG fixtures and relevant regression tests remain; no private backups, raw authenticated traces, credentials or generated artifacts are included.

All three distribution bundle signatures/profiles passed, debugging was disabled and CloudKit used Production. The distributed binary excluded diagnostics, experiments and DEBUG fixtures. Existing branch convention is codex/; recent 1.4.0 build bumps use commits rather than per-build release tags. No new tagging scheme is introduced.

## Verification and limits

Archived final F-12 evidence: Duo units 795 passed, one private-fixture skip; iPhone combined 54 passed/two skips; iPad combined 52 passed/three previously established baseline failures/one skip; Duo UI five passed/three baseline failures/two skips. The new swipe test failed on old code and passed on Duo/iPhone/iPad. These archived runs were inspected, not re-executed as part of the initial release review. Subsequent Git-package checks are recorded in local delivery evidence.

Preserve F-10 (stale Browser status), F-11 (PDF error alert can disappear), and all earlier open follow-ups. F-12 is fixed. Programmatic error clearing before native alert dismissal can still strand a pending handoff; transition retries have no explicit numerical cap. Other-window presentation coverage remains limited. The Duo diagnostics post-Cancel UI failure existed with and without the handoff and on the earlier source; its cause remains unresolved. It is not relabeled passing. Physical acceptance does not establish all device/OS combinations.

Git-package verification independently reran 47 focused tests with zero failures and 0 skips on an ordinary iPhone Simulator: focus handoff, popup lifecycle, Preview presentation policy and F-12 swipe/Cancel/Import/Replace. Compilation and git diff --check passed.
