// SPDX-License-Identifier: LicenseRef-SkyAlpha-Proprietary
// © 2025 SkyAlpha Ventures LLC. All rights reserved. Use subject to LICENSE.txt.
// No claims against contributors: to the maximum extent permitted by applicable law, each contributor
// provides its contributions "AS IS", disclaims all warranties, and shall have no liability whatsoever
// for any damages arising from or relating to the Software or its use.


pragma solidity ^0.8.18;
import "./Vault.base.t.sol";
import {IPoolEvents} from "ajna-core/interfaces/pool/commons/IPoolEvents.sol";

contract VaultAjnaTest is VaultBaseTest {

    function test_bufferTotalIsCorrect(uint256 wadAssets) public {
        vm.assume(wadAssets > vault.LP_DUST() && wadAssets <= 100 * 1_000_000_000_000 * WAD); // 100 trillion WAD max for buffer
        deal(vault.asset(), alice, wadAssets);
        vm.prank(alice);
        vault.deposit(wadAssets, alice);

        assertEq(Buffer(vault.buffer()).total(), wadAssets, "Buffer total didn't match");

        assertEq(Buffer(vault.buffer()).total(), Buffer(vault.buffer()).lpToValue(vault.bufferLps()), "Buffer total didn't match");
    }

    function test_moveFromBuffer() public {
        IERC20 quote = IERC20(vault.asset());
        uint256 initialBalance = quote.balanceOf(alice);
        assertEq(pool.loanTerm(), 7 days);
        vm.prank(alice);
        vault.deposit(100 ether, alice);
        assertEq(quote.balanceOf(address(buffer)), 100 ether);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 100 ether);
        assertEq(quote.balanceOf(address(pool)), 100 ether);
        assertEq(quote.balanceOf(address(buffer)), 0);
        assertEq(vault.bufferLps(), 0);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.totalAssets(), 100 ether);
        assertEq(vault.maxWithdraw(alice), 0);

        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 0);
        assertEq(quote.balanceOf(address(pool)), 0);
        assertEq(vault.maxWithdraw(alice), 100 ether);
        vm.prank(alice);
        vault.withdraw(100 ether, alice, alice);
        assertEq(quote.balanceOf(alice), initialBalance);
        assertEq(vault.totalAssets(), 0);
    }

    function test_moveFromBufferEarns() public {
        uint256 wadAssets = 100 * WAD;

        vm.prank(alice);
        vault.deposit(wadAssets, alice);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, wadAssets);

        uint256 aliceValueAfterMove = vault.convertToAssets(vault.balanceOf(alice));
        assertEq(aliceValueAfterMove, wadAssets);
        _borrow(50 ether);

        vm.warp(vm.getBlockTimestamp() + 12 hours);

        pool.updateInterest();

        uint256 aliceValueAfterInterest = vault.convertToAssets(vault.balanceOf(alice));
        assertGt(aliceValueAfterInterest, aliceValueAfterMove, "Alice's value didn't increase due to interest");
    }

    function test_multipleDepositEarners() public {
        uint256 wadAssets = 100 * WAD;
        uint256 warpTime = 16 hours;

        vm.prank(alice);
        vault.deposit(wadAssets, alice);

        uint256 aliceShares = vault.balanceOf(alice);
        uint256 aliceValueBeforeMove = vault.convertToAssets(aliceShares);

        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, Buffer(vault.buffer()).total());
        vm.stopPrank();

        uint256 aliceValueAfterMove = vault.convertToAssets(aliceShares);
        assertEq(aliceValueAfterMove, aliceValueBeforeMove);
        _borrow(50 ether);

        vm.warp(vm.getBlockTimestamp() + warpTime);
        pool.updateInterest();

        uint256 aliceValueAfterInterest = vault.convertToAssets(aliceShares);
        assertGt(aliceValueAfterInterest, aliceValueAfterMove, "Alice's value didn't increase due to interest");

        vm.prank(bob);
        vault.deposit(wadAssets, bob);

        uint256 bobValueBeforeMove = vault.convertToAssets(vault.balanceOf(bob));
        pool.updateInterest();

        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, Buffer(vault.buffer()).total());
        vm.stopPrank();

        uint256 bobValueAfterMove = vault.convertToAssets(vault.balanceOf(bob));
        uint256 aliceValueAfterBobMove = vault.convertToAssets(aliceShares);
        assertApproxEqAbs(bobValueAfterMove, bobValueBeforeMove, 1);
        assertApproxEqAbs(aliceValueAfterBobMove, aliceValueAfterInterest, 1);
        uint256 totalAssetsBeforeInterest = vault.totalAssets();

        vm.warp(vm.getBlockTimestamp() + warpTime);
        pool.updateInterest();

        {
            assertGt(vault.totalAssets(), totalAssetsBeforeInterest, "Total assets didn't increase with interest");
            uint256 earnedInterest = vault.totalAssets() - totalAssetsBeforeInterest;

            assertGt(vault.convertToAssets(vault.balanceOf(bob)), bobValueAfterMove, "Bob's value didn't increase due to interest");
            assertApproxEqAbs(vault.convertToAssets(vault.balanceOf(bob)) - bobValueAfterMove, ((earnedInterest * vault.balanceOf(bob)) / vault.totalSupply()), 1, "Bob's earned interest didn't match his share of the total earned interest");

            assertGt(vault.convertToAssets(aliceShares), aliceValueAfterMove, "Alice's value didn't increase due to interest");
            assertApproxEqAbs((vault.convertToAssets(aliceShares) - aliceValueAfterBobMove), ((earnedInterest * vault.balanceOf(alice)) / vault.totalSupply()), 1, "Alice's earned interest didn't match her share of the total earned interest");
        }
    }

    function test_moveToBuffer() public {
        pool.updateInterest();

        uint256 newRatio = 1000; // 10%
        vm.prank(admin);
        auth.setBufferRatio(newRatio);

        uint256 wadAssets = 100 * WAD;
        uint256 warpTime = 3 days;

        vm.prank(alice);
        vault.deposit(wadAssets, alice);

        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, _calculatePoolTarget(wadAssets));
        vm.stopPrank();

        _borrow(50 ether);
        vm.warp(vm.getBlockTimestamp() + warpTime);
        pool.updateInterest();

        // Over time the Pool earns interest, so need to refill the buffer to keep
        // 90% in pool and 10% in buffer
        uint256 targetForBuffer = _calculateBufferTarget(vault.totalAssets());
        uint256 amountToMove = targetForBuffer - Buffer(vault.buffer()).total();
        console.log("amountToMove                  ", amountToMove);
        console.log("targetForBuffer               ", targetForBuffer);
        console.log("Buffer(vault.buffer()).total()", Buffer(vault.buffer()).total());
        console.log("vault.totalAssets()           ", vault.totalAssets());
        console.log("wadAssets                     ", wadAssets);

        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, amountToMove);

        assertEq(Buffer(vault.buffer()).total(), targetForBuffer, "Buffer total didn't increase to target");
    }

    function test_moveBetweenBucketsToHigherPrice() public {
        _checkBucketMove(PRICE_ONE, PRICE_ONE - 1);
    }

    function test_moveBetweenBucketsToLowerPrice() public {
        _checkBucketMove(PRICE_ONE, PRICE_ONE + 1);
    }

    function _checkBucketMove(uint256 from, uint256 to) internal {
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        vm.startPrank(keeper);
        vault.moveFromBuffer(from, 100 ether);
        _assertLps(from, 100 ether);
        vault.move(from, to, 50 ether);
        _assertLps(from, 50 ether);
        _assertLps(to, 50 ether);
        assertEq(vault.lpToValue(from), 50 ether);
        assertEq(vault.lpToValue(to), 50 ether);
        assertEq(vault.totalAssets(), 100 ether);

        vault.move(from, to, type(uint256).max);
        vm.stopPrank();
        _assertLps(from, 0);
        _assertLps(to, 100 ether);
        assertEq(vault.lpToValue(from), 0);
        assertEq(vault.lpToValue(to), 100 ether);
        assertEq(vault.totalAssets(), 100 ether);
        assertEq(vault.getBuckets().length, 1);
    }

    function test_markForWithdrawalPermissionsAndState() public {
        vm.prank(alice);
        vault.deposit(100 ether, alice);
        vm.expectRevert(IPoolErrors.NoClaim.selector);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 100 ether);
        vm.expectRevert(IVault.NotAuthorized.selector);
        vm.prank(alice);
        vault.markForWithdrawal(PRICE_ONE);
        vm.expectRevert(IVault.NotAuthorized.selector);
        vm.prank(swapper);
        vault.markForWithdrawal(PRICE_ONE);
        vm.expectRevert(IPoolErrors.LenderNotSender.selector);
        vm.prank(keeper);
        pool.markForWithdrawal(address(vault), PRICE_ONE);

        vm.prank(admin);
        auth.pause();
        vm.expectRevert(IVault.VaultPaused.selector);
        vm.prank(admin);
        vault.markForWithdrawal(PRICE_ONE);
        vm.prank(admin);
        auth.unpause();

        vm.expectEmit(true, true, true, true, address(pool));
        emit IPoolEvents.MarkForWithdrawal(address(vault), PRICE_ONE, address(vault), 100 ether, 0);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        vm.expectRevert(IPoolErrors.AlreadyMarked.selector);
        vm.prank(admin);
        vault.markForWithdrawal(PRICE_ONE);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(IERC20(vault.asset()).balanceOf(address(pool)), 100 ether);
        assertEq(buffer.total(), 0);
    }

    function test_forfeitPermissionsAndPayableMark() public {
        assertEq(vault.maxForfeitWorth(), 0);
        vm.expectRevert(IVault.NotAuthorized.selector);
        vm.prank(keeper);
        vault.setMaxForfeitWorth(100 ether);
        vm.expectRevert(IVault.NotAuthorized.selector);
        vm.prank(swapper);
        vault.setMaxForfeitWorth(100 ether);
        vm.expectEmit(false, false, false, true, address(vault));
        emit IVault.MaxForfeitWorthSet(100 ether);
        vm.prank(admin);
        vault.setMaxForfeitWorth(100 ether);
        assertEq(vault.maxForfeitWorth(), 100 ether);

        _depositInPool();
        vm.expectRevert(IPoolErrors.NoClaim.selector);
        vm.prank(keeper);
        vault.forfeitExit(PRICE_ONE);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        vm.expectRevert(IVault.NotAuthorized.selector);
        vm.prank(alice);
        vault.forfeitExit(PRICE_ONE);
        vm.expectRevert(IVault.NotAuthorized.selector);
        vm.prank(swapper);
        vault.forfeitExit(PRICE_ONE);
        vm.expectRevert(IPoolErrors.ExitStillPayable.selector);
        vm.prank(admin);
        vault.forfeitExit(PRICE_ONE);

        vm.prank(admin);
        auth.pause();
        vm.expectRevert(IVault.VaultPaused.selector);
        vm.prank(keeper);
        vault.forfeitExit(PRICE_ONE);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.totalAssets(), 100 ether);
    }

    function test_forfeitStandingCapCoversSeparateWaitingPositions() public {
        uint256 amount = 9e11;
        vm.prank(alice);
        vault.deposit(WAD, alice);
        vm.startPrank(keeper);
        vault.moveFromBuffer(PRICE_ONE, amount);
        vault.moveFromBuffer(PRICE_ONE + 1, amount);
        vm.stopPrank();
        _borrow(amount);
        vm.prank(bob);
        pool.drawDebt(bob, amount, PRICE_ONE + 1, 300 ether, bytes32(0));

        vm.prank(admin);
        vault.setMaxForfeitWorth(amount);
        vm.startPrank(keeper);
        for (uint256 i = PRICE_ONE; i <= PRICE_ONE + 1; ++i) {
            vault.markForWithdrawal(i);
            _assertLps(i, amount);
            assertEq(vault.lpToValue(i), amount);
            (uint256 lp, uint256 worth) = pool.previewForfeitExit(address(vault), i);
            assertEq(lp, amount);
            assertEq(worth, 0);

            vm.expectEmit(true, true, false, true, address(pool));
            emit IPoolEvents.ExitForfeited(address(vault), i, amount, 0);
            (lp, worth) = vault.forfeitExit(i);
            assertEq(lp, amount);
            assertEq(worth, 0);
            _assertLps(i, 0);
            assertEq(vault.lpToValue(i), 0);
            assertEq(vault.maxForfeitWorth(), amount);
        }
        vm.stopPrank();
        assertEq(vault.getBuckets().length, 0);
        assertEq(vault.totalAssets(), WAD - 2 * amount);
        assertEq(vault.totalSupply(), WAD);
        assertEq(buffer.total(), WAD - 2 * amount);
        assertEq(vault.bufferLps(), buffer.Mana());
        assertEq(vault.removedCollateralValue(), 0);
        assertEq(vault.maxMint(alice), type(uint256).max);
    }

    function test_forfeitFundsCollateralWithoutBurning() public {
        _setUpVault(18, 6);
        uint256 unit = pool.collateralScale();
        vm.prank(alice);
        vault.deposit(unit - 1, alice);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, unit - 1);
        _borrow(unit - 1);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        _addCollateral(PRICE_ONE, unit);
        (,,, uint256 head,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertEq(head, 0);

        vm.warp(vm.getBlockTimestamp() + 1 days);
        uint256 cap = vault.lpToValue(PRICE_ONE);
        assertGe(cap, unit);
        vm.prank(admin);
        vault.setMaxForfeitWorth(cap);
        vm.prank(keeper);
        (uint256 lp, uint256 worth) = vault.forfeitExit(PRICE_ONE);
        assertEq(lp, 0);
        assertEq(worth, 0);
        _assertLps(PRICE_ONE, unit - 1);
        assertEq(vault.getBuckets()[0], PRICE_ONE);
        (bool marked,,, uint256 fundedHead,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);
        assertGt(fundedHead, head);
        (, uint256 collateral) = info.lenderExitClaimable(address(pool), PRICE_ONE, address(vault));
        assertEq(collateral, unit);
        assertEq(buffer.total(), 0);
        assertEq(vault.removedCollateralValue(), 0);
        vm.expectRevert(IPoolErrors.ExitStillPayable.selector);
        vm.prank(keeper);
        vault.forfeitExit(PRICE_ONE);
        _recover(swapper, PRICE_ONE, type(uint256).max);
        assertEq(IERC20(pool.collateralAddress()).balanceOf(swapper), 1);
    }

    function test_forfeitPoolCapBoundsTerminalWorth() public {
        _setUpVault(18, 6);
        vm.prank(alice);
        vault.deposit(1_000_001, alice);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 1_000_001);
        vm.startPrank(alice);
        IERC20(vault.asset()).approve(address(pool), 1);
        pool.addQuoteToken(1, PRICE_ONE, block.timestamp);
        vm.stopPrank();

        bytes32 principal = _borrow(1_000_000);
        vm.startPrank(bob);
        (, bytes32 called) = pool.drawDebt(bob, 1, PRICE_ONE, WAD, bytes32(0));
        (, bytes32 repaid) = pool.drawDebt(bob, 1, PRICE_ONE, WAD, bytes32(0));
        IERC20(vault.asset()).approve(address(pool), type(uint256).max);
        vm.stopPrank();
        vm.startPrank(alice);
        pool.markForWithdrawal(alice, PRICE_ONE);
        pool.forfeitExit(PRICE_ONE, 0);
        vm.stopPrank();
        vm.prank(bob);
        pool.repayDebt(bob, type(uint256).max, 0, bob, PRICE_ONE, principal);
        vm.startPrank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        vm.stopPrank();
        _assertLps(PRICE_ONE, 1);

        vm.warp(vm.getBlockTimestamp() + 8 days);
        pool.callLoan(called);
        vm.prank(bob);
        pool.repayDebt(bob, type(uint256).max, 0, bob, PRICE_ONE, repaid);
        (uint256 lp, uint256 worth) = pool.previewForfeitExit(address(vault), PRICE_ONE);
        assertEq(lp, 1);
        assertEq(worth, 1e12 + 1);
        assertLt(vault.lpToValue(PRICE_ONE), worth);

        vm.prank(admin);
        vault.setMaxForfeitWorth(worth - 1);
        vm.expectRevert(IPoolErrors.InvalidAmount.selector);
        vm.prank(keeper);
        vault.forfeitExit(PRICE_ONE);
        _assertLps(PRICE_ONE, 1);

        vm.startPrank(admin);
        vault.setMaxForfeitWorth(worth);
        (uint256 burned, uint256 released) = vault.forfeitExit(PRICE_ONE);
        vm.stopPrank();
        assertEq(burned, lp);
        assertEq(released, worth);
        _assertLps(PRICE_ONE, 0);
        assertEq(vault.totalAssets(), 1_000_000);
        assertEq(buffer.total(), 1_000_000);
    }

    function test_directRemovalLimitedByUnlentQuote() public {
        _depositInPool();
        _borrow(60 ether);
        vm.expectEmit(true, true, false, true, address(vault));
        emit IVault.MoveToBuffer(keeper, address(pool), PRICE_ONE, 40 ether);
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 60 ether);
        (bool marked,,,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertFalse(marked);
        assertEq(buffer.total(), 40 ether);
        assertEq(vault.maxWithdraw(alice), 40 ether);
        assertEq(vault.totalAssets(), 100 ether);
    }

    function test_delayedFundingAndPartialQuoteClaim() public {
        _depositInPool();
        _borrow(100 ether);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        _assertLps(PRICE_ONE, 100 ether);
        vm.expectRevert(IPoolErrors.InsufficientLiquidity.selector);
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);

        vm.startPrank(alice);
        IERC20(vault.asset()).approve(address(pool), 100 ether);
        pool.addQuoteToken(40 ether, PRICE_ONE, vm.getBlockTimestamp());
        vm.stopPrank();
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.lpToValue(PRICE_ONE), 100 ether);
        vm.expectEmit(true, true, false, true, address(vault));
        emit IVault.MoveToBuffer(keeper, address(pool), PRICE_ONE, 40 ether);
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 60 ether);
        assertEq(buffer.total(), 40 ether);
        assertEq(vault.bufferLps(), 40 ether);
        assertEq(vault.totalAssets(), 100 ether);
        (bool marked,,,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertTrue(marked);

        vm.prank(alice);
        pool.addQuoteToken(60 ether, PRICE_ONE, vm.getBlockTimestamp());
        _assertLps(PRICE_ONE, 60 ether);
        vm.prank(admin);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 0);
        assertEq(buffer.total(), 100 ether);
        assertEq(vault.getBuckets().length, 0);
        (marked,,,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertFalse(marked);
    }

    function test_userOperationsLeavePositionUnmarked() public {
        vm.prank(alice);
        vault.deposit(100 ether, alice);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 80 ether);
        vm.startPrank(alice);
        vault.deposit(5 ether, alice);
        vault.mint(5 ether, alice);
        vault.withdraw(10 ether, alice, alice);
        vault.redeem(20 ether, alice, alice);
        vm.expectRevert(abi.encodeWithSelector(ERC4626.ERC4626ExceededMaxWithdraw.selector, alice, 1, 0));
        vault.withdraw(1, alice, alice);
        vm.stopPrank();
        (bool marked,,,,,,) = pool.lenderExit(PRICE_ONE, address(vault));
        assertFalse(marked);
        _assertLps(PRICE_ONE, 80 ether);
        assertEq(buffer.total(), 0);
    }

    function test_fail_moveFromBuffer_paused() public {
        vm.prank(admin);
        auth.pause();
        vm.expectRevert(abi.encodeWithSelector(IVault.VaultPaused.selector));
        vm.prank(keeper);
        vault.moveFromBuffer(0, 0);
    }

    function test_fail_moveToBuffer_paused() public {
        vm.prank(admin);
        auth.pause();
        vm.expectRevert(abi.encodeWithSelector(IVault.VaultPaused.selector));
        vm.prank(keeper);
        vault.moveToBuffer(0, 0);
    }

    function test_fail_move_paused() public {
        vm.prank(admin);
        auth.pause();
        vm.expectRevert(abi.encodeWithSelector(IVault.VaultPaused.selector));
        vm.prank(keeper);
        vault.move(0, 0, 0);
    }

    // KEEPER PERMISSION TESTS
    function test_keeper_canCallMove() public {
        // Setup: deposit funds and move to bucket
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        // First setup some funds in a bucket
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Keeper should be able to call move
        vm.prank(keeper);
        vault.move(PRICE_ONE, PRICE_ONE + 100, 10 ether);

        // Verify the move worked
        assertTrue(vault.lps(PRICE_ONE + 100) > 0, "Move should have created LPs in destination bucket");
    }

    function test_admin_canCallMove() public {
        // Setup: deposit funds and move to bucket
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Admin should be able to call move
        vm.prank(admin);
        vault.move(PRICE_ONE, PRICE_ONE + 100, 10 ether);

        // Verify the move worked
        assertTrue(vault.lps(PRICE_ONE + 100) > 0, "Admin move should have worked");
    }

    function test_keeper_canCallMoveFromBuffer() public {
        // Setup: deposit funds
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        // Keeper should be able to call moveFromBuffer
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Verify the move worked
        assertTrue(vault.lps(PRICE_ONE) > 0, "MoveFromBuffer should have created LPs in bucket");
        assertTrue(vault.bufferLps() < 100 ether, "Buffer LPs should have decreased");
    }

    function test_keeper_canCallMoveToBuffer_shouldWork() public {
        // Setup: deposit funds and create bucket
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Only admin/keeper should be able to call moveToBuffer
        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, 10 ether);

        // Verify the move worked
        assertTrue(vault.bufferLps() > 0, "MoveToBuffer should have increased buffer LPs");
    }

    function test_fail_nonKeeper_cannotCallMove() public {
        // Setup: deposit funds and move to bucket
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Non-keeper, non-admin should not be able to call move
        vm.expectRevert(abi.encodeWithSelector(IVault.NotAuthorized.selector));
        vm.prank(bob);
        vault.move(PRICE_ONE, PRICE_ONE + 100, 10 ether);
    }

    function test_fail_nonKeeper_cannotCallMoveFromBuffer() public {
        // Setup: deposit funds
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        // Non-keeper should not be able to call moveFromBuffer
        vm.expectRevert(abi.encodeWithSelector(IVault.NotAuthorized.selector));
        vm.prank(bob);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);
    }

    function test_fail_admin_cannotCallMoveFromBuffer() public {
        // Setup: deposit funds
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        // Admin should not be able to call moveFromBuffer (only keepers)
        vm.expectRevert(abi.encodeWithSelector(IVault.NotAuthorized.selector));
        vm.prank(admin);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);
    }

    function test_removedKeeper_cannotCallMove() public {
        // Setup: deposit funds
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        // Setup initial bucket
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Verify bob can call move
        vm.prank(keeper);
        vault.move(PRICE_ONE, PRICE_ONE + 100, 5 ether);

        // Remove keeper
        vm.prank(admin);
        auth.setKeeper(keeper, false);

        // Keeper should no longer be able to call move
        vm.expectRevert(abi.encodeWithSelector(IVault.NotAuthorized.selector));
        vm.prank(keeper);
        vault.move(PRICE_ONE, PRICE_ONE + 200, 5 ether);
    }

    function test_removedKeeper_cannotCallMoveFromBuffer() public {
        // Setup: deposit funds
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        // Verify bob can call moveFromBuffer
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 20 ether);

        // Remove keeper
        vm.prank(admin);
        auth.setKeeper(keeper, false);

        // Keeper should no longer be able to call moveFromBuffer
        vm.expectRevert(abi.encodeWithSelector(IVault.NotAuthorized.selector));
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE + 100, 20 ether);
    }

    function test_multipleKeepers_canAllCallFunctions() public {
        // Setup: deposit funds
        vm.prank(alice);
        vault.deposit(200 ether, alice);

        // Add multiple keepers
        vm.startPrank(admin);
        auth.setKeeper(keeper, true);
        auth.setKeeper(bob, true);
        vm.stopPrank();

        // Both keepers should be able to call moveFromBuffer
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        vm.prank(bob);
        vault.moveFromBuffer(PRICE_ONE + 100, 50 ether);

        // Both keepers should be able to call move
        vm.prank(keeper);
        vault.move(PRICE_ONE, PRICE_ONE + 200, 10 ether);

        vm.prank(bob);
        vault.move(PRICE_ONE + 100, PRICE_ONE + 300, 10 ether);

        // Verify all operations worked
        assertTrue(vault.lps(PRICE_ONE) > 0, "Keeper's moveFromBuffer should have worked");
        assertTrue(vault.lps(PRICE_ONE + 100) > 0, "Bob's moveFromBuffer should have worked");
        assertTrue(vault.lps(PRICE_ONE + 200) > 0, "Keeper's move should have worked");
        assertTrue(vault.lps(PRICE_ONE + 300) > 0, "Bob's move should have worked");
    }

    function test_fail_nonAuthUser_cannotCallMoveToBuffer() public {
        // Setup: deposit funds and create bucket
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Non-admin, non-keeper (bob) should not be able to call moveToBuffer
        vm.expectRevert(abi.encodeWithSelector(IVault.NotAuthorized.selector));
        vm.prank(bob);
        vault.moveToBuffer(PRICE_ONE, 10 ether);
    }

    function test_admin_canCallMoveToBuffer() public {
        // Setup: deposit funds and create bucket
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 50 ether);

        // Admin should be able to call moveToBuffer
        vm.prank(admin);
        vault.moveToBuffer(PRICE_ONE, 10 ether);

        // Verify the move worked
        assertTrue(vault.bufferLps() > 0, "Admin moveToBuffer should have increased buffer LPs");
    }

    function test_onlyLiveWorthAccruesInterestWhileMarked() public {
        _depositInPool();
        _borrow(60 ether);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        vm.warp(vm.getBlockTimestamp() + 1 days);
        (,, uint256 liveLp, uint256 liveWorth, uint256 fundedWorth) =
            info.lenderPosition(address(pool), PRICE_ONE, address(vault));
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(liveLp, 60 ether);
        assertGt(liveWorth, 60 ether);
        assertEq(fundedWorth, 40 ether);
        assertEq(vault.lpToValue(PRICE_ONE), liveWorth + fundedWorth);
        assertEq(vault.totalAssets(), liveWorth + fundedWorth);
    }

    function test_markedPositionStopsEarningWhileBorrowerDebtGrows() public {
        vm.prank(alice);
        vault.deposit(300 ether, alice);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 300 ether);
        bytes32 loanId = _borrow(280 ether);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);

        vm.warp(vm.getBlockTimestamp() + 365 days);
        (uint256 stop,) = pool.loanStop(loanId);
        assertGt(stop, 0);
        assertGt(info.inflatorAt(address(pool), vm.getBlockTimestamp()), stop);
        (uint256 deposit, uint256 debt,,) = info.bucketUtilization(address(pool), PRICE_ONE);
        assertGt(debt, 300 ether);
        uint256 assets = vault.totalAssets();
        assertGt(assets, 300 ether);
        assertLe(assets, 20 ether + 300 ether * 98 / 100);

        vm.warp(vm.getBlockTimestamp() + 1 days);
        (, uint256 laterDebt,,) = info.bucketUtilization(address(pool), PRICE_ONE);
        assertGt(laterDebt, debt);
        assertEq(vault.lpToValue(PRICE_ONE), assets);
        assertEq(vault.totalAssets(), assets);
        assertEq(vault.maxWithdraw(alice), 0);

        vm.prank(keeper);
        (, uint256 lenderCollateral, uint256 callerCollateral,) = pool.callLoan(loanId);
        assertEq(lenderCollateral, deposit);
        assertEq(callerCollateral, 300 ether * 2 / 100);
        assertEq(IERC20(pool.collateralAddress()).balanceOf(keeper), callerCollateral);
        (uint256 quote, uint256 collateral) = info.lenderExitClaimable(address(pool), PRICE_ONE, address(vault));
        assertEq(quote, 20 ether);
        assertEq(collateral, lenderCollateral);
        assertEq(vault.totalAssets(), quote + collateral);
        _assertLps(PRICE_ONE, 300 ether);
        assertEq(buffer.total(), 0);
    }

    function _depositInPool() internal {
        vm.prank(alice);
        vault.deposit(100 ether, alice);
        _assertLps(PRICE_ONE, 0);
        vm.prank(keeper);
        vault.moveFromBuffer(PRICE_ONE, 100 ether);
        _assertLps(PRICE_ONE, 100 ether);
    }

    function test_fullyFundedPositionRetainsValue() public {
        _depositInPool();
        assertEq(vault.lpToValue(PRICE_ONE), 100 ether);
        vm.prank(admin);
        vault.markForWithdrawal(PRICE_ONE);

        (uint256 lp, bool marked, uint256 liveLp, uint256 liveWorth, uint256 fundedWorth) =
            info.lenderPosition(address(pool), PRICE_ONE, address(vault));
        assertTrue(marked);
        assertEq(lp, 100 ether);
        assertEq(liveLp, 0);
        assertEq(liveWorth, 0);
        assertEq(fundedWorth, 100 ether);
        (uint256 bucketLp,,) = pool.bucketInfo(PRICE_ONE);
        assertEq(bucketLp, 0);
        _assertLps(PRICE_ONE, 100 ether);
        assertEq(vault.getBuckets()[0], PRICE_ONE);
        assertEq(vault.lpToValue(PRICE_ONE), 100 ether);
        assertEq(vault.totalAssets(), 100 ether);
        assertEq(buffer.total(), 0);
        assertEq(info.availableQuoteTokenAmount(address(pool)), 0);
        assertEq(vault.maxWithdraw(alice), 0);
        assertEq(vault.previewRedeem(vault.balanceOf(alice)), 100 ether);

        vm.prank(admin);
        auth.pause();
        assertEq(vault.previewRedeem(vault.balanceOf(alice)), 100 ether);
        assertEq(vault.maxRedeem(alice), 0);
        assertEq(vault.totalAssets(), 100 ether);
    }

    function testFuzz_thirdPartyFundingPreservesLenderLp(uint256 borrowed) public {
        _depositInPool();
        borrowed = bound(borrowed, 1 ether, 99 ether);
        bytes32 loanId = _borrow(borrowed);
        vm.prank(keeper);
        vault.markForWithdrawal(PRICE_ONE);
        _assertLps(PRICE_ONE, 100 ether);
        (,, uint256 liveLp, uint256 liveWorth, uint256 fundedWorth) =
            info.lenderPosition(address(pool), PRICE_ONE, address(vault));
        assertEq(liveLp, borrowed);
        assertEq(liveWorth, borrowed);
        assertEq(fundedWorth, 100 ether - borrowed);
        assertEq(vault.lpToValue(PRICE_ONE), 100 ether);
        assertEq(vault.totalAssets(), 100 ether);

        vm.startPrank(bob);
        IERC20(vault.asset()).approve(address(pool), type(uint256).max);
        pool.repayDebt(bob, type(uint256).max, 0, bob, PRICE_ONE, loanId);
        vm.stopPrank();
        _assertLps(PRICE_ONE, 100 ether);
        (,, liveLp, liveWorth, fundedWorth) = info.lenderPosition(address(pool), PRICE_ONE, address(vault));
        assertEq(liveLp, 0);
        assertEq(liveWorth, 0);
        assertEq(fundedWorth, 100 ether);
        assertEq(vault.lpToValue(PRICE_ONE), 100 ether);

        vm.prank(keeper);
        vault.moveToBuffer(PRICE_ONE, borrowed);
        _assertLps(PRICE_ONE, 100 ether);
        (,, liveLp, liveWorth, fundedWorth) = info.lenderPosition(address(pool), PRICE_ONE, address(vault));
        assertEq(liveLp, 0);
        assertEq(liveWorth, 0);
        assertEq(fundedWorth, 100 ether - borrowed);
        assertEq(vault.lpToValue(PRICE_ONE), fundedWorth);
        assertEq(buffer.total(), borrowed);
        assertEq(vault.totalAssets(), 100 ether);

        vm.prank(admin);
        vault.moveToBuffer(PRICE_ONE, type(uint256).max);
        _assertLps(PRICE_ONE, 0);
        assertEq(vault.getBuckets().length, 0);
        assertEq(vault.lpToValue(PRICE_ONE), 0);
        assertEq(buffer.total(), 100 ether);
        assertEq(vault.totalAssets(), 100 ether);
    }
}
