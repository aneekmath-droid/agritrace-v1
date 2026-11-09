// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title HoneySupplyChain
 * @dev A self-contained supply chain tracking contract for honey batches.
 * Designed for hackathon projects and quick Remix IDE deployment.
 */
contract HoneySupplyChain {

    // --- Enums ---
    enum Status { Harvested, LabTested, Packaged }
    enum Role { None, Beekeeper, Inspector, Packager }

    // --- Structs ---
    struct HoneyBatch {
        uint256 batchId;
        string origin;           // Location, apiary info, or geolocation string
        uint256 weightGrams;     // Batch weight in grams
        uint256 harvestTimestamp;// Time when batch was logged
        Status status;           // Harvested -> LabTested -> Packaged
        address beekeeper;       // Beekeeper who logged the harvest
        address inspector;       // Inspector who tested the batch
        address packager;        // Packager who sealed the batch
        bool isCertified;        // Quality assurance pass/fail
        string labReportHash;    // IPFS hash/URI of lab results
    }

    // --- State Variables ---
    address public owner;
    uint256 public batchCount;

    mapping(uint256 => HoneyBatch) public batches;
    mapping(address => Role) public userRoles;

    // --- Events ---
    event RoleAssigned(address indexed account, Role role);
    event BatchLogged(uint256 indexed batchId, address indexed beekeeper, string origin, uint256 weightGrams);
    event BatchCertified(uint256 indexed batchId, address indexed inspector, bool certified, string labReportHash);
    event BatchPackaged(uint256 indexed batchId, address indexed packager);

    // --- Modifiers ---
    modifier onlyOwner() {
        require(msg.sender == owner, "SupplyChain: Only owner can perform this action");
        _;
    }

    modifier onlyRole(Role _requiredRole) {
        require(
            userRoles[msg.sender] == _requiredRole || msg.sender == owner,
            "SupplyChain: Sender does not have required role"
        );
        _;
    }

    modifier batchExists(uint256 _batchId) {
        require(_batchId > 0 && _batchId <= batchCount, "SupplyChain: Batch does not exist");
        _;
    }

    // --- Constructor ---
    constructor() {
        owner = msg.sender;
    }

    // --- Role Management ---

    /**
     * @dev Assign roles to participants in the supply chain.
     * Roles: 1 = Beekeeper, 2 = Inspector, 3 = Packager
     */
    function assignRole(address _account, Role _role) external onlyOwner {
        require(_account != address(0), "SupplyChain: Invalid address");
        userRoles[_account] = _role;
        emit RoleAssigned(_account, _role);
    }

    // --- Core Functions ---

    /**
     * @dev Step 1: Beekeeper logs a new harvest batch.
     */
    function logBatch(string calldata _origin, uint256 _weightGrams) 
        external 
        onlyRole(Role.Beekeeper) 
        returns (uint256) 
    {
        require(bytes(_origin).length > 0, "SupplyChain: Origin required");
        require(_weightGrams > 0, "SupplyChain: Weight must be greater than zero");

        batchCount++;

        batches[batchCount] = HoneyBatch({
            batchId: batchCount,
            origin: _origin,
            weightGrams: _weightGrams,
            harvestTimestamp: block.timestamp,
            status: Status.Harvested,
            beekeeper: msg.sender,
            inspector: address(0),
            packager: address(0),
            isCertified: false,
            labReportHash: ""
        });

        emit BatchLogged(batchCount, msg.sender, _origin, _weightGrams);
        return batchCount;
    }

    /**
     * @dev Step 2: Inspector tests and certifies/rejects the batch.
     */
    function certifyBatch(
        uint256 _batchId,
        bool _isCertified,
        string calldata _labReportHash
    ) 
        external 
        onlyRole(Role.Inspector) 
        batchExists(_batchId) 
    {
        HoneyBatch storage batch = batches[_batchId];

        require(batch.status == Status.Harvested, "SupplyChain: Batch must be in Harvested status");

        batch.inspector = msg.sender;
        batch.isCertified = _isCertified;
        batch.labReportHash = _labReportHash;
        batch.status = Status.LabTested;

        emit BatchCertified(_batchId, msg.sender, _isCertified, _labReportHash);
    }

    /**
     * @dev Step 3: Packager seals and marks the batch as packaged.
     */
    function packageBatch(uint256 _batchId) 
        external 
        onlyRole(Role.Packager) 
        batchExists(_batchId) 
    {
        HoneyBatch storage batch = batches[_batchId];

        require(batch.status == Status.LabTested, "SupplyChain: Batch must be LabTested first");
        require(batch.isCertified, "SupplyChain: Cannot package uncertified/failed batch");

        batch.packager = msg.sender;
        batch.status = Status.Packaged;

        emit BatchPackaged(_batchId, msg.sender);
    }

    // --- View Functions ---

    /**
     * @dev Returns full details of a given honey batch.
     */
    function getBatch(uint256 _batchId) 
        external 
        view 
        batchExists(_batchId) 
        returns (HoneyBatch memory) 
    {
        return batches[_batchId];
    }
}