// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;


import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/introspection/ERC165.sol";

interface INewRetherSC {
    function migrateToNewContract(address _user, uint256 _amount) external;
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}

contract Rether is ERC20, ERC20Permit, Ownable, Pausable, ReentrancyGuard, ERC165  {
    // Parameters
    uint256 private constant MAX_SUPPLY = 10_000_000 * 1e6; // 10M USDT * 10^6 decimals
    uint256 public basisPointsRate = 0; // Default fee: 0%
    uint256 public maximumFee = 20; // Max fee: 0.2%

    // Blacklist
    mapping(address => bool) private _blacklisted;
    event Blacklisted(address indexed _user);
    event UnBlacklisted(address indexed _user);

    // Deprecation
    bool public deprecated;
    address public newContract;
    event Deprecate(address indexed _newContract);
    address public oldContract;
    uint256 public totalMigrated;
    event NewContractInitialized(address indexed oldContract, uint256 timestamp);
    event TokensMigrated(address indexed user, uint256 amount, uint256 timestamp);
    address public newContractAddress;
    uint256 public deprecateTimestamp;
    uint256 public constant MIGRATE_DELAY = 1 days;


    constructor()
        ERC20("Rethe", "RUST")
        ERC20Permit("Rether")
        Ownable(msg.sender)
    {
        _mint(msg.sender, 10_000 * 1e6); // Initial supply: 10K USDT
    }

    // Override decimals to match USDT (6)
    function decimals() public view virtual override returns (uint8) {
        return 6;
    }

    // Blacklist functions
    function addBlackList(address _evilUser) external onlyOwner {
        _blacklisted[_evilUser] = true;
        emit Blacklisted(_evilUser);
    }

    function removeBlackList(address _clearedUser) external onlyOwner {
        _blacklisted[_clearedUser] = false;
        emit UnBlacklisted(_clearedUser);
    }

    function isBlackListed(address _user) external view returns (bool) {
        return _blacklisted[_user];
    }

    // Fee management
    function setParams(uint256 newBasisPoints, uint256 newMaxFee) external onlyOwner {
        require(newBasisPoints < 20, "Fee too high");
        require(newMaxFee < 50, "Max fee too high");
        basisPointsRate = newBasisPoints;
        maximumFee = newMaxFee;
    }

    // Centralized mint/burn
    function issue(uint256 amount) external onlyOwner nonReentrant {
        require(totalSupply() + amount <= MAX_SUPPLY, "Exceeds max supply");
        _mint(msg.sender, amount);
    }

    function redeem(uint256 amount) external onlyOwner nonReentrant {
        _burn(msg.sender, amount);
    }

    // Destroy blacklisted funds
    function destroyBlackFunds(address _blackListedUser) external onlyOwner nonReentrant {
        require(_blacklisted[_blackListedUser], "User not blacklisted");
        uint256 balance = balanceOf(_blackListedUser);
        _burn(_blackListedUser, balance);
    }

    // Pausable functions
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    

    // Override transfer/transferFrom with blacklist and fee logic
    function transfer(address to, uint256 value) public virtual override whenNotPaused nonReentrant returns (bool) {
        require(!_blacklisted[msg.sender] && !_blacklisted[to], "Address blacklisted");

        if (basisPointsRate > 0) {
            uint256 fee = (value * basisPointsRate) / 10000;
            require(fee <= (value * maximumFee) / 10000, "Fee exceeds maximum");
            super.transfer(owner(), fee);
            _transfer(msg.sender, to, value - fee);
        } else {
            _transfer(msg.sender, to, value);
        }
        return true;
    }

    function transferFrom(address from, address to, uint256 value) public virtual override whenNotPaused nonReentrant returns (bool) {
        require(!_blacklisted[from] && !_blacklisted[to], "Address blacklisted");

        if (basisPointsRate > 0) {
            uint256 fee = (value * basisPointsRate) / 10000;
            require(fee <= (value * maximumFee) / 10000, "Fee exceeds maximum");
            super.transferFrom(from, owner(), fee);
            _transfer(from, to, value - fee);
        } else {
            _transfer(from, to, value);
        }
        return true;
    }

    // Override _update for pausable compatibility
    function _update(address from, address to, uint256 value) internal virtual override(ERC20) {
        super._update(from, to, value);
    }

    // Deprecation
    function deprecate(address _newContract) external onlyOwner {
        require(!deprecated, "Already deprecated");
        require(_newContract != address(0), "Invalid new contract");

        require(
            INewRetherSC(_newContract).supportsInterface(type(INewRetherSC).interfaceId),
            "New contract missing migrateToNewContract"
        );
        deprecated = true;
        newContract = _newContract;
        emit Deprecated(_newContract, block.timestamp);
    }

    // --- Sự kiện thông báo ---
    event Deprecated(address indexed newContract, uint256 timestamp);
    event MigrationStarted(address indexed user, uint256 amount, uint256 timestamp);
    event Migrated(address indexed user, uint256 amount, uint256 timestamp);
    event MigrationFailed(address indexed user, uint256 amount, string reason);

    function migrate(address _user, uint256 _amount) external onlyOwner {
        require(!deprecated, "Already deprecated");
        require(block.timestamp >= deprecateTimestamp + MIGRATE_DELAY, "Timelock not expired");
        require(newContractAddress != address(0), "New contract not set");
        require(balanceOf(_user) >= _amount, "Insufficient balance");

        emit MigrationStarted(_user, _amount, block.timestamp);

        try INewRetherSC(newContractAddress).migrateToNewContract(_user, _amount) {
            _burn(_user, _amount);
            emit Migrated(_user, _amount, block.timestamp);
        } catch (bytes memory reason) {
            emit MigrationFailed(_user, _amount, string(reason));
            revert("Migration failed");
        }
    }

    // Hàm cho phép người dùng tự migrate (an toàn)
    function userMigrate(uint256 _amount) external nonReentrant {
        // 1. Kiểm tra hợp đồng đã deprecated và hết timelock
        require(deprecated, "Contract not deprecated");
        require(block.timestamp >= deprecateTimestamp + MIGRATE_DELAY, "Timelock not expired");
        require(newContractAddress != address(0), "New contract not set");

        // 2. Kiểm tra số dư của người dùng (tránh vượt quá balance)
        uint256 userBalance = balanceOf(msg.sender);
        require(_amount <= userBalance, "Amount exceeds user balance");

        // 3. Kiểm tra tổng cung còn lại (tránh vượt quá totalSupply)
        require(_amount <= totalSupply(), "Amount exceeds total supply");

        // 4. Phát sự kiện bắt đầu migrate
        emit MigrationStarted(msg.sender, _amount, block.timestamp);

        // 5. Burn token cũ
        _burn(msg.sender, _amount);

        // 6. Gọi hàm migrateToNewContract trong hợp đồng mới
        try INewRetherSC(newContractAddress).migrateToNewContract(msg.sender, _amount) {
            emit Migrated(msg.sender, _amount, block.timestamp);
        } catch (bytes memory reason) {
            // 7. Nếu migrate thất bại, hoàn trả token cũ (revert burn)
            _mint(msg.sender, _amount);
            emit MigrationFailed(msg.sender, _amount, string(reason));
            revert("Migration failed");
        }
    }

    function userMigrateAll() external nonReentrant {
        uint256 userBalance = balanceOf(msg.sender);
        require(userBalance > 0, "No balance to migrate");

        require(deprecated, "Contract not deprecated");
        require(block.timestamp >= deprecateTimestamp + MIGRATE_DELAY, "Timelock not expired");

        emit MigrationStarted(msg.sender, userBalance, block.timestamp);
        _burn(msg.sender, userBalance);

        try INewRetherSC(newContractAddress).migrateToNewContract(msg.sender, userBalance) {
            emit Migrated(msg.sender, userBalance, block.timestamp);
        } catch (bytes memory reason) {
            _mint(msg.sender, userBalance); // Hoàn trả token cũ
            emit MigrationFailed(msg.sender, userBalance, string(reason));
            revert("Migration failed");
        }
    }


    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return
            interfaceId == type(INewRetherSC).interfaceId ||
            super.supportsInterface(interfaceId);
    }

    // Hàm migrateToNewContract: Chỉ hợp đồng cũ gọi được
    function migrateToNewContract(address _user, uint256 _amount) external nonReentrant {
        require(msg.sender == oldContract, "Only old contract can call");
        require(_amount > 0, "Amount must be greater than 0");

        _mint(_user, _amount);
        totalMigrated += _amount;

        emit TokensMigrated(_user, _amount, block.timestamp);
    }



}