# AgriTrace V1 - Decision and Security Log

## Baseline preservation
| File | SHA-256 | Status |
|---|---|---|
| `Honey_Tracker.sol` (supplied by user) | `620dbabe869e264bdb972a19b4da966fb4a1d32ff213e5f964b9fb2f9b6304ee` | Copied unchanged to `baseline/Honey_Tracker.sol`, mode 444. The user's original was never modified. |
| `Honey_For_Simple_Hackathon.txt` | not recorded | Not supplied in this session; earlier transcript says it matched `Honey_Tracker.sol`, which is unverified here. Provide it to hash it. |

AgriTrace is a new, independent codebase. Nothing is derived from the baseline source except the lessons recorded in the Phase 1 audit.

## M1 decisions
- **D-001 Corrected dependency pin.** The Phase 4 spec said OpenZeppelin v5.2.0 = commit `c750c18`. Upstream shows v5.2.0 = `acd4ff74de833399287ed6b31b4debf6b2b35527`. The tag is authoritative; the spec's commit was wrong. Pinned to `acd4ff7`.
- **D-002 Keep approved versions, do not chase "latest".** Newer solc and OpenZeppelin releases exist. V1 stays on the approved 0.8.28 / v5.2.0. An upgrade needs a logged decision and a full re-run of the tests.
- **D-003 Pinned by submodule commit** rather than foundry.toml hashes (foundry.toml cannot pin commits). `remappings.txt` and `foundry.toml` both map to `lib/`.
- **D-004 Compiler source.** solc taken from the official GitHub release because the sandbox could not reach binaries.soliditylang.org; placed in the Foundry version-manager path so `solc = "0.8.28"` works unchanged for other developers.
- **D-005 Admin model (proposed, needs approval).** The Phase 4 spec listed both `AccessControl` and `Ownable`. M1 only imports `AccessControl` and `Pausable`; `Ownable` is not used. Final admin model is confirmed at M2.

## Open questions for review (carried to later milestones)
1. Rejection / suspension / recall: spec only defines `UnderDispute -> Rejected`; see M2 questions below.
2. A lab result of "fail" has no explicit state in the spec.
3. Role renaming from baseline (Beekeeper to PRODUCER_ROLE, Inspector to LAB_ROLE).
