# Phase 6 - Security review runbook

## Purpose and safety boundary

This phase evaluates the existing AgriTrace V1 contracts without changing contract logic. Automated output is evidence for review, not a security certification. Do not deploy with real value or make compliance claims based on this process.

The scope is:
- `src/core/IdentityRegistry.sol`
- `src/core/ProvenanceCore.sol`
- `src/libraries/Roles.sol`
- The existing Foundry tests and their stated invariants.

The original implementation commit is the baseline for comparisons. Every suspected issue must be tied to a source location, impact, preconditions, and a reproducible test or trace before it is called a confirmed vulnerability.

## Automated workflow

`.github/workflows/security.yml` runs on:
- pushes to `phase-6/**`;
- pull requests targeting `master`;
- manual dispatch;
- a weekly scheduled run (Monday 05:23 UTC).

Pinned analysis environment:
- Foundry v1.9.0;
- Solidity 0.8.28 from `foundry.toml` (binary SHA-256 checked);
- Python 3.12, with the complete `pip freeze` recorded per run;
- Slither 0.11.6;
- GitHub Actions dependencies pinned to immutable commit SHAs.

Each run attempts to preserve:
- `security-run-metadata.txt` - commit, run ID, timestamp and tool versions;
- `slither-report.json` and `slither.sarif` - machine-readable static-analysis output;
- `security-summary.md` - detector counts by impact;
- `phase6-gas-snapshot.txt` - gas snapshot from the current test suite.

Artifacts are retained for 90 days. Slither is run with `--fail-none` so findings do not automatically fail the job; compilation/tool failures still fail the step. This is deliberate during baseline triage: findings must be classified before severity gates are introduced.

## Local reproduction

From the repository root on Linux x86_64, after installing the pinned Foundry toolchain and Python 3.12:

```sh
python -m pip install "slither-analyzer==0.11.6"
forge build --sizes
slither . --exclude-dependencies --json slither-report.json --sarif slither.sarif --fail-none
FOUNDRY_INVARIANT_RUNS=128 FOUNDRY_INVARIANT_DEPTH=64 forge test --fuzz-runs 1000 -vv
forge test --mutate -vv
forge snapshot --snap phase6-gas-snapshot.txt
```

Record the exact commit SHA and tool versions with every manually produced report. Do not compare gas snapshots from different compiler, optimizer, EVM, or Foundry settings as if they were equivalent.

## Manual review checklist

Review the following attack surfaces against the code and tests:

1. **Identity and governance:** delayed default-admin transfer, sole governance compromise, participant renewal/suspension, role grant/revoke, expired credentials, admin/participant separation.
2. **Role boundaries:** all entry points enforce the intended active role; role revocation and credential expiry take effect immediately.
3. **Batch identity:** chain/contract/producer/nonce domain separation, sequential nonce handling, overflow boundary, duplicate prevention.
4. **Lifecycle:** every allowed and forbidden transition; terminal Rejected/Recalled states; status restoration after holds and disputes.
5. **Custody:** proposal/acceptance actor checks, expiry boundary, stale proposals, key-loss recovery limitation, status changes clearing pending proposals.
6. **Evidence:** sample/report replay prevention, digest and URI validation, evidence append-only behavior, distinction between integrity and authenticity.
7. **Complaints and disputes:** complaint spam/economic griefing, complaint association, auditor separation of duties, resolution matrix and terminal outcomes.
8. **Pause:** every state-changing function is paused; views remain callable; only governance can pause/unpause.
9. **External assumptions:** immutable registry address and contract-code check; registry reverts; physical-world and off-chain trust limitations.

The architecture document is the intended specification. Any mismatch between implementation, tests, and architecture must be logged as a question or finding rather than silently resolved by changing code.

## Finding lifecycle

Use one of these statuses for each candidate:
- **Candidate:** emitted by a tool or reviewer; not yet validated.
- **Confirmed:** reproduced with a minimal Foundry test/trace and impact/preconditions documented.
- **Not an issue:** demonstrably intended behavior or false positive, with rationale.
- **Accepted limitation:** documented trust-model or V1 scope limitation; not represented as a code vulnerability.
- **Fixed:** remediation exists on a separate branch and has a regression test.

For every confirmed finding, record:
- unique ID and title;
- severity and confidence, with rationale;
- affected contract/function and source lines at the reviewed commit;
- attacker capability and required preconditions;
- impact and realistic exploit path;
- exact reproduction command and test/trace;
- proposed mitigation and regression test;
- status and reviewer.

Do not publish exploit details for a live, material vulnerability in a public issue or PR. Coordinate private disclosure with the repository owner first.

## Preliminary manual-review candidate

### F-01 - Governance rotation can preserve an operational role on the new admin

- **Status:** Candidate; characterization test added, impact classification pending.
- **Affected area:** `IdentityRegistry` default-admin rotation and operational-role membership.
- **Observation:** The existing two-step default-admin transfer accepts a registered participant as the incoming admin. The inherited transfer path does not remove that account's operational roles, and the local `_grantRole` override applies the registration restriction only when granting non-admin roles.
- **Reproduction:** `forge test --match-test test_AdminTransfer_ExistingParticipantRetainsOperationalRole -vv`.
- **Expected result of characterization:** the candidate admin is both `isAdmin` and `isActive(..., PRODUCER_ROLE)` after accepting the delayed transfer.
- **Why it matters:** The architecture states that governance cannot be a participant and cannot exercise batch-operational powers. This path appears to permit role overlap after a governance rotation.
- **Preconditions:** The current governance intentionally or mistakenly nominates an already registered operational participant as the next admin, and that participant accepts after the delay.
- **Initial assessment:** This is a policy/invariant mismatch, not evidence of an unauthorised privilege escalation: the outgoing governance controls the nomination. Confirm whether the intended invariant is strict separation at all times. If yes, consider rejecting registered pending admins or explicitly revoking operational roles on acceptance, with tests for both transfer and cancellation paths.
- **No contract fix is included:** preserve the current behavior until the owner/specification decision and threat impact are reviewed.

## First automated baseline - 2026-11-16

- **Reviewed commit:** `61737e465c3c01f240f4c26605a39e733f07fe7e` (before the governance-role characterization test was added).
- **Run:** [GitHub Actions run 43812452406](https://github.com/aneekmath-droid/agritrace-v1/actions/runs/43812452406).
- **Toolchain:** Foundry 1.9.0, solc 0.8.28, Slither 0.11.6, Python 3.12.16.
- **Build:** passed.
- **Foundry:** 186 passed, 0 failed, 0 skipped; 1,000 fuzz runs requested. This baseline predates the new handler-based invariant suite.
- **Slither:** completed successfully and exported JSON + SARIF.
- **Gas snapshot:** generated.
- **Workflow status:** failed only in the report-summary shell step due to a malformed heredoc. The summary step has since been corrected; the next run is the validation of that correction.

### Raw Slither output and preliminary triage

Slither emitted 11 detector records: 1 High, 1 Medium, 7 Low, and 2 Informational. These are detector severities, **not confirmed vulnerability counts**.

| Detector | Raw impact | Preliminary disposition |
|---|---:|---|
| `uninitialized-state` on `_evidence` | High | Likely false positive: Solidity mappings and dynamic arrays in mapping values are zero-initialized by default. Verify with focused tests; no manual storage initializer is required for this mapping. |
| `incorrect-equality` on `ComplaintState.None` | Medium | Likely false positive: equality checks the explicit zero-value sentinel for an enum record that has not been created. |
| `timestamp` on credential expiry and custody proposal expiry | Low | Review clock assumptions and expiry boundaries. These are intentional time-based rules; assess miner/validator timestamp tolerance against the 1-day credential minimum and 7-day custody TTL. |
| `timestamp` on `getComplaint` and `batchExists` | Low | Likely detector misclassification: the flagged expressions compare an enum sentinel or zero address, not block time. |
| `pragma` differences in dependencies | Informational | Expected: project sources pin exact solc 0.8.28 while OpenZeppelin dependencies declare compatible `^0.8.20`. |
| `cyclomatic-complexity` on `resolveDispute` | Informational | Maintainability note. The branch matrix is explicitly specified and tested; complexity alone is not a vulnerability. |

No Slither detector record has been promoted to a confirmed security vulnerability. The full JSON and SARIF from the first run are retained in its GitHub Actions artifact. The governance-role overlap candidate F-01 is a separate manual specification review and is not part of this Slither count.

## What this workflow does not yet establish

- Slither is a static analyzer; a clean run is not proof of safety.
- Unit/fuzz/invariant tests are author-written and do not replace independent review.
- A handler-based stateful invariant campaign now exercises batch registration, lab outcomes, custody transfer, packaging, complaints, holds, disputes, resolution, and pause/unpause. CI runs 128 invariant sequences at depth 64; this is a bounded campaign, not formal verification.
- Foundry mutation testing now runs with `forge test --mutate`. Surviving mutants must be reviewed: some may be equivalent, unreachable under V1 assumptions, or reveal a missing assertion. A mutation score is not itself a security score.
- Gas snapshots are a baseline, not an optimization target or proof of economic viability.
- No external auditor, formal verification, live-chain deployment test, or field validation is implied.

## Report status

Initial status: **pending first automated run and manual triage**.

Do not label the project audited or secure until independent review and all material findings have been addressed and verified.
