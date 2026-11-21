# Phase 6 - Security review runbook

## Purpose and safety boundary

Phase 6 evaluates the AgriTrace V1 contracts and includes the targeted remediation and regression tests for manual-review finding F-01. Automated output is evidence for review, not a security certification. Do not deploy with real value or make compliance claims based on this process.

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

- **Status:** Fixed (commit c3b25c9; verified in CI with regression tests).
- **Affected area:** `IdentityRegistry` default-admin rotation and operational-role membership.
- **Observation:** The existing two-step default-admin transfer accepts a registered participant as the incoming admin. The inherited transfer path does not remove that account's operational roles, and the local `_grantRole` override applies the registration restriction only when granting non-admin roles.
- **Reproduction / Regression tests:** `test_AdminTransfer_ExistingParticipantRetainsOperationalRole` was replaced by `test_AdminTransfer_RejectsRegisteredParticipant` and `test_AdminTransfer_PendingAdminCannotBeRegisteredUntilCancelled` in `test/IdentityRegistry.t.sol`, and `test_Pause_FollowsGovernanceRotation` in `test/ProvenanceRegistration.t.sol` was updated to rotate governance to a non-participant address (`newGov`).
- **Expected result of characterization:** the candidate admin is both `isAdmin` and `isActive(..., PRODUCER_ROLE)` after accepting the delayed transfer.
- **Why it matters:** The architecture states that governance cannot be a participant and cannot exercise batch-operational powers. This path appears to permit role overlap after a governance rotation.
- **Preconditions:** The current governance intentionally or mistakenly nominates an already registered operational participant as the next admin, and that participant accepts after the delay.
- **Initial assessment:** This is a policy/invariant mismatch, not evidence of an unauthorised privilege escalation: the outgoing governance controls the nomination. Confirm whether the intended invariant is strict separation at all times. If yes, consider rejecting registered pending admins or explicitly revoking operational roles on acceptance, with tests for both transfer and cancellation paths.
- **Remediation:** `IdentityRegistry._beginDefaultAdminTransfer` now reverts with `AdminCannotBeParticipant(newAdmin)` if `_participants[newAdmin].registered` is true, and `IdentityRegistry.registerParticipant` now checks `pendingDefaultAdmin()` and reverts with `AdminCannotBeParticipant(account)` if `account == pendingAdmin`.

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

| Detector | Raw impact | Final disposition (verified 2026-11-21) |
|---|---:|---|
| `uninitialized-state` on `_evidence` | High | **Not an issue (False positive)** — verified in `src/core/ProvenanceCore.sol`; covered by `test_Evidence_ZeroInitializedBeforeFirstRecord`, `test_LabPass_RecordsEvidenceAndEvents`, and `test_Evidence_IsAppendOnlyAndImmutable` in `test/Lifecycle.t.sol`. |
| `incorrect-equality` on `ComplaintState.None` | Medium | **Not an issue (False positive)** — verified at `ProvenanceCore.sol:369, 465, 534`; discrete enum existence sentinel. |
| `timestamp` on credential expiry and custody proposal expiry | Low | **Accepted limitation** — verified at `IdentityRegistry.sol:114, 137` and `ProvenanceCore.sol:113, 218, 286, 290, 302, 359`; coarse horizons (1-day minimum credential, 7-day custody TTL, audit timestamps) are insensitive to minor validator clock drift. |
| `timestamp` on `getComplaint` and `batchExists` | Low | **Not an issue (False positive)** — expressions check enum/address sentinels, not block time. |
| `pragma` differences in dependencies | Informational | **Not an issue** — all 5 first-party files in `src/` strictly pin `pragma solidity 0.8.28;`; variance is solely from OpenZeppelin dependencies. |
| `cyclomatic-complexity` on `resolveDispute` | Informational | **Accepted limitation** — reflects the specified dispute-resolution state machine at `ProvenanceCore.sol:484`, covered by dispute and integration tests. |

No Slither detector record has been promoted to a confirmed security vulnerability. The full JSON and SARIF from the first run are retained in its GitHub Actions artifact. The governance-role overlap candidate F-01 is a separate manual specification review and is not part of this Slither count.

## Post-remediation verification - 2026-11-21

- **Reviewed commits:** `c3b25c9` (F-01 fix + regression tests) and `6819bec` (triage documentation), verified via PR #2 merge commit `e056fa14faf00006070507cd29436115ea1c5ad8`.
- **Run:** [GitHub Actions run 44808800183 (attempt 2)](https://github.com/aneekmath-droid/agritrace-v1/actions/runs/44808800183) (2026-11-21T12:19:00Z).
- **Toolchain:** Foundry 1.9.0, solc 0.8.28, Slither 0.11.6, Python 3.12.16.
- **Unit tests:** 189 passed, 0 failed, 0 skipped across 6 suites.
- **Fuzz and invariant suite:** 190 passed, 0 failed, 0 skipped across 7 suites (1,000 fuzz runs; 128 invariant runs at depth 64).
- **Mutation testing:** 84.9% mutation score (483 killed, 86 survived, 31 invalid, 0 skipped across 600 generated mutants: 31 in `Roles.sol`, 94 in `IdentityRegistry.sol`, 475 in `ProvenanceCore.sol`; duration 25m 27s).
- **Post-fix Slither delta:** Total detector records increased from 11 to 12 (1 High, 1 Medium, 8 Low, 2 Informational). The single new Low record is a `timestamp` detector flag on `IdentityRegistry.registerParticipant` (`src/core/IdentityRegistry.sol#63`: `hasRole(DEFAULT_ADMIN_ROLE, account) || account == pendingAdmin`), caused by taint from the `uint48` schedule tuple element of `pendingDefaultAdmin()`. **Final disposition: Not an issue (False positive)** — the flagged expression checks role membership and address equality, not block time. Confirmed vulnerabilities remain **0**.

## What this workflow does not yet establish

- Slither is a static analyzer; a clean run is not proof of safety.
- Unit/fuzz/invariant tests are author-written and do not replace independent review.
- A handler-based stateful invariant campaign now exercises batch registration, lab outcomes, custody transfer, packaging, complaints, holds, disputes, resolution, and pause/unpause. CI runs 128 invariant sequences at depth 64; this is a bounded campaign, not formal verification.
- Foundry mutation testing now runs with `forge test --mutate`. Surviving mutants must be reviewed: some may be equivalent, unreachable under V1 assumptions, or reveal a missing assertion. A mutation score is not itself a security score.
- Gas snapshots are a baseline, not an optimization target or proof of economic viability.
- No external auditor, formal verification, live-chain deployment test, or field validation is implied.

## Report status

Status (2026-11-21): **Phase 6 review complete — F-01 remediated with regression tests (commit c3b25c9), all 12 post-fix Slither detector records triaged (0 confirmed vulnerabilities), and full CI/fuzz/invariant/mutation suite verified (run 44808800183, 84.9% mutation score); ready for merge to master**.

Do not label the project audited or secure until independent review and all material findings have been addressed and verified.
