// SPDX-License-Identifier: LicenseRef-SkyAlpha-Proprietary
// © 2025 SkyAlpha Ventures LLC. All rights reserved. Use subject to LICENSE.txt.
// No claims against contributors: to the maximum extent permitted by applicable law, each contributor
// provides its contributions "AS IS", disclaims all warranties, and shall have no liability whatsoever
// for any damages arising from or relating to the Software or its use.

pragma solidity ^0.8.18;

import {PoolMock} from "./PoolMock.sol";
contract SageMock {
    function bucketInfo(address _pool, uint256 _bucket) external view returns (uint256, uint256, uint256, uint256, uint256) {
        PoolMock pool = PoolMock(_pool);
        return (1e18, pool.bucketAssets(_bucket), 0, pool.bucketLps(_bucket), 0);
    }

    function lenderPosition(address _pool, uint256 _bucket, address) external view returns (uint256, bool, uint256, uint256, uint256) {
        PoolMock pool = PoolMock(_pool);
        uint256 lp = pool.bucketLps(_bucket);
        return (lp, false, lp, pool.bucketAssets(_bucket), 0);
    }
}
