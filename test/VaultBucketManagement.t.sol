// SPDX-License-Identifier: LicenseRef-SkyAlpha-Proprietary
// © 2025 SkyAlpha Ventures LLC. All rights reserved. Use subject to LICENSE.txt.
// No claims against contributors: to the maximum extent permitted by applicable law, each contributor
// provides its contributions "AS IS", disclaims all warranties, and shall have no liability whatsoever
// for any damages arising from or relating to the Software or use.

pragma solidity ^0.8.18;

import {Test, console} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Vault} from "../src/Vault.sol";
import {Buffer} from "../src/Buffer.sol";
import {IVault} from "../src/interfaces/IVault.sol";
import {VaultBaseTest} from "./Vault.base.t.sol";

contract VaultBucketManagementTest is VaultBaseTest {
    
    function setUp() public override {
        super.setUp();
        
        // Give alice some funds in the vault to work with
        vm.startPrank(alice);
        vault.deposit(500 ether, alice);
        vm.stopPrank();
    }

    // Test bucket array management edge cases
    function test_BucketArrayManagement_RemoveLastBucket() public {
        // Move funds to multiple buckets
        vm.prank(keeper);
        vault.moveFromBuffer(100, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(200, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(300, 50 ether);
        
        uint256[] memory bucketsBeforeRemoval = vault.getBuckets();
        assertEq(bucketsBeforeRemoval.length, 3, "Should have 3 buckets");
        
        // Remove all funds from the last bucket (index 300) - request max to get everything available
        uint256 actualAmount = vault.lpToValue(300);
        vm.prank(keeper);
        vault.moveToBuffer(300, actualAmount);
        
        uint256[] memory bucketsAfterRemoval = vault.getBuckets();
        assertEq(bucketsAfterRemoval.length, 2, "Should have 2 buckets after removal");
        assertEq(vault.lps(300), 0, "Bucket 300 should have 0 LPs");
    }

    function test_BucketArrayManagement_RemoveMiddleBucket() public {
        // Move funds to multiple buckets
        vm.prank(keeper);
        vault.moveFromBuffer(100, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(200, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(300, 50 ether);
        
        uint256[] memory bucketsBeforeRemoval = vault.getBuckets();
        assertEq(bucketsBeforeRemoval.length, 3, "Should have 3 buckets");
        
        // Remove all funds from the middle bucket (index 200) - use actual amount in bucket
        uint256 actualAmount = vault.lpToValue(200);
        vm.prank(keeper);
        vault.moveToBuffer(200, actualAmount);
        
        uint256[] memory bucketsAfterRemoval = vault.getBuckets();
        assertEq(bucketsAfterRemoval.length, 2, "Should have 2 buckets after removal");
        assertEq(vault.lps(200), 0, "Bucket 200 should have 0 LPs");
        
        // Verify the last bucket was moved to the middle position
        assertEq(bucketsAfterRemoval[1], 300, "Bucket 300 should be at index 1");
    }

    function test_BucketArrayManagement_RemoveFirstBucket() public {
        // Move funds to multiple buckets
        vm.prank(keeper);
        vault.moveFromBuffer(100, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(200, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(300, 50 ether);
        
        uint256[] memory bucketsBeforeRemoval = vault.getBuckets();
        assertEq(bucketsBeforeRemoval.length, 3, "Should have 3 buckets");
        
        // Remove all funds from the first bucket (index 100) - use actual amount in bucket
        uint256 actualAmount = vault.lpToValue(100);
        vm.prank(keeper);
        vault.moveToBuffer(100, actualAmount);
        
        uint256[] memory bucketsAfterRemoval = vault.getBuckets();
        assertEq(bucketsAfterRemoval.length, 2, "Should have 2 buckets after removal");
        assertEq(vault.lps(100), 0, "Bucket 100 should have 0 LPs");
        
        // Verify the last bucket was moved to the first position
        assertEq(bucketsAfterRemoval[0], 300, "Bucket 300 should be at index 0");
        assertEq(bucketsAfterRemoval[1], 200, "Bucket 200 should be at index 1");
    }

    function test_BucketArrayManagement_RemoveOnlyBucket() public {
        // Move funds to only one bucket
        vm.prank(keeper);
        vault.moveFromBuffer(100, 50 ether);
        
        uint256[] memory bucketsBeforeRemoval = vault.getBuckets();
        assertEq(bucketsBeforeRemoval.length, 1, "Should have 1 bucket");
        
        // Remove all funds from the only bucket - use actual amount in bucket
        uint256 actualAmount = vault.lpToValue(100);
        vm.prank(keeper);
        vault.moveToBuffer(100, actualAmount);
        
        uint256[] memory bucketsAfterRemoval = vault.getBuckets();
        assertEq(bucketsAfterRemoval.length, 0, "Should have 0 buckets after removal");
        assertEq(vault.lps(100), 0, "Bucket 100 should have 0 LPs");
    }

    function test_BucketIndexMapping_Consistency() public {
        // Move funds to multiple buckets
        vm.prank(keeper);
        vault.moveFromBuffer(100, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(200, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(300, 50 ether);
        
        // Check initial bucket indices
        assertEq(vault.bucketsIndex(100), 0, "Bucket 100 should be at index 0");
        assertEq(vault.bucketsIndex(200), 1, "Bucket 200 should be at index 1");
        assertEq(vault.bucketsIndex(300), 2, "Bucket 300 should be at index 2");
        
        // Remove middle bucket - use actual amount in bucket
        uint256 actualAmount = vault.lpToValue(200);
        vm.prank(keeper);
        vault.moveToBuffer(200, actualAmount);
        
        // Check updated indices
        assertEq(vault.bucketsIndex(100), 0, "Bucket 100 should still be at index 0");
        assertEq(vault.bucketsIndex(200), 0, "Bucket 200 index should be deleted (default 0)");
        assertEq(vault.bucketsIndex(300), 1, "Bucket 300 should now be at index 1");
        
        // Verify bucket array
        uint256[] memory buckets = vault.getBuckets();
        assertEq(buckets[0], 100, "First bucket should be 100");
        assertEq(buckets[1], 300, "Second bucket should be 300");
    }

    // Test dusty bucket prevention
    function test_DustyBucket_PreventionOnFill() public {
        uint256 dustAmount = vault.LP_DUST() - 1;
        
        // Try to create a dusty bucket (should revert)
        vm.expectRevert(abi.encodeWithSelector(IVault.DustyBucket.selector, address(pool), 100));
        vm.prank(keeper);
        vault.moveFromBuffer(100, dustAmount);
    }

    function test_DustyBucket_PreventionOnWash() public {
        // First create a valid bucket  
        uint256 validAmount = 10 ether;
        uint256 bucketIndex = PRICE_ONE;
        vm.prank(keeper);
        vault.moveFromBuffer(bucketIndex, validAmount);
        
        // Calculate amount to remove that would leave LP_DUST - 1 LPs remaining
        uint256 vaultLps = vault.lps(bucketIndex);
        uint256 vaultQuoteTokens = vault.lpToValue(bucketIndex);
        uint256 targetRemainingLps = vault.LP_DUST() - 1;
        uint256 lpsToRemove = vaultLps - targetRemainingLps;
        
        // Convert LPs to quote tokens for removal (proportional calculation)
        uint256 removeAmount = (vaultQuoteTokens * lpsToRemove) / vaultLps;
        vm.expectRevert(abi.encodeWithSelector(IVault.DustyBucket.selector, address(pool), bucketIndex));
        vm.prank(keeper);
        vault.moveToBuffer(bucketIndex, removeAmount);
    }

    function test_mixedPayoutBurnsOnlyAfterBothClaims() public {
        assertEq(vault.LP_DUST(), 1_000_001);
        assertEq(auth.bufferRatio(), 0);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 1_000_001);
        _assertLps(PRICE_ONE, 1_000_001);
        _borrow(500_001);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        _assertLps(PRICE_ONE, 1_000_001);
        _addCollateral(PRICE_ONE, 500_001);
        _assertLps(PRICE_ONE, 1_000_001);
        (bool marked, uint256 cursor, uint256 worth,,, uint256 quote, uint256 collateral) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);
        assertEq(worth, 1_000_001);
        assertEq(quote, 500_000);
        assertEq(collateral, 500_001);

        uint256 beforeBalance = buffer.total();
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        assertEq(buffer.total(), beforeBalance + 500_000);
        assertEq(IERC20(vault.asset()).balanceOf(address(buffer)), buffer.total());
        _assertLps(PRICE_ONE, 1_000_001);
        assertEq(vault.lpToValue(PRICE_ONE), 500_001);
        assertEq(vault.getBuckets()[0], PRICE_ONE);
        uint256 afterCursor;
        (marked, afterCursor, worth,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);
        assertEq(afterCursor, cursor);
        assertEq(worth, 500_001);
        (quote, collateral) = info.lenderExitClaimable(address(pool), PRICE_ONE, address(vault));
        assertEq(quote, 0);
        assertEq(collateral, 500_001);
        assertEq(vault.totalAssets(), 500 ether);

        vm.expectEmit(true, false, false, true, address(vault));
        emit IVault.RecoverCollateral(swapper, PRICE_ONE, 500_001, 1_000_001, 500_001);
        _recover(swapper, PRICE_ONE, type(uint256).max);
        assertEq(IERC20(pool.collateralAddress()).balanceOf(swapper), 500_001);
        assertEq(vault.removedCollateralValue(), 500_001);
        assertTrue(vault.paused());
        assertEq(vault.totalAssets(), 500 ether);
        _assertLps(PRICE_ONE, 0);
        assertEq(vault.getBuckets().length, 0);
        (marked,,,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertFalse(marked);
    }

    function test_mixedPayoutCollateralFirstAtPool() public {
        vm.startPrank(bob);
        IERC20(vault.asset()).approve(address(pool), 1_000_001);
        pool.addQuoteToken(1_000_001, PRICE_ONE, block.timestamp);
        vm.stopPrank();
        _borrow(500_001);
        vm.prank(bob);
        pool.markForWithdrawal(bob, PRICE_ONE);
        _addCollateral(PRICE_ONE, 500_001);

        vm.startPrank(bob);
        (uint256 gems, uint256 burned) = pool.removeCollateral(type(uint256).max, PRICE_ONE);
        assertEq(gems, 500_001);
        assertEq(burned, 0);
        assertEq(pool.lenderInfo(PRICE_ONE, bob), 1_000_001);
        (uint256 quote, uint256 collateral) = info.lenderExitClaimable(address(pool), PRICE_ONE, bob);
        assertEq(quote, 500_000);
        assertEq(collateral, 0);
        (quote, burned) = pool.removeQuoteToken(type(uint256).max, PRICE_ONE);
        vm.stopPrank();
        assertEq(quote, 500_000);
        assertEq(burned, 1_000_001);
        assertEq(pool.lenderInfo(PRICE_ONE, bob), 0);
    }

    function test_DustyBucket_AllowCompleteRemoval() public {
        // Create a valid bucket
        uint256 validAmount = 10 ether;
        vm.prank(keeper);
        vault.moveFromBuffer(100, validAmount);
        
        // Complete removal should work - use actual amount in bucket
        uint256 actualAmount = vault.lpToValue(100);
        vm.prank(keeper);
        vault.moveToBuffer(100, actualAmount);
        
        assertEq(vault.lps(100), 0, "Bucket should be empty");
        uint256[] memory buckets = vault.getBuckets();
        assertEq(buckets.length, 0, "Should have no buckets");
    }

    // Test buffer LP management
    function test_BufferLps_NoDustyPrevention() public {
        // Move most funds to a bucket, leaving potential dust in buffer
        uint256 totalInBuffer = vault.totalAssets();
        uint256 moveAmount = totalInBuffer - (vault.LP_DUST() - 1);
        
        vm.prank(keeper);
        vault.moveFromBuffer(100, moveAmount);
    }

    function test_BufferLps_AllowCompleteEmptying() public {
        // Move all funds from buffer should work
        uint256 totalInBuffer = vault.totalAssets();
        vm.prank(keeper);
        vault.moveFromBuffer(100, totalInBuffer);
        
        assertEq(vault.bufferLps(), 0, "Buffer should be empty");
    }

    // Test multiple buckets with same index (should not be possible)
    function test_NoDuplicateBucketIndices() public {
        // Add funds to bucket 100
        vm.prank(keeper);
        vault.moveFromBuffer(100, 50 ether);
        
        // Add more funds to same bucket - should increase LPs, not create duplicate
        vm.prank(keeper);
        vault.moveFromBuffer(100, 50 ether);
        
        uint256[] memory buckets = vault.getBuckets();
        assertEq(buckets.length, 1, "Should still have only 1 bucket");
        assertTrue(vault.lps(100) > 50 ether, "Bucket 100 should have more LPs");
    }

    // Test moving funds between buckets
    function test_MoveBetweenBuckets() public {
        // Setup: funds in bucket 100
        vm.prank(keeper);
        vault.moveFromBuffer(100, 100 ether);
        
        // Move funds from bucket 100 to bucket 200
        vm.prank(keeper);
        vault.move(100, 200, 50 ether);
        
        // Verify the move
        assertTrue(vault.lps(100) > 0, "Bucket 100 should still have funds");
        assertTrue(vault.lps(200) > 0, "Bucket 200 should have funds");
        
        uint256[] memory buckets = vault.getBuckets();
        assertEq(buckets.length, 2, "Should have 2 buckets");
    }

    // Test bucket operations with maximum number of buckets
    function test_ManyBuckets_Operations() public {
        // Create many buckets (e.g., 10)
        uint256 amountPerBucket = 40 ether;
        for (uint i = 1; i <= 10; i++) {
            vm.prank(keeper);
            vault.moveFromBuffer(i * 100, amountPerBucket);
        }
        
        uint256[] memory buckets = vault.getBuckets();
        assertEq(buckets.length, 10, "Should have 10 buckets");
        
        // Remove a bucket in the middle - use actual amount in bucket
        uint256 actualAmount = vault.lpToValue(500);
        vm.prank(keeper);
        vault.moveToBuffer(500, actualAmount);
        
        buckets = vault.getBuckets();
        assertEq(buckets.length, 9, "Should have 9 buckets after removal");
        
        // Verify no bucket 500 exists
        assertEq(vault.lps(500), 0, "Bucket 500 should be empty");
    }

    // Test totalAssets calculation with multiple buckets
    function test_TotalAssets_MultipleBuckets() public {
        uint256 initialTotal = vault.totalAssets();
        
        // Distribute funds across multiple buckets
        vm.prank(keeper);
        vault.moveFromBuffer(100, 100 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(200, 100 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(300, 100 ether);
        
        uint256 finalTotal = vault.totalAssets();
        
        assertEq(finalTotal, initialTotal, "Total assets should be preserved");
    }

    function test_priceOneBucketIndex() public {
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);
        
        assertTrue(vault.lps(PRICE_ONE) > 0, "Bucket should have LPs");
        uint256[] memory buckets = vault.getBuckets();
        assertEq(buckets.length, 1, "Should have 1 bucket");
        assertEq(buckets[0], PRICE_ONE, "Unexpected bucket");
    }

    // Test removing all buckets and then adding new ones
    function test_RemoveAllBuckets_ThenAddNew() public {
        // Create buckets
        vm.prank(keeper);
        vault.moveFromBuffer(100, 100 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(200, 100 ether);
        
        // Remove all buckets - use actual amounts in buckets
        uint256 actualAmount100 = vault.lpToValue(100);
        uint256 actualAmount200 = vault.lpToValue(200);
        vm.prank(keeper);
        vault.moveToBuffer(100, actualAmount100);
        vm.prank(keeper);
        vault.moveToBuffer(200, actualAmount200);
        
        uint256[] memory buckets = vault.getBuckets();
        assertEq(buckets.length, 0, "Should have no buckets");
        
        // Add new buckets
        vm.prank(keeper);
        vault.moveFromBuffer(300, 50 ether);
        vm.prank(keeper);
        vault.moveFromBuffer(400, 50 ether);
        
        buckets = vault.getBuckets();
        assertEq(buckets.length, 2, "Should have 2 new buckets");
        assertEq(buckets[0], 300, "First bucket should be 300");
        assertEq(buckets[1], 400, "Second bucket should be 400");
    }
}