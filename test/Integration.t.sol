// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./utils/Base.sol";
import {IProvenanceCore} from "../src/interfaces/IProvenanceCore.sol";
import {IdentityRegistry} from "../src/core/IdentityRegistry.sol";
import {ProvenanceCore} from "../src/core/ProvenanceCore.sol";
import {Deploy} from "../script/Deploy.s.sol";

/// @notice End-to-end scenarios across IdentityRegistry + ProvenanceCore.
contract IntegrationTest is Base {
    // ---------------------------------------------------------- deployment
    function test_DeployScript_WiresContractsInOrder() public {
        Deploy d = new Deploy();
        (IdentityRegistry r, ProvenanceCore c) = d.deploy(gov, 2 days);
        assertEq(r.defaultAdmin(), gov);
        assertEq(r.defaultAdminDelay(), 2 days);
        assertEq(address(c.registry()), address(r));
        assertFalse(c.paused());
        // freshly deployed: nobody holds any operational role
        assertFalse(r.hasRole(r.PRODUCER_ROLE(), gov));
    }

    function test_DeployScript_RejectsBadGovernanceConfiguration() public {
        Deploy d = new Deploy();
        vm.expectRevert(); // zero governance
        d.deploy(address(0), 1 days);
        vm.expectRevert(); // delay below minimum
        d.deploy(gov, 1 hours);
    }

    // ----------------------------------- cooperative honey supply chain
    /// @dev Honey cooperative in West Bengal: producer -> lab -> packager -> consumer, with a complaint.
    function test_Scenario_HoneyCooperative_EndToEnd() public {
        // 1. producer registers a 120 kg honey batch (120,000,000 mg)
        vm.prank(producer);
        bytes32 id = core.registerBatch(HONEY, 120_000_000, 0, keccak256("apiary-record"), "ipfs://apiary");

        // 2. accredited lab passes it
        _labPass(id);
        // 3. producer hands custody to the packager (two-step)
        _transfer(id, producer, packager);
        // 4. packager seals it; consumer verifies via QR -> batchId
        _package(id);
        (bool exists, IProvenanceCore.Status st, address cust, bool ok) = core.verifyBatch(id);
        assertTrue(exists && ok);
        assertEq(uint8(st), uint8(IProvenanceCore.Status.Packaged));
        assertEq(cust, packager);

        // 5. a consumer files a complaint: nothing changes on-chain status
        vm.prank(consumer);
        uint64 cid = core.fileComplaint(id, keccak256("photo-of-label"), "ipfs://complaint");
        (,,, ok) = core.verifyBatch(id);
        assertTrue(ok);

        // 6. auditor accepts the complaint; batch is held
        vm.prank(auditor);
        core.openDispute(id, cid, keccak256("accept"), "ipfs://accept");
        (,,, ok) = core.verifyBatch(id);
        assertFalse(ok);

        // 7. a second auditor dismisses after investigation; batch returns to Packaged
        vm.prank(auditor2);
        core.resolveDispute(id, IProvenanceCore.Resolution.Dismissed, keccak256("dismiss"), "ipfs://dismiss");
        (,,, ok) = core.verifyBatch(id);
        assertTrue(ok);

        // evidence log: lab report + dispute-open finding + resolution finding
        assertEq(core.evidenceCount(id), 3);
        assertEq(uint8(core.getEvidence(id, 0).kind), uint8(IProvenanceCore.EvidenceKind.LabReport));
        assertEq(uint8(core.getEvidence(id, 1).kind), uint8(IProvenanceCore.EvidenceKind.AuditorFinding));
        assertEq(uint8(core.getEvidence(id, 2).kind), uint8(IProvenanceCore.EvidenceKind.AuditorFinding));
        assertEq(core.getEvidence(id, 2).issuer, auditor2);
    }

    function test_Scenario_Recall_EndToEnd() public {
        bytes32 id = _packagedBatch();
        vm.prank(consumer);
        uint64 cid = core.fileComplaint(id, keccak256("lab-retest-by-buyer"), "ipfs://buyer-lab");
        vm.prank(auditor);
        core.openDispute(id, cid, keccak256("accept"), "ipfs://accept");
        vm.prank(auditor2);
        core.resolveDispute(id, IProvenanceCore.Resolution.Recalled, keccak256("recall"), "ipfs://recall");

        (, IProvenanceCore.Status st,, bool ok) = core.verifyBatch(id);
        assertEq(uint8(st), uint8(IProvenanceCore.Status.Recalled));
        assertFalse(ok);
        assertEq(uint8(core.getComplaint(cid).state), uint8(IProvenanceCore.ComplaintState.Upheld));
        // custody holder cannot move or repackage it
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, IProvenanceCore.Status.Recalled));
        core.proposeCustodyTransfer(id, packager2);
    }

    function test_Scenario_CommoditiesShareCoreWithoutCrossEffects() public {
        vm.startPrank(producer);
        bytes32 honey = core.registerBatch(HONEY, 10_000_000, 0, ORIGIN, URI);
        bytes32 saffron = core.registerBatch(SAFFRON, 500, 1, ORIGIN, URI); // 0.5 g
        vm.stopPrank();
        _labPass(honey);
        _labFail(saffron);
        assertEq(uint8(_status(honey)), uint8(IProvenanceCore.Status.LabTested));
        assertEq(uint8(_status(saffron)), uint8(IProvenanceCore.Status.LabFailed));
        assertEq(core.getBatch(saffron).commodityId, SAFFRON);
        // a hold on one batch leaves the other untouched
        vm.prank(auditor);
        core.suspendBatch(saffron, keccak256("f"), "ipfs://f");
        assertEq(uint8(_status(honey)), uint8(IProvenanceCore.Status.LabTested));
    }

    // -------------------------------------- governance and emergency flows
    function test_Scenario_GovernanceRotationMidLifecycle() public {
        bytes32 id = _newBatch();
        address newGov = makeAddr("newGovernance");
        vm.prank(gov);
        reg.beginDefaultAdminTransfer(newGov);
        vm.warp(block.timestamp + 1 days + 1);
        vm.prank(newGov);
        reg.acceptDefaultAdminTransfer();
        // batch lifecycle continues unaffected
        _labPass(id);
        // old governance cannot pause; new one can
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotGovernance.selector, gov));
        core.pause();
        vm.prank(newGov);
        core.pause();
        assertTrue(core.paused());
    }

    function test_Scenario_PauseFreezesThenResumesWithStateIntact() public {
        bytes32 id = _newBatch();
        _labPass(id);
        vm.prank(gov);
        core.pause();
        vm.prank(producer);
        vm.expectRevert();
        core.proposeCustodyTransfer(id, packager);
        vm.prank(gov);
        core.unpause();
        _transfer(id, producer, packager);
        _package(id);
        assertEq(uint8(_status(id)), uint8(IProvenanceCore.Status.Packaged));
    }

    function test_Scenario_CompromisedLabIsCutOffImmediately() public {
        bytes32 a = _newBatch();
        bytes32 b = _newBatch();
        _lab(lab, a, true);
        vm.prank(gov);
        reg.suspendParticipant(lab, keccak256("key-compromise"));
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, lab, LAB_ROLE));
        core.submitLabResult(b, keccak256("s"), true, keccak256("d"), "ipfs://x");
        // honest consequence: results the lab already filed remain in the log; auditors must dispute them
        assertEq(core.evidenceCount(a), 1);
        vm.prank(auditor);
        core.openDispute(a, 0, keccak256("distrust-lab-results"), "ipfs://f");
        vm.prank(auditor2);
        core.resolveDispute(a, IProvenanceCore.Resolution.RetestRequired, keccak256("retest"), "ipfs://f");
        _lab(lab2, a, true);
        assertEq(uint8(_status(a)), uint8(IProvenanceCore.Status.LabTested));
    }

    /// @dev Documents residual risk D-030: there is no governance override of custody.
    function test_Scenario_LostCustodianKeyStrandsBatch_DocumentedLimitation() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        reg.suspendParticipant(producer, keccak256("lost-key"));
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, gov));
        core.proposeCustodyTransfer(id, packager);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveHolder.selector, producer));
        core.proposeCustodyTransfer(id, packager);
        assertEq(core.getBatch(id).custodian, producer);
    }

    // ------------------------------------------------ cross-instance isolation
    function test_TwoCoreDeploymentsAreIsolated() public {
        ProvenanceCore other = new ProvenanceCore(reg);
        bytes32 idHere = _newBatch();
        vm.prank(producer);
        bytes32 idThere = other.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
        assertTrue(idHere != idThere);
        assertFalse(other.batchExists(idHere));
        assertFalse(core.batchExists(idThere));
    }
}
