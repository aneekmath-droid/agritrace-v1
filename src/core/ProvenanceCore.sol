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

    function _transition(Batch storage b, bytes32 batchId, Status to) internal {
        Status from = b.status;
        b.status = to;
        emit StatusChanged(batchId, from, to, msg.sender);
    }

    // ==== M4: lifecycle and custody ====
    // ==== M5: evidence, complaints, disputes ====
}
