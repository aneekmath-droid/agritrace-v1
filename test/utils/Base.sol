// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IdentityRegistry} from "../../src/core/IdentityRegistry.sol";
import {ProvenanceCore} from "../../src/core/ProvenanceCore.sol";
import {IProvenanceCore} from "../../src/interfaces/IProvenanceCore.sol";

/// @dev Shared fixture: governance + registry + core + one or two accounts per role.
abstract contract Base is Test {
    IdentityRegistry internal reg;
    ProvenanceCore internal core;

    address internal gov = makeAddr("governance");
    address internal producer = makeAddr("producer");
    address internal producer2 = makeAddr("producer2");
    address internal lab = makeAddr("lab");
    address internal lab2 = makeAddr("lab2");
    address internal packager = makeAddr("packager");
    address internal packager2 = makeAddr("packager2");
    address internal auditor = makeAddr("auditor");
    address internal auditor2 = makeAddr("auditor2");
    address internal consumer = makeAddr("consumer"); // unregistered
    address internal mallory = makeAddr("mallory");   // unregistered attacker

    bytes32 internal constant HONEY = keccak256("HONEY");
    bytes32 internal constant SAFFRON = keccak256("SAFFRON");
    bytes32 internal constant CRED = keccak256("credential");
    bytes32 internal constant ORIGIN = keccak256("origin-record");
    string internal constant URI = "ipfs://bafyexample";
    uint256 internal constant MASS = 50_000_000; // 50 kg in mg

    uint64 internal validUntil;

    // cached so tests never make an external call between vm.prank and the call under test
    bytes32 internal PRODUCER_ROLE;
    bytes32 internal LAB_ROLE;
    bytes32 internal PACKAGER_ROLE;
    bytes32 internal AUDITOR_ROLE;
    uint256 internal MAX_MASS;

    function setUp() public virtual {
        vm.warp(1_800_000_000);
        validUntil = uint64(block.timestamp + 365 days);
        reg = new IdentityRegistry(1 days, gov);
        core = new ProvenanceCore(reg);
        PRODUCER_ROLE = reg.PRODUCER_ROLE();
        LAB_ROLE = reg.LAB_ROLE();
        PACKAGER_ROLE = reg.PACKAGER_ROLE();
        AUDITOR_ROLE = reg.AUDITOR_ROLE();
        MAX_MASS = core.MAX_MASS_MG();

        _onboard(producer, reg.PRODUCER_ROLE());
        _onboard(producer2, reg.PRODUCER_ROLE());
        _onboard(lab, reg.LAB_ROLE());
        _onboard(lab2, reg.LAB_ROLE());
        _onboard(packager, reg.PACKAGER_ROLE());
        _onboard(packager2, reg.PACKAGER_ROLE());
        _onboard(auditor, reg.AUDITOR_ROLE());
        _onboard(auditor2, reg.AUDITOR_ROLE());
    }

    function _onboard(address who, bytes32 role) internal {
        vm.startPrank(gov);
        reg.registerParticipant(who, CRED, "ipfs://cred", validUntil);
        reg.grantRole(role, who);
        vm.stopPrank();
    }

    /// @dev Registers a honey batch for `who` using its next nonce.
    function _newBatch(address who) internal returns (bytes32 id) {
        uint64 n = core.nextNonce(who);
        vm.prank(who);
        id = core.registerBatch(HONEY, MASS, n, ORIGIN, URI);
    }

    function _newBatch() internal returns (bytes32) {
        return _newBatch(producer);
    }

    function _status(bytes32 id) internal view returns (IProvenanceCore.Status) {
        return core.getBatch(id).status;
    }

    uint256 internal _ctr;

    function _fresh(string memory tag) internal returns (bytes32) {
        return keccak256(abi.encode(tag, ++_ctr));
    }

    /// @dev Laboratory `who` records a result with a fresh sample id and report digest.
    function _lab(address who, bytes32 id, bool passed) internal {
        bytes32 sample = _fresh("sample");
        bytes32 digest = _fresh("report");
        vm.prank(who);
        core.submitLabResult(id, sample, passed, digest, "ipfs://report");
    }

    function _labPass(bytes32 id) internal {
        _lab(lab, id, true);
    }

    function _labFail(bytes32 id) internal {
        _lab(lab, id, false);
    }

    function _transfer(bytes32 id, address from, address to) internal {
        vm.prank(from);
        core.proposeCustodyTransfer(id, to);
        vm.prank(to);
        core.acceptCustodyTransfer(id);
    }

    function _package(bytes32 id) internal {
        vm.prank(packager);
        core.packageBatch(id, keccak256("seal"));
    }

    /// @dev Registers a batch and drives it to Packaged held by `packager`.
    function _packagedBatch() internal returns (bytes32 id) {
        id = _newBatch();
        _labPass(id);
        _transfer(id, producer, packager);
        _package(id);
    }
}
