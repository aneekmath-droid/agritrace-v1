// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title IProvenanceCore
/// @notice Types, events and errors of the AgriTrace V1 provenance ledger.
/// @dev Quantities are integers in MILLIGRAMS (1 kg = 1_000_000 mg). No floating point is used.
///      The core is commodity-agnostic: `commodityId` is an opaque non-zero identifier
///      (convention: keccak256("HONEY"), keccak256("SAFFRON"), ...). The core attaches no
///      commodity-specific quality rules.
interface IProvenanceCore {
    // ------------------------------------------------------------------ types
    /// @notice Lifecycle status of a batch. See docs/ARCHITECTURE.md for the transition table.
    /// Harvested   : registered by a producer, awaiting laboratory result.
    /// LabTested   : laboratory result "pass" recorded.
    /// LabFailed   : laboratory result "fail" recorded (recoverable only by auditor-authorised retest, or rejection).
    /// Packaged    : sealed by the packager (the only status verified for consumer sale).
    /// Suspended   : precautionary auditor hold (no dispute yet). Reversible by a DIFFERENT auditor.
    /// UnderDispute: formally accepted dispute. Resolved by a DIFFERENT auditor.
    /// Rejected    : TERMINAL. Batch must not be sold or processed.
    /// Recalled    : TERMINAL. A previously packaged batch withdrawn from circulation. Never reversible.
    enum Status { Harvested, LabTested, LabFailed, Packaged, Suspended, UnderDispute, Rejected, Recalled }

    enum EvidenceKind { LabReport, AuditorFinding }
    enum ComplaintState { None, Open, Accepted, Dismissed, Upheld }
    /// @notice Outcome of a dispute.
    /// Dismissed     : batch returns to the exact status it had before the hold.
    /// RetestRequired: allowed only if the batch was not yet Packaged; returns to Harvested.
    /// Rejected      : allowed only if the batch was not Packaged; TERMINAL.
    /// Recalled      : allowed only if the batch was Packaged; TERMINAL.
    enum Resolution { Dismissed, RetestRequired, Rejected, Recalled }

    struct Batch {
        bytes32 commodityId;
        bytes32 originDigest;     // keccak256 of the off-chain origin/harvest record
        uint256 massMg;           // milligrams; set at registration, immutable in V1
        address producer;         // registering producer (zero => batch does not exist)
        uint64 createdAt;
        Status status;
        Status statusBeforeHold;  // meaningful only while Suspended / UnderDispute
        address custodian;        // current holder
        uint64 transferProposedAt;
        address pendingCustodian; // proposed recipient (zero if none)
        uint64 activeComplaintId; // complaint behind the open dispute (0 if none / auditor-initiated)
        address holdOpenedBy;     // auditor that imposed the current hold
    }

    struct EvidenceRecord {
        bytes32 digest;      // keccak256 of the raw off-chain document (content integrity ONLY)
        bytes32 sampleId;    // laboratory sample identifier (LabReport only; zero otherwise)
        address issuer;      // account that submitted the record
        uint64 submittedAt;
        EvidenceKind kind;
        string uri;          // off-chain reference (e.g. ipfs://...), 1..256 bytes
    }

    struct Complaint {
        bytes32 batchId;
        address complainant;
        uint64 filedAt;
        ComplaintState state;
        bytes32 evidenceDigest;
    }

    // ----------------------------------------------------------------- events
    event BatchRegistered(
        bytes32 indexed batchId,
        address indexed producer,
        bytes32 indexed commodityId,
        uint256 massMg,
        uint64 nonce,
        bytes32 originDigest,
        string originURI
    );
    /// @dev Emitted on EVERY status change so history can be rebuilt from logs alone.
    event StatusChanged(bytes32 indexed batchId, Status indexed from, Status indexed to, address actor);
    event EvidenceRecorded(
        bytes32 indexed batchId,
        uint256 indexed index,
        EvidenceKind kind,
        address indexed issuer,
        bytes32 digest,
        bytes32 sampleId,
        string uri
    );
    event LabResultSubmitted(bytes32 indexed batchId, address indexed lab, bytes32 sampleId, bool passed);
    event BatchPackaged(bytes32 indexed batchId, address indexed packager, bytes32 sealDigest);
    event CustodyTransferProposed(bytes32 indexed batchId, address indexed from, address indexed to);
    event CustodyTransferAccepted(bytes32 indexed batchId, address indexed from, address indexed to);
    event CustodyTransferCancelled(bytes32 indexed batchId, address indexed from, address indexed to, address cancelledBy);
    event ComplaintFiled(
        uint64 indexed complaintId,
        bytes32 indexed batchId,
        address indexed complainant,
        bytes32 evidenceDigest,
        string evidenceURI
    );
    event ComplaintDismissed(uint64 indexed complaintId, address indexed auditor, bytes32 reasonDigest);
    event BatchSuspended(bytes32 indexed batchId, address indexed auditor);
    event BatchReinstated(bytes32 indexed batchId, address indexed auditor, Status restoredTo);
    event RetestAuthorized(bytes32 indexed batchId, address indexed auditor);
    event DisputeOpened(bytes32 indexed batchId, uint64 indexed complaintId, address indexed auditor);
    event DisputeResolved(bytes32 indexed batchId, Resolution resolution, address indexed auditor);
    event BatchRejected(bytes32 indexed batchId, address indexed auditor);
    event BatchRecalled(bytes32 indexed batchId, address indexed auditor);

    // ----------------------------------------------------------------- errors
    error NotGovernance(address caller);
    error InvalidRegistry(address registry);
    error NotActiveRole(address account, bytes32 role);
    error InvalidCommodity();
    error InvalidMass(uint256 massMg);
    error InvalidNonce(uint64 expected, uint64 provided);
    error DuplicateBatch(bytes32 batchId);
    error BatchNotFound(bytes32 batchId);
    error InvalidDigest();
    error InvalidURILength(uint256 length);
    error InvalidStatus(bytes32 batchId, Status current);
    error NotCustodian(bytes32 batchId, address caller);
    error NotActiveHolder(address account);
    error InvalidRecipient(address recipient);
    error TransferPending(bytes32 batchId);
    error NoPendingTransfer(bytes32 batchId);
    error NotPendingRecipient(bytes32 batchId, address caller);
    error ProposalExpired(bytes32 batchId);
    error InvalidSample();
    error SampleAlreadyUsed(bytes32 sampleId);
    error EvidenceAlreadyUsed(bytes32 digest);
    error ComplaintNotFound(uint64 complaintId);
    error ComplaintNotOpen(uint64 complaintId);
    error ComplaintBatchMismatch(uint64 complaintId, bytes32 batchId);
    error SeparationOfDuties(address auditor);
    error InvalidResolution(Resolution resolution, Status statusBeforeHold);
}
