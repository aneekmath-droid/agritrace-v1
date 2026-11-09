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

## Approved by user before M2 (resolves D-005 and the open questions below)
- **A-1** OpenZeppelin `AccessControl` + `Pausable`, no `Ownable`.
- **A-2** States `Suspended`, `Recalled`, `LabFailed` included; transitions, recovery conditions and terminal behaviour must be explicit; a recalled batch must never silently return to circulation.
- **A-3** `AUDITOR_ROLE` included with clearly limited permissions.
- **A-4** Two-step custody transfer (current custodian proposes; recipient explicitly accepts).

## Open questions for review (superseded by A-1..A-4; kept for history)
1. Rejection / suspension / recall: spec only defines `UnderDispute -> Rejected`; see M2 questions below.
2. A lab result of "fail" has no explicit state in the spec.
3. Role renaming from baseline (Beekeeper to PRODUCER_ROLE, Inspector to LAB_ROLE).

## M2 decisions - IdentityRegistry
- **D-006 AccessControlDefaultAdminRules instead of bare AccessControl** (needs user confirmation). It is an OpenZeppelin extension in the same pinned v5.2.0 and is still `AccessControl`. Reason: bare AccessControl lets the admin hand over or renounce the admin role in one transaction. The extension enforces one admin, a delayed two-step transfer and blocks instant renouncement. This directly addresses "malicious/compromised administrator" and "role rotation". Cost: ~1 extra inherited contract. Alternative: plain AccessControl (smaller, weaker).
- **D-007 Minimum admin delay 1 day** enforced in the constructor (`InvalidAdminDelay`). Governance can later change the delay via OZ's own two-step mechanism; that is a known residual risk.
- **D-008 Wallet identity vs credential.** A participant record stores only `credentialDigest` (bytes32), `validUntil`, `suspended`, `registered`. The credential URI is bounded (1..256 bytes) and emitted, not stored. The contract cannot verify the credential is genuine: governance does that off-chain.
- **D-009 Roles are granted only to registered participants** and only the four operational roles exist (`UnsupportedRole` otherwise). Governance cannot be a participant (`AdminCannotBeParticipant`) to keep duties separate.
- **D-010 "Active" = role held AND registered AND not suspended AND not expired.** Expiry uses `block.timestamp` (see audit item on timestamps: acceptable for day-scale credential expiry). Suspension/expiry take effect immediately for every later call because ProvenanceCore will check the registry on each action. Revocation uses OZ `revokeRole` (governance only); participants may `renounceRole` their own role.
- **D-011 Compiler lint.** `forge build` reports `block-timestamp` lint notes for expiry comparisons. Accepted, not a vulnerability here.

## M3 decisions - ProvenanceCore and batch registration
- **D-012 Batch ID** = `keccak256(abi.encode(block.chainid, address(this), producer, nonce))` (abi.encode, as requested; fixed-width types so ambiguity from packing cannot arise). Binds to chain and contract: tests show the ID differs across chain IDs and across core deployments.
- **D-013 Nonce is caller-supplied but must equal the producer's next nonce (strictly sequential).** Gives explicit nonce management, predictable IDs (QR labels can be printed first) and replay failure (`InvalidNonce`). Trade-off: two in-flight transactions from one producer must be ordered; a failed registration does not consume the nonce (tested).
- **D-014 Duplicate check is defensive.** With sequential nonces a duplicate is unreachable absent a keccak256 collision; `DuplicateBatch` remains as a cheap guard.
- **D-015 Producer is `msg.sender`.** There is no producer parameter, so a producer address cannot be spoofed or invalid.
- **D-016 Mass**: `uint256` milligrams, `1..MAX_MASS_MG` where `MAX_MASS_MG = 1e15` (1,000,000 kg). The upper bound is a sanity limit, not a commodity rule. Mass is immutable after registration in V1.
- **D-017 Commodity**: opaque non-zero `bytes32`. The core applies no commodity rules and keeps no commodity registry (no extension calls in V1).
- **D-018 Origin record**: `originDigest` (bytes32, stored) + `originURI` (1..256 bytes, emitted only). Replaces the baseline's unbounded `origin` string.
- **D-019 Pause authority** = current governance (registry default admin), checked live through `registry.isAdmin`, so pause rights follow governance rotation (tested). Pause and unpause are both governance-only. Registry administration (suspend, revoke) stays available while the core is paused so a compromised key can still be cut off.
- **D-020 Core calls only `view` functions of the immutable registry.** The constructor rejects a zero address or a non-contract address.
- **D-021 No no-op StatusChanged on creation**; `BatchRegistered` marks creation.
- **Testing note:** two initial test failures were test-authoring errors (an external call between `vm.prank` and the call under test consumed the prank). Fixed in the tests only; no contract change.
