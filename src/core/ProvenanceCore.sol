// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IProvenanceCore} from "../interfaces/IProvenanceCore.sol";
import {IIdentityRegistry} from "../interfaces/IIdentityRegistry.sol";
import {Roles} from "../libraries/Roles.sol";

/// @title ProvenanceCore
/// @author AgriTrace V1
/// @notice Commodity-agnostic ledger of agricultural batches: identity, lifecycle, custody,
///         evidence references, complaints and disputes.
/// @dev TRUST MODEL. The contract guarantees that recorded events are tamper-evident and that only
///      accounts the IdentityRegistry reports as active in the right role can perform each action.
///      It CANNOT verify physical-world truth: that a sample came from a batch, that a laboratory
///      report is genuine or scientifically valid, or that a status change stops a physical sale.
///      EXTERNAL CALLS. The only external calls are `view` calls to the immutable IdentityRegistry
///      (STATICCALL). There are no value transfers, no callbacks, no delegatecalls and no calls to
///      commodity modules; reentrancy guards are therefore not used.
///      UNITS. Mass is a uint256 number of milligrams.
contract ProvenanceCore is IProvenanceCore, Pausable {
    // ---------------------------------------------------------------- constants
    /// @notice Upper bound on batch mass: 1e15 mg = 1,000,000 kg.
    uint256 public constant MAX_MASS_MG = 1e15;
    /// @notice Maximum length in bytes of any off-chain reference.
    uint256 public constant MAX_URI_BYTES = 256;
    /// @notice Seconds a custody proposal stays acceptable.
    uint64 public constant CUSTODY_PROPOSAL_TTL = 7 days;

    // ------------------------------------------------------------------ storage
    /// @notice Identity and role source (immutable; set once at deployment).
    IIdentityRegistry public immutable registry;

    mapping(bytes32 batchId => Batch) private _batches;
    mapping(address producer => uint64) private _nonces;
    /// @dev Append-only evidence log per batch. Records are never edited or deleted; a correction
    ///      is a NEW record. No on-chain code iterates over this array, so growth cannot cause DoS.
    mapping(bytes32 batchId => EvidenceRecord[]) private _evidence;
    /// @dev A laboratory sample id may back exactly one batch.
    mapping(bytes32 sampleId => bytes32 batchId) private _sampleBatch;
    /// @dev A laboratory report digest may back exactly one batch (blocks replay across batches).
    mapping(bytes32 digest => bytes32 batchId) private _labDigestBatch;
    uint64 private _complaintCount;
    mapping(uint64 complaintId => Complaint) private _complaints;

    // -------------------------------------------------------------- constructor
    /// @param registry_ Deployed IdentityRegistry (must be a contract).
    constructor(IIdentityRegistry registry_) {
        if (address(registry_) == address(0) || address(registry_).code.length == 0) {
            revert InvalidRegistry(address(registry_));
        }
        registry = registry_;
    }

    // ---------------------------------------------------------------- modifiers
    modifier onlyActiveRole(bytes32 role) {
        if (!registry.isActive(msg.sender, role)) revert NotActiveRole(msg.sender, role);
        _;
    }

    modifier onlyGovernance() {
        if (!registry.isAdmin(msg.sender)) revert NotGovernance(msg.sender);
        _;
    }

    // ------------------------------------------------------- emergency controls
    /// @notice Freezes every state-changing operation. Governance only.
    function pause() external onlyGovernance {
        _pause();
    }

    /// @notice Resumes operations. Governance only.
    function unpause() external onlyGovernance {
        _unpause();
    }

    // ----------------------------------------------------- batch registration
    /// @notice Registers a new batch. The caller becomes producer and first custodian.
    /// @dev batchId = keccak256(abi.encode(block.chainid, address(this), producer, nonce)).
    ///      `nonce` must equal the producer's next nonce (strictly sequential), which makes the
    ///      identifier predictable before the transaction (e.g. for printing a QR label), binds it
    ///      to this chain and contract, and makes a replayed transaction fail.
    /// @param commodityId Non-zero opaque commodity identifier (no commodity rules are applied).
    /// @param massMg Mass in milligrams, 1..MAX_MASS_MG.
    /// @param nonce Must equal nextNonce(msg.sender).
    /// @param originDigest keccak256 of the off-chain origin / harvest record (non-zero).
    /// @param originURI Off-chain reference to that record, 1..256 bytes; emitted, not stored.
    /// @return batchId The new batch identifier.
    function registerBatch(
        bytes32 commodityId,
        uint256 massMg,
        uint64 nonce,
        bytes32 originDigest,
        string calldata originURI
    ) external whenNotPaused onlyActiveRole(Roles.PRODUCER_ROLE) returns (bytes32 batchId) {
        if (commodityId == bytes32(0)) revert InvalidCommodity();
        if (massMg == 0 || massMg > MAX_MASS_MG) revert InvalidMass(massMg);
        _requireDigest(originDigest);
        _requireURI(originURI);

        uint64 expected = _nonces[msg.sender];
        if (nonce != expected) revert InvalidNonce(expected, nonce);
        _nonces[msg.sender] = expected + 1;

        batchId = computeBatchId(msg.sender, nonce);
        Batch storage b = _batches[batchId];
        if (b.producer != address(0)) revert DuplicateBatch(batchId); // defensive: unreachable absent a hash collision

        b.commodityId = commodityId;
        b.originDigest = originDigest;
        b.massMg = massMg;
        b.producer = msg.sender;
        b.createdAt = uint64(block.timestamp);
        b.status = Status.Harvested;
        b.custodian = msg.sender;

        emit BatchRegistered(batchId, msg.sender, commodityId, massMg, nonce, originDigest, originURI);
    }

    // ------------------------------------------------------------------- views
    /// @notice Deterministic identifier for (producer, nonce) on this chain and contract.
    function computeBatchId(address producer, uint64 nonce) public view returns (bytes32) {
        return keccak256(abi.encode(block.chainid, address(this), producer, nonce));
    }

    /// @notice The nonce the producer must use for its next batch.
    function nextNonce(address producer) external view returns (uint64) {
        return _nonces[producer];
    }

    /// @notice True if the batch exists.
    function batchExists(bytes32 batchId) public view returns (bool) {
        return _batches[batchId].producer != address(0);
    }

    /// @notice Full batch record. Reverts if the batch does not exist.
    function getBatch(bytes32 batchId) external view returns (Batch memory) {
        return _existing(batchId);
    }

    /// @notice Consumer-facing check. `verifiedForSale` is true only for Packaged batches.
    /// @dev A true value means "the on-chain record is in good standing", NOT that the physical
    ///      product in a hand is the recorded batch; that depends on QR + tamper-evident packaging.
    function verifyBatch(bytes32 batchId)
        external
        view
        returns (bool exists, Status status, address custodian, bool verifiedForSale)
    {
        Batch storage b = _batches[batchId];
        exists = b.producer != address(0);
        status = b.status;
        custodian = b.custodian;
        verifiedForSale = exists && b.status == Status.Packaged;
    }

    // ---------------------------------------------------------------- internals
    function _existing(bytes32 batchId) internal view returns (Batch storage b) {
        b = _batches[batchId];
        if (b.producer == address(0)) revert BatchNotFound(batchId);
    }

    function _requireDigest(bytes32 digest) internal pure {
        if (digest == bytes32(0)) revert InvalidDigest();
    }

    function _requireURI(string calldata uri) internal pure {
        uint256 len = bytes(uri).length;
        if (len == 0 || len > MAX_URI_BYTES) revert InvalidURILength(len);
    }

    /// @dev Single choke point for status changes: emits StatusChanged and clears any pending
    ///      custody proposal when the new status does not allow custody transfer.
    function _transition(Batch storage b, bytes32 batchId, Status to) internal {
        Status from = b.status;
        b.status = to;
        if (b.pendingCustodian != address(0) && !_isTransferable(to)) _clearPendingTransfer(b, batchId);
        emit StatusChanged(batchId, from, to, msg.sender);
    }

    function _isTransferable(Status s) internal pure returns (bool) {
        return s == Status.Harvested || s == Status.LabTested || s == Status.Packaged;
    }

    function _isTerminal(Status s) internal pure returns (bool) {
        return s == Status.Rejected || s == Status.Recalled;
    }

    /// @dev Statuses from which an auditor may impose a hold or open a dispute.
    function _isHoldable(Status s) internal pure returns (bool) {
        return s == Status.Harvested || s == Status.LabTested || s == Status.LabFailed || s == Status.Packaged;
    }

    function _isActiveHolder(address account) internal view returns (bool) {
        return registry.isActive(account, Roles.PRODUCER_ROLE) || registry.isActive(account, Roles.PACKAGER_ROLE);
    }

    function _clearPendingTransfer(Batch storage b, bytes32 batchId) internal {
        address to = b.pendingCustodian;
        b.pendingCustodian = address(0);
        b.transferProposedAt = 0;
        emit CustodyTransferCancelled(batchId, b.custodian, to, msg.sender);
    }

    function _appendEvidence(
        bytes32 batchId,
        EvidenceKind kind,
        bytes32 digest,
        bytes32 sampleId,
        string calldata uri
    ) internal returns (uint256 index) {
        EvidenceRecord[] storage log = _evidence[batchId];
        index = log.length;
        log.push(
            EvidenceRecord({
                digest: digest,
                sampleId: sampleId,
                issuer: msg.sender,
                submittedAt: uint64(block.timestamp),
                kind: kind,
                uri: uri
            })
        );
        emit EvidenceRecorded(batchId, index, kind, msg.sender, digest, sampleId, uri);
    }

    // ============================================================ lifecycle
    /// @notice A laboratory records the result for a Harvested batch. Harvested -> LabTested | LabFailed.
    /// @dev The contract records WHO submitted WHICH digest for WHICH sample id. It cannot verify that the
    ///      sample came from this batch, that the document is genuine, or that the science is valid.
    ///      Content integrity (digest) is NOT authenticity (issuer signature, V2) and NOT validity.
    /// @param sampleId Non-zero laboratory sample identifier; usable for one batch only.
    /// @param passed Laboratory verdict. Interpretation of quality criteria is off-chain.
    /// @param reportDigest keccak256 of the raw report document; usable for one batch only.
    /// @param reportURI Off-chain reference to the report, 1..256 bytes.
    function submitLabResult(
        bytes32 batchId,
        bytes32 sampleId,
        bool passed,
        bytes32 reportDigest,
        string calldata reportURI
    ) external whenNotPaused onlyActiveRole(Roles.LAB_ROLE) {
        Batch storage b = _existing(batchId);
        if (b.status != Status.Harvested) revert InvalidStatus(batchId, b.status);
        if (sampleId == bytes32(0)) revert InvalidSample();
        _requireDigest(reportDigest);
        _requireURI(reportURI);
        if (_sampleBatch[sampleId] != bytes32(0)) revert SampleAlreadyUsed(sampleId);
        if (_labDigestBatch[reportDigest] != bytes32(0)) revert EvidenceAlreadyUsed(reportDigest);

        _sampleBatch[sampleId] = batchId;
        _labDigestBatch[reportDigest] = batchId;
        _appendEvidence(batchId, EvidenceKind.LabReport, reportDigest, sampleId, reportURI);
        emit LabResultSubmitted(batchId, msg.sender, sampleId, passed);
        _transition(b, batchId, passed ? Status.LabTested : Status.LabFailed);
    }

    /// @notice The current custodian, holding the packager role, seals a LabTested batch. LabTested -> Packaged.
    /// @param sealDigest keccak256 of the tamper-evident seal / label data (e.g. seal serial numbers); emitted.
    function packageBatch(bytes32 batchId, bytes32 sealDigest)
        external
        whenNotPaused
        onlyActiveRole(Roles.PACKAGER_ROLE)
    {
        Batch storage b = _existing(batchId);
        if (b.status != Status.LabTested) revert InvalidStatus(batchId, b.status);
        if (b.custodian != msg.sender) revert NotCustodian(batchId, msg.sender);
        _requireDigest(sealDigest);

        if (b.pendingCustodian != address(0)) _clearPendingTransfer(b, batchId);
        emit BatchPackaged(batchId, msg.sender, sealDigest);
        _transition(b, batchId, Status.Packaged);
    }

    // ============================================================== custody
    /// @notice Step 1: the current custodian proposes a transfer to an active producer/packager.
    /// @dev Custody can change only in Harvested, LabTested and Packaged. An unexpired pending proposal
    ///      must be cancelled first; an expired one is replaced.
    function proposeCustodyTransfer(bytes32 batchId, address to) external whenNotPaused {
        Batch storage b = _existing(batchId);
        if (!_isTransferable(b.status)) revert InvalidStatus(batchId, b.status);
        if (b.custodian != msg.sender) revert NotCustodian(batchId, msg.sender);
        if (!_isActiveHolder(msg.sender)) revert NotActiveHolder(msg.sender);
        if (to == address(0) || to == msg.sender || !_isActiveHolder(to)) revert InvalidRecipient(to);

        if (b.pendingCustodian != address(0)) {
            if (block.timestamp <= uint256(b.transferProposedAt) + CUSTODY_PROPOSAL_TTL) revert TransferPending(batchId);
            _clearPendingTransfer(b, batchId); // stale proposal: replace
        }
        b.pendingCustodian = to;
        b.transferProposedAt = uint64(block.timestamp);
        emit CustodyTransferProposed(batchId, msg.sender, to);
    }

    /// @notice Step 2: the proposed recipient explicitly accepts and becomes custodian.
    /// @dev Both parties must still be active participants at acceptance time.
    function acceptCustodyTransfer(bytes32 batchId) external whenNotPaused {
        Batch storage b = _existing(batchId);
        address to = b.pendingCustodian;
        if (to == address(0)) revert NoPendingTransfer(batchId);
        if (msg.sender != to) revert NotPendingRecipient(batchId, msg.sender);
        if (!_isTransferable(b.status)) revert InvalidStatus(batchId, b.status);
        if (block.timestamp > uint256(b.transferProposedAt) + CUSTODY_PROPOSAL_TTL) revert ProposalExpired(batchId);
        if (!_isActiveHolder(to)) revert InvalidRecipient(to);
        address from = b.custodian;
        if (!_isActiveHolder(from)) revert NotActiveHolder(from);

        b.custodian = to;
        b.pendingCustodian = address(0);
        b.transferProposedAt = 0;
        emit CustodyTransferAccepted(batchId, from, to);
    }

    /// @notice Cancels a pending proposal. Either the custodian (withdraw) or the proposed recipient (decline).
    /// @dev No active-participant check, so a suspended custodian or recipient can still clear the proposal.
    function cancelCustodyTransfer(bytes32 batchId) external whenNotPaused {
        Batch storage b = _existing(batchId);
        if (b.pendingCustodian == address(0)) revert NoPendingTransfer(batchId);
        if (msg.sender != b.custodian && msg.sender != b.pendingCustodian) revert NotCustodian(batchId, msg.sender);
        _clearPendingTransfer(b, batchId);
    }

    // ===================================================== evidence (read side)
    /// @notice Number of evidence records for a batch.
    function evidenceCount(bytes32 batchId) external view returns (uint256) {
        return _evidence[batchId].length;
    }

    /// @notice Evidence record `index` of a batch. Reverts (array bounds) if out of range.
    function getEvidence(bytes32 batchId, uint256 index) external view returns (EvidenceRecord memory) {
        return _evidence[batchId][index];
    }

    /// @notice Batch a laboratory sample id is bound to (zero if unused).
    function sampleBatch(bytes32 sampleId) external view returns (bytes32) {
        return _sampleBatch[sampleId];
    }

    // ========================================== complaints (record-only)
    /// @notice Anyone may file a complaint about a non-terminal batch. A complaint is a RECORD only:
    ///         it never changes the batch status. Only an auditor can accept it into a dispute.
    /// @dev Open to any address by design (consumers are not registered). Spam costs the filer gas and
    ///      is bounded in effect: complaints are not iterated on-chain and cannot affect any batch.
    /// @param evidenceDigest keccak256 of the complaint evidence document (non-zero).
    /// @param evidenceURI Off-chain reference, 1..256 bytes; emitted, not stored.
    function fileComplaint(bytes32 batchId, bytes32 evidenceDigest, string calldata evidenceURI)
        external
        whenNotPaused
        returns (uint64 complaintId)
    {
        Batch storage b = _existing(batchId);
        if (_isTerminal(b.status)) revert InvalidStatus(batchId, b.status);
        _requireDigest(evidenceDigest);
        _requireURI(evidenceURI);

        complaintId = ++_complaintCount;
        _complaints[complaintId] = Complaint({
            batchId: batchId,
            complainant: msg.sender,
            filedAt: uint64(block.timestamp),
            state: ComplaintState.Open,
            evidenceDigest: evidenceDigest
        });
        emit ComplaintFiled(complaintId, batchId, msg.sender, evidenceDigest, evidenceURI);
    }

    /// @notice An auditor closes an Open complaint without opening a dispute. No effect on the batch.
    function dismissComplaint(uint64 complaintId, bytes32 reasonDigest) external whenNotPaused onlyActiveRole(Roles.AUDITOR_ROLE) {
        Complaint storage c = _complaints[complaintId];
        if (c.state == ComplaintState.None) revert ComplaintNotFound(complaintId);
        if (c.state != ComplaintState.Open) revert ComplaintNotOpen(complaintId);
        _requireDigest(reasonDigest);
        c.state = ComplaintState.Dismissed;
        emit ComplaintDismissed(complaintId, msg.sender, reasonDigest);
    }

    // ============================================== auditor: holds and retest
    /// @notice Precautionary hold with no dispute. Harvested|LabTested|LabFailed|Packaged -> Suspended.
    /// @dev While Suspended: no lab result, packaging or custody change. Lifted only by a DIFFERENT auditor.
    ///      A hold changes the on-chain record only; it cannot physically stop a sale.
    function suspendBatch(bytes32 batchId, bytes32 findingDigest, string calldata findingURI)
        external
        whenNotPaused
        onlyActiveRole(Roles.AUDITOR_ROLE)
    {
        Batch storage b = _existing(batchId);
        if (!_isHoldable(b.status)) revert InvalidStatus(batchId, b.status);
        _requireDigest(findingDigest);
        _requireURI(findingURI);

        b.statusBeforeHold = b.status;
        b.holdOpenedBy = msg.sender;
        _appendEvidence(batchId, EvidenceKind.AuditorFinding, findingDigest, bytes32(0), findingURI);
        emit BatchSuspended(batchId, msg.sender);
        _transition(b, batchId, Status.Suspended);
    }

    /// @notice Lifts a suspension, restoring the EXACT previous status. Suspended -> previous.
    /// @dev Separation of duties: the auditor who imposed the hold cannot lift it.
    function reinstateBatch(bytes32 batchId, bytes32 findingDigest, string calldata findingURI)
        external
        whenNotPaused
        onlyActiveRole(Roles.AUDITOR_ROLE)
    {
        Batch storage b = _existing(batchId);
        if (b.status != Status.Suspended) revert InvalidStatus(batchId, b.status);
        if (msg.sender == b.holdOpenedBy) revert SeparationOfDuties(msg.sender);
        _requireDigest(findingDigest);
        _requireURI(findingURI);

        Status restored = b.statusBeforeHold;
        b.holdOpenedBy = address(0);
        b.statusBeforeHold = Status.Harvested;
        _appendEvidence(batchId, EvidenceKind.AuditorFinding, findingDigest, bytes32(0), findingURI);
        emit BatchReinstated(batchId, msg.sender, restored);
        _transition(b, batchId, restored);
    }

    /// @notice Auditor permits a new laboratory test after a failure. LabFailed -> Harvested.
    /// @dev Labs cannot re-test on their own (anti lab-shopping). The new result needs a new sample id and
    ///      report digest; the failed result stays in the evidence log.
    function authorizeRetest(bytes32 batchId, bytes32 findingDigest, string calldata findingURI)
        external
        whenNotPaused
        onlyActiveRole(Roles.AUDITOR_ROLE)
    {
        Batch storage b = _existing(batchId);
        if (b.status != Status.LabFailed) revert InvalidStatus(batchId, b.status);
        _requireDigest(findingDigest);
        _requireURI(findingURI);
        _appendEvidence(batchId, EvidenceKind.AuditorFinding, findingDigest, bytes32(0), findingURI);
        emit RetestAuthorized(batchId, msg.sender);
        _transition(b, batchId, Status.Harvested);
    }

    /// @notice Auditor rejects a laboratory-failed batch. LabFailed -> Rejected (TERMINAL).
    function rejectFailedBatch(bytes32 batchId, bytes32 findingDigest, string calldata findingURI)
        external
        whenNotPaused
        onlyActiveRole(Roles.AUDITOR_ROLE)
    {
        Batch storage b = _existing(batchId);
        if (b.status != Status.LabFailed) revert InvalidStatus(batchId, b.status);
        _requireDigest(findingDigest);
        _requireURI(findingURI);
        _appendEvidence(batchId, EvidenceKind.AuditorFinding, findingDigest, bytes32(0), findingURI);
        emit BatchRejected(batchId, msg.sender);
        _transition(b, batchId, Status.Rejected);
    }

    // ================================================ auditor: disputes
    /// @notice Formally accepts a dispute. Harvested|LabTested|LabFailed|Packaged|Suspended -> UnderDispute.
    /// @param complaintId An Open complaint about this batch, or 0 for an auditor-initiated dispute.
    function openDispute(bytes32 batchId, uint64 complaintId, bytes32 findingDigest, string calldata findingURI)
        external
        whenNotPaused
        onlyActiveRole(Roles.AUDITOR_ROLE)
    {
        Batch storage b = _existing(batchId);
        if (!_isHoldable(b.status) && b.status != Status.Suspended) revert InvalidStatus(batchId, b.status);
        _requireDigest(findingDigest);
        _requireURI(findingURI);

        if (complaintId != 0) {
            Complaint storage c = _complaints[complaintId];
            if (c.state == ComplaintState.None) revert ComplaintNotFound(complaintId);
            if (c.state != ComplaintState.Open) revert ComplaintNotOpen(complaintId);
            if (c.batchId != batchId) revert ComplaintBatchMismatch(complaintId, batchId);
            c.state = ComplaintState.Accepted;
        }
        if (b.status != Status.Suspended) b.statusBeforeHold = b.status; // keep the pre-suspension status
        b.activeComplaintId = complaintId;
        b.holdOpenedBy = msg.sender;
        _appendEvidence(batchId, EvidenceKind.AuditorFinding, findingDigest, bytes32(0), findingURI);
        emit DisputeOpened(batchId, complaintId, msg.sender);
        _transition(b, batchId, Status.UnderDispute);
    }

    /// @notice Resolves an open dispute. The resolving auditor must differ from the one who opened it.
    /// @dev Outcomes (statusBeforeHold = status before the hold):
    ///      Dismissed      -> statusBeforeHold (exact restore)
    ///      RetestRequired -> Harvested       (only if not Packaged)
    ///      Rejected       -> Rejected        (only if not Packaged; TERMINAL)
    ///      Recalled       -> Recalled        (only if Packaged;     TERMINAL, never reversible)
    function resolveDispute(bytes32 batchId, Resolution resolution, bytes32 findingDigest, string calldata findingURI)
        external
        whenNotPaused
        onlyActiveRole(Roles.AUDITOR_ROLE)
    {
        Batch storage b = _existing(batchId);
        if (b.status != Status.UnderDispute) revert InvalidStatus(batchId, b.status);
        if (msg.sender == b.holdOpenedBy) revert SeparationOfDuties(msg.sender);
        _requireDigest(findingDigest);
        _requireURI(findingURI);

        Status prev = b.statusBeforeHold;
        Status to;
        if (resolution == Resolution.Dismissed) {
            to = prev;
        } else if (resolution == Resolution.RetestRequired) {
            if (prev == Status.Packaged) revert InvalidResolution(resolution, prev);
            to = Status.Harvested;
        } else if (resolution == Resolution.Rejected) {
            if (prev == Status.Packaged) revert InvalidResolution(resolution, prev);
            to = Status.Rejected;
        } else {
            if (prev != Status.Packaged) revert InvalidResolution(resolution, prev);
            to = Status.Recalled;
        }

        uint64 cid = b.activeComplaintId;
        if (cid != 0) {
            _complaints[cid].state = resolution == Resolution.Dismissed ? ComplaintState.Dismissed : ComplaintState.Upheld;
        }
        b.activeComplaintId = 0;
        b.holdOpenedBy = address(0);
        b.statusBeforeHold = Status.Harvested;

        _appendEvidence(batchId, EvidenceKind.AuditorFinding, findingDigest, bytes32(0), findingURI);
        emit DisputeResolved(batchId, resolution, msg.sender);
        if (to == Status.Rejected) emit BatchRejected(batchId, msg.sender);
        if (to == Status.Recalled) emit BatchRecalled(batchId, msg.sender);
        _transition(b, batchId, to);
    }

    // ===================================================== complaint views
    /// @notice Total number of complaints ever filed (ids are 1..count).
    function complaintCount() external view returns (uint64) {
        return _complaintCount;
    }

    /// @notice Complaint record. Reverts if the id does not exist.
    function getComplaint(uint64 complaintId) external view returns (Complaint memory) {
        Complaint memory c = _complaints[complaintId];
        if (c.state == ComplaintState.None) revert ComplaintNotFound(complaintId);
        return c;
    }
}
