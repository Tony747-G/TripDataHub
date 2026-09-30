# TripDataHub Agent Workflow

Version: 2026.10

This document defines the operational handoff between Tony, Codex, Claude, Splash/local challengers, and parallel workers.

---

## 1. Workflow Objective

The purpose of multi-agent development is not to maximize the number of agents.

It is to reduce:

- ambiguous implementation
- architecture drift
- confirmation bias
- regression risk
- context loss
- unsafe parallel edits

Use the lightest workflow appropriate to the risk.

---

## 2. Task Classification

Before work begins, classify the task.

### Tier 0 — Trivial

Examples:

- typo
- comment correction
- localized visual spacing
- mechanical rename with no behavioral impact

Flow:

```text
Implement → targeted check → diff → Tony
```

### Tier 1 — Standard

Examples:

- contained bug
- normal feature
- parser enhancement with existing contract
- moderate refactor

Flow:

```text
Codex plan
  ↓
Claude implementation
  ↓
tests
  ↓
Codex review
  ↓
Tony
```

### Tier 2 — High Risk

Examples:

- timezone/date arithmetic
- Bid Period / Pay Period logic
- CloudKit
- persistence
- cross-device sync
- deletion/tombstones
- startup reconciliation
- schedule identity/deduplication
- parser semantics affecting stored data
- migration
- large architecture refactor

Flow:

```text
Codex plan
  ↓
independent challenge
  ↓
Claude implementation
  ↓
focused + regression tests
  ↓
independent Codex review
  ↓
Tony
```

---

## 3. Planning Contract

Codex should hand implementation an Engineering Task Contract.

Template:

```md
# Engineering Task Contract

## Goal
What user-visible or system outcome is required?

## Scope
Which subsystem/files/behaviors may change?

## Non-goals
What must not be changed?

## Repository Context
Relevant implementation, tests, docs, ADRs.

## Invariants
Which documented invariants apply?

## Proposed Approach
Implementation direction, without overspecifying line-by-line code.

## Risks / Edge Cases
Time, state, sync, persistence, compatibility, UI, concurrency.

## Acceptance Criteria
Observable conditions that define success.

## Required Verification
Tests/build/manual checks required before handoff.
```

The contract is a boundary, not a substitute for engineering judgment.

If implementation discovers contradictory repository evidence, it must return the conflict to the planner/human.

---

## 4. Challenge Step

Use for Tier 2 and whenever assumptions are uncertain.

The challenger should not merely approve the plan.

Prompt it to falsify the plan:

```text
Review this proposed change as an independent challenger.

Do not implement yet.

Look specifically for:
- incorrect assumptions
- time/date boundary failures
- stale or conflicting state
- persistence/sync side effects
- interactions outside the named files
- backward compatibility
- missing tests
- cases where the proposed acceptance criteria could pass while behavior is still wrong
```

Output should be converted into:

- plan changes
- explicit acceptance criteria
- regression tests
- or a recorded rejected concern with reason

Do not archive challenge text just for ceremony.

---

## 5. Implementation Step

The implementation worker must:

1. verify branch/worktree
2. inspect `git status`
3. load required docs
4. implement only within contract scope
5. add/update tests
6. avoid unrelated cleanup
7. report newly discovered architecture conflicts

During implementation, prefer:

- small coherent commits
- deterministic helpers
- explicit state ownership
- explicit timezone handling
- regression fixtures for bugs

---

## 6. Verification Step

Minimum verification:

```text
relevant tests
git diff --check
final diff inspection
```

Depending on change:

- Xcode build
- targeted unit test suite
- regression suite
- UI test
- parser golden test
- manual simulator/device verification

A verification report must distinguish:

```text
performed
not performed
blocked
not applicable
```

Never imply that an unrun test passed.

---

## 7. Independent Review

Reviewer should not start from the implementer's explanation alone.

Review:

1. task contract
2. governing docs/invariants
3. actual diff
4. tests
5. wider affected code where necessary

Review questions:

- Does the diff actually satisfy the goal?
- Did scope expand unnecessarily?
- Is an invariant changed indirectly?
- Is time/state behavior correct?
- Could old persisted/remote data behave differently?
- Are failure paths fail-safe?
- Are tests testing behavior or only implementation details?
- Is there a missing regression case?
- Did docs become stale?

Findings should be concrete and prioritized.

---

## 8. Human Gate

Tony decides:

- accept implementation
- request changes
- reject approach
- merge
- release

AI-generated confidence is not a merge criterion.

Evidence is.

---

## 9. Parallel Worker Rules

Codex Cloud or another parallel agent may be used when tasks are separable.

Good decomposition:

```text
Worker A → investigate root cause
Worker B → inspect test gaps
Worker C → prototype isolated fix
```

Bad decomposition:

```text
Worker A edits AppViewModel.swift
Worker B edits the same AppViewModel.swift
Worker C refactors related state concurrently
```

Parallel outputs return as:

- findings
- patches
- branches
- PRs

They are reconciled through Git, not by agents mutating one shared tree.

---

## 10. Review Independence

Avoid:

```text
same agent proposes
same agent implements
same context reviews
same agent declares success
```

For high-risk changes, create at least one independent reasoning boundary.

Independence may come from:

- different agent
- different model family
- fresh review context
- local challenger
- separate cloud worker

The objective is not perfect independence. It is preventing one unchecked reasoning path from owning the entire lifecycle.

---

## 11. When to Use Splash / Local Models

Best uses:

- challenge plan assumptions
- inspect diff for edge cases
- generate adversarial test ideas
- compare alternate algorithms
- reason about state machines
- review time-boundary logic

Less useful as default:

- duplicate production implementation of every task
- second copy of routine boilerplate

Local execution is especially useful when an independent reasoning pass is valuable without additional cloud cost.

---

## 12. When to Use Codex Cloud

Use for:

- repo-wide investigation
- test authoring
- isolated prototype
- documentation
- failure triage
- parallel research

Require normal review for returned code.

Cloud execution changes where work runs, not who owns architecture or merge authority.

---

## 13. Failure / Escalation Rules

Stop and escalate when:

- governing docs conflict
- an invariant appears wrong or obsolete
- the task requires an undocumented schema decision
- production credentials are required unexpectedly
- unrelated user work would be overwritten
- a migration cannot be reversed safely
- acceptance criteria cannot be verified
- test failures appear outside expected scope
- implementation requires a larger architecture change than the task contract permits

Do not "push through" ambiguity in high-risk domains.

---

## 14. Completion Handoff

Implementation handoff template:

```md
## Summary
What changed?

## Files
Which files changed?

## Tests
What was run and what passed?

## Not Run
What was not run?

## Docs
Which docs changed or why none were required?

## Risks
Any known residual risk?

## Git State
Branch/worktree/status.
```

Review handoff template:

```md
## Verdict
Ready / changes required / blocked

## Findings
Concrete findings ordered by severity.

## Invariant Check
Any invariant or ADR impact?

## Test Adequacy
Are acceptance criteria actually covered?

## Residual Risk
What remains uncertain?
```

---

## 15. Definition of Done

For Tier 1/2 work:

- task contract satisfied
- relevant tests pass
- `git diff --check` passes
- final diff inspected
- invariants preserved or explicitly changed through ADR process
- docs updated where needed
- independent review completed for Tier 2
- Tony retains final merge decision

---

## 16. Example — Time/Timeline Bug

```text
Tony:
"Arrival is rendering on the wrong day after timezone crossing."

Codex:
- inspects timeline/day-index code
- reads UTC invariant
- defines expected dates and boundary cases
- creates task contract

Splash:
- challenges DST/date-line/overnight assumptions
- proposes regression cases

Claude:
- implements minimal fix
- adds regression tests

Verification:
- targeted tests
- broader calendar/timeline tests
- git diff --check

Codex:
- reviews actual diff independently
- checks that UTC source of truth remains intact

Tony:
- accepts or rejects
```

This is the intended FNN Dev operating model.
