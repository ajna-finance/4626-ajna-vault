// SPDX-License-Identifier: LicenseRef-SkyAlpha-Proprietary
// © 2025 SkyAlpha Ventures LLC. All rights reserved. Use subject to LICENSE.txt.
// No claims against contributors: to the maximum extent permitted by applicable law, each contributor
// provides its contributions "AS IS", disclaims all warranties, and shall have no liability whatsoever
// for any damages arising from or relating to the Software or use.

pragma solidity ^0.8.18;

import {Test, console} from "forge-std/Test.sol";
import {IPool} from "ajna-core/interfaces/pool/IPool.sol";
import {IPoolFactory} from "ajna-core/interfaces/pool/IPoolFactory.sol";
import {IPoolEvents} from "ajna-core/interfaces/pool/commons/IPoolEvents.sol";
import {ERC20PoolFactory} from "ajna-core/ERC20PoolFactory.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import {Vault} from "../src/Vault.sol";
import {Buffer} from "../src/Buffer.sol";
import {AjnaVaultLibrary} from "../src/AjnaVaultLibrary.sol";
import {IVault} from "../src/interfaces/IVault.sol";
import {VaultBaseTest, MockERC20, IPoolErrors} from "./Vault.base.t.sol";

contract ZeroTransferRevertingToken is MockERC20 {
    error ZeroTransfer();

    constructor(uint8 decimals_) MockERC20("Token", "TKN", decimals_) {}

    function _transfer(address from, address to, uint256 amount) internal override {
        if (amount == 0) revert ZeroTransfer();
        super._transfer(from, to, amount);
    }
}

contract VaultDecimalConversionTest is VaultBaseTest {
    
    function setUp() public override {
        _setUpVault(new ZeroTransferRevertingToken(6), new ZeroTransferRevertingToken(18));
    }

    function test_poolDecimalEndpoints() public {
        assertEq(pool.quoteTokenScale(), 1e12);
        assertEq(pool.collateralScale(), 1);
        _setUpVault(18, 6);
        assertEq(pool.quoteTokenScale(), 1);
        assertEq(pool.collateralScale(), 1e12);
    }

    function test_factoryRejectsUnsupportedTokenDecimals() public {
        ERC20PoolFactory factory = new ERC20PoolFactory(makeAddr("ajna"));
        address valid = vault.asset();
        address low = address(new MockERC20("Low", "LOW", 5));
        address high = address(new MockERC20("High", "HIGH", 19));
        vm.expectRevert(IPoolFactory.DecimalsNotCompliant.selector);
        factory.deployPool(valid, low, 7 days, 0.05 ether);
        vm.expectRevert(IPoolFactory.DecimalsNotCompliant.selector);
        factory.deployPool(valid, high, 7 days, 0.05 ether);
        vm.expectRevert(IPoolFactory.DecimalsNotCompliant.selector);
        factory.deployPool(low, valid, 7 days, 0.05 ether);
        vm.expectRevert(IPoolFactory.DecimalsNotCompliant.selector);
        factory.deployPool(high, valid, 7 days, 0.05 ether);
    }

    function _fundAllButOneLp() internal returns (bytes32 loanId) {
        vm.prank(alice);
        vault.deposit(1e6, alice);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, WAD);
        loanId = _borrow(WAD);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        _addCollateral(PRICE_ONE, WAD - 1);
    }

    function _repay(bytes32 loanId) internal {
        vm.startPrank(bob);
        IERC20(vault.asset()).approve(address(pool), type(uint256).max);
        pool.repayDebt(bob, type(uint256).max, 0, bob, PRICE_ONE, loanId);
        vm.stopPrank();
    }

    function _fundZeroWorthRemainder() internal {
        bytes32 loanId = _fundAllButOneLp();
        _recover(swapper, PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 1);
        assertEq(vault.removedCollateralValue(), WAD - 1);

        deal(vault.asset(), swapper, 1e6);
        vm.startPrank(swapper);
        IERC20(vault.asset()).approve(address(vault), 1e6);
        vault.returnQuoteToken(PRICE_ONE + 1, WAD);
        vm.stopPrank();
        _repay(loanId);

        (bool marked, uint256 cursor, uint256 worth, uint256 head,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);
        assertEq(head - cursor, 1);
        assertEq(worth, 0);
        _assertLps(PRICE_ONE, 1);
        assertEq(vault.removedCollateralValue(), 0);
    }

    function test_paidClaimBurnsForgivenTail() public {
        bytes32 loanId = _fundAllButOneLp();
        _repay(loanId);
        _assertLps(PRICE_ONE, WAD);
        vm.expectEmit(true, false, false, true, address(vault));
        emit IVault.RecoverCollateral(admin, PRICE_ONE, WAD - 1, WAD, WAD - 1);
        _recover(admin, PRICE_ONE, WAD - 1);
        _assertLps(PRICE_ONE, 0);
        assertEq(vault.getBuckets().length, 0);
        assertEq(vault.removedCollateralValue(), WAD - 1);
        assertEq(vault.totalAssets(), 1e6 - 1);
    }

    function test_zeroPaymentQuoteBurn() public {
        _fundZeroWorthRemainder();
        vm.expectRevert(IPoolErrors.InsufficientLiquidity.selector);
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, 1e12);
        _assertLps(PRICE_ONE, 1);

        vm.expectEmit(true, true, false, true, address(vault));
        emit IVault.MoveToBuffer(keeper, address(pool), PRICE_ONE, 0);
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 0);
        assertEq(buffer.total(), 0);
        assertEq(vault.bufferLps(), 0);
        assertEq(vault.getBuckets().length, 1);
        assertEq(vault.getBuckets()[0], PRICE_ONE + 1);
        assertEq(vault.totalAssets(), 1e6);
    }

    function test_forfeitZeroCapBlocksZeroWorth() public {
        _fundZeroWorthRemainder();
        (uint256 lp, uint256 worth) = pool.previewForfeitExit(address(vault), PRICE_ONE);
        assertEq(lp, 1);
        assertEq(worth, 0);
        assertEq(vault.lpToValue(PRICE_ONE), 0);
        vm.expectRevert(IVault.ForfeitCapExceeded.selector);
        vm.prank(keeper);
        vault.forfeitExit(PRICE_ONE);

        vm.startPrank(admin);
        vault.setMaxForfeitWorth(1);
        vault.setMaxForfeitWorth(0);
        vm.expectRevert(IVault.ForfeitCapExceeded.selector);
        vault.forfeitExit(PRICE_ONE);
        vm.stopPrank();
        _assertLps(PRICE_ONE, 1);
    }

    function _queueFractionalQuotePositions() internal returns (bytes32 loanId) {
        IERC20 quote = IERC20(vault.asset());
        vm.prank(alice);
        vault.deposit(5, alice);
        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE + 1, 4e12);
        vault.move(PRICE_ONE + 1, PRICE_ONE, 2.1e12);
        vm.stopPrank();
        _assertLps(PRICE_ONE, 2.1e12);

        vm.startPrank(alice);
        quote.approve(address(pool), 3);
        pool.addQuoteToken(3e12, PRICE_ONE + 1, block.timestamp);
        pool.moveQuoteToken(1.5e12, PRICE_ONE + 1, PRICE_ONE, block.timestamp);
        vm.stopPrank();
        vm.startPrank(bob);
        quote.approve(address(pool), type(uint256).max);
        pool.addQuoteToken(2e12, PRICE_ONE, block.timestamp);
        pool.moveQuoteToken(1.6e12, PRICE_ONE, PRICE_ONE + 1, block.timestamp);
        vm.stopPrank();
        deal(address(quote), address(this), 11);
        quote.approve(address(pool), 11);
        pool.addQuoteToken(11e12, PRICE_ONE, block.timestamp);
        pool.moveQuoteToken(1.45e12, PRICE_ONE, PRICE_ONE + 1, block.timestamp);

        loanId = _borrow(13e12);
        vm.prank(alice);
        pool.markForWithdrawal(alice, PRICE_ONE);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        vm.prank(bob);
        pool.markForWithdrawal(bob, PRICE_ONE);
    }

    function test_forfeitBoundsFundedAndWaitingWorth() public {
        bytes32 loanId = _queueFractionalQuotePositions();
        vm.prank(admin);
        vault.setMaxForfeitWorth(2.1e12);
        (bool marked, uint256 cursor,, uint256 head,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);
        assertGt(cursor, head);
        vm.expectRevert(IPoolErrors.InsufficientLiquidity.selector);
        vm.prank(keeper);
        vault.forfeitExit(PRICE_ONE);

        vm.prank(bob);
        pool.repayDebt(bob, 3e12, 0, bob, PRICE_ONE, loanId);
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 2.1e12);
        (,,, uint256 liveWorth, uint256 fundedWorth) = info.lenderPosition(address(pool), PRICE_ONE, address(vault));
        assertEq(liveWorth, 0.6e12);
        assertEq(fundedWorth, 0.5e12);
        assertEq(vault.lpToValue(PRICE_ONE), 1.1e12);
        assertEq(vault.totalAssets(), 5);
        (uint256 lp, uint256 worth) = pool.previewForfeitExit(address(vault), PRICE_ONE);
        assertEq(lp, 2.1e12);
        assertEq(worth, fundedWorth);

        vm.prank(admin);
        vault.setMaxForfeitWorth(1.1e12 - 1);
        vm.expectRevert(IVault.ForfeitCapExceeded.selector);
        vm.prank(keeper);
        vault.forfeitExit(PRICE_ONE);
        _assertLps(PRICE_ONE, lp);
        assertEq(vault.lpToValue(PRICE_ONE), 1.1e12);

        vm.prank(admin);
        vault.setMaxForfeitWorth(1.1e12);
        vm.expectEmit(true, false, false, true, address(pool));
        emit IPoolEvents.ExitQueueFunded(PRICE_ONE, 0.6e12, 0, 0, 3.6e12);
        vm.expectEmit(true, false, false, true, address(pool));
        emit IPoolEvents.ExitQueueFunded(PRICE_ONE, 0.4e12, 0, 0, 4e12);
        vm.expectEmit(true, true, false, true, address(pool));
        emit IPoolEvents.ExitForfeited(address(vault), PRICE_ONE, lp, worth);
        vm.prank(keeper);
        (uint256 burned, uint256 released) = vault.forfeitExit(PRICE_ONE);
        assertEq(burned, lp);
        assertEq(released, worth);
        _assertLps(PRICE_ONE, 0);
        (marked,,, head,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertFalse(marked);
        assertEq(head, 4e12);
        assertEq(vault.lpToValue(PRICE_ONE), 0);
        assertEq(vault.getBuckets().length, 1);
        assertEq(vault.getBuckets()[0], PRICE_ONE + 1);
        assertEq(vault.bucketsIndex(PRICE_ONE), 0);
        assertEq(vault.totalAssets(), 3);
        assertEq(buffer.total(), 2e12);
        assertEq(buffer.Mana(), 2e12);
        assertEq(vault.bufferLps(), 2e12);
        assertEq(IERC20(vault.asset()).balanceOf(address(buffer)), 2);
        assertEq(vault.removedCollateralValue(), 0);

        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 2e12);
        vault.markForWithdrawal(PRICE_ONE);
        vm.stopPrank();
        assertEq(vault.bucketsIndex(PRICE_ONE), 1);
        assertGe(vault.lps(PRICE_ONE), vault.LP_DUST());
        _assertLps(PRICE_ONE, vault.lps(PRICE_ONE));
        (marked, cursor,,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);
        assertEq(cursor, 4e12);
    }

    function test_zeroPaymentCollateralBurn() public {
        _fundZeroWorthRemainder();
        vm.expectEmit(true, false, false, true, address(vault));
        emit IVault.RecoverCollateral(admin, PRICE_ONE, 0, 1, 0);
        _recover(admin, PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 0);
        assertEq(vault.removedCollateralValue(), 0);
        assertFalse(vault.paused());
        assertEq(vault.totalAssets(), 1e6);
    }

    function test_partialQuoteClaimRoundsToSixDecimals() public {
        vm.prank(alice);
        vault.deposit(2e6, alice);
        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 2 ether);
        vault.markForWithdrawal(PRICE_ONE);
        vm.expectRevert(IPoolErrors.InvalidAmount.selector);
        vault.moveToBuffer(PRICE_ONE, 1e12 - 1);
        vm.expectEmit(true, true, false, true, address(vault));
        emit IVault.MoveToBuffer(keeper, address(pool), PRICE_ONE, WAD);
        vault.moveToBuffer(PRICE_ONE, WAD + 1e12 - 1);
        vm.stopPrank();
        _assertLps(PRICE_ONE, 2 ether);
        (bool marked, uint256 cursor, uint256 worth,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);
        assertEq(cursor, 0);
        assertEq(worth, WAD);
        assertEq(buffer.total(), WAD);
        assertEq(IERC20(vault.asset()).balanceOf(address(buffer)), 1e6);
        assertEq(vault.maxWithdraw(alice), 1e6);
        assertEq(vault.totalAssets(), 2e6);

        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 0);
        assertEq(buffer.total(), 2 ether);
        assertEq(vault.getBuckets().length, 0);
    }

    function _earnInterest(uint256 elapsed) internal {
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 100 ether);
        bytes32 loanId = _borrow(50 ether);
        vm.warp(vm.getBlockTimestamp() + elapsed);
        _repay(loanId);
    }

    function test_maxWithdrawAfterRepeatedDirectExits() public {
        _checkRepeatedExits(false);
    }

    function test_maxWithdrawAfterRepeatedMarkedExits() public {
        _checkRepeatedExits(true);
    }

    function _checkRepeatedExits(bool mark) internal {
        IERC20 quote = IERC20(vault.asset());
        vm.prank(alice);
        vault.deposit(100e6, alice);

        for (uint256 i = 0; i < 5; i++) {
            _earnInterest(1 days);
            vm.startPrank(keeper);
            if (mark) vault.markForWithdrawal(PRICE_ONE);
            vault.moveToBuffer(PRICE_ONE, type(uint256).max);
            vm.stopPrank();
            _assertLps(PRICE_ONE, 0);
            assertEq(buffer.total(), quote.balanceOf(address(buffer)) * 1e12);
            assertEq(vault.totalAssets(), quote.balanceOf(address(buffer)));
        }

        uint256 cash = quote.balanceOf(address(buffer));
        uint256 limit = vault.maxWithdraw(alice);
        uint256 balanceBefore = quote.balanceOf(alice);
        vm.prank(alice);
        vault.withdraw(limit, alice, alice);
        assertGt(limit, 100e6);
        assertEq(quote.balanceOf(alice) - balanceBefore, limit);
        assertEq(quote.balanceOf(address(buffer)), cash - limit);
        assertEq(buffer.total(), (cash - limit) * 1e12);
        assertEq(vault.totalAssets(), cash - limit);
    }

    function testFuzz_directExitCreditsWholeQuote(uint8 decimals_, uint32 elapsed) public {
        uint8 quoteDecimals = uint8(bound(decimals_, 6, 18));
        _setUpVault(quoteDecimals, 18);
        IERC20 quote = IERC20(vault.asset());
        uint256 scale = pool.quoteTokenScale();
        vm.prank(alice);
        vault.deposit(100 ether / scale, alice);
        _earnInterest(bound(elapsed, 1 hours, 6 days));

        (,, uint256 deposit) = pool.bucketInfo(PRICE_ONE);
        uint256 expected = deposit / scale;
        vm.expectEmit(true, true, false, true, address(vault));
        emit IVault.MoveToBuffer(keeper, address(pool), PRICE_ONE, expected * scale);
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);

        _assertLps(PRICE_ONE, 0);
        assertEq(quote.balanceOf(address(buffer)), expected);
        assertEq(quote.balanceOf(address(vault)), 0);
        assertEq(buffer.total(), expected * scale);
        assertEq(vault.bufferLps(), buffer.Mana());
        assertEq(vault.totalAssets(), expected);

        uint256 shares = vault.maxRedeem(alice);
        uint256 balanceBefore = quote.balanceOf(alice);
        vm.prank(alice);
        uint256 paid = vault.redeem(shares, alice, alice);
        assertEq(quote.balanceOf(alice) - balanceBefore, paid);
        assertEq(buffer.total(), (expected - paid) * scale);
    }

    // Edge case tests (basic conversions are covered by fuzz tests below)

    // Test edge cases - very small amounts
    function test_ConversionPrecisionLoss_SmallAmounts() public pure {
        // Test with 1 wei in 6 decimal token
        uint256 smallAmount = 1; // 1 wei of USDC
        uint256 wadAmount = AjnaVaultLibrary.convertAssetToWad(smallAmount, 6);
        assertEq(wadAmount, 10**12, "Small amount conversion to WAD failed");
        
        // Convert back and check for precision loss
        uint256 backToAsset = AjnaVaultLibrary.convertWadToAsset(wadAmount, 6);
        assertEq(backToAsset, smallAmount, "Round trip conversion should preserve value");
    }

    // Test edge cases - very large amounts
    function test_ConversionOverflow_LargeAmounts() public pure {
        // Test with max uint256 / 10**12 (safe for 6 decimal conversion)
        uint256 maxSafeAmount = type(uint256).max / 10**12;
        uint256 wadAmount = AjnaVaultLibrary.convertAssetToWad(maxSafeAmount, 6);
        
        // Should not overflow
        assertTrue(wadAmount > 0, "Large amount conversion should not overflow");
        
        // Convert back
        uint256 backToAsset = AjnaVaultLibrary.convertWadToAsset(wadAmount, 6);
        assertEq(backToAsset, maxSafeAmount, "Large amount round trip should preserve value");
    }

    // Test precision loss in conversion
    function test_PrecisionLossInDivision() public pure {
        // Amount that doesn't divide evenly when converting from WAD to 6 decimals
        uint256 wadAmount = 1000 * 10**18 + 1; // 1000.000000000000000001 WAD
        uint256 assetAmount = AjnaVaultLibrary.convertWadToAsset(wadAmount, 6);
        
        // Should lose the extra precision
        assertEq(assetAmount, 1000 * 10**6, "Should truncate extra precision");
        
        // Convert back - will have lost precision
        uint256 backToWad = AjnaVaultLibrary.convertAssetToWad(assetAmount, 6);
        assertEq(backToWad, 1000 * 10**18, "Precision loss is expected");
        assertTrue(backToWad < wadAmount, "Should have lost precision");
    }

    // Fuzz testing for conversion functions
    function testFuzz_ConversionRoundTrip_6Decimals(uint128 amount) public pure {
        vm.assume(amount > 0 && amount < type(uint128).max);
        
        uint256 wadAmount = AjnaVaultLibrary.convertAssetToWad(amount, 6);
        uint256 backToAsset = AjnaVaultLibrary.convertWadToAsset(wadAmount, 6);
        
        assertEq(backToAsset, amount, "Round trip conversion should preserve value for 6 decimals");
    }

    function testFuzz_ConversionRoundTrip_8Decimals(uint128 amount) public pure {
        vm.assume(amount > 0 && amount < type(uint128).max);
        
        uint256 wadAmount = AjnaVaultLibrary.convertAssetToWad(amount, 8);
        uint256 backToAsset = AjnaVaultLibrary.convertWadToAsset(wadAmount, 8);
        
        assertEq(backToAsset, amount, "Round trip conversion should preserve value for 8 decimals");
    }

    function testFuzz_ConversionRoundTrip_18Decimals(uint256 amount) public pure {
        vm.assume(amount > 0 && amount < type(uint256).max);
        
        uint256 wadAmount = AjnaVaultLibrary.convertAssetToWad(amount, 18);
        uint256 backToAsset = AjnaVaultLibrary.convertWadToAsset(wadAmount, 18);
        
        assertEq(backToAsset, amount, "Round trip conversion should preserve value for 18 decimals");
    }
}
