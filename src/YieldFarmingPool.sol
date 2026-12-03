// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../lib/openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import "../lib/openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import "../lib/openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
import "../lib/openzeppelin-contracts/contracts/access/Ownable.sol";

/// @title Yield Farming Pool
/// @notice ERC-20 staking pools that distribute a shared reward token.
/// @dev Each pool tracks its own reward rate and accumulated rewards per staked unit.
contract YieldFarmingPool is ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;

    /// @notice Pool configuration and reward checkpoint.
    struct Pool {
        address token; // Pool token
        uint256 totalStaked; // Total staked tokens
        uint256 rewardRate; // Reward rate per second
        uint256 lastUpdateTime; // Last time it was updated
        uint256 rewardPerTokenStored; // Accumulated reward per token
        bool isActive; // Whether the pool is active
    }

    /// @notice A user's staking position and reward checkpoint.
    struct UserInfo {
        uint256 amount; // Staked amount
        uint256 rewardDebt; // Reward debt
        uint256 lastClaimTime; // Last time rewards were claimed
    }

    /// @notice ERC-20 token paid out by every pool.
    IERC20 public immutable rewardToken;

    /// @notice Pool state keyed by pool ID.
    mapping(bytes32 => Pool) public pools;

    /// @notice Staking positions keyed by pool ID and account.
    mapping(bytes32 => mapping(address => UserInfo)) public userInfo;

    /// @notice Active pool IDs in creation order.
    bytes32[] public activePools;

    event PoolCreated(bytes32 indexed poolId, address indexed token, uint256 rewardRate);
    event Staked(bytes32 indexed poolId, address indexed user, uint256 amount);
    event Withdrawn(bytes32 indexed poolId, address indexed user, uint256 amount);
    event RewardClaimed(bytes32 indexed poolId, address indexed user, uint256 amount);
    event PoolUpdated(bytes32 indexed poolId, uint256 newRewardRate);

    /// @notice Sets the ERC-20 reward token and assigns ownership to the deployer.
    /// @param _rewardToken ERC-20 token used to pay rewards across all pools.
    constructor(address _rewardToken) Ownable(msg.sender) {
        require(_rewardToken != address(0), "Invalid reward token");
        rewardToken = IERC20(_rewardToken);
    }

    /// @notice Creates a staking pool at a positive initial reward rate.
    /// @dev The ID hashes the packed staking token, rate, block timestamp and chain ID.
    ///      Identical inputs at the same timestamp produce the same ID and revert on a duplicate.
    /// @param token ERC-20 token that users deposit in this pool.
    /// @param rewardRate Reward token base units emitted per second for the whole pool.
    /// @return poolId Identifier used to reference the pool.
    function createPool(address token, uint256 rewardRate) external onlyOwner returns (bytes32 poolId) {
        require(token != address(0), "Invalid token address");
        require(rewardRate > 0, "Reward rate must be positive");

        poolId = keccak256(abi.encodePacked(token, rewardRate, block.timestamp, block.chainid));

        require(pools[poolId].token == address(0), "Pool already exists");

        pools[poolId] = Pool({
            token: token,
            totalStaked: 0,
            rewardRate: rewardRate,
            lastUpdateTime: block.timestamp,
            rewardPerTokenStored: 0,
            isActive: true
        });

        activePools.push(poolId);

        emit PoolCreated(poolId, token, rewardRate);
    }

    /// @notice Deposits staking tokens and pays accrued rewards on an existing position.
    /// @param poolId Identifier of the active pool.
    /// @param amount Amount to deposit in staking token base units.
    function stake(bytes32 poolId, uint256 amount) external nonReentrant {
        Pool storage pool = pools[poolId];
        require(pool.isActive, "Pool is not active");
        require(amount > 0, "Amount must be positive");

        _updatePool(poolId);

        UserInfo storage user = userInfo[poolId][msg.sender];

        if (user.amount > 0) {
            uint256 pending = _calculatePendingRewards(poolId, msg.sender);
            if (pending > 0) {
                _safeRewardTransfer(msg.sender, pending);
                emit RewardClaimed(poolId, msg.sender, pending);
            }
        }

        IERC20(pool.token).safeTransferFrom(msg.sender, address(this), amount);

        user.amount += amount;
        user.rewardDebt = user.amount * pool.rewardPerTokenStored / 1e18;
        user.lastClaimTime = block.timestamp;

        pool.totalStaked += amount;

        emit Staked(poolId, msg.sender, amount);
    }

    /// @notice Withdraws part or all of a position and settles its accrued rewards.
    /// @param poolId Identifier of the pool that holds the position.
    /// @param amount Amount to withdraw in staking token base units.
    function withdraw(bytes32 poolId, uint256 amount) external nonReentrant {
        Pool storage pool = pools[poolId];
        UserInfo storage user = userInfo[poolId][msg.sender];

        require(user.amount >= amount, "Insufficient staked amount");

        _updatePool(poolId);

        uint256 pending = _calculatePendingRewards(poolId, msg.sender);
        if (pending > 0) {
            _safeRewardTransfer(msg.sender, pending);
            emit RewardClaimed(poolId, msg.sender, pending);
        }

        user.amount -= amount;
        user.rewardDebt = user.amount * pool.rewardPerTokenStored / 1e18;

        pool.totalStaked -= amount;

        IERC20(pool.token).safeTransfer(msg.sender, amount);

        emit Withdrawn(poolId, msg.sender, amount);
    }

    /// @notice Settles the caller's accrued rewards.
    /// @dev The payout is capped by the reward token balance held by the contract.
    /// @param poolId Identifier of the pool that holds the position.
    function claimRewards(bytes32 poolId) external nonReentrant {
        _updatePool(poolId);

        uint256 pending = _calculatePendingRewards(poolId, msg.sender);
        require(pending > 0, "No rewards to claim");

        UserInfo storage user = userInfo[poolId][msg.sender];
        user.rewardDebt = user.amount * pools[poolId].rewardPerTokenStored / 1e18;
        user.lastClaimTime = block.timestamp;

        _safeRewardTransfer(msg.sender, pending);

        emit RewardClaimed(poolId, msg.sender, pending);
    }

    /// @notice Changes the reward rate for an active pool.
    /// @dev Checkpoints accrual at the previous rate before storing the new rate.
    /// @param poolId Identifier of the active pool.
    /// @param newRewardRate Reward token base units emitted per second. Zero pauses accrual.
    function updatePoolRewardRate(bytes32 poolId, uint256 newRewardRate) external onlyOwner {
        Pool storage pool = pools[poolId];
        require(pool.isActive, "Pool is not active");

        _updatePool(poolId);
        pool.rewardRate = newRewardRate;

        emit PoolUpdated(poolId, newRewardRate);
    }

    /// @notice Returns accrued rewards for an account at the current block timestamp.
    /// @param poolId Identifier of the pool that holds the position.
    /// @param user Address whose position is queried.
    /// @return Amount accrued in reward token base units, before applying the payout cap.
    function pendingRewards(bytes32 poolId, address user) external view returns (uint256) {
        Pool storage pool = pools[poolId];
        UserInfo storage userInfoData = userInfo[poolId][user];

        uint256 rewardPerTokenStored = pool.rewardPerTokenStored;

        if (pool.totalStaked > 0) {
            uint256 timeElapsed = block.timestamp - pool.lastUpdateTime;
            uint256 rewards = timeElapsed * pool.rewardRate;
            rewardPerTokenStored += rewards * 1e18 / pool.totalStaked;
        }

        return userInfoData.amount * rewardPerTokenStored / 1e18 - userInfoData.rewardDebt;
    }

    /// @notice Returns a compact snapshot of the stored pool state.
    /// @param poolId Identifier of the pool to read.
    /// @return encodedData Packed address, four uint256 values and a bool, in Pool field order.
    function getPoolEncodedData(bytes32 poolId) external view returns (bytes memory encodedData) {
        Pool storage pool = pools[poolId];

        encodedData = abi.encodePacked(
            pool.token, pool.totalStaked, pool.rewardRate, pool.lastUpdateTime, pool.rewardPerTokenStored, pool.isActive
        );
    }

    /// @notice Derives a deterministic identifier for a user within a pool.
    /// @param poolId Identifier of the pool.
    /// @param user Address associated with the identifier.
    /// @return userHash Hash of the packed pool ID, address and YIELD_FARMING_USER suffix.
    function getUserHash(bytes32 poolId, address user) external pure returns (bytes32 userHash) {
        userHash = keccak256(abi.encodePacked(poolId, user, "YIELD_FARMING_USER"));
    }

    /// @dev Advances the pool checkpoint and accrues rewards while deposits are present.
    /// @param poolId Identifier of the pool to update.
    function _updatePool(bytes32 poolId) internal {
        Pool storage pool = pools[poolId];

        if (pool.totalStaked > 0) {
            uint256 timeElapsed = block.timestamp - pool.lastUpdateTime;
            uint256 rewards = timeElapsed * pool.rewardRate;
            pool.rewardPerTokenStored += rewards * 1e18 / pool.totalStaked;
        }

        pool.lastUpdateTime = block.timestamp;
    }

    /// @dev Projects the position's accrued rewards without writing pool state.
    /// @param poolId Identifier of the pool that holds the position.
    /// @param user Address whose position is queried.
    /// @return Accrued reward token base units after subtracting the position's reward debt.
    function _calculatePendingRewards(bytes32 poolId, address user) internal view returns (uint256) {
        Pool storage pool = pools[poolId];
        UserInfo storage userInfoData = userInfo[poolId][user];

        uint256 rewardPerTokenStored = pool.rewardPerTokenStored;

        if (pool.totalStaked > 0) {
            uint256 timeElapsed = block.timestamp - pool.lastUpdateTime;
            uint256 rewards = timeElapsed * pool.rewardRate;
            rewardPerTokenStored += rewards * 1e18 / pool.totalStaked;
        }

        return userInfoData.amount * rewardPerTokenStored / 1e18 - userInfoData.rewardDebt;
    }

    /// @dev Pays up to the available reward token balance.
    /// @param to Recipient of the reward tokens.
    /// @param amount Intended payout in reward token base units.
    function _safeRewardTransfer(address to, uint256 amount) internal {
        uint256 rewardBalance = rewardToken.balanceOf(address(this));
        if (amount > rewardBalance) {
            amount = rewardBalance;
        }
        if (amount > 0) {
            rewardToken.safeTransfer(to, amount);
        }
    }

    /// @notice Returns the number of registered active pools.
    /// @return Number of pool IDs in the active pool list.
    function getActivePoolsCount() external view returns (uint256) {
        return activePools.length;
    }

    /// @notice Returns the IDs of all active pools in creation order.
    /// @return Array of active pool identifiers.
    function getActivePools() external view returns (bytes32[] memory) {
        return activePools;
    }

    /// @notice Transfers ERC-20 tokens held by the contract to the owner.
    /// @dev This administrative withdrawal can transfer tokens held as staking principal.
    /// @param token ERC-20 token to withdraw.
    /// @param amount Amount to withdraw in that token's base units.
    function emergencyWithdraw(address token, uint256 amount) external onlyOwner {
        IERC20(token).safeTransfer(owner(), amount);
    }
}
