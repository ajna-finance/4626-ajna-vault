// SPDX-License-Identifier: LicenseRef-SkyAlpha-Proprietary
// © 2025 SkyAlpha Ventures LLC. All rights reserved. Use subject to LICENSE.txt.
// No claims against contributors: to the maximum extent permitted by applicable law, each contributor
// provides its contributions "AS IS", disclaims all warranties, and shall have no liability whatsoever
// for any damages arising from or relating to the Software or its use.

pragma solidity ^0.8.18;

import {Test, console} from "forge-std/Test.sol";
import {IPool} from "ajna-core/interfaces/pool/IPool.sol";
import {PoolInfoUtils} from "ajna-core/PoolInfoUtils.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import {Vault} from "../src/Vault.sol";
import {Buffer} from "../src/Buffer.sol";
import {IBuffer} from "../src/interfaces/IBuffer.sol";
import {IVault} from "../src/interfaces/IVault.sol";
import {VaultAuth, IVaultAuth} from "../src/VaultAuth.sol";
import {ERC4626} from "../src/ERC4626.sol";

import {ERC20PoolFactory} from "ajna-core/ERC20PoolFactory.sol";
import {IPoolErrors} from "ajna-core/interfaces/pool/commons/IPoolErrors.sol";
import {MockERC20} from "./mocks/MockERC20.sol";

abstract contract VaultBaseTest is Test {
    
    uint256 public constant WAD = 10 ** 18;

    uint256 internal constant PRICE_ONE = 4156;

    address public alice   = makeAddr("alice");
    address public bob     = makeAddr("bob");
    address public keeper  = makeAddr("keeper");
    address public admin   = makeAddr("admin");
    address public swapper = makeAddr("swapper");

    Vault         public vault;
    VaultAuth     public auth;
    Buffer        public buffer;
    IPool         public pool;
    PoolInfoUtils public info;

    function setUp() public virtual {
        _setUpVault(18, 18);
    }

    function _deployPool(address collateral, address quote) internal returns (IPool) {
        ERC20PoolFactory factory = new ERC20PoolFactory(makeAddr("ajna"));
        return IPool(factory.deployPool(collateral, quote, 7 days, 0.05 ether));
    }

    function _setUpVault(uint8 quoteDecimals, uint8 collateralDecimals) internal {
        MockERC20 quote = new MockERC20("QuoteToken", "QT", quoteDecimals);
        MockERC20 collateral = new MockERC20("Collateral", "COL", collateralDecimals);
        _setUpVault(quote, collateral);
    }

    function _setUpVault(MockERC20 quote, MockERC20 collateral) internal {
        pool = _deployPool(address(collateral), address(quote));
        info = new PoolInfoUtils();
        auth = new VaultAuth();
        vault = new Vault(pool, address(info), IERC20(pool.quoteTokenAddress()), "Vault", "VAULT", IVaultAuth(address(auth)));
        buffer = Buffer(vault.buffer());

        vm.startPrank(alice);
        IERC20(vault.asset()).approve(address(vault), type(uint256).max);
        vm.stopPrank();
        vm.startPrank(bob);
        IERC20(vault.asset()).approve(address(vault), type(uint256).max);
        vm.stopPrank();

        quote.mint(alice, 1000 * 10 ** uint256(quote.decimals()));
        quote.mint(bob, 1000 * 10 ** uint256(quote.decimals()));

        // Transfer admin rights to test admin and configure
        auth.setAdmin(admin);
        vm.startPrank(admin);
        auth.setSwapper(swapper);
        auth.setKeeper(keeper, true);
        vm.stopPrank();
    }

    function _calculateBufferTarget(uint256 _totalAssets) internal view returns (uint256) {
        // TODO replace with the configurable buffer ratio when admin is added
        return (_totalAssets * auth.bufferRatio()) / 10000;
    }

    function _calculatePoolTarget(uint256 _totalAssets) internal view returns (uint256) {
        // TODO replace with the configurable pool ratio when admin is added
        return (_totalAssets * (10000 - auth.bufferRatio())) / 10000;
    }

    function _borrow(uint256 amount) internal returns (bytes32 loanId) {
        vm.warp(vm.getBlockTimestamp() + 20 minutes);
        address collateral = pool.collateralAddress();
        deal(collateral, bob, 1000 * 10 ** uint256(ERC20(collateral).decimals()));
        vm.startPrank(bob);
        IERC20(collateral).approve(address(pool), type(uint256).max);
        (, loanId) = pool.drawDebt(bob, amount, PRICE_ONE, 300 ether, bytes32(0));
        vm.stopPrank();
    }

    function _addCollateral(uint256 index, uint256 amount) internal {
        MockERC20 collateral = MockERC20(pool.collateralAddress());
        collateral.mint(alice, amount / pool.collateralScale());
        vm.startPrank(alice);
        collateral.approve(address(pool), type(uint256).max);
        pool.addCollateral(amount, index, vm.getBlockTimestamp());
        vm.stopPrank();
    }

    function _recover(address caller, uint256 index, uint256 amount) internal {
        uint256[] memory indexes = new uint256[](1);
        indexes[0] = index;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = amount;
        vm.prank(caller);
        vault.recoverCollateral(indexes, amounts);
    }

    function _assertLps(uint256 index, uint256 expected) internal view {
        assertEq(vault.lps(index), expected);
        assertEq(pool.lenderInfo(index, address(vault)), expected);
    }
}
