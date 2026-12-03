// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/YieldFarmingPool.sol";
import "../src/MockToken.sol";

contract YieldFarmingPoolTest is Test {
    YieldFarmingPool public yieldFarmingPool;
    MockToken public rewardToken;
    MockToken public stakingToken1;
    MockToken public stakingToken2;

    address public owner;
    address public user1;
    address public user2;
    address public user3;

    bytes32 public poolId1;
    bytes32 public poolId2;

    uint256 public constant INITIAL_SUPPLY = 1000000 * 10 ** 18;
    uint256 public constant REWARD_RATE = 1 * 10 ** 16; // 0.01 tokens por segundo

    function setUp() public {
        owner = address(this);
        user1 = makeAddr("user1");
        user2 = makeAddr("user2");
        user3 = makeAddr("user3");

        rewardToken = new MockToken("Reward Token", "RWD", INITIAL_SUPPLY);
        stakingToken1 = new MockToken("Staking Token 1", "STK1", INITIAL_SUPPLY);
        stakingToken2 = new MockToken("Staking Token 2", "STK2", INITIAL_SUPPLY);

        yieldFarmingPool = new YieldFarmingPool(address(rewardToken));

        stakingToken1.transfer(user1, 10000 * 10 ** 18);
        stakingToken1.transfer(user2, 10000 * 10 ** 18);
        stakingToken2.transfer(user1, 10000 * 10 ** 18);
        stakingToken2.transfer(user3, 10000 * 10 ** 18);

        rewardToken.transfer(address(yieldFarmingPool), 500000 * 10 ** 18);

        poolId1 = yieldFarmingPool.createPool(address(stakingToken1), REWARD_RATE);
        poolId2 = yieldFarmingPool.createPool(address(stakingToken2), REWARD_RATE * 2);

        vm.startPrank(user1);
        stakingToken1.approve(address(yieldFarmingPool), type(uint256).max);
        stakingToken2.approve(address(yieldFarmingPool), type(uint256).max);
        vm.stopPrank();

        vm.startPrank(user2);
        stakingToken1.approve(address(yieldFarmingPool), type(uint256).max);
        vm.stopPrank();

        vm.startPrank(user3);
        stakingToken2.approve(address(yieldFarmingPool), type(uint256).max);
        vm.stopPrank();
    }

    function testCreatePool() public view {
        (address token1,, uint256 rewardRate1,,, bool isActive1) = yieldFarmingPool.pools(poolId1);
        (address token2,, uint256 rewardRate2,,, bool isActive2) = yieldFarmingPool.pools(poolId2);

        assertTrue(isActive1);
        assertTrue(isActive2);
        assertEq(token1, address(stakingToken1));
        assertEq(token2, address(stakingToken2));
        assertEq(rewardRate1, REWARD_RATE);
        assertEq(rewardRate2, REWARD_RATE * 2);
    }

    function testPoolIdUniqueness() public {
        assertTrue(poolId1 != poolId2);

        vm.warp(block.timestamp + 1);
        bytes32 poolId3 = yieldFarmingPool.createPool(address(stakingToken1), REWARD_RATE);

        assertTrue(poolId1 != poolId3);
    }

    function testStake() public {
        uint256 stakeAmount = 1000 * 10 ** 18;

        vm.startPrank(user1);
        yieldFarmingPool.stake(poolId1, stakeAmount);
        vm.stopPrank();

        (uint256 amount,,) = yieldFarmingPool.userInfo(poolId1, user1);
        (, uint256 totalStaked,,,,) = yieldFarmingPool.pools(poolId1);

        assertEq(amount, stakeAmount);
        assertEq(totalStaked, stakeAmount);
    }

    function testStakeAndRewards() public {
        uint256 stakeAmount = 1000 * 10 ** 18;

        vm.startPrank(user1);
        yieldFarmingPool.stake(poolId1, stakeAmount);
        vm.stopPrank();

        vm.warp(block.timestamp + 100);

        uint256 pendingRewards = yieldFarmingPool.pendingRewards(poolId1, user1);
        assertGt(pendingRewards, 0);

        vm.startPrank(user1);
        yieldFarmingPool.claimRewards(poolId1);
        vm.stopPrank();

        assertGt(rewardToken.balanceOf(user1), 0);
    }

    function testWithdraw() public {
        uint256 stakeAmount = 1000 * 10 ** 18;
        uint256 withdrawAmount = 500 * 10 ** 18;

        vm.startPrank(user1);
        yieldFarmingPool.stake(poolId1, stakeAmount);

        vm.warp(block.timestamp + 100);

        yieldFarmingPool.withdraw(poolId1, withdrawAmount);
        vm.stopPrank();

        (uint256 amount,,) = yieldFarmingPool.userInfo(poolId1, user1);
        (, uint256 totalStaked,,,,) = yieldFarmingPool.pools(poolId1);

        assertEq(amount, stakeAmount - withdrawAmount);
        assertEq(totalStaked, stakeAmount - withdrawAmount);
        assertEq(stakingToken1.balanceOf(user1), 9000 * 10 ** 18 + withdrawAmount);
    }

    function testMultipleUsers() public {
        uint256 stakeAmount1 = 1000 * 10 ** 18;
        uint256 stakeAmount2 = 2000 * 10 ** 18;

        vm.startPrank(user1);
        yieldFarmingPool.stake(poolId1, stakeAmount1);
        vm.stopPrank();

        vm.startPrank(user2);
        yieldFarmingPool.stake(poolId1, stakeAmount2);
        vm.stopPrank();

        vm.warp(block.timestamp + 100);

        uint256 pending1 = yieldFarmingPool.pendingRewards(poolId1, user1);
        uint256 pending2 = yieldFarmingPool.pendingRewards(poolId1, user2);

        assertGt(pending1, 0);
        assertGt(pending2, 0);

        assertGt(pending2, pending1);
    }

    function testGetPoolEncodedData() public view {
        bytes memory encodedData = yieldFarmingPool.getPoolEncodedData(poolId1);

        assertEq(encodedData.length, 149);
    }

    function testGetUserHash() public view {
        bytes32 userHash = yieldFarmingPool.getUserHash(poolId1, user1);

        bytes32 userHash2 = yieldFarmingPool.getUserHash(poolId1, user2);
        assertTrue(userHash != userHash2);

        bytes32 userHashPool2 = yieldFarmingPool.getUserHash(poolId2, user1);
        assertTrue(userHash != userHashPool2);
    }

    function testUpdatePoolRewardRate() public {
        uint256 newRewardRate = REWARD_RATE * 2;

        yieldFarmingPool.updatePoolRewardRate(poolId1, newRewardRate);

        (,, uint256 rewardRate,,,) = yieldFarmingPool.pools(poolId1);
        assertEq(rewardRate, newRewardRate);
    }

    function testEmergencyWithdraw() public {
        stakingToken1.transfer(address(yieldFarmingPool), 1000 * 10 ** 18);

        uint256 balanceBefore = stakingToken1.balanceOf(owner);

        yieldFarmingPool.emergencyWithdraw(address(stakingToken1), 1000 * 10 ** 18);

        uint256 balanceAfter = stakingToken1.balanceOf(owner);
        assertEq(balanceAfter, balanceBefore + 1000 * 10 ** 18);
    }

    function test_RevertWhen_StakeUnknownPool() public {
        vm.prank(user1);
        vm.expectRevert("Pool is not active");
        yieldFarmingPool.stake(bytes32(0), 1 ether);
    }

    function test_RevertWhen_WithdrawMoreThanStaked() public {
        uint256 stakeAmount = 1000 * 10 ** 18;

        vm.startPrank(user1);
        yieldFarmingPool.stake(poolId1, stakeAmount);

        vm.expectRevert("Insufficient staked amount");
        yieldFarmingPool.withdraw(poolId1, stakeAmount + 1);
        vm.stopPrank();
    }

    function test_RevertWhen_ClaimNoRewards() public {
        vm.startPrank(user1);
        vm.expectRevert("No rewards to claim");
        yieldFarmingPool.claimRewards(poolId1);
        vm.stopPrank();
    }

    function testGetActivePools() public view {
        bytes32[] memory activePools = yieldFarmingPool.getActivePools();
        assertEq(activePools.length, 2);
        assertEq(activePools[0], poolId1);
        assertEq(activePools[1], poolId2);

        assertEq(yieldFarmingPool.getActivePoolsCount(), 2);
    }
}
