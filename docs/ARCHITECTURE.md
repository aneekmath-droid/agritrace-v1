# AgriTrace V1 - Architecture (as implemented)

Scope: only what exists in `src/`. Future work is listed separately in "Not in V1".

## 1. Components
| Component | File | On/off-chain | Trust assumption | Notes |
|---|---|---|---|---|
| IdentityRegistry | `src/core/IdentityRegistry.sol` | on-chain | Governance verifies credentials honestly | OZ `AccessControlDefaultAdminRules`; stores `credentialDigest`, expiry, suspension |
| ProvenanceCore | `src/core/ProvenanceCore.sol` | on-chain | Registry is correct; roles are honest in their domain | Batches, lifecycle, custody, evidence log, complaints, disputes, pause |
| Roles | `src/libraries/Roles.sol` | - | - | Role identifiers, `isOperational` |
| IIdentityRegistry / IProvenanceCore | `src/interfaces/` | - | - | Types, events, errors (IProvenanceCore declares no functions in V1) |
| Evidence documents (lab reports, credentials, findings) | off-chain (IPFS or similar) | off-chain | Issuers are honest; storage persists | Only digest + URI reference are on-chain |
| QR label + tamper-evident packaging | physical | off-chain | Physical controls hold | Links a physical pack to `batchId` |

ProvenanceCore makes only `view` (STATICCALL) calls to the immutable registry. It has no value transfers, no callbacks, no delegatecall and no commodity-module calls.

## 2. Governance
- One governance address (`DEFAULT_ADMIN_ROLE`), intended to be a Safe multisig. A multisig is a quorum of identifiable signers, not decentralisation.
- Admin transfer is two-step with a delay of at least 1 day; admin cannot be renounced instantly; governance cannot be a participant.
- Governance powers: register/renew/suspend/reinstate participants, grant/revoke the four operational roles, pause/unpause ProvenanceCore. Nothing else. It cannot touch batches, custody, evidence or disputes.
- Pause freezes every state-changing ProvenanceCore function. Registry administration stays available while paused.

## 3. Roles and exact permissions
| Role | Can | Cannot |
|---|---|---|
| PRODUCER | register batches; hold custody; propose/accept/cancel custody | lab results, packaging, holds, disputes |
| LAB | submit one lab result per Harvested batch | hold custody, retest on its own, package, disputes |
| PACKAGER | package a LabTested batch it holds; hold custody; propose/accept/cancel custody | register batches, lab results, disputes |
| AUDITOR | dismiss complaints; suspend/reinstate; authorize retest; reject a LabFailed batch; open/resolve disputes | register, lab results, package, hold custody, change roles, pause |
| anyone | file a complaint; read; verify a batch | change any batch status |
"Active" means: role held AND registered AND not suspended AND credential not expired, checked live on every call.

## 4. Lifecycle (status transition table)
| From | Action (who) | To |
|---|---|---|
| (new) | registerBatch (producer) | Harvested |
| Harvested | submitLabResult passed=true (lab) | LabTested |
| Harvested | submitLabResult passed=false (lab) | LabFailed |
| LabTested | packageBatch (packager, custodian) | Packaged |
| LabFailed | authorizeRetest (auditor) | Harvested |
| LabFailed | rejectFailedBatch (auditor) | Rejected (terminal) |
| Harvested / LabTested / LabFailed / Packaged | suspendBatch (auditor) | Suspended |
| Suspended | reinstateBatch (a different auditor) | exact previous status |
| Harvested / LabTested / LabFailed / Packaged / Suspended | openDispute (auditor) | UnderDispute |
| UnderDispute | resolveDispute Dismissed (a different auditor) | exact previous status |
| UnderDispute | resolveDispute RetestRequired (previous != Packaged) | Harvested |
| UnderDispute | resolveDispute Rejected (previous != Packaged) | Rejected (terminal) |
| UnderDispute | resolveDispute Recalled (previous == Packaged) | Recalled (terminal) |

- Rejected and Recalled are terminal: no function leaves them. A recalled batch can never return to circulation; replacement product must be a new batch.
- Custody can change only in Harvested, LabTested, Packaged. Entering any other status clears a pending custody proposal.
- `verifyBatch(...).verifiedForSale` is true only for Packaged.

## 5. Data model
- `Batch`: commodityId, originDigest, massMg (uint256, milligrams, 1..1e15, immutable), producer, createdAt, status, statusBeforeHold, custodian, pendingCustodian, transferProposedAt, activeComplaintId, holdOpenedBy.
- Batch id = `keccak256(abi.encode(block.chainid, address(this), producer, nonce))`; nonce strictly sequential per producer (`nextNonce`).
- `EvidenceRecord` (append-only): digest (bytes32, content integrity only), sampleId, issuer, submittedAt, kind (LabReport | AuditorFinding), uri (1..256 bytes).
- `Complaint`: batchId, complainant, filedAt, state (Open | Accepted | Dismissed | Upheld), evidenceDigest.
- All off-chain references are bounded to 256 bytes; origin, complaint and credential URIs are emitted, not stored.

## 6. Invariants enforced by code (each has tests)
1. Only an active holder of the right role can perform each restricted action; revocation, suspension and expiry apply on the next call.
2. Statuses change only through the table above.
3. Batch ids are unique per (chain, contract, producer, nonce); nonces never repeat.
4. Evidence records are never edited or deleted; a lab sample id and a lab report digest each back at most one batch.
5. Custody changes only by propose (custodian) then accept (recipient); both must be active at acceptance; proposals expire after 7 days.
6. A hold or dispute can be lifted only by a different auditor than the one who imposed it.
7. Complaints never change batch status.
8. Terminal batches accept no further operation.

## 7. What the chain does and does not guarantee
Guarantees: recorded events are tamper-evident; only authorized active accounts can change state; evidence digests cannot be silently replaced.
Does NOT guarantee: that a lab report is genuine or scientifically valid (no signature check in V1); that a sample came from the batch; that a sensor or photo is true; that a status change stops a physical sale; that governance or auditors are honest; that a credential is real.

## 8. Not in V1 (explicit exclusions)
Batch splitting/merging and mass-balance (V2); EIP-712 signed lab reports (V2); commodity extension modules or registry (V2); NFC challenge-response tags (V2); sensor/oracle data; sample chain-of-custody; recovery of stranded custody after key loss; distributor/retailer roles; upgradeability, tokens, payments, DAO governance, cross-chain.
