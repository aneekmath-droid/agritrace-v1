// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./utils/Base.sol";
import {Vm} from "forge-std/Vm.sol";
import {IProvenanceCore} from "../src/interfaces/IProvenanceCore.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

contract DisputesTest is Base {
    IProvenanceCore.Status constant HARVESTED = IProvenanceCore.Status.Harvested;
    IProvenanceCore.Status constant LABTESTED = IProvenanceCore.Status.LabTested;
    IProvenanceCore.Status constant LABFAILED = IProvenanceCore.Status.LabFailed;
    IProvenanceCore.Status constant PACKAGED = IProvenanceCore.Status.Packaged;
    IProvenanceCore.Status constant SUSPENDED = IProvenanceCore.Status.Suspended;
    IProvenanceCore.Status constant DISPUTED = IProvenanceCore.Status.UnderDispute;
    IProvenanceCore.Status constant REJECTED = IProvenanceCore.Status.Rejected;
    IProvenanceCore.Status constant RECALLED = IProvenanceCore.Status.Recalled;

    IProvenanceCore.Resolution constant R_DISMISS = IProvenanceCore.Resolution.Dismissed;
    IProvenanceCore.Resolution constant R_RETEST = IProvenanceCore.Resolution.RetestRequired;
    IProvenanceCore.Resolution constant R_REJECT = IProvenanceCore.Resolution.Rejected;
    IProvenanceCore.Resolution constant R_RECALL = IProvenanceCore.Resolution.Recalled;

    string constant FURI = "ipfs://finding";

    // ------------------------------------------------------------- helpers
    function _d() internal returns (bytes32) {
        return _fresh("finding");
    }

    function _batchAt(IProvenanceCore.Status s) internal returns (bytes32 id) {
        if (s == HARVESTED) return _newBatch();
        if (s == LABTESTED) {
            id = _newBatch();
            _labPass(id);
            return id;
        }
        if (s == LABFAILED) {
            id = _newBatch();
            _labFail(id);
            return id;
        }
        if (s == PACKAGED) return _packagedBatch();
        revert("unsupported");
    }

    function _complain(bytes32 id) internal returns (uint64) {
        vm.prank(consumer);
        return core.fileComplaint(id, _d(), "ipfs://complaint");
    }

    function _suspend(bytes32 id, address by) internal {
        bytes32 d = _d();
        vm.prank(by);
        core.suspendBatch(id, d, FURI);
    }

    function _open(bytes32 id, uint64 cid, address by) internal {
        bytes32 d = _d();
        vm.prank(by);
        core.openDispute(id, cid, d, FURI);
    }

    function _resolve(bytes32 id, IProvenanceCore.Resolution r, address by) internal {
        bytes32 d = _d();
        vm.prank(by);
        core.resolveDispute(id, r, d, FURI);
    }

    function _toTerminalRejected() internal returns (bytes32 id) {
        id = _batchAt(LABFAILED);
        bytes32 d = _d();
        vm.prank(auditor);
        core.rejectFailedBatch(id, d, FURI);
    }

    function _toTerminalRecalled() internal returns (bytes32 id) {
        id = _batchAt(PACKAGED);
        _open(id, 0, auditor);
        _resolve(id, R_RECALL, auditor2);
    }

    // ============================================================ complaints
    function test_Complaint_AnyoneCanFile_StatusUnchanged() public {
        bytes32 id = _packagedBatch();
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.ComplaintFiled(1, id, consumer, keccak256("ev"), "ipfs://complaint");
        vm.prank(consumer);
        uint64 cid = core.fileComplaint(id, keccak256("ev"), "ipfs://complaint");

        assertEq(cid, 1);
        assertEq(core.complaintCount(), 1);
        IProvenanceCore.Complaint memory c = core.getComplaint(cid);
        assertEq(c.batchId, id);
        assertEq(c.complainant, consumer);
        assertEq(c.evidenceDigest, keccak256("ev"));
        assertEq(uint8(c.state), uint8(IProvenanceCore.ComplaintState.Open));
        assertEq(uint8(_status(id)), uint8(PACKAGED), "a complaint must never change batch status");
        (,,, bool ok) = core.verifyBatch(id);
        assertTrue(ok);
    }

    function test_Complaint_SpamCannotAffectBatch() public {
        bytes32 id = _packagedBatch();
        for (uint256 i; i < 25; ++i) {
            _complain(id);
        }
        assertEq(core.complaintCount(), 25);
        assertEq(uint8(_status(id)), uint8(PACKAGED));
        assertEq(core.getBatch(id).custodian, packager);
        assertEq(core.evidenceCount(id), 1); // complaints do not touch the batch evidence log
    }

    function test_Complaint_Validation() public {
        bytes32 id = _newBatch();
        vm.startPrank(consumer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.BatchNotFound.selector, bytes32(uint256(4))));
        core.fileComplaint(bytes32(uint256(4)), keccak256("e"), "ipfs://x");
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.fileComplaint(id, bytes32(0), "ipfs://x");
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 0));
        core.fileComplaint(id, keccak256("e"), "");
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 257));
        core.fileComplaint(id, keccak256("e"), string(new bytes(257)));
        vm.stopPrank();
        assertEq(core.complaintCount(), 0);
    }

    function test_Complaint_RejectedForTerminalBatches() public {
        bytes32 rej = _toTerminalRejected();
        bytes32 rec = _toTerminalRecalled();
        vm.startPrank(consumer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, rej, REJECTED));
        core.fileComplaint(rej, keccak256("e"), "ipfs://x");
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, rec, RECALLED));
        core.fileComplaint(rec, keccak256("e"), "ipfs://x");
        vm.stopPrank();
    }

    function test_Complaint_AllowedWhileHeld() public {
        bytes32 id = _newBatch();
        _suspend(id, auditor);
        assertEq(_complain(id), 1);
    }

    function test_GetComplaint_UnknownReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintNotFound.selector, uint64(0)));
        core.getComplaint(0);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintNotFound.selector, uint64(7)));
        core.getComplaint(7);
    }

    function test_DismissComplaint_ByAuditorOnly() public {
        bytes32 id = _newBatch();
        uint64 cid = _complain(id);
        address[5] memory callers = [consumer, producer, lab, packager, gov];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], AUDITOR_ROLE));
            core.dismissComplaint(cid, keccak256("r"));
        }
        vm.expectEmit(true, true, false, true, address(core));
        emit IProvenanceCore.ComplaintDismissed(cid, auditor, keccak256("r"));
        vm.prank(auditor);
        core.dismissComplaint(cid, keccak256("r"));
        assertEq(uint8(core.getComplaint(cid).state), uint8(IProvenanceCore.ComplaintState.Dismissed));
        assertEq(uint8(_status(id)), uint8(HARVESTED));
    }

    function test_DismissComplaint_Guards() public {
        bytes32 id = _newBatch();
        uint64 cid = _complain(id);
        vm.startPrank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintNotFound.selector, uint64(99)));
        core.dismissComplaint(99, keccak256("r"));
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.dismissComplaint(cid, bytes32(0));
        core.dismissComplaint(cid, keccak256("r"));
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintNotOpen.selector, cid));
        core.dismissComplaint(cid, keccak256("r"));
        vm.stopPrank();
    }

    // ======================================================== suspension
    function test_Suspend_FromEveryHoldableStatus_RecordsEvidenceAndEvents() public {
        IProvenanceCore.Status[4] memory from = [HARVESTED, LABTESTED, LABFAILED, PACKAGED];
        for (uint256 i; i < from.length; ++i) {
            bytes32 id = _batchAt(from[i]);
            uint256 before_ = core.evidenceCount(id);
            vm.expectEmit(true, true, true, true, address(core));
            emit IProvenanceCore.StatusChanged(id, from[i], SUSPENDED, auditor);
            _suspend(id, auditor);
            IProvenanceCore.Batch memory b = core.getBatch(id);
            assertEq(uint8(b.status), uint8(SUSPENDED));
            assertEq(uint8(b.statusBeforeHold), uint8(from[i]));
            assertEq(b.holdOpenedBy, auditor);
            assertEq(core.evidenceCount(id), before_ + 1);
            assertEq(uint8(core.getEvidence(id, before_).kind), uint8(IProvenanceCore.EvidenceKind.AuditorFinding));
            assertEq(core.getEvidence(id, before_).issuer, auditor);
            (,,, bool ok) = core.verifyBatch(id);
            assertFalse(ok);
        }
    }

    function test_Suspend_UnauthorizedCallers() public {
        bytes32 id = _newBatch();
        address[6] memory callers = [producer, lab, packager, consumer, mallory, gov];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], AUDITOR_ROLE));
            core.suspendBatch(id, keccak256("f"), FURI);
        }
        assertEq(uint8(_status(id)), uint8(HARVESTED));
    }

    function test_Suspend_RevokedOrSuspendedAuditorCannotAct() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        reg.revokeRole(AUDITOR_ROLE, auditor);
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, auditor, AUDITOR_ROLE));
        core.suspendBatch(id, keccak256("f"), FURI);
        vm.prank(gov);
        reg.suspendParticipant(auditor2, keccak256("n"));
        vm.prank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, auditor2, AUDITOR_ROLE));
        core.suspendBatch(id, keccak256("f"), FURI);
    }

    function test_Suspend_InvalidStatusesAndInputs() public {
        bytes32 id = _newBatch();
        vm.startPrank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.BatchNotFound.selector, bytes32(uint256(8))));
        core.suspendBatch(bytes32(uint256(8)), keccak256("f"), FURI);
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.suspendBatch(id, bytes32(0), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 0));
        core.suspendBatch(id, keccak256("f"), "");
        core.suspendBatch(id, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, SUSPENDED));
        core.suspendBatch(id, keccak256("f2"), FURI); // already suspended
        vm.stopPrank();
    }

    function test_Suspend_ClearsPendingCustodyAndBlocksActions() public {
        bytes32 id = _newBatch();
        vm.prank(producer);
        core.proposeCustodyTransfer(id, packager);
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.CustodyTransferCancelled(id, producer, packager, auditor);
        _suspend(id, auditor);
        assertEq(core.getBatch(id).pendingCustodian, address(0));

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, SUSPENDED));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, SUSPENDED));
        core.proposeCustodyTransfer(id, packager);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
    }

    function test_Suspended_BlocksPackaging() public {
        bytes32 id = _batchAt(LABTESTED);
        _transfer(id, producer, packager);
        _suspend(id, auditor);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, SUSPENDED));
        core.packageBatch(id, keccak256("seal"));
    }

    // ======================================================== reinstatement
    function test_Reinstate_RestoresExactPreviousStatus() public {
        IProvenanceCore.Status[4] memory from = [HARVESTED, LABTESTED, LABFAILED, PACKAGED];
        for (uint256 i; i < from.length; ++i) {
            bytes32 id = _batchAt(from[i]);
            _suspend(id, auditor);
            vm.expectEmit(true, true, false, true, address(core));
            emit IProvenanceCore.BatchReinstated(id, auditor2, from[i]);
            bytes32 d = _d();
            vm.prank(auditor2);
            core.reinstateBatch(id, d, FURI);
            IProvenanceCore.Batch memory b = core.getBatch(id);
            assertEq(uint8(b.status), uint8(from[i]));
            assertEq(b.holdOpenedBy, address(0));
        }
    }

    function test_Reinstate_SeparationOfDuties() public {
        bytes32 id = _newBatch();
        _suspend(id, auditor);
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.SeparationOfDuties.selector, auditor));
        core.reinstateBatch(id, keccak256("f"), FURI);
        assertEq(uint8(_status(id)), uint8(SUSPENDED));
    }

    function test_Reinstate_UnauthorizedAndWrongStatus() public {
        bytes32 id = _newBatch();
        vm.prank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, HARVESTED));
        core.reinstateBatch(id, keccak256("f"), FURI);
        _suspend(id, auditor);
        address[5] memory callers = [producer, lab, packager, mallory, gov];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], AUDITOR_ROLE));
            core.reinstateBatch(id, keccak256("f"), FURI);
        }
    }

    function test_Reinstate_DoesNotRestoreStaleCustodyProposal() public {
        bytes32 id = _newBatch();
        vm.prank(producer);
        core.proposeCustodyTransfer(id, packager);
        _suspend(id, auditor);
        bytes32 d = _d();
        vm.prank(auditor2);
        core.reinstateBatch(id, d, FURI);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
    }

    // =========================================================== retest
    function test_AuthorizeRetest_AllowsNewLabResultWithNewEvidence() public {
        bytes32 id = _batchAt(LABFAILED);
        bytes32 oldSample = core.getEvidence(id, 0).sampleId;
        bytes32 d = _d();
        vm.expectEmit(true, true, false, true, address(core));
        emit IProvenanceCore.RetestAuthorized(id, auditor);
        vm.prank(auditor);
        core.authorizeRetest(id, d, FURI);
        assertEq(uint8(_status(id)), uint8(HARVESTED));

        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.SampleAlreadyUsed.selector, oldSample));
        core.submitLabResult(id, oldSample, true, keccak256("newdigest"), "ipfs://x"); // old sample cannot be reused

        _labPass(id);
        assertEq(uint8(_status(id)), uint8(LABTESTED));
        assertEq(core.evidenceCount(id), 3); // failed report + auditor finding + new report, all retained
    }

    function test_AuthorizeRetest_GuardsAndAuth() public {
        bytes32 h = _newBatch();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, h, HARVESTED));
        core.authorizeRetest(h, keccak256("f"), FURI);

        bytes32 id = _batchAt(LABFAILED);
        address[5] memory callers = [producer, lab, packager, mallory, gov];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], AUDITOR_ROLE));
            core.authorizeRetest(id, keccak256("f"), FURI);
        }
        vm.startPrank(auditor);
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.authorizeRetest(id, bytes32(0), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 0));
        core.authorizeRetest(id, keccak256("f"), "");
        vm.stopPrank();
    }

    function test_RejectFailedBatch_IsTerminal() public {
        bytes32 id = _batchAt(LABFAILED);
        vm.expectEmit(true, true, false, true, address(core));
        emit IProvenanceCore.BatchRejected(id, auditor);
        bytes32 d = _d();
        vm.prank(auditor);
        core.rejectFailedBatch(id, d, FURI);
        assertEq(uint8(_status(id)), uint8(REJECTED));
        (,,, bool ok) = core.verifyBatch(id);
        assertFalse(ok);

        bytes32 h = _newBatch();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, h, HARVESTED));
        core.rejectFailedBatch(h, keccak256("f"), FURI);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, producer, AUDITOR_ROLE));
        core.rejectFailedBatch(h, keccak256("f"), FURI);
    }

    // ========================================================= disputes
    function test_OpenDispute_FromAcceptedComplaint() public {
        bytes32 id = _packagedBatch();
        uint64 cid = _complain(id);
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.DisputeOpened(id, cid, auditor);
        _open(id, cid, auditor);

        IProvenanceCore.Batch memory b = core.getBatch(id);
        assertEq(uint8(b.status), uint8(DISPUTED));
        assertEq(uint8(b.statusBeforeHold), uint8(PACKAGED));
        assertEq(b.activeComplaintId, cid);
        assertEq(b.holdOpenedBy, auditor);
        assertEq(uint8(core.getComplaint(cid).state), uint8(IProvenanceCore.ComplaintState.Accepted));
        (,,, bool ok) = core.verifyBatch(id);
        assertFalse(ok);
    }

    function test_OpenDispute_AuditorInitiated() public {
        bytes32 id = _batchAt(LABTESTED);
        _open(id, 0, auditor);
        assertEq(uint8(_status(id)), uint8(DISPUTED));
        assertEq(core.getBatch(id).activeComplaintId, 0);
    }

    function test_OpenDispute_FromSuspendedKeepsOriginalPreviousStatus() public {
        bytes32 id = _packagedBatch();
        _suspend(id, auditor);
        _open(id, 0, auditor2);
        IProvenanceCore.Batch memory b = core.getBatch(id);
        assertEq(uint8(b.status), uint8(DISPUTED));
        assertEq(uint8(b.statusBeforeHold), uint8(PACKAGED), "must not overwrite with Suspended");
        assertEq(b.holdOpenedBy, auditor2);
    }

    function test_OpenDispute_UnauthorizedCallers_ConsumerCannotChangeStatus() public {
        bytes32 id = _packagedBatch();
        uint64 cid = _complain(id);
        address[7] memory callers = [consumer, producer, lab, packager, mallory, gov, packager2];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], AUDITOR_ROLE));
            core.openDispute(id, cid, keccak256("f"), FURI);
        }
        assertEq(uint8(_status(id)), uint8(PACKAGED));
        assertEq(uint8(core.getComplaint(cid).state), uint8(IProvenanceCore.ComplaintState.Open));
    }

    function test_OpenDispute_ComplaintValidation() public {
        bytes32 a = _newBatch();
        bytes32 b = _newBatch();
        uint64 cidA = _complain(a);
        vm.startPrank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintNotFound.selector, uint64(50)));
        core.openDispute(a, 50, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintBatchMismatch.selector, cidA, b));
        core.openDispute(b, cidA, keccak256("f"), FURI);
        core.openDispute(a, cidA, keccak256("f"), FURI);
        vm.stopPrank();
        // the same complaint cannot be accepted twice
        bytes32 c = _newBatch();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintNotOpen.selector, cidA));
        core.openDispute(c, cidA, keccak256("f"), FURI);
    }

    function test_OpenDispute_ComplaintNotOpenAfterDismissal() public {
        bytes32 id = _newBatch();
        uint64 cid = _complain(id);
        vm.prank(auditor);
        core.dismissComplaint(cid, keccak256("r"));
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ComplaintNotOpen.selector, cid));
        core.openDispute(id, cid, keccak256("f"), FURI);
        assertEq(uint8(_status(id)), uint8(HARVESTED));
    }

    function test_OpenDispute_InvalidStatuses() public {
        bytes32 id = _newBatch();
        _open(id, 0, auditor);
        vm.prank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.openDispute(id, 0, keccak256("f"), FURI); // already disputed

        bytes32 rej = _toTerminalRejected();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, rej, REJECTED));
        core.openDispute(rej, 0, keccak256("f"), FURI);
        bytes32 rec = _toTerminalRecalled();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, rec, RECALLED));
        core.openDispute(rec, 0, keccak256("f"), FURI);
    }

    function test_OpenDispute_InputValidation() public {
        bytes32 id = _newBatch();
        vm.startPrank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.BatchNotFound.selector, bytes32(uint256(2))));
        core.openDispute(bytes32(uint256(2)), 0, keccak256("f"), FURI);
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.openDispute(id, 0, bytes32(0), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 257));
        core.openDispute(id, 0, keccak256("f"), string(new bytes(257)));
        vm.stopPrank();
    }

    // ----------------------------------------- restrictions while disputed
    function test_UnderDispute_BlocksAllProhibitedOperations() public {
        bytes32 id = _batchAt(LABTESTED);
        _transfer(id, producer, packager);
        vm.prank(packager);
        core.proposeCustodyTransfer(id, packager2); // pending proposal exists when dispute opens
        _open(id, 0, auditor);
        assertEq(core.getBatch(id).pendingCustodian, address(0), "pending proposal cleared");

        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.packageBatch(id, keccak256("seal"));
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.proposeCustodyTransfer(id, packager2);
        vm.prank(packager2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
        vm.prank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.suspendBatch(id, keccak256("f"), FURI);
        vm.prank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.reinstateBatch(id, keccak256("f"), FURI);
        vm.prank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.authorizeRetest(id, keccak256("f"), FURI);
        vm.prank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, DISPUTED));
        core.rejectFailedBatch(id, keccak256("f"), FURI);
        assertEq(core.getBatch(id).custodian, packager);
    }

    function test_CannotBypassDispute_ByRegisteringOrAdmin() public {
        bytes32 id = _newBatch();
        _open(id, 0, auditor);
        // governance has no batch powers
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, gov, AUDITOR_ROLE));
        core.resolveDispute(id, R_DISMISS, keccak256("f"), FURI);
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, gov, LAB_ROLE));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
        assertEq(uint8(_status(id)), uint8(DISPUTED));
    }

    // ----------------------------------------------------- resolution
    function test_Resolve_SeparationOfDuties_OpenerCannotResolve() public {
        bytes32 id = _newBatch();
        _open(id, 0, auditor);
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.SeparationOfDuties.selector, auditor));
        core.resolveDispute(id, R_DISMISS, keccak256("f"), FURI);
        assertEq(uint8(_status(id)), uint8(DISPUTED));
    }

    function test_Resolve_UnauthorizedAndWrongStatus() public {
        bytes32 id = _newBatch();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, HARVESTED));
        core.resolveDispute(id, R_DISMISS, keccak256("f"), FURI);
        _open(id, 0, auditor);
        address[5] memory callers = [consumer, producer, lab, packager, mallory];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], AUDITOR_ROLE));
            core.resolveDispute(id, R_DISMISS, keccak256("f"), FURI);
        }
        vm.startPrank(auditor2);
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.resolveDispute(id, R_DISMISS, bytes32(0), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 0));
        core.resolveDispute(id, R_DISMISS, keccak256("f"), "");
        vm.stopPrank();
    }

    function test_Resolve_Dismissed_RestoresStatusAndMarksComplaintDismissed() public {
        bytes32 id = _packagedBatch();
        uint64 cid = _complain(id);
        _open(id, cid, auditor);
        vm.expectEmit(true, false, true, true, address(core));
        emit IProvenanceCore.DisputeResolved(id, R_DISMISS, auditor2);
        _resolve(id, R_DISMISS, auditor2);
        IProvenanceCore.Batch memory b = core.getBatch(id);
        assertEq(uint8(b.status), uint8(PACKAGED));
        assertEq(b.activeComplaintId, 0);
        assertEq(b.holdOpenedBy, address(0));
        assertEq(uint8(core.getComplaint(cid).state), uint8(IProvenanceCore.ComplaintState.Dismissed));
        (,,, bool ok) = core.verifyBatch(id);
        assertTrue(ok); // back in good standing only through an explicit, evidenced, two-auditor decision
    }

    function test_Resolve_Recalled_PackagedOnly_UpholdsComplaint() public {
        bytes32 id = _packagedBatch();
        uint64 cid = _complain(id);
        _open(id, cid, auditor);
        vm.expectEmit(true, true, false, true, address(core));
        emit IProvenanceCore.BatchRecalled(id, auditor2);
        _resolve(id, R_RECALL, auditor2);
        assertEq(uint8(_status(id)), uint8(RECALLED));
        assertEq(uint8(core.getComplaint(cid).state), uint8(IProvenanceCore.ComplaintState.Upheld));
        (,,, bool ok) = core.verifyBatch(id);
        assertFalse(ok);
    }

    // ---------------- full resolution matrix: 4 previous statuses x 4 outcomes
    function test_Resolve_Matrix() public {
        IProvenanceCore.Status[4] memory prevs = [HARVESTED, LABTESTED, LABFAILED, PACKAGED];
        IProvenanceCore.Resolution[4] memory rs = [R_DISMISS, R_RETEST, R_REJECT, R_RECALL];
        for (uint256 i; i < prevs.length; ++i) {
            for (uint256 j; j < rs.length; ++j) {
                bytes32 id = _batchAt(prevs[i]);
                _open(id, 0, auditor);
                bool packaged = prevs[i] == PACKAGED;
                IProvenanceCore.Status expected;
                bool allowed = true;
                if (rs[j] == R_DISMISS) expected = prevs[i];
                else if (rs[j] == R_RETEST) { expected = HARVESTED; allowed = !packaged; }
                else if (rs[j] == R_REJECT) { expected = REJECTED; allowed = !packaged; }
                else { expected = RECALLED; allowed = packaged; }

                bytes32 d = _d();
                vm.prank(auditor2);
                if (!allowed) {
                    vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidResolution.selector, rs[j], prevs[i]));
                    core.resolveDispute(id, rs[j], d, FURI);
                    assertEq(uint8(_status(id)), uint8(DISPUTED), "rejected resolution leaves dispute open");
                } else {
                    core.resolveDispute(id, rs[j], d, FURI);
                    assertEq(uint8(_status(id)), uint8(expected));
                }
            }
        }
    }

    function test_Resolve_RetestRequiredThenLabCanTestAgain() public {
        bytes32 id = _batchAt(LABTESTED);
        _open(id, 0, auditor);
        _resolve(id, R_RETEST, auditor2);
        assertEq(uint8(_status(id)), uint8(HARVESTED));
        _labFail(id);
        assertEq(uint8(_status(id)), uint8(LABFAILED));
    }

    // ------------------------------------------------ terminal behaviour
    function _assertAllOperationsRevert(bytes32 id, IProvenanceCore.Status st) internal {
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.submitLabResult(id, keccak256("sx"), true, keccak256("dx"), "ipfs://x");
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.packageBatch(id, keccak256("seal"));
        address cust = core.getBatch(id).custodian;
        vm.prank(cust);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.proposeCustodyTransfer(id, packager2);
        vm.prank(packager2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
        vm.prank(cust);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.cancelCustodyTransfer(id);
        vm.startPrank(auditor2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.suspendBatch(id, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.reinstateBatch(id, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.authorizeRetest(id, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.rejectFailedBatch(id, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.openDispute(id, 0, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.resolveDispute(id, R_DISMISS, keccak256("f"), FURI);
        vm.stopPrank();
        vm.prank(consumer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, st));
        core.fileComplaint(id, keccak256("e"), "ipfs://x");
    }

    function test_Terminal_Recalled_NeverReturnsToCirculation() public {
        bytes32 id = _toTerminalRecalled();
        uint256 ev = core.evidenceCount(id);
        _assertAllOperationsRevert(id, RECALLED);
        // time and governance changes do not revive it
        vm.warp(block.timestamp + 5 * 365 days);
        vm.prank(gov);
        reg.renewCredential(auditor, CRED, "ipfs://c", uint64(block.timestamp + 365 days));
        vm.prank(gov);
        reg.renewCredential(auditor2, CRED, "ipfs://c", uint64(block.timestamp + 365 days));
        vm.prank(gov);
        reg.renewCredential(lab, CRED, "ipfs://c", uint64(block.timestamp + 365 days));
        vm.prank(gov);
        reg.renewCredential(packager, CRED, "ipfs://c", uint64(block.timestamp + 365 days));
        vm.prank(gov);
        reg.renewCredential(packager2, CRED, "ipfs://c", uint64(block.timestamp + 365 days));
        _assertAllOperationsRevert(id, RECALLED);
        (bool exists, IProvenanceCore.Status st,, bool ok) = core.verifyBatch(id);
        assertTrue(exists);
        assertEq(uint8(st), uint8(RECALLED));
        assertFalse(ok);
        assertEq(core.evidenceCount(id), ev, "no evidence can be appended to a terminal batch");
    }

    function test_Terminal_Rejected_NeverReturns() public {
        bytes32 id = _toTerminalRejected();
        _assertAllOperationsRevert(id, REJECTED);
        (,,, bool ok) = core.verifyBatch(id);
        assertFalse(ok);
    }

    function test_Terminal_RejectedViaDispute() public {
        bytes32 id = _batchAt(LABTESTED);
        _open(id, 0, auditor);
        _resolve(id, R_REJECT, auditor2);
        assertEq(uint8(_status(id)), uint8(REJECTED));
        _assertAllOperationsRevert(id, REJECTED);
    }

    function test_Terminal_ProducerCanStillRegisterNewBatchButNotReuseTerminalOne() public {
        bytes32 dead = _toTerminalRecalled();
        bytes32 fresh = _newBatch();
        assertTrue(dead != fresh);
        assertEq(uint8(_status(fresh)), uint8(HARVESTED));
        assertEq(uint8(_status(dead)), uint8(RECALLED));
    }

    // -------------------------------------------- history reconstruction
    function test_Events_ReconstructFullHistory() public {
        bytes32 id = _newBatch();
        vm.recordLogs();
        _labPass(id);
        _transfer(id, producer, packager);
        _package(id);
        _open(id, 0, auditor);
        _resolve(id, R_RECALL, auditor2);

        // collect StatusChanged events for this batch and rebuild the path
        bytes32 sig = IProvenanceCore.StatusChanged.selector;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint8[4] memory expectedTo = [uint8(LABTESTED), uint8(PACKAGED), uint8(DISPUTED), uint8(RECALLED)];
        uint256 n;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(core) && logs[i].topics[0] == sig && logs[i].topics[1] == id) {
                assertEq(uint256(logs[i].topics[3]), expectedTo[n], "unexpected status path");
                ++n;
            }
        }
        assertEq(n, 4);
    }

    // ------------------------------------------------------------ pause
    function test_Pause_BlocksAllM5Operations() public {
        bytes32 id = _newBatch();
        uint64 cid = _complain(id);
        vm.prank(gov);
        core.pause();
        vm.prank(consumer);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.fileComplaint(id, keccak256("e"), "ipfs://x");
        vm.startPrank(auditor);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.dismissComplaint(cid, keccak256("r"));
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.suspendBatch(id, keccak256("f"), FURI);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.openDispute(id, cid, keccak256("f"), FURI);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.reinstateBatch(id, keccak256("f"), FURI);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.authorizeRetest(id, keccak256("f"), FURI);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.rejectFailedBatch(id, keccak256("f"), FURI);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.resolveDispute(id, R_DISMISS, keccak256("f"), FURI);
        vm.stopPrank();
    }

    // ----------------------------------------------------------- fuzzing
    function testFuzz_OnlyAuditorsCanHoldOrDispute(address caller) public {
        vm.assume(caller != auditor && caller != auditor2);
        bytes32 id = _newBatch();
        vm.startPrank(caller);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, caller, AUDITOR_ROLE));
        core.suspendBatch(id, keccak256("f"), FURI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, caller, AUDITOR_ROLE));
        core.openDispute(id, 0, keccak256("f"), FURI);
        vm.stopPrank();
        assertEq(uint8(_status(id)), uint8(HARVESTED));
    }

    function testFuzz_AnyoneCanComplain_NoStatusEffect(address who, bytes32 digest) public {
        vm.assume(digest != bytes32(0));
        bytes32 id = _newBatch();
        vm.prank(who);
        uint64 cid = core.fileComplaint(id, digest, "ipfs://x");
        assertEq(uint8(_status(id)), uint8(HARVESTED));
        assertEq(core.getComplaint(cid).complainant, who);
    }

    function testFuzz_ResolutionOutcomeMatchesRules(uint8 prevIdx, uint8 resIdx) public {
        IProvenanceCore.Status[4] memory prevs = [HARVESTED, LABTESTED, LABFAILED, PACKAGED];
        IProvenanceCore.Status prev = prevs[bound(prevIdx, 0, 3)];
        IProvenanceCore.Resolution r = IProvenanceCore.Resolution(bound(resIdx, 0, 3));
        bytes32 id = _batchAt(prev);
        _open(id, 0, auditor);
        bool packaged = prev == PACKAGED;
        bool ok = r == R_DISMISS || (r == R_RECALL ? packaged : !packaged);
        bytes32 d = _d();
        vm.prank(auditor2);
        if (!ok) vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidResolution.selector, r, prev));
        core.resolveDispute(id, r, d, FURI);
        if (ok) {
            IProvenanceCore.Status got = _status(id);
            // a recalled/rejected batch is terminal; nothing resolves to Suspended/UnderDispute
            assertTrue(got != SUSPENDED && got != DISPUTED);
            if (r == R_RECALL) assertEq(uint8(got), uint8(RECALLED));
            if (r == R_REJECT) assertEq(uint8(got), uint8(REJECTED));
        }
    }
}
