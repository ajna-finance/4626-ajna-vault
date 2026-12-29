// SPDX-License-Identifier: LicenseRef-SkyAlpha-Proprietary
// © 2025 SkyAlpha Ventures LLC. All rights reserved. Use subject to LICENSE.txt.

pragma solidity ^0.8.18;
import "./Vault.base.t.sol";
import {IPoolEvents} from "ajna-core/interfaces/pool/commons/IPoolEvents.sol";

contract VaultRecoverCollateralTest is VaultBaseTest {

    struct RecoveryParams {
        address gem;
        uint256 lps;
        uint256 price;
        uint256 gems;
    }

    function setUp() public override {
        super.setUp();
        deal(vault.asset(), alice, 1000 ether);
        vm.prank(alice);
        vault.deposit(1000 ether, alice);
    }

    // ============ HELPER FUNCTIONS ============

    function _setupRecoveryParams(uint256 bucketIndex, uint256 wadAssets) internal view returns (RecoveryParams memory) {
        RecoveryParams memory params;
        params.gem = pool.collateralAddress();
        params.lps = vault.lps(bucketIndex);
        (params.price,,,,) = info.bucketInfo(address(pool), bucketIndex);
        params.gems = (wadAssets * WAD) / params.price;
        return params;
    }

    function _recoverSingle(uint256 bucketIndex, RecoveryParams memory params, address caller) internal {
        _addCollateral(bucketIndex, params.gems);
        _recover(caller, bucketIndex, params.gems);
    }

    function _recoverTwo(
        uint256 bucket1,
        uint256 bucket2,
        RecoveryParams memory params1,
        RecoveryParams memory params2,
        address caller
    ) internal {
        _addCollateral(bucket1, params1.gems);
        _addCollateral(bucket2, params2.gems);
        vm.prank(caller);
        uint256[] memory indexes = new uint256[](2);
        indexes[0] = bucket1;
        indexes[1] = bucket2;
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = params1.gems;
        amounts[1] = params2.gems;
        vault.recoverCollateral(indexes, amounts);
    }

    function test_markedRecoveriesAndSettlement() public {
        uint256 shares = vault.balanceOf(alice);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 100 ether);
        _borrow(100 ether);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        _addCollateral(PRICE_ONE, 100 ether);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.totalAssets(), 1000 ether);

        vm.expectRevert(IVault.NotAuthorized.selector);
        _recover(keeper, PRICE_ONE, 20 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit IVault.RecoverCollateral(swapper, PRICE_ONE, 20 ether, 0, 20 ether);
        _recover(swapper, PRICE_ONE, 20 ether);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(IERC20(pool.collateralAddress()).balanceOf(swapper), 20 ether);
        assertEq(vault.removedCollateralValue(), 20 ether);
        assertEq(vault.lpToValue(PRICE_ONE), 80 ether);
        assertEq(vault.totalAssets(), 1000 ether);
        assertTrue(vault.paused());
        assertFalse(auth.paused());
        assertEq(vault.previewDeposit(100 ether), 100 ether);
        assertEq(vault.previewMint(100 ether), 100 ether);
        assertEq(vault.previewWithdraw(100 ether), 100 ether);
        assertEq(vault.previewRedeem(shares), 1000 ether);
        assertEq(vault.maxDeposit(alice), 0);
        assertEq(vault.maxMint(alice), 0);
        assertEq(vault.maxWithdraw(alice), 0);
        assertEq(vault.maxRedeem(alice), 0);
        vm.startPrank(alice);
        vm.expectRevert(IVault.VaultPaused.selector);
        vault.deposit(100 ether, alice);
        vm.expectRevert(IVault.VaultPaused.selector);
        vault.mint(100 ether, alice);
        vm.expectRevert(IVault.VaultPaused.selector);
        vault.withdraw(100 ether, alice, alice);
        vm.expectRevert(IVault.VaultPaused.selector);
        vault.redeem(shares, alice, alice);
        vm.stopPrank();
        vm.expectRevert(IVault.VaultPaused.selector);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);

        vm.expectEmit(true, false, false, true, address(vault));
        emit IVault.RecoverCollateral(admin, PRICE_ONE, 30 ether, 0, 30 ether);
        _recover(admin, PRICE_ONE, 30 ether);
        assertEq(IERC20(pool.collateralAddress()).balanceOf(admin), 30 ether);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.removedCollateralValue(), 50 ether);
        assertEq(vault.lpToValue(PRICE_ONE), 50 ether);
        assertEq(buffer.total(), 900 ether);
        assertEq(vault.totalAssets(), 1000 ether);
        assertEq(vault.previewRedeem(shares), 1000 ether);

        vm.expectRevert(IVault.NotAuthorized.selector);
        vm.prank(keeper);
        vault.returnQuoteToken(PRICE_ONE + 1, 50 ether);
        IERC20 quote = IERC20(vault.asset());
        deal(address(quote), swapper, 50 ether);
        vm.startPrank(swapper);
        quote.approve(address(vault), 50 ether);
        vm.expectRevert(IPoolErrors.MarkedForWithdrawal.selector);
        vault.returnQuoteToken(PRICE_ONE, 50 ether);
        vm.stopPrank();
        assertEq(quote.balanceOf(swapper), 50 ether);
        assertEq(vault.removedCollateralValue(), 50 ether);
        assertTrue(vault.paused());
        assertEq(vault.totalAssets(), 1000 ether);
        _assertLps(PRICE_ONE, 100 ether);

        vm.prank(admin);
        auth.pause();
        vm.expectRevert(IVault.VaultPaused.selector);
        _recover(swapper, PRICE_ONE, 1 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit IVault.ReturnQuoteToken(swapper, PRICE_ONE + 1, 50 ether, 50 ether);
        vm.prank(swapper);
        vault.returnQuoteToken(PRICE_ONE + 1, 50 ether);
        assertEq(quote.balanceOf(swapper), 0);
        assertEq(vault.removedCollateralValue(), 0);
        _assertLps(PRICE_ONE + 1, 50 ether);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.lpToValue(PRICE_ONE), 50 ether);
        assertEq(vault.totalAssets(), 1000 ether);
        assertTrue(auth.paused());
        assertTrue(vault.paused());
        assertEq(vault.previewRedeem(shares), 1000 ether);
        vm.prank(admin);
        auth.unpause();
        assertFalse(vault.paused());
        assertEq(vault.previewRedeem(shares), 1000 ether);
    }

    function test_previewRedeemReflectsShortSettlementWhilePaused() public {
        uint256 shares = vault.balanceOf(alice);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 100 ether);
        _recoverSingle(PRICE_ONE, _setupRecoveryParams(PRICE_ONE, 100 ether), swapper);
        assertEq(vault.removedCollateralValue(), 100 ether);
        assertEq(vault.previewRedeem(shares), 1000 ether);

        vm.prank(admin);
        auth.pause();
        deal(vault.asset(), swapper, 50 ether);
        vm.startPrank(swapper);
        IERC20(vault.asset()).approve(address(vault), 50 ether);
        vault.returnQuoteToken(PRICE_ONE, 50 ether);
        vm.stopPrank();

        assertTrue(vault.paused());
        assertEq(vault.removedCollateralValue(), 0);
        assertEq(vault.totalAssets(), 950 ether);
        assertEq(vault.previewDeposit(95 ether), 100 ether - 1);
        assertEq(vault.previewMint(100 ether), 95 ether + 1);
        assertEq(vault.previewWithdraw(95 ether), 100 ether);
        assertEq(vault.previewRedeem(shares), 950 ether);
        assertEq(vault.maxWithdraw(alice), 0);
        assertEq(vault.maxRedeem(alice), 0);
    }

    function test_forfeitFullyFundedCollateralRemainder() public {
        _forfeitAfterCollateralClaim(true);
    }

    function test_forfeitCollateralRemainderWithWaitingLp() public {
        _forfeitAfterCollateralClaim(false);
    }

    function _forfeitAfterCollateralClaim(bool first) internal {
        _setUpVault(18, 8);
        uint256 index = 1987;
        uint256 amount = first ? 6_000 ether : 4_000 ether;
        IERC20 quote = IERC20(vault.asset());
        deal(address(quote), alice, 10_000 ether);
        vm.startPrank(alice);
        vault.deposit(amount, alice);
        quote.approve(address(pool), type(uint256).max);
        pool.addQuoteToken(10_000 ether - amount, index, block.timestamp);
        vm.stopPrank();
        vm.prank(keeper);
        vault.moveFromBuffer(index, amount);

        deal(address(quote), bob, 5_000 ether + 1e11);
        deal(pool.collateralAddress(), bob, 1e8);
        vm.startPrank(bob);
        quote.approve(address(pool), type(uint256).max);
        pool.addQuoteToken(5_000 ether + 1e11, index, block.timestamp);
        vm.warp(vm.getBlockTimestamp() + 20 minutes);
        IERC20(pool.collateralAddress()).approve(address(pool), WAD);
        (, bytes32 loan) = pool.drawDebt(bob, 15_000 ether + 1e11, index, WAD, bytes32(0));
        vm.stopPrank();
        vm.warp(vm.getBlockTimestamp() + 31 days);

        if (first) {
            vm.prank(keeper);
            vault.markForWithdrawal(index);
        }
        vm.prank(alice);
        pool.markForWithdrawal(alice, index);
        if (!first) {
            vm.prank(keeper);
            vault.markForWithdrawal(index);
        }
        pool.callLoan(loan);
        (uint256 gems,,,) = pool.previewExitClaim(address(vault), index, type(uint256).max, true);
        _recover(swapper, index, gems);
        _assertLps(index, amount);
        (,, uint256 liveLp, uint256 liveWorth, uint256 fundedWorth) =
            info.lenderPosition(address(pool), index, address(vault));
        assertGe(fundedWorth, 1e12);
        assertEq(liveLp == 0, first);
        (uint256 lp, uint256 worth) = pool.previewForfeitExit(address(vault), index);
        assertEq(lp, amount);
        assertEq(worth, fundedWorth + liveWorth);
        assertEq(worth == fundedWorth, first);

        uint256 pending = vault.removedCollateralValue();
        assertGt(pending, 0);
        vm.prank(admin);
        vault.setMaxForfeitWorth(worth);
        vm.expectRevert(IVault.VaultPaused.selector);
        vm.prank(keeper);
        vault.forfeitExit(index);
        assertEq(vault.removedCollateralValue(), pending);
        deal(address(quote), swapper, pending);
        vm.startPrank(swapper);
        quote.approve(address(vault), pending);
        vault.returnQuoteToken(index + 1, pending);
        vm.stopPrank();
        assertEq(vault.totalAssets(), pending + worth);

        vm.expectEmit(true, true, false, true, address(pool));
        emit IPoolEvents.ExitForfeited(address(vault), index, lp, worth);
        vm.prank(keeper);
        (uint256 burned, uint256 released) = vault.forfeitExit(index);
        assertEq(burned, lp);
        assertEq(released, worth);
        _assertLps(index, 0);
        _assertLps(index + 1, pending);
        assertEq(vault.getBuckets().length, 1);
        assertEq(vault.getBuckets()[0], index + 1);
        assertEq(vault.bucketsIndex(index + 1), 0);
        assertEq(vault.totalAssets(), pending);
        assertEq(vault.removedCollateralValue(), 0);
        assertEq(buffer.total(), 0);
        assertEq(quote.balanceOf(address(vault)), 0);
        assertEq(IERC20(pool.collateralAddress()).balanceOf(address(vault)), 0);
    }

    function test_returnToOriginalIndexAfterFinalCollateralClaim() public {
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 100 ether);
        _borrow(100 ether);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        _addCollateral(PRICE_ONE, 100 ether);
        _recover(admin, PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 0);
        (bool marked,,,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertFalse(marked);
        assertEq(vault.removedCollateralValue(), 100 ether);
        deal(vault.asset(), admin, 100 ether);
        vm.startPrank(admin);
        IERC20(vault.asset()).approve(address(vault), 100 ether);
        vault.returnQuoteToken(PRICE_ONE, 100 ether);
        vm.stopPrank();
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.removedCollateralValue(), 0);
        assertEq(vault.totalAssets(), 1000 ether);
        assertFalse(vault.paused());
    }

    // ============ SINGLE BUCKET TESTS ============

    function test_recoverCollateral_singleBucket_admin() public {
        uint256 wadAssets = 100 * WAD;

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets);

        uint256 gemBalanceBefore = IERC20(pool.collateralAddress()).balanceOf(admin);
        RecoveryParams memory params = _setupRecoveryParams(PRICE_ONE, wadAssets);

        _recoverSingle(PRICE_ONE, params, admin);

        assertEq(IERC20(params.gem).balanceOf(admin), gemBalanceBefore + params.gems, "Admin didn't receive gems");
        assertApproxEqAbs(vault.removedCollateralValue(), wadAssets, 1, "Removed collateral value incorrect");
        assertTrue(vault.paused(), "Vault should be paused");
    }

    function test_recoverCollateral_singleBucket_swapper() public {
        uint256 wadAssets = 100 * WAD;

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets);

        uint256 gemBalanceBefore = IERC20(pool.collateralAddress()).balanceOf(swapper);
        RecoveryParams memory params = _setupRecoveryParams(PRICE_ONE, wadAssets);

        _recoverSingle(PRICE_ONE, params, swapper);

        assertEq(IERC20(params.gem).balanceOf(swapper), gemBalanceBefore + params.gems, "Swapper didn't receive gems");
        assertTrue(vault.paused(), "Vault should be paused");
    }

    // ============ MULTIPLE BUCKET TESTS ============

    function test_recoverCollateral_twoBuckets() public {
        uint256 wadAssets1 = 100 * WAD;
        uint256 wadAssets2 = 150 * WAD;
        uint256 bucket2 = PRICE_ONE + 100;

        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets1);
        vault.moveFromBuffer(bucket2, wadAssets2);
        vm.stopPrank();

        address gem = pool.collateralAddress();
        uint256 gemBalanceBefore = IERC20(gem).balanceOf(admin);

        RecoveryParams memory params1 = _setupRecoveryParams(PRICE_ONE, wadAssets1);
        RecoveryParams memory params2 = _setupRecoveryParams(bucket2, wadAssets2);

        _recoverTwo(PRICE_ONE, bucket2, params1, params2, admin);

        assertGt(IERC20(gem).balanceOf(admin), gemBalanceBefore, "Admin should receive gems");
        uint256 expected = (params1.gems * params1.price) / WAD + (params2.gems * params2.price) / WAD;
        assertEq(vault.removedCollateralValue(), expected);
        assertTrue(vault.paused(), "Vault should be paused");
        assertLt(vault.lps(PRICE_ONE), params1.lps, "Bucket 1 should have fewer LPs");
        assertLt(vault.lps(bucket2), params2.lps, "Bucket 2 should have fewer LPs");
    }

    // ============ END-TO-END RECOVERY AND RETURN TESTS ============

    function test_endToEnd_recoverAndReturn_singleBucket() public {
        uint256 wadAssets = 100 * WAD;

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets);

        RecoveryParams memory params = _setupRecoveryParams(PRICE_ONE, wadAssets);
        _recoverSingle(PRICE_ONE, params, admin);

        assertTrue(vault.paused(), "Vault should be paused");
        assertGt(vault.removedCollateralValue(), 0, "Should have removed collateral value");

        // Step 2: Return quote token
        deal(vault.asset(), admin, wadAssets);

        vm.startPrank(admin);
        IERC20(vault.asset()).approve(address(vault), type(uint256).max);
        vault.returnQuoteToken(PRICE_ONE, wadAssets);
        vm.stopPrank();

        assertEq(vault.removedCollateralValue(), 0, "Removed collateral value should be reset");
        assertFalse(vault.paused(), "Vault should be unpaused");
    }

    function test_endToEnd_recoverAndReturn_multipleBuckets() public {
        pool.updateInterest();
        uint256 wadAssets1 = 100 * WAD;
        uint256 wadAssets2 = 150 * WAD;
        uint256 bucket2 = PRICE_ONE + 100;

        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets1);
        vault.moveFromBuffer(bucket2, wadAssets2);
        vm.stopPrank();

        RecoveryParams memory params1 = _setupRecoveryParams(PRICE_ONE, wadAssets1);
        RecoveryParams memory params2 = _setupRecoveryParams(bucket2, wadAssets2);

        _recoverTwo(PRICE_ONE, bucket2, params1, params2, admin);

        assertTrue(vault.paused(), "Vault should be paused");
        uint256 removedValue = vault.removedCollateralValue();
        assertGt(removedValue, 0, "Should have removed collateral value");

        // Step 2: Return quote token
        deal(vault.asset(), admin, removedValue);

        vm.startPrank(admin);
        IERC20(vault.asset()).approve(address(vault), type(uint256).max);
        vault.returnQuoteToken(PRICE_ONE, removedValue);
        vm.stopPrank();

        assertEq(vault.removedCollateralValue(), 0, "Removed collateral value should be reset");
        assertFalse(vault.paused(), "Vault should be unpaused");
    }

    // ============ PAUSE BLOCKING TESTS ============

    function test_fail_recoverCollateral_whenPaused() public {
        uint256 wadAssets = 100 * WAD;

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets);

        vm.prank(admin);
        auth.pause();

        assertTrue(vault.paused(), "Vault should be paused");

        vm.expectRevert(abi.encodeWithSelector(IVault.VaultPaused.selector));
        vm.prank(admin);
        uint256[] memory indexes = new uint256[](1);
        indexes[0] = PRICE_ONE;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 100;
        vault.recoverCollateral(indexes, amounts);
    }

    function test_recoverCollateral_whenPaused_byRemovedCollateral() public {
        uint256 wadAssets = 100 * WAD;
        uint256 bucket2 = PRICE_ONE + 100;

        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets);
        vault.moveFromBuffer(bucket2, wadAssets);
        vm.stopPrank();

        RecoveryParams memory params = _setupRecoveryParams(PRICE_ONE, wadAssets);
        _recoverSingle(PRICE_ONE, params, admin);

        assertTrue(vault.paused(), "Vault should be paused");
        uint256 removedValue = vault.removedCollateralValue();
        assertGt(removedValue, 0, "Should have removed collateral value");

        // Attempting another recovery should succeed because vault is only paused by removed collateral value
        RecoveryParams memory params2 = _setupRecoveryParams(bucket2, wadAssets);
        _recoverSingle(bucket2, params2, admin);

        assertTrue(vault.paused(), "Vault should be paused");
        assertGt(vault.removedCollateralValue(), removedValue, "Should have added to removed more collateral value");
    }

    function test_recoverCollateral_canResumeAfterUnpause() public {
        uint256 wadAssets = 100 * WAD;

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets);

        vm.prank(admin);
        auth.pause();

        vm.expectRevert(abi.encodeWithSelector(IVault.VaultPaused.selector));
        vm.prank(admin);
        uint256[] memory indexes = new uint256[](1);
        indexes[0] = PRICE_ONE;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 100;
        vault.recoverCollateral(indexes, amounts);

        vm.prank(admin);
        auth.unpause();

        assertFalse(vault.paused(), "Vault should be unpaused");

        RecoveryParams memory params = _setupRecoveryParams(PRICE_ONE, wadAssets);
        _recoverSingle(PRICE_ONE, params, admin);

        assertTrue(vault.paused(), "Vault should be paused after recovery");
    }

    // ============ EDGE CASE TESTS ============

    function test_recoverCollateral_emptyArray() public {
        uint256 removedValueBefore = vault.removedCollateralValue();

        vm.prank(admin);
        uint256[] memory indexes = new uint256[](0);
        uint256[] memory amounts = new uint256[](0);
        vault.recoverCollateral(indexes, amounts);

        assertEq(vault.removedCollateralValue(), removedValueBefore, "Removed collateral value should not change");
        assertFalse(vault.paused(), "Vault should not be paused");
    }
}
