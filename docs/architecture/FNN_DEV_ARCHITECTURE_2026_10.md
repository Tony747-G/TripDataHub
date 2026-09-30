# FNN Dev Architecture 2026.10 — TripDataHub

Status: Active architecture baseline  
Scope: AI-assisted development workflow for TripDataHub  
Owner: Tony

---

## 1. Purpose

FNN Dev treats AI as a specialized engineering organization, not as a single autonomous coder.

Target:

```text
Tony
  = Product Owner / Final Authority

AI agents
  = specialized planning, implementation, challenge, review, and parallel-work roles
```

The architecture is designed to preserve:

- repository truth
- traceability
- human control
- independent review
- model replaceability
- safe parallelism

---

## 2. Core Principles

1. Git is the canonical source of truth.
2. Human intent and approval remain authoritative.
3. Planner, implementer, challenger, and reviewer should be separable roles.
4. Models are replaceable workers; roles and contracts are durable.
5. Local and cloud execution complement rather than replace each other.
6. High-risk changes require stronger verification than low-risk changes.
7. Persistent agent state is useful context, never canonical project state.

---

## 3. Logical Architecture

```text
                         ┌─────────────────────────┐
                         │          TONY           │
                         │ Product Owner / Final   │
                         │ Architecture Authority  │
                         └────────────┬────────────┘
                                      │
                           Goal / Requirement
                                      │
                                      ▼
                    ┌──────────────────────────────┐
                    │        CODEX — PM LAYER      │
                    │                              │
                    │ • requirement decomposition │
                    │ • architecture              │
                    │ • task planning             │
                    │ • acceptance criteria       │
                    │ • review                    │
                    └──────────────┬───────────────┘
                                   │
                        Engineering Task Contract
                                   │
               ┌───────────────────┼────────────────────┐
               │                   │                    │
               ▼                   ▼                    ▼
       ┌──────────────┐    ┌───────────────┐    ┌────────────────┐
       │    CLAUDE    │    │ CODEX CLOUD   │    │     SPLASH     │
       │ Sr Engineer  │    │ Parallel      │    │ Local          │
       │              │    │ Worker        │    │ Challenger     │
       │ primary impl │    │ isolated work │    │                │
       └──────┬───────┘    └───────┬───────┘    └───────┬────────┘
              │                    │                    │
              └───────────┬────────┴──────────┬─────────┘
                          │                   │
                          ▼                   ▼
                 ┌─────────────────────────────────┐
                 │              GIT                │
                 │ branch → commit → PR → history │
                 │ CANONICAL SOURCE OF TRUTH       │
                 └───────────────┬─────────────────┘
                                 │
                                 ▼
                    ┌──────────────────────────┐
                    │   INDEPENDENT REVIEW     │
                    │   Codex review lane      │
                    └────────────┬─────────────┘
                                 │
                                 ▼
                         ┌──────────────┐
                         │    TONY      │
                         │ Merge/Reject │
                         └──────────────┘
```

---

## 4. Execution Infrastructure

```text
                       FNN DEV EXECUTION
                              │
          ┌───────────────────┼─────────────────────┐
          │                   │                     │
          ▼                   ▼                     ▼
 ┌─────────────────┐ ┌─────────────────┐ ┌────────────────────┐
 │ MacBook Pro     │ │    Mac mini     │ │    Codex Cloud     │
 │                 │ │                 │ │                    │
 │ Interactive Dev │ │ Persistent Node │ │ Elastic Workers    │
 │ Xcode / Git     │ │ build / tests   │ │ isolated tasks     │
 │ Codex / Claude  │ │ local services  │ │ parallel analysis  │
 └─────────────────┘ └────────┬────────┘ └────────────────────┘
                              │
                              ▼
                    ┌──────────────────┐
                    │ Local AI Stack   │
                    │ Splash / Ollama  │
                    │ OpenWebUI        │
                    └──────────────────┘
```

### MacBook Pro

Primary interactive workstation:

- product/architecture discussion
- implementation sessions
- Xcode
- simulator
- Git inspection
- final human review

### Mac mini

Persistent personal development node:

- remote development
- repeatable build/test environment
- persistent services
- private/local tooling
- local AI services where appropriate

Codex Cloud does not replace the Mac mini.

### Codex Cloud

Elastic, isolated worker capacity:

- repository investigation
- test generation
- isolated implementation experiments
- documentation
- CI analysis
- long-running parallel tasks

Cloud work must return through Git/diff/PR review.

---

## 5. Role Definitions

### Tony — Product Owner / Final Authority

Owns:

- product intent
- scope
- architecture acceptance
- risk acceptance
- merge
- release

### Codex — PM / Architect / Reviewer

Owns:

- task decomposition
- architecture analysis
- acceptance criteria
- risk identification
- orchestration
- independent review

It may implement, but implementation is not its default role.

### Claude — Senior Software Engineer

Owns:

- implementation
- debugging
- refactoring
- tests
- code-level investigation

It works from an Engineering Task Contract and repository rules.

### Splash — Independent Challenger

Owns a separate reasoning path.

Primary questions:

- Which assumption is fragile?
- What state transition is missing?
- What time boundary changes the answer?
- What regression lies outside the immediate diff?
- Which test falsifies the proposed solution?

### Codex Cloud — Parallel Worker

Owns isolated, parallel work without changing the authority model.

---

## 6. Source-of-Truth Architecture

```text
                 Git Repository
                      │
       ┌──────────────┼──────────────┐
       │              │              │
      Code           Tests          Docs
                                      │
                          ┌───────────┼───────────┐
                          │           │           │
                      AGENTS.md   ADR / Docs   Invariants
```

Transient AI state may improve productivity, but it must not become the only place where durable project knowledge exists.

---

## 7. Context Architecture

### `AGENTS.md`

Cross-agent constitution:

- authority
- roles
- workflow
- risk tiers
- Definition of Done
- forbidden behaviors

It must not become a feature encyclopedia.

### `CLAUDE.md`

Claude-specific bootloader:

- role
- required reading
- implementation discipline
- testing
- conflict handling

### `docs/AI_CONTEXT_INDEX.md`

Routing layer:

- what to read
- when to read it
- which domain documents are mandatory

### `docs/INVARIANTS.md`

Application physics:

- rules that must not silently change

### `docs/ADR/`

Durable architecture decisions and trade-offs.

### Feature / RCA / schema docs

Domain knowledge and historical evidence where it belongs.

---

## 8. Standard Workflow

```text
1. REQUEST
   Tony
      ↓
2. PLAN
   Codex PM
      ↓
3. CHALLENGE
   Splash when risk warrants
      ↓
4. IMPLEMENT
   Claude / designated worker
      ↓
5. VERIFY
   build + tests + git diff --check
      ↓
6. PR / reviewable diff
      ↓
7. INDEPENDENT REVIEW
   Codex review lane
      ↓
8. HUMAN GATE
   Tony
      ↓
9. MERGE
```

Detailed operational rules live in `docs/architecture/AGENT_WORKFLOW.md`.

---

## 9. Model Strategy

Do not hard-code the architecture to model names.

Use role capability:

```text
Role                   Capability needed
-------------------------------------------------
PM / Architecture      strongest reliable reasoning
Implementation         strong coding and repo work
Independent Review     strong separate review path
Challenge              independent reasoning path
Cheap Batch Work       economical model
```

Current mapping can change without architecture changes.

---

## 10. Security and Permission Boundaries

Default permissions:

```text
READ REPOSITORY      allowed
WRITE FEATURE BRANCH allowed
RUN TESTS            allowed
CREATE PR            allowed
MERGE MAIN           human gate
RELEASE              human gate
DELETE DATA          human gate
PRODUCTION CREDENTIAL restricted
PAYMENT / PURCHASE   human only
```

Agents should receive the minimum authority necessary for the task.

Agent capability increasing is a reason to strengthen boundaries, not remove them.

---

## 11. Branch / Worktree Strategy

Parallel agents must not share one mutable working tree.

Preferred:

```text
main
 ├─ feature/foo-claude
 ├─ experiment/foo-codex
 └─ review/foo
```

or equivalent Git worktrees.

A worker must know:

- branch
- worktree
- task ownership
- base commit
- expected handoff

before editing.

---

## 12. Dots / Always-On Agents

When persistent agents are introduced, start as observers/coordinators.

Good initial responsibilities:

- CI status monitoring
- PR status
- dependency changes
- stale issue identification
- release-readiness summaries

Do not initially grant:

- automatic merge
- production deploy
- irreversible operations
- broad architecture-changing authority

Adoption path:

```text
Observe → Recommend → Prepare → Limited Action
```

Each transition requires demonstrated reliability.

---

## 13. Computer-Use Agents

Use browser/computer-use agents for workflows that are inherently UI-bound.

Do not replace deterministic test frameworks with visual agents when code-level automation is available.

For iOS:

- XCTest / XCUITest remain primary automated test tools
- computer-use agents may supplement external/browser workflows

---

## 14. Adoption Phases

### Phase 1 — Active

- Codex = PM / reviewer
- Claude = implementation SWE
- Splash = challenger
- Git = source of truth
- Tony = merge/release authority

### Phase 2 — Active Evaluation

Evaluate newer Codex reasoning models on real TripDataHub work using:

- repository understanding
- architecture consistency
- edge-case discovery
- test quality
- diff quality
- instruction adherence
- cost/time

### Phase 3 — Pilot

Use Codex Cloud on one isolated class of work:

- tests
- investigation
- docs
- experimental branches

### Phase 4 — Formal Review Lane

Require independent Codex review for high-risk PRs.

### Phase 5 — Observer Automation

Introduce persistent agents for monitoring and coordination.

### Phase 6 — Limited Autonomous Operations

Only after repeated evidence and explicit permission boundaries.

---

## 15. Anti-Patterns

Avoid:

- moving everything to one model because it became stronger
- replacing the persistent Mac mini with cloud workers
- treating agent memory as repository truth
- allowing multiple agents to mutate one working tree
- letting implementation and review collapse into one unchecked pass
- sending every trivial edit through an unnecessarily expensive workflow
- giving always-on agents merge/release authority by default

---

## 16. Durable Principle

```text
Do not build around a model.

Build around:
roles,
boundaries,
context,
verification,
Git,
and human authority.
```

Models will change. The engineering control plane should not.
