// SPDX-License-Identifier: LicenseRef-SkyAlpha-Proprietary
// © 2025 SkyAlpha Ventures LLC. All rights reserved. Use subject to LICENSE.txt.
// No claims against contributors: to the maximum extent permitted by applicable law, each contributor
// provides its contributions "AS IS", disclaims all warranties, and shall have no liability whatsoever
// for any damages arising from or relating to the Software or its use.

pragma solidity ^0.8.18;

import {Test, console} from "forge-std/Test.sol";

import "./Vault.base.t.sol";

contract VaultUSDTDeployTest is VaultBaseTest {
    address public constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;
    address public deployer = makeAddr("deployer");

    function setUp() public override {
        address quote;
        try vm.envString("ETH_RPC_URL") returns (string memory rpcUrl) {
            vm.createSelectFork(rpcUrl, 23955000);
            quote = USDT;
        } catch {
            quote = address(new MockERC20("USDT", "USDT", 6));
        }
        pool = _deployPool(address(new ERC20("Collateral", "COL")), quote);
        info = new PoolInfoUtils();
    }

    function test_deployVaultWithUSDT() public {
        vm.startPrank(deployer);

        // Deploy VaultAuth
        auth = new VaultAuth();

        // This should fail or expose the issue
        try this.deployVault() returns (Vault v) {
            vault = v;
        } catch Error(string memory reason) {
            console.log("FAILED: Deployment reverted with reason:");
            console.log(reason);
            revert(reason);
        } catch (bytes memory lowLevelData) {
            console.log("FAILED: Deployment reverted with low-level error");
            console.logBytes(lowLevelData);
            revert("Deployment failed with low-level error");
        }

        vm.stopPrank();
        assertEq(vault.assetDecimals(), 6);
        assertEq(vault.asset(), pool.quoteTokenAddress());
    }

    // External function to enable try/catch
    function deployVault() external returns (Vault) {
        return new Vault(
            pool,
            address(info),
            IERC20(pool.quoteTokenAddress()),
            "USDT Vault",
            "vUSDT",
            IVaultAuth(address(auth))
        );
    }
}
