// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./utils/Base.sol";
import {IProvenanceCore} from "../src/interfaces/IProvenanceCore.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

contract CustodyTest is Base {
    uint64 TTL;

    function setUp() public override {
        super.setUp();
        TTL = core.CUSTODY_PROPOSAL_TTL();
    }

    function _propose(bytes32 id, address from, address to) internal {
        vm.prank(from);
        core.proposeCustodyTransfer(id, to);
    }

    // ------------------------------------------------------------ happy path
    function test_TwoStepTransfer_ChangesCustodyOnlyAfterAccept() public {
        bytes32 id = _newBatch();
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.CustodyTransferProposed(id, producer, packager);
        _propose(id, producer, packager);

        IProvenanceCore.Batch memory b = core.getBatch(id);
        assertEq(b.custodian, producer, "custody must not move on proposal");
        assertEq(b.pendingCustodian, packager);
        assertEq(b.transferProposedAt, uint64(block.timestamp));

        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.CustodyTransferAccepted(id, producer, packager);
        vm.prank(packager);
        core.acceptCustodyTransfer(id);

        b = core.getBatch(id);
        assertEq(b.custodian, packager);
        assertEq(b.pendingCustodian, address(0));
        assertEq(b.transferProposedAt, 0);
        assertEq(b.producer, producer, "producer identity is immutable");
    }

    function test_Transfer_ChainAndBack() public {
        bytes32 id = _newBatch();
        _transfer(id, producer, packager);
        _transfer(id, packager, packager2);
        _transfer(id, packager2, producer); // producers are valid holders too
        assertEq(core.getBatch(id).custodian, producer);
    }

    function test_Transfer_PackagedBatchCanMoveBetweenHolders() public {
        bytes32 id = _packagedBatch();
        _transfer(id, packager, packager2);
        assertEq(core.getBatch(id).custodian, packager2);
        assertEq(uint8(_status(id)), uint8(IProvenanceCore.Status.Packaged));
    }

    // -------------------------------------------------- unauthorized proposal
    function test_Propose_OnlyCurrentCustodian() public {
        bytes32 id = _newBatch();
        address[5] memory callers = [packager, producer2, lab, auditor, mallory];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, callers[i]));
            core.proposeCustodyTransfer(id, packager);
        }
        assertEq(core.getBatch(id).pendingCustodian, address(0));
    }

    function test_Propose_FormerCustodianLosesRights() public {
        bytes32 id = _newBatch();
        _transfer(id, producer, packager);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, producer));
        core.proposeCustodyTransfer(id, packager2);
    }

    function test_Propose_UnknownBatch() public {
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.BatchNotFound.selector, bytes32(uint256(3))));
        core.proposeCustodyTransfer(bytes32(uint256(3)), packager);
    }

    function test_Propose_SuspendedCustodianReverts() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        reg.suspendParticipant(producer, keccak256("n"));
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveHolder.selector, producer));
        core.proposeCustodyTransfer(id, packager);
    }

    function test_Propose_RevokedCustodianReverts() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        reg.revokeRole(PRODUCER_ROLE, producer);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveHolder.selector, producer));
        core.proposeCustodyTransfer(id, packager);
    }

    // ------------------------------------------------ invalid recipients
    function test_Propose_InvalidRecipients() public {
        bytes32 id = _newBatch();
        address[6] memory bad = [address(0), producer, mallory, lab, auditor, gov];
        for (uint256 i; i < bad.length; ++i) {
            vm.prank(producer);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidRecipient.selector, bad[i]));
            core.proposeCustodyTransfer(id, bad[i]);
        }
    }

    function test_Propose_SuspendedOrExpiredRecipientReverts() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        reg.suspendParticipant(packager, keccak256("n"));
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidRecipient.selector, packager));
        core.proposeCustodyTransfer(id, packager);

        vm.prank(gov);
        reg.renewCredential(producer, CRED, "ipfs://c", validUntil + 400 days);
        vm.prank(gov);
        reg.renewCredential(packager2, CRED, "ipfs://c", uint64(block.timestamp + 1 days));
        vm.warp(block.timestamp + 2 days);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidRecipient.selector, packager2));
        core.proposeCustodyTransfer(id, packager2);
    }

    // ------------------------------------------------- pending transfer rules
    function test_Propose_SecondProposalWhilePendingReverts() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.TransferPending.selector, id));
        core.proposeCustodyTransfer(id, packager2);
        assertEq(core.getBatch(id).pendingCustodian, packager);
    }

    function test_Accept_OnlyProposedRecipient() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        address[5] memory callers = [packager2, producer, producer2, auditor, mallory];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotPendingRecipient.selector, id, callers[i]));
            core.acceptCustodyTransfer(id);
        }
        assertEq(core.getBatch(id).custodian, producer);
    }

    function test_Accept_NoPendingReverts() public {
        bytes32 id = _newBatch();
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
    }

    function test_Accept_RepeatedAcceptReverts() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(packager);
        core.acceptCustodyTransfer(id);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
    }

    function test_Accept_ProposalExpires_BoundaryExact() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.warp(block.timestamp + TTL); // exactly at TTL: still acceptable
        vm.prank(packager);
        core.acceptCustodyTransfer(id);
        assertEq(core.getBatch(id).custodian, packager);
    }

    function test_Accept_AfterTTLReverts() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.warp(block.timestamp + TTL + 1);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ProposalExpired.selector, id));
        core.acceptCustodyTransfer(id);
        assertEq(core.getBatch(id).custodian, producer);
    }

    function test_Propose_ReplacesExpiredProposal() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.warp(block.timestamp + TTL + 1);
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.CustodyTransferCancelled(id, producer, packager, producer);
        _propose(id, producer, packager2);
        assertEq(core.getBatch(id).pendingCustodian, packager2);
        // the old recipient can no longer accept
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotPendingRecipient.selector, id, packager));
        core.acceptCustodyTransfer(id);
    }

    function test_Accept_RecipientBecameInactiveReverts() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(gov);
        reg.suspendParticipant(packager, keccak256("n"));
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidRecipient.selector, packager));
        core.acceptCustodyTransfer(id);
    }

    function test_Accept_CustodianBecameInactiveReverts() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(gov);
        reg.revokeRole(PRODUCER_ROLE, producer);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveHolder.selector, producer));
        core.acceptCustodyTransfer(id);
    }

    // ----------------------------------------------------------- cancel
    function test_Cancel_ByCustodianAndByRecipient() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.CustodyTransferCancelled(id, producer, packager, producer);
        vm.prank(producer);
        core.cancelCustodyTransfer(id);
        assertEq(core.getBatch(id).pendingCustodian, address(0));

        _propose(id, producer, packager);
        vm.prank(packager); // recipient declines
        core.cancelCustodyTransfer(id);
        assertEq(core.getBatch(id).pendingCustodian, address(0));
        assertEq(core.getBatch(id).custodian, producer);
    }

    function test_Cancel_StrangerReverts_NothingPendingReverts() public {
        bytes32 id = _newBatch();
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.cancelCustodyTransfer(id);
        _propose(id, producer, packager);
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, mallory));
        core.cancelCustodyTransfer(id);
        vm.prank(packager2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, packager2));
        core.cancelCustodyTransfer(id);
        assertEq(core.getBatch(id).pendingCustodian, packager);
    }

    function test_Cancel_SuspendedCustodianCanStillCancel() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(gov);
        reg.suspendParticipant(producer, keccak256("n"));
        vm.prank(producer);
        core.cancelCustodyTransfer(id);
        assertEq(core.getBatch(id).pendingCustodian, address(0));
    }

    function test_Cancel_ThenOldRecipientCannotAccept() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(producer);
        core.cancelCustodyTransfer(id);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
    }

    // ------------------------------------------- status interplay / bypass
    function test_Propose_BlockedWhenLabFailed() public {
        bytes32 id = _newBatch();
        _labFail(id);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, IProvenanceCore.Status.LabFailed));
        core.proposeCustodyTransfer(id, packager);
    }

    function test_PendingProposalIsClearedWhenLabFails() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.CustodyTransferCancelled(id, producer, packager, lab);
        _labFail(id);
        assertEq(core.getBatch(id).pendingCustodian, address(0));
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
    }

    function test_PendingProposalSurvivesLabPass() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        _labPass(id);
        assertEq(core.getBatch(id).pendingCustodian, packager);
        vm.prank(packager);
        core.acceptCustodyTransfer(id);
        assertEq(core.getBatch(id).custodian, packager);
    }

    // ------------------------------------------------------------- pause
    function test_Pause_BlocksAllCustodyOperations() public {
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(gov);
        core.pause();
        vm.prank(producer);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.proposeCustodyTransfer(id, packager2);
        vm.prank(packager);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.acceptCustodyTransfer(id);
        vm.prank(producer);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.cancelCustodyTransfer(id);
    }

    // ------------------------------------------------------------ fuzzing
    function testFuzz_NonCustodianCannotPropose(address caller, address to) public {
        vm.assume(caller != producer);
        bytes32 id = _newBatch();
        vm.prank(caller);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, caller));
        core.proposeCustodyTransfer(id, to);
    }

    function testFuzz_NonRecipientCannotAccept(address caller) public {
        vm.assume(caller != packager);
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.prank(caller);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotPendingRecipient.selector, id, caller));
        core.acceptCustodyTransfer(id);
    }

    function testFuzz_ProposalWindow(uint64 elapsed) public {
        elapsed = uint64(bound(elapsed, 0, 30 days));
        bytes32 id = _newBatch();
        _propose(id, producer, packager);
        vm.warp(block.timestamp + elapsed);
        vm.prank(packager);
        if (elapsed > TTL) {
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.ProposalExpired.selector, id));
            core.acceptCustodyTransfer(id);
            assertEq(core.getBatch(id).custodian, producer);
        } else {
            core.acceptCustodyTransfer(id);
            assertEq(core.getBatch(id).custodian, packager);
        }
    }
}
