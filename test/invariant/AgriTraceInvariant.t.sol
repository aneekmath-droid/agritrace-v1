// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {Base} from "../utils/Base.sol";
import {IProvenanceCore} from "../../src/interfaces/IProvenanceCore.sol";
import {ProvenanceCore} from "../../src/core/ProvenanceCore.sol";

/// @dev Stateful actor that exercises valid and invalid lifecycle actions across tracked batches.
///      Calls that are invalid for the current state are intentionally caught; invariants are
///      asserted by the test contract after arbitrary action sequences.
contract AgriTraceHandler is Test {
    ProvenanceCore internal immutable core;
    address internal immutable producer;
    address internal immutable lab;
    address internal immutable packager;
    address internal immutable auditor;
    address internal immutable auditor2;
    address internal immutable governance;
    address internal immutable consumer;

    bytes32 internal constant HONEY = keccak256("HONEY");
    bytes32 internal constant ORIGIN = keccak256("invariant-origin");
    string internal constant URI = "ipfs://invariant";
    uint256 internal constant MASS_MG = 50_000_000;

    bytes32[] internal _batchIds;
    uint256 internal _sequence;

    constructor(
        ProvenanceCore core_,
        address governance_,
        address producer_,
        address lab_,
        address packager_,
        address auditor_,
        address auditor2_,
        address consumer_
    ) {
        core = core_;
        governance = governance_;
        producer = producer_;
        lab = lab_;
        packager = packager_;
        auditor = auditor_;
        auditor2 = auditor2_;
        consumer = consumer_;
    }

    function trackedCount() external view returns (uint256) {
        return _batchIds.length;
    }

    function trackedBatch(uint256 index) external view returns (bytes32) {
        return _batchIds[index];
    }

    function _fresh(bytes32 tag) internal returns (bytes32) {
        return keccak256(abi.encode(tag, address(this), ++_sequence));
    }

    function _pick(uint256 index) internal view returns (bytes32) {
        return _batchIds[index % _batchIds.length];
    }

    function _transferable(IProvenanceCore.Status status) internal pure returns (bool) {
        return status == IProvenanceCore.Status.Harvested
            || status == IProvenanceCore.Status.LabTested
            || status == IProvenanceCore.Status.Packaged;
    }

    function _holdable(IProvenanceCore.Status status) internal pure returns (bool) {
        return status == IProvenanceCore.Status.Harvested
            || status == IProvenanceCore.Status.LabTested
            || status == IProvenanceCore.Status.LabFailed
            || status == IProvenanceCore.Status.Packaged;
    }

    function _terminal(IProvenanceCore.Status status) internal pure returns (bool) {
        return status == IProvenanceCore.Status.Rejected || status == IProvenanceCore.Status.Recalled;
    }

    function registerBatch() external {
        uint64 nonce = core.nextNonce(producer);
        vm.prank(producer);
        try core.registerBatch(HONEY, MASS_MG, nonce, ORIGIN, URI) returns (bytes32 id) {
            _batchIds.push(id);
        } catch {}
    }

    function submitLabResult(uint256 index, bool passed) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        vm.prank(lab);
        try core.submitLabResult(id, _fresh("sample"), passed, _fresh("report"), URI) {} catch {}
    }

    function transferCustody(uint256 index) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        IProvenanceCore.Batch memory batch = core.getBatch(id);
        address to;
        if (batch.custodian == producer) to = packager;
        else if (batch.custodian == packager) to = producer;
        else return;

        vm.prank(batch.custodian);
        try core.proposeCustodyTransfer(id, to) {} catch {}
        vm.prank(to);
        try core.acceptCustodyTransfer(id) {} catch {}
    }

    function packageBatch(uint256 index) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        IProvenanceCore.Batch memory batch = core.getBatch(id);
        if (batch.status != IProvenanceCore.Status.LabTested || batch.custodian != packager) return;
        vm.prank(packager);
        try core.packageBatch(id, _fresh("seal")) {} catch {}
    }

    function fileComplaint(uint256 index) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        IProvenanceCore.Batch memory batch = core.getBatch(id);
        if (_terminal(batch.status)) return;
        vm.prank(consumer);
        try core.fileComplaint(id, _fresh("complaint"), URI) {} catch {}
    }

    function suspendBatch(uint256 index) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        IProvenanceCore.Batch memory batch = core.getBatch(id);
        if (!_holdable(batch.status)) return;
        vm.prank(auditor);
        try core.suspendBatch(id, _fresh("hold"), URI) {} catch {}
    }

    function reinstateBatch(uint256 index) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        IProvenanceCore.Batch memory batch = core.getBatch(id);
        if (batch.status != IProvenanceCore.Status.Suspended) return;
        address resolver = batch.holdOpenedBy == auditor ? auditor2 : auditor;
        vm.prank(resolver);
        try core.reinstateBatch(id, _fresh("reinstate"), URI) {} catch {}
    }

    function openDispute(uint256 index) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        IProvenanceCore.Batch memory batch = core.getBatch(id);
        if (!_holdable(batch.status) && batch.status != IProvenanceCore.Status.Suspended) return;
        vm.prank(auditor);
        try core.openDispute(id, 0, _fresh("dispute"), URI) {} catch {}
    }

    function resolveDispute(uint256 index) external {
        if (_batchIds.length == 0) return;
        bytes32 id = _pick(index);
        IProvenanceCore.Batch memory batch = core.getBatch(id);
        if (batch.status != IProvenanceCore.Status.UnderDispute) return;
        address resolver = batch.holdOpenedBy == auditor ? auditor2 : auditor;
        vm.prank(resolver);
        try core.resolveDispute(id, IProvenanceCore.Resolution.Dismissed, _fresh("resolution"), URI) {} catch {}
    }

    function togglePause() external {
        bool isPaused = core.paused();
        vm.prank(governance);
        if (isPaused) {
            try core.unpause() {} catch {}
        } else {
            try core.pause() {} catch {}
        }
    }
}

contract AgriTraceInvariantTest is Base, StdInvariant {
    AgriTraceHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new AgriTraceHandler(core, gov, producer, lab, packager, auditor, auditor2, consumer);
        targetContract(address(handler));
    }

    function invariant_TrackedBatchMatchesConsumerView() public view {
        uint256 count = handler.trackedCount();
        for (uint256 i; i < count; ++i) {
            bytes32 id = handler.trackedBatch(i);
            IProvenanceCore.Batch memory batch = core.getBatch(id);
            (bool exists, IProvenanceCore.Status status, address custodian, bool verifiedForSale) =
                core.verifyBatch(id);

            assertTrue(exists, "tracked batch must exist");
            assertEq(uint8(status), uint8(batch.status), "view status must match storage record");
            assertEq(custodian, batch.custodian, "view custodian must match storage record");
            assertEq(verifiedForSale, batch.status == IProvenanceCore.Status.Packaged, "sale flag must match status");
            assertTrue(batch.massMg > 0 && batch.massMg <= MAX_MASS, "mass must remain in configured range");
            assertTrue(batch.producer != address(0), "tracked batch must retain producer");

            if (batch.pendingCustodian == address(0)) {
                assertEq(batch.transferProposedAt, 0, "cleared proposal must clear timestamp");
            } else {
                assertTrue(_transferableForInvariant(batch.status), "pending transfer requires transferable status");
                assertTrue(batch.transferProposedAt != 0, "pending transfer requires proposal timestamp");
            }

            if (batch.status == IProvenanceCore.Status.Rejected || batch.status == IProvenanceCore.Status.Recalled) {
                assertFalse(verifiedForSale, "terminal batch must never verify for sale");
            }
        }
    }

    function invariant_ProducerNonceEqualsTrackedBatchCount() public view {
        assertEq(uint256(core.nextNonce(producer)), handler.trackedCount(), "each successful registration increments nonce once");
    }

    function _transferableForInvariant(IProvenanceCore.Status status) internal pure returns (bool) {
        return status == IProvenanceCore.Status.Harvested
            || status == IProvenanceCore.Status.LabTested
            || status == IProvenanceCore.Status.Packaged;
    }
}
