# ERC-4626 Ajna Vault - Overview

The ERC-4626 tokenized vault allocates quote token deposits into an Ajna v3 pool while maintaining a configurable liquidity Buffer for fast exits. The system exposes a standard 4626 interface for integrators (frontends, SDKs, and protocols), plus admin/keeper controls for bucket and buffer management.

* Users interact via standard 4626 flows: deposit/mint (converting assets to shares) and withdraw/redeem (converting shares to assets).
* A local Buffer pays synchronous withdrawals. The admin can set a target ratio for keeper transfers.
* Keepers can move liquidity between the buffer and between Ajna buckets to optimize yield/liquidity.
* An Admin manages parameters like fees, caps, roles, and the pause/unpause state for user safety.

## Why it exists
* Provide a standard ERC-4626 interface for integrators.
* Maintain a configurable Buffer ratio so users can withdraw quickly.
* Allow controlled rebalancing of liquidity between buckets for yield/liquidity targeting.

## What it does

| Call | Caller specifies | Return value |
|---|---|---|
| `deposit` | Gross quote to pay | Shares minted after the toll |
| `mint` | Exact shares to mint | Gross quote paid, including the toll |
| `withdraw` | Net quote to receive | Shares burned to cover the payment and tax |
| `redeem` | Exact shares to burn | Net quote received after tax |

Quote amounts in these calls use the asset's native decimals. Shares use 18 decimals. The vault sends fees to [VaultAuth](docs/VaultAuth_API.md) and credits the [Buffer](docs/Buffer_API.md) with net deposits. The vault's `Deposit` and `Withdraw` events report net quote amounts. See the [Vault API](docs/Vault_API.md#events) for event emitters, limits and previews.

Keepers move liquidity between the Buffer and Ajna buckets or between eligible buckets. Idle Buffer quote earns no interest. A positive `bufferRatio` sets a local target for keeper movements. Zero disables the ratio check. In the usual Euler Earn deployment, a separate liquid strategy serves metavault withdrawals. At either ratio the vault itself pays withdrawals only from its local Buffer.

During an admin pause or pending collateral settlement, all four ERC-4626 previews continue to use the current share price and applicable fees. Euler Earn uses `previewRedeem(shares)` to value its vault shares after withdrawal tax. While paused, the vault returns zero from all four limits and rejects deposits, mints, withdrawals and redemptions.

## Ajna v3 exits

The vault values each position at live worth plus unpaid funded worth. Only quote in the local Buffer is immediately available for user withdrawals. The admin or a keeper can withdraw available quote directly with `moveToBuffer` or irrevocably queue a whole bucket position with `markForWithdrawal` and collect funded quote through `moveToBuffer`. Each Buffer credit reflects whole transferable quote units.

Marked positions can owe both quote and collateral independently. A partial payment can leave LP unchanged, and a claim with a maximum request can burn funded LP for zero payment. The admin or swapper handles collateral recovery and quote return.

For unpayable marks, the admin can set a standing limit on the vault with `setMaxForfeitWorth`. It defaults to zero, which disables explicit forfeiture. A positive limit in quote WAD wei lets the admin or a keeper call `forfeitExit(index)` for one remaining position per call. Both the vault’s book value and Ajna’s loss measure must fit the cap. Repeated calls can incur losses above the cap in aggregate. A burn permanently gives up the position. A `(0, 0)` result leaves the mark open for payment. Neither outcome credits the Buffer. See [capped forfeiture](docs/Vault_API.md#capped-forfeiture) and [exit and settlement risks](docs/Vault_Risks.md).

## Components
- Vault (`Vault.sol`): Main 4626 vault entry point. Mints/burns shares, reports total assets, enforces caps/fees, and orchestrates bucket/buffer moves.
- VaultAuth (`VaultAuth.sol`): Role & policy hub (admin, swapper, keepers) and configuration (deposit cap, buffer ratio, toll/tax fees, min bucket index, pause).
- Buffer (`Buffer.sol`): Simple reserve that holds a portion of the quote token to satisfy withdrawals and speed up user exits.
- AjnaVaultLibrary (`AjnaVaultLibrary.sol`): Utilities that implement the low-level mechanics of moving funds between Ajna buckets and the Buffer and doing safety/math checks.
- Interfaces: `IVault`, `IVaultAuth`, `IBuffer` define the canonical events, errors, and function surfaces used across the system.

## Install and Testing
Use [Foundry](https://getfoundry.sh/forge/overview/) with Solidity 0.8.28. The vault pins [Ajna v3](https://github.com/ajna-finance/ajna-v3/tree/c31e2286e54e68dfc684dd6d2652dc17a89bdeb9) under the existing `lib/ajna-core` path. Sync the submodule URL when switching from v2 and initialize the nested libraries.

```bash
git submodule sync --recursive
git submodule update --init --recursive
forge build --sizes
forge test
```

The existing `make build` and `make test` commands are also available. The default profile uses optimized via-IR compilation with zero optimizer runs, Paris and no bytecode hash.

The shared Foundry fixture deploys an ERC20PoolFactory pool with a seven-day loan term, a 5% starting rate at target utilization, matching PoolInfoUtils and a fresh vault. Index 4156 has price one. The pool and exit tests run locally without RPC. To run the USDT deployment check with the mainnet token, set `ETH_RPC_URL` to a mainnet archive endpoint. Otherwise it uses a local six-decimal token.

## Deployment

Deploy a new vault for v3. Its pool and Info addresses are immutable. The default Foundry profile grants read-only access to `./config` and `./test/mocks`. Copy [the example configuration](config/vault-config.example.json) to `config/vault-config.json`, replace the placeholders in the copy and verify these inputs before deploying.

- Set `pool` to the v3 ERC-20 pool from the intended factory for the collateral token, quote token and loan term in seconds. Verify the pool's `loanTerm()`.
- Set `sage` to PoolInfoUtils from the matching v3 revision.
- Set `asset` to the pool's `quoteTokenAddress()`. The v3 factory requires 6–18 decimals for both quote and collateral. The standalone vault conversion code still supports 1–18 quote decimals.
- Set `depositCap` in raw quote units. For a cap of one million tokens, use `1000000000000` at six decimals or `1000000000000000000000000` at 18 decimals. Set `bufferRatio`, `toll` and `tax` in basis points.

The deployment script checks the quote token and decimals. Verify the factory, term and Info revision separately. Check the deployed `VaultAuth.depositCap()` against the intended value. An omitted or unreadable cap defaults to zero, which disables the configured deposit and [mint limits](docs/Vault_API.md#mint-limit).

```bash
export CONFIG_PATH=config/vault-config.json
export ETH_RPC_URL=<your-rpc-url>
export PRIVATE_KEY=<your_private_key>
forge script script/Vault.s.sol --rpc-url $ETH_RPC_URL --private-key $PRIVATE_KEY --broadcast
```

The script will output all deployed contract addresses and configuration details.

After deployment, verify `vault.maxForfeitWorth()`. To enable forfeiture, the admin calls `vault.setMaxForfeitWorth(limit)` once. For example, `10^12` quote WAD wei equals one raw unit of a six-decimal quote token. The admin can lower the limit or set it back to zero at any time.

And then verification:
```bash
forge verify-contract <VAULT_ADDRESS> Vault --etherscan-api-key $ETHERSCAN_API_KEY
forge verify-contract <VAULTAUTH_ADDRESS> VaultAuth --etherscan-api-key $ETHERSCAN_API_KEY
```
