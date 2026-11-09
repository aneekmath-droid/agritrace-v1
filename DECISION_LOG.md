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

## M4 decisions - lifecycle and custody
- **D-022 Lab result is a single step** `Harvested -> LabTested | LabFailed` (`submitLabResult`). The verdict is the lab's assertion; the contract does not interpret quality criteria (commodity rules stay off-core). Any active `LAB_ROLE` account may submit; there is no assigned-lab binding in V1 (the earlier manuscript's `assignedLab` gap is therefore a documented limitation, not silently claimed).
- **D-023 Anti lab-shopping:** a batch accepts exactly one laboratory result while Harvested. A failed batch cannot be re-tested by labs; retest will be an auditor action (M5).
- **D-024 Sample and report uniqueness:** `sampleId` (non-zero) and report digest may each back only one batch (`SampleAlreadyUsed`, `EvidenceAlreadyUsed`). Limitation: this blocks replay across batches; it does NOT prove a sample came from the batch (physical chain of custody is V2).
- **D-025 Evidence log is append-only** (`_evidence[batchId]`), never edited or deleted; corrections are new records. No on-chain loop reads it, so unbounded growth cannot cause a gas DoS; its growth is paid for by authorised issuers. Evidence storage helper was introduced in M4 (needed by lab results); auditor evidence and remaining views arrive in M5.
- **D-026 Packaging** requires: active `PACKAGER_ROLE`, caller is the current custodian, status `LabTested`, non-zero `sealDigest` (emitted; it links the tamper-evident seal data). Pending custody proposals are cleared on packaging.
- **D-027 Custody holders** are active `PRODUCER_ROLE` or `PACKAGER_ROLE` accounts only. Labs and auditors can never hold custody. V1 has no distributor/retailer role (limitation; V2 candidate).
- **D-028 Two-step transfer.** Proposal by custodian, explicit acceptance by recipient. Both must be active at acceptance. Proposals expire after 7 days (`CUSTODY_PROPOSAL_TTL`); an expired proposal is replaced by a new one. Either party can cancel; cancelling has no activity check so suspended parties can still clear it.
- **D-029 Custody can change only in Harvested, LabTested, Packaged.** `_transition` is the single choke point: entering any other status auto-clears a pending proposal (`CustodyTransferCancelled`), so a stale proposal can never complete across a hold or terminal state.
- **D-030 No admin override of custody.** Governance cannot move custody. Consequence: a lost or compromised custodian key strands the batch until the key is reinstated/replaced via V2 recovery. Documented residual risk.
- **Testing note:** one fuzz failure was a test artifact (Foundry seeds fuzz inputs with compile-time constants such as `keccak256("othersample")`); fixed in the test only.

## M5 decisions - evidence, complaints, disputes (explicit state model)
Statuses: Harvested, LabTested, LabFailed, Packaged, Suspended, UnderDispute, Rejected (terminal), Recalled (terminal).
Full transition table is in docs/ARCHITECTURE.md.
- **D-031 Complaint vs dispute vs violation are three separate things.** A complaint (`fileComplaint`) is a record only, open to any address, and can never change batch status (tested, including spam). A dispute (`openDispute`) exists only when an AUDITOR accepts a complaint or acts on their own motion. A confirmed violation is a dispute resolved as Rejected or Recalled.
- **D-032 AUDITOR_ROLE permissions (exhaustive):** dismiss complaints, suspend/reinstate, authorize retest, reject a LabFailed batch, open and resolve disputes. An auditor cannot register batches, submit lab results, package, hold custody, or change roles/pause. Governance has no batch powers (tested).
- **D-033 Separation of duties (four-eyes).** The auditor who imposes a hold (suspend or open dispute) can neither reinstate nor resolve it (`SeparationOfDuties`). Consequence: a working deployment needs at least TWO active auditors; with one auditor, holds cannot be lifted until governance registers another. This is deliberate. A single auditor cannot unilaterally freeze and clear a batch.
- **D-034 Hold restores exact prior status.** `statusBeforeHold` is kept; opening a dispute from Suspended does not overwrite it. Dismissed -> exact previous status.
- **D-035 Resolution rules.** RetestRequired and Rejected are only valid if the batch was not Packaged; Recalled only if it was Packaged (`InvalidResolution`). A rejected resolution leaves the dispute open.
- **D-036 Recalled and Rejected are terminal.** No function leaves them: every lab, packaging, custody, hold, dispute, retest and complaint operation reverts (tested before and after 5 years of simulated time and credential renewals). A recalled batch can never silently return to circulation. Any new product must be a new batch. `verifyBatch().verifiedForSale` is false for every status except Packaged.
- **D-037 Retest is auditor-authorised only** (`authorizeRetest`: LabFailed -> Harvested). The failed report stays in the append-only evidence log; the new result needs a new sample id and digest.
- **D-038 Auditor findings are evidence records** (`EvidenceKind.AuditorFinding`, digest + URI) appended for every hold, reinstatement, retest, rejection, dispute open and resolution. Complaint dismissals are event-only (no evidence record) so complaint spam cannot grow a batch's evidence log.
- **D-039 Complaints need no registration** (consumers are not on the registry). Residual: spam is possible at the filer's gas cost; auditors must triage off-chain. Not iterated on-chain, so no gas DoS.
- **D-040 On-chain status does not stop physical sales.** A hold/recall is a public, tamper-evident signal. Enforcement is procedural (regulator, retailer, consumer verification via QR).
- **D-041 Complaint filing is blocked on terminal batches** and allowed on held batches.
- **Testing note:** one failing test was a wrong expectation (a reused complaint fails `ComplaintNotOpen` before the batch-mismatch check); contract unchanged.

## M6 decisions - integration and validation
- **D-042 Deployment** is a script with the logic in a public `deploy(governance, delay)` function (testable without broadcasting) and post-deployment sanity checks. Order: IdentityRegistry then ProvenanceCore. The script was exercised on a local anvil chain (both transactions succeeded; governance, delay and registry link read back correctly). It has not been run on any public network. Local-run incidents: a wrong test private key typed by hand (no funds, nothing deployed) and a stale broadcast lock; both were environment mistakes, fixed by reading the key from anvil's own log and `--start-fresh`.
- **D-043 IProvenanceCore declares no function signatures** in V1 (only types, events, errors); the contract is the API. A function interface can be added when a second consumer exists (V2 extension work). Not justified earlier.
- **D-044 Fuzz/invariant scope.** V1 includes stateless fuzz tests (256 runs each) and a resolution matrix. Stateful invariant testing, static analysis (Slither) and gas benchmarking are Phase 6 work and were NOT done.
- **D-045 Documented limitations carried forward** (see docs/ARCHITECTURE.md): D-030 stranded custody, D-033 two-auditor requirement, D-039 complaint spam, no signature checks, `block.timestamp` credential expiry.
- Contract sizes from `forge build --sizes` (optimizer 200 runs): IdentityRegistry runtime 5,806 B; ProvenanceCore runtime 14,106 B (EIP-170 limit 24,576 B).
