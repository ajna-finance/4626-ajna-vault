# Vault & IVault API Reference
The [Vault](../src/Vault.sol) and [IVault](../src/interfaces/IVault.sol) interface explain how the Ajna ERC-4626 Vault works and how to use it. It lists every callable function with purpose, inputs/outputs, and notes, plus a quick guide to errors, events, and the safety modifiers that gate actions. The ERC-4626 entry points (`totalAssets`, `decimals`, `deposit/mint`, `withdraw/redeem`) are also described so integrators can build against the vault with predictable behavior.

Asset amounts in ERC-4626 calls use the quote token's native decimals. Vault shares use 18 decimals. A WAD amount represents `10^18` units per token.

## Errors

| **Name** | **When it fires** | **Impact / Next steps** |
|----------|-------------------|--------------------------|
| `InvalidQuoteToken()` | The constructor asset differs from the pool's quote token. | Ensure the asset passed matches the pool’s `quoteTokenAddress()`. |
| `ReentrancyLockActive()` | A function is called while the vault’s lock is active. | Prevents nested calls; retry once the lock is released. |
| `InvalidAssetDecimals(uint8 decimals)` | The constructor reads zero or more than 18 quote decimals. | The Ajna v3 factory requires 6–18 decimals for both tokens. |
| `DustyBucket(address pool, uint256 bucket)` | A fill leaves less than `LP_DUST`, or a reduction leaves positive LP below that threshold after the mark clears or on an unmarked position. | Choose a bucket/amount large enough to avoid dust. |
| `NotAuthorized()` | Caller lacks required role. | Call must be from admin, keeper, or swapper as appropriate. |
| `VaultUnpaused()` | `returnQuoteToken` requires an Auth pause or positive pending collateral value. | Check `vault.paused()` before returning quote. |
| `VaultPaused()` | A call guarded by `notPaused` sees either pause condition. `recoverCollateral` checks only the Auth pause. | Unpause vault (admin) or wait until collateral settlement. |
| `ERC4626ExceededMaxDeposit(address receiver, uint256 assets, uint256 max)` | The gross deposit exceeds `maxDeposit(receiver)`. | Reduce `assets` to at most `maxDeposit(receiver)`. |
| `ERC4626ExceededMaxMint(address receiver, uint256 shares, uint256 max)` | The requested shares exceed `maxMint(receiver)`. | Reduce `shares` to at most `maxMint(receiver)`. |
| `ERC4626ExceededMaxWithdraw(address owner, uint256 assets, uint256 max)` | The requested net quote exceeds `maxWithdraw(owner)`. | Reduce `assets` to at most `maxWithdraw(owner)`. |
| `ERC4626ExceededMaxRedeem(address owner, uint256 shares, uint256 max)` | The requested shares exceed `maxRedeem(owner)`. | Reduce `shares` to at most `maxRedeem(owner)`. |
| `ForfeitCapExceeded()` | The standing cap is zero or the remaining position's book value exceeds it. | Check the vault's standing cap and remaining position value before forfeiture. |
| `BufferRatioExceeded()` | Move would breach buffer ratio limits. | Adjust move size or parameters to respect configured ratio. |
| `BucketLPDangerous(address pool, uint256 bucket, uint256 bucketLP)` | The destination has between 1 and 1,000,000 live LP units inclusive. | Select a different bucket or wait until the state changes. |
| `BucketIndexTooLow(address pool, uint256 bucket, uint256 minBucketIndex)` | Attempted move below `minBucketIndex`. | Choose a bucket ≥ `minBucketIndex`. |

`IVault` also declares `InvalidDeposit()`, `RemovedCollateralValueNotZero()`, `DepositCapExceeded()` and `ZeroAddress()`. The current vault has no revert sites for these declarations. [VaultAuth](VaultAuth_API.md#errors) uses `ZeroAddress()` in `setAdmin`. Pool, [Buffer](Buffer_API.md#errors) and token calls can also propagate their own errors.

## Events

Match the emitting address as well as the event signature. The vault emits the events below except for the [VaultAuth events](VaultAuth_API.md#events) and Ajna pool events identified in the table. Read `vault.AUTH()` and `vault.pool()` for those addresses.

| **Name** | **When it fires** | **Impact / Next steps** |
|----------|-------------------|--------------------------|
| `Deposit(address sender, address owner, uint256 assets, uint256 shares)` | A deposit or mint credits the buffer. | `assets` is the net quote in raw units after toll. `shares` is the amount issued to the owner. |
| `Withdraw(address sender, address receiver, address owner, uint256 assets, uint256 shares)` | A withdrawal or redemption pays the receiver. | `assets` is the net quote in raw units after tax. `shares` is the amount burned from the owner. |
| `MoveFromBuffer(address caller, address pool, uint256 bucket, uint256 amount)` | Liquidity moved from Buffer → Ajna bucket. | Track the requested quote amount in WAD. |
| `MoveToBuffer(address caller, address pool, uint256 bucket, uint256 amount)` | The vault withdraws quote or processes a marked claim. | Track the actual quote WAD credited to the buffer, including zero. |
| `Move(address caller, address pool, uint256 fromBucket, uint256 toBucket, uint256 amount)` | Liquidity reallocated between buckets. | Track the actual quote amount moved in WAD. |
| `RecoverCollateral(address caller, uint256 bucket, uint256 gems, uint256 lps, uint256 value)` | The vault processes a collateral recovery for a bucket. | `gems` is the collateral WAD paid, `lps` the LP burned and `value` the quote WAD added to pending value. A payment can have zero value or burn zero LP. |
| `ReturnQuoteToken(address caller, uint256 bucket, uint256 amount, uint256 lps)` | The admin or swapper settles the pending balance. | Track quote WAD credited by Ajna and LP issued. An admin pause can remain active. |
| `MaxForfeitWorthSet(uint256 newMaxForfeitWorth)` | The admin sets the standing forfeiture cap on the vault. | Read the limit in quote WAD. Zero disables explicit forfeiture. |
| `MarkForWithdrawal(address lender, uint256 index, address marker, uint256 lp, uint256 queueStart)` | The Ajna pool marks the position for withdrawal. | The vault is both lender and marker for a vault-initiated exit. |
| `ExitQueueFunded(uint256 index, uint256 lp, uint256 quote, uint256 collateral, uint256 queueHead)` | The Ajna pool moves assets into queue escrow. | Recheck the vault's claimable amounts. |
| `ExitForfeited(address lender, uint256 index, uint256 lp, uint256 worth)` | The Ajna pool burns the remaining LP without paying tokens. | Confirm the vault as lender and record the LP burned and the pool's loss measure. |
| `SetAdmin(address newAdmin)` | VaultAuth reassigns the admin role. | Update operator dashboards/permissions. |
| `SetSwapper(address newSwapper)` | VaultAuth updates the swapper role. | Update operator permissions. |
| `KeeperSet(address keeper, bool isKeeper)` | VaultAuth adds or removes a keeper. | Update keeper infrastructure accordingly. |
| `Paused()` | Admin pauses VaultAuth. | Alert integrators: deposits/withdrawals disabled. |
| `Unpaused()` | Admin clears the VaultAuth pause. | Check `vault.paused()` for pending collateral before resuming operations. |

## Modifiers

- `lock()` - A reentrancy guard that prevents a function from being called again before the previous execution completes, ensuring state changes can't be exploited through nested calls.
- `notPaused()` - Restricts function execution to when the vault is active. Reverts if `AUTH.paused()` is true or `removedCollateralValue` is positive.

## 4626 Functions
The external override functions (`totalAssets`, `decimals`, `deposit`, `mint`, `withdraw`, `redeem`) define the user-facing ERC-4626 interface, handling asset/share conversions, enforcing caps and pause states, and ensuring that deposits, withdrawals, and fee routing are executed consistently.

The four state-changing calls update pool interest before checking their respective limits. During an Auth pause or while `removedCollateralValue` is positive, the vault rejects these calls and returns zero from `maxDeposit`, `maxMint`, `maxWithdraw` and `maxRedeem`.

Each preview uses the current share price and its usual rounding whether the vault is active or paused. `previewDeposit` and `previewMint` include the deposit toll. `previewWithdraw` and `previewRedeem` include the withdrawal tax.

### `function totalAssets() public view override returns (uint256 _sum)`
* Purpose: Returns the total amount of underlying assets managed by the vault, including liquid funds in the buffer, live and funded Ajna positions and pending collateral value.
* Inputs:
    * None.
* Outputs:
    * `uint256 _sum` - the total in the underlying asset's native decimals.
* Notes:
    * Adds the buffer LP value, `removedCollateralValue` and `lpToValue` for each tracked index in WAD. Rounds down to the token's native units once, after summing.
    * Remains available during either pause.

### `function decimals() public pure override returns (uint8)`
* Purpose: Returns the number of decimal places used for share accounting in the vault, fixed at 18, in-line with ERC-4626 conventions.
* Inputs:
    * None.
* Outputs:
    * `uint8` - the number of decimals used for the vault's ERC-20 share token (18).
* Notes:
    * Use `assetDecimals()` for the underlying asset, which may differ (e.g., USDC = 6).

### `function deposit(uint256 assets, address receiver) public override lock notPaused returns (uint256)`
* Purpose: Allows a user to deposit a specified amount of underlying assets into the vault and receive newly minted vault shares in return.
* Inputs:
    * `uint256 assets` - the amount of underlying asset tokens to deposit (in underlying asset decimals)
    * `address receiver` - the address that will receive the corresponding vault shares
* Outputs:
    * `uint256` - the amount of shares received
* Notes:
    * A deposit fee `(toll)` may be applied at the discretion of the vault operator, thereby reducing the net assets converted into shares.
    * The vault sends the toll to VaultAuth and credits the remaining assets to the buffer.
    * Function execution is blocked if the vault is paused or already processing another critical operation `(lock)`.
    * For avoidance of doubt, minted shares use the vault's share decimals (18), while the deposited amount is in the underlying asset's native decimals.

### `function mint(uint256 shares, address receiver) public override lock notPaused returns (uint256)`
* Purpose: Mints an exact number of vault shares for a receiver by pulling in the required amount of underlying assets from the caller.
* Inputs:
    * `uint256 shares` - the number of shares to mint
    * `address receiver` - the address that will receive the minted shares
* Outputs:
    * `uint256` - the gross amount of underlying assets paid by the caller, including the toll, in the asset's native decimals.
* Notes:
    * The vault sends the toll to VaultAuth. The `Deposit.assets` field records the net amount credited to the buffer.
    * At the initial share price with a six-decimal asset and no toll, minting `10^18` share units costs `10^6` raw quote units. Check the [mint limit](#mint-limit) before relying on a preview.
    * Function execution is blocked if the vault is paused or already processing another critical operation `(lock)`.

### `function withdraw(uint256 assets, address receiver, address owner) public override lock notPaused returns (uint256)`
* Purpose: Allows a user to withdraw a specific amount of underlying assets from the vault by redeeming the necessary number of shares. The withdrawn assets are then sent to the designated receiver.
* Inputs:
    * `uint256 assets` - the amount of underlying asset tokens to withdraw in underlying asset decimals
    * `address receiver` - the address that will receive the withdrawn assets
    * `address owner` - the address whose shares will be burned to cover the withdrawal
* Outputs:
    * `uint256` - the number of shares burned from the owner to release the requested assets.
* Notes:
    * The vault draws enough from the buffer to pay exactly `assets` to `receiver` and any withdrawal tax to VaultAuth.
    * Function execution is blocked if the vault is paused `(notPaused)` or already processing another critical operation `(lock)`.
    * Input `assets` is expressed in the underlying asset's native decimals, while the output `shares` are in vault share decimals (18).
    * In contrast with `redeem`: in `withdraw`, the caller specifies how many assets to take out; in `redeem`, the caller specifies how many shares to burn.
    * Parameters `owner` and `receiver` may differ - `owner` specifies whose vault shares are being burned, and `receiver` specifies who receives the withdrawn assets. A caller acting on another owner's behalf needs a share allowance covering the burn.

### `function redeem(uint256 shares, address receiver, address owner) public override lock notPaused returns (uint256)`
* Purpose: Burns a specified number of vault shares from an owner and releases the corresponding amount of underlying assets to the receiver.
* Inputs:
    * `uint256 shares` - the number of vault shares to redeem in 18 decimals.
    * `address receiver` - the address that will receive the withdrawn assets.
    * `address owner` - the address whose shares will be burned to fund the redemption.
* Outputs:
    * `uint256` - the amount of underlying assets transferred to the receiver
* Notes:
    * A withdrawal tax (fee) may apply, reducing the net amount of assets received relative to the shares burned.
    * The buffer funds the redemption. The vault sends any tax to VaultAuth. Delegated redemption requires sufficient share allowance.
    * Function execution is blocked if the vault is paused `(notPaused)` or already processing another critical operation `(lock)`.
    * Input `shares` is expressed in vault share decimals (18), while the returned assets are in the underlying asset's native decimals.
    * The parameters owner and receiver may differ - `owner` specifies whose vault shares are being burned, and `receiver` specifies who receives the withdrawn assets.

### `function maxDeposit(address receiver) public view override returns (uint256)`
* Purpose: Returns the maximum amount of underlying assets that can be deposited for a given receiver, subject to the vault's configured deposit cap.
* Inputs:
    * `address receiver` - the account intended to receive the minted shares.
* Outputs:
    * `uint256` - the maximum depositable asset amount in the underlying asset's native decimals.
* Notes:
    * The `receiver` parameter is included to satisfy the ERC-4626 standard but is not used in this vault's implementation.
    * If a deposit cap is set, the remaining capacity is `max(depositCap - totalAssets(), 0)` while active.
    * If the vault is active and no cap is set (depositCap = 0), the function returns `type(uint256).max`.
    * A pause sets the limit to zero. The [buffer's separate capacity limit](Buffer_API.md#errors) still applies on entry.
    * Used by integrators and frontends to determine deposit limits before submitting a transaction.

<a id="mint-limit"></a>
### `function maxMint(address receiver) public view override returns (uint256)`
* Purpose: Returns the maximum number of vault shares that can be minted for a given receiver, based on the vault's configured deposit cap.
* Inputs:
    * `address receiver` - the account intended to receive the minted shares.
* Outputs:
    * `uint256` - the maximum number of shares that can be minted, expressed in vault share decimals (18).
* Notes:
    * In this vault, the `receiver` parameter is required by the ERC-4626 interface but is not used in the function logic.
    * For a finite positive `maxDeposit(receiver)`, the vault converts the remaining capacity to shares, rounding down without deducting the toll.
    * If `maxDeposit(receiver)` returns `type(uint256).max`, the vault returns that unlimited share limit directly.
    * A pause or zero remaining capacity returns zero.

### `function maxWithdraw(address owner) public view override returns (uint256)`
* Purpose: Returns the maximum amount of underlying assets that can be withdrawn from the vault on behalf of a given owner, accounting for both their share balance and the vault's liquidity.
* Inputs:
    * `address owner` - the account whose shares would be burned to cover the withdrawal.
* Outputs:
    * `uint256` - the maximum withdrawable amount of underlying assets, expressed in the asset's native decimals.
* Notes:
    * The gross limit is the lesser of:
        * The asset value of `owner`'s share balance.
        * The available quote in `Buffer.total()`, converted from WAD to the asset's native decimals.
    * Provides an upper bound for integrators and UIs; actual withdrawal amounts are enforced in the `withdraw` function.
    * The vault deducts the withdrawal tax from the gross limit. Live LP and funded claims contribute to share value, but only the buffer pays withdrawals.

### `function maxRedeem(address owner) public view override returns (uint256)`
* Purpose: Returns the maximum number of vault shares that can be redeemed (burned) on behalf of a given owner, based on their balance and the vault's available buffer liquidity.
* Inputs:
    * `address owner` - the account whose shares would be burned to execute the redemption.
* Outputs:
    * `uint256` - the maximum number of shares redeemable, expressed in vault share decimals (18).
* Notes:
    * The limit is the lesser of:
        * The `owner`'s share balance.
        * The shares equivalent to `Buffer.total()` converted to raw quote units, rounding down to the smallest share unit.
    * Provides an upper bound for integrators and UIs; actual redemption amounts are enforced in the redeem function.
    * Corresponds to a gross asset value; fees (withdrawal tax) are applied during execution, so the net assets received may be lower.
    * Check the limit before redeeming an entire balance. After a loss it can be one share unit below the balance even when `maxWithdraw(owner)` covers all remaining assets.

### `function previewDeposit(uint256 assets) public view override returns (uint256)`
* Purpose: Estimates how many vault shares would be minted if a user deposited a given amount of underlying assets.
* Inputs:
    * `uint256 assets` - the amount of underlying asset tokens to hypothetically deposit (in the asset’s native decimals).
* Outputs:
    * `uint256` - the number of shares that would be minted, expressed in vault share decimals (18).
* Notes:
    * Provides a read-only preview; no state changes occur.
    * Accounts for the deposit toll (fee), so the result reflects the net shares after fees.
    * Useful for integrators and UIs to show users how many shares they would receive before submitting a transaction.

### `function previewMint(uint256 shares) public view override returns (uint256)`
* Purpose: Estimates how many underlying assets a user would need to supply in order to mint a given number of vault shares.
* Inputs:
    * `uint256 shares` - the number of vault shares to hypothetically mint (in vault share decimals, 18).
* Outputs:
    *   `uint256` - the amount of underlying assets required, expressed in the asset's native decimals.
* Notes:
    * Provides a read-only preview; no state changes occur.
    * Accounts for the deposit toll (fee), so the result reflects the gross assets required to mint the requested shares.
    * Complements `previewDeposit`: while `previewDeposit` converts assets - shares, `previewMint` converts shares - assets.
    * Useful for integrators and UIs to show users how much they must deposit before calling mint.

### `function previewWithdraw(uint256 assets) public view override returns (uint256)`
* Purpose: Estimates how many vault shares would need to be burned to withdraw a specified amount of underlying assets.
* Inputs:
    * `uint256 assets` - the amount of underlying asset tokens to hypothetically withdraw (in the asset's native decimals).
* Outputs:
    * `uint256` - the number of shares that would be burned, expressed in vault share decimals (18).
* Notes:
    * Provides a read-only preview; no state changes occur.
    * Accounts for the withdrawal tax (fee), so the result reflects the gross shares burned to deliver the requested net assets.
    * Complements `previewRedeem`: while `previewWithdraw` specifies assets to receive and outputs shares to burn, `previewRedeem` specifies shares to burn and outputs assets received.
    * Useful for integrators and UIs to show users how many shares must be given up to unlock a given asset amount.

### `function previewRedeem(uint256 shares) public view override returns (uint256)`
* Purpose: Estimates how many underlying assets a user would receive by redeeming (burning) a given number of vault shares.
* Inputs:
    * `uint256 shares` - the number of vault shares to hypothetically redeem (in vault share decimals, 18).
* Outputs:
    * `uint256` - the amount of underlying assets that would be returned, expressed in the asset's native decimals.
* Notes:
    * Provides a read-only preview; no state changes occur.
    * Accounts for the withdrawal tax (fee), so the result reflects the net assets the receiver would get after fees.
    * Complements `previewWithdraw`: while `previewRedeem` specifies shares to burn and outputs assets received, `previewWithdraw` specifies assets to withdraw and outputs shares to burn.
    * Useful for integrators and UIs to show users how much they would receive before actually calling `redeem`.
    * An Auth pause or positive `removedCollateralValue` leaves this calculation active. It uses the current `totalAssets()`, including pending collateral value. Check `maxRedeem(owner)` for the shares that can be redeemed now. That limit is zero during either pause.

## Admin and Keeper Functions
The keeper functions `move`, `moveFromBuffer`, and `moveToBuffer` enable authorized roles to rebalance liquidity between buckets and the buffer, adjusting yield exposure versus withdrawal liquidity without impacting user shares. The admin or swapper can use `recoverCollateral` and `returnQuoteToken` for collateral recovery and settlement. Pool and buffer amounts use WAD (18 decimals). Read positions using the vault address as lender, including when a strategy manager holds vault shares.

<a id="eligible-destinations"></a>
`move`, `moveFromBuffer` and `returnQuoteToken` accept indices 1 through 7388, subject to `AUTH.minBucketIndex()`. Lower indices have higher prices. Index 4156 has price one. The floor applies only to destinations. The fourth field of `info.bucketInfo(pool, index)` is live bucket LP. The bucket passes the check if its live LP balance is zero or exceeds 1,000,000 units. Any fill must leave at least `LP_DUST = max(10^(18 - assetDecimals), 1_000_001)` vault LP.

A bucket may contain collateral or another lender's mark. Ajna blocks additions to a bucket where the vault is marked and blocks bucket moves with the vault's mark at either end.

### `function move(uint256 _fromIndex, uint256 _toIndex, uint256 _wad) external lock notPaused`
* Purpose: Repositions deployed liquidity within the Ajna pool by moving a specified amount from one bucket index to another for yield/risk rebalancing; this does not mint/burn shares or touch the buffer.
* Inputs:
    * `uint256 _fromIndex` - the Ajna bucket index to move liquidity out of.
    * `uint256 _toIndex` - the Ajna bucket index to move liquidity into.
    * `uint256 _wad` - the maximum amount of quote-token liquidity to move, in WAD (18-decimals) fixed-point, as used by Ajna; this is not the underlying asset's native decimals.
* Outputs:
    * None (state-changing rebalancing action).
* Notes:
    * Authorization: callable only by authorized roles per vault auth (e.g., admin/keeper); ordinary users cannot call this.
    * Bucket guards: enforces any configured bucket movement restrictions (e.g., `minBucketIndex`); will revert if indices violate policy or there's insufficient LP at `_fromIndex`.
    * The source and destination must be distinct and unmarked for the vault. The source must be emptied or retain at least `LP_DUST` vault LP. Read `Move.amount` for the actual quote moved.
    * Fees: no deposit/withdrawal fees apply; this is an internal portfolio move and does not change user share balances.
    * Concurrency & state: protected by `lock` (reentrancy guard) and `notPaused`.

### `function moveFromBuffer(uint256 _toIndex, uint256 _wad) external lock notPaused`
* Purpose: Deploys liquidity held in the vault's buffer into a specified Ajna bucket, reducing idle funds and increasing yield-bearing exposure. This function (alongside `moveToBuffer`)enables the cycling of liquidity between the idle buffer and Ajna buckets, allowing for dynamic rebalancing of vault funds.
* Inputs:
    * `uint256 _toIndex` - the Ajna bucket index to deposit liquidity into.
    * `uint256 _wad` - the amount of liquidity to move from the buffer, expressed in WAD (18-decimals) fixed-point, as used by Ajna.
* Outputs:
    * None (state-changing rebalancing action).
* Notes:
    * Callable only by a keeper. The admin needs the keeper role to call this function.
    * With a positive buffer ratio, the request must leave at least the current target in the buffer. Use amounts aligned to the quote token's smallest transferable unit.
    * The buffer decreases by `_wad`, and the corresponding Ajna bucket position increases.
    * This does not mint or burn vault shares; it simply redistributes vault-held assets from the idle buffer to deployed liquidity.
    * Enforces bucket restrictions (e.g., `minBucketIndex`) and reverts if constraints are violated.
    * Protected by `lock` (reentrancy guard) and `notPaused`.

### `function markForWithdrawal(uint256 _index) external lock notPaused`
* Purpose: Irrevocably queues the vault's entire position in one Ajna bucket for withdrawal.
* Inputs:
    * `uint256 _index` - the Ajna bucket index to mark.
* Outputs:
    * None. The pool emits `MarkForWithdrawal` with the vault as lender and marker.
* Notes:
    * Callable only by the admin or a keeper. User deposits, mints, withdrawals and redemptions never mark positions.
    * Ajna rejects an empty balance with `NoClaim` and a duplicate mark with `AlreadyMarked`.
    * The pool may fund all or part of the exit immediately. Marking transfers no tokens and leaves the vault's lender LP unchanged.
    * Collect funded quote with `moveToBuffer` and funded collateral with `recoverCollateral`.

### `function moveToBuffer(uint256 _fromIndex, uint256 _wad) external lock notPaused`
* Purpose: Withdraws liquidity from a specified Ajna bucket back into the vault's buffer, increasing available idle funds for redemptions or reallocation. This function (alongside `moveFromBuffer`)enables the cycling of liquidity between the idle buffer and Ajna buckets, allowing for dynamic rebalancing of vault funds.
* Inputs:
    * `uint256 _fromIndex` - the Ajna bucket index to withdraw liquidity from.
    * `uint256 _wad` - the maximum amount of quote to withdraw or claim from the bucket, expressed in WAD (18-decimals) fixed-point, as used by Ajna.
* Outputs:
    * None (state-changing rebalancing action).
* Notes:
    * Authorization: callable only by authorized roles (e.g., admin/keeper).
    * An unmarked position draws from live liquidity. A marked position draws only from its funded portion. Quote and collateral are independent entitlements. Either payment can leave LP and the queue cursor unchanged.
    * Read `pool.lenderExit(index, vault)` and `info.lenderExitClaimable(pool, index, vault)` again after each action. The Info helper reports zero on a failed preview, so check each token with `pool.previewExitClaim(vault, index, maxAmount, collateral)` before concluding that neither can pay.
    * For a positive ratio, the target is the vault's raw `totalAssets()` converted back to WAD and multiplied by `bufferRatio / 10_000`, rounded down. The check uses the **request**. Use a finite whole-unit amount no larger than the target minus `Buffer.total()`. At target, wait for room.
    * A zero ratio bypasses this check. A `type(uint256).max` claim may pay less than requested or burn a forgivable funded balance with zero payment. A zero payment leaves Buffer Mana unchanged.
    * For each payment, the vault rounds Ajna's returned quote down to the token's smallest transferable unit before crediting the Buffer. `MoveToBuffer.amount` reports that credit in WAD, including zero. For example, if a direct exit returns `1.23456789` quote with six decimals, the Buffer receives `1,234,567` raw units and the event reports `1,234,567,000,000,000,000` WAD units.
    * Both claim paths subtract only the LP burn returned by Ajna. Exhausting both entitlements burns the funded portion even if some LP is waiting. Ajna can also clear an unpayable residual when the entire position is funded and the remaining worth is strictly below `10^12` quote WAD wei. A zero-payment burn requires a maximum request of `type(uint256).max`. A positive remainder below `LP_DUST` stays tracked only while the vault is still marked. The final burn clears the mark and removes the index.
    * This does not mint or burn vault shares.
    * Protected by `lock` (reentrancy guard) and `notPaused`.

<a id="capped-forfeiture"></a>
### `function maxForfeitWorth() external view returns (uint256)`
* Purpose: Returns the vault's standing forfeiture limit for one remaining position per call.
* Inputs:
    * None.
* Outputs:
    * `uint256` - the limit in quote WAD wei (`10^18` per quote token).
* Notes:
    * The default of zero disables explicit forfeiture, even if Ajna reports zero worth.
    * A successful forfeiture leaves the limit in place. Repeated calls can realize a larger total loss.

### `function setMaxForfeitWorth(uint256 _maxForfeitWorth) external`
* Purpose: Sets the standing limit for the admin and keepers to relinquish unpayable marks.
* Inputs:
    * `uint256 _maxForfeitWorth` - the maximum worth per position in quote WAD wei. Set to zero to disable explicit forfeiture.
* Outputs:
    * Emits a `MaxForfeitWorthSet` event on the vault.
* Notes:
    * Only the current VaultAuth admin can change the limit, including while paused.
    * Set the limit once on the vault. A keeper can then clear eligible positions without further admin action.

### `function forfeitExit(uint256 index) external lock notPaused returns (uint256 lp, uint256 worth)`
* Purpose: Relinquishes an unpayable marked position on behalf of the vault, subject to both onchain cap checks.
* Inputs:
    * `uint256 index` - the Ajna bucket index of the vault's mark.
* Outputs:
    * `uint256 lp` - the remaining lender LP burned by the pool.
    * `uint256 worth` - the pool's loss measure in quote WAD wei.
* Notes:
    * Callable only by the admin or a keeper. Call the vault because the vault is the lender.
    * The vault requires a positive cap and checks that `lpToValue(index)`, including both live and net funded worth, is at most the cap. A disabled or exceeded vault cap reverts with `ForfeitCapExceeded`.
    * The pool receives the same cap and checks its own loss measure after attempting to fund the queue. It can omit a waiting balance worth less than `10^12` quote WAD wei or count the full assets available to the last LP. Either measure can be larger. The pool reverts with `InvalidAmount` above its bound. Both checks allow equality.
    * Use ordinary claims first. Check `pool.previewForfeitExit(vault, index)` and simulate the vault call from the intended signer. The preview omits the funding pass.
    * Pool errors propagate, including `NoClaim` for an unmarked position, `ExitStillPayable` for an existing payment and `InsufficientLiquidity` for a place behind the queue head or a waiting balance at or above the threshold alongside debt.
    * Positive `lp` burns the whole remaining position. The vault removes the index and returns the pool's `lp` and `worth`. Confirm the pool's `ExitForfeited` for the vault. The index is eligible for reuse subject to the usual destination checks.
    * `(0, 0)` means funding made a payment possible. The mark and LP remain, and there is no `ExitForfeited`. Refresh the position and both claims before acting again.
    * Neither result pays tokens, credits the Buffer, changes pending collateral, charges a fee or burns vault shares.

### `function recoverCollateral(uint256[] memory _fromIndexes, uint256[] memory _amts) external`
* Purpose: Withdraws collateral from one or more Ajna buckets and forwards the tokens to the caller.
* Inputs:
    * `uint256[] memory _fromIndexes` - the Ajna bucket indices to withdraw collateral from.
    * `uint256[] memory _amts` - one maximum collateral amount in WAD per index.
* Outputs:
    * None (state-changing recovery action).
* Notes:
    * Authorization: callable only by authorized roles (admin or swapper only).
    * The pool draws from live collateral or, for a marked position, funded escrow. A collateral payment can burn zero LP. Read `RecoverCollateral.gems` for the amount paid.
    * Each recovery adds `floor(gems * bucketPrice / 1e18)` to `removedCollateralValue`. A positive collateral payment can round down to zero quote value.
    * A positive aggregate pauses user and keeper operations. Further recoveries remain possible while VaultAuth is unpaused. The vault's `lock` modifier does not apply.
    * Before extracting, confirm an eligible quote return destination. If the vault will remain marked, select another unmarked index. Defer recovery if no destination is available. The original index may qualify again when the final LP burns.
    * Operational context: this function is not part of routine rebalancing. It is intended for exceptional circumstances where collateral needs to be withdrawn from buckets back to the vault.
* Risk:
    * Recovered collateral may not match the vault's underlying asset, creating potential asset mismatch exposure.

### `function returnQuoteToken(uint256 _toIndex, uint256 _amt) external`
* Purpose: Settles pending collateral value by transferring quote tokens from the caller to a specified Ajna bucket through the vault.
* Inputs:
    * `uint256 _toIndex` - the Ajna bucket index to deposit quote tokens into.
    * `uint256 _amt` - the amount of quote tokens to return (using WAD precision).
* Outputs:
    * None (state-changing liquidity action).
* Notes:
    * Authorization: callable only by authorized roles (admin or swapper only).
    * Requires a paused vault. The caller approves the vault for the raw quote amount and supplies `_amt` in WAD.
    * A successful call clears the entire pending value across all recoveries, regardless of the amount returned. An independent admin pause remains in effect.
    * A revert, including a return to a still-marked bucket, restores pending value and token balances. See [eligible destinations](#eligible-destinations).

### `function getBuckets() external view returns (uint256[] memory)`
* Purpose: Provides a list of all Ajna bucket indices currently used by the vault to hold deployed liquidity.
* Inputs:
    * None.
* Outputs:
    * `uint256[]` - indices with remaining vault LP, including fully funded positions that still await a claim.
* Notes:
    * Useful for external keepers, monitoring tools, or frontends to query where liquidity is deployed without scanning the full Ajna pool.
    * The indices are expressed as Ajna bucket indices (not asset amounts), and may change over time as keepers rebalance liquidity.

### `function pool() public view returns (address)`
* Purpose: Returns the address of the Ajna pool contract that this vault interacts with for deploying and managing liquidity.
* Inputs:
    * None.
* Outputs:
    * `address` - the Ajna pool contract address tied to this vault.
* Notes:
    * This is a fixed reference set at vault deployment and does not change over time.
    * Useful for external integrations to verify or interact directly with the underlying Ajna pool.

### `function buffer() public view returns (address)`
* Purpose: Returns the address of the buffer contract used by the vault to hold and manage idle liquidity reserves.
* Inputs:
    * None.
* Outputs:
    * `address` - the buffer contract address linked to this vault.
* Notes:
    * Fixed reference set at vault deployment.
    * Enables external integrations or keepers to interact directly with the buffer contract if needed (e.g., for monitoring or audits).

### `function info() public view returns (address)`
* Purpose: Returns the address of the Ajna v3 PoolInfoUtils contract used by the vault.
* Inputs:
    * None.
* Outputs:
    * `address` - the info contract address associated with this vault.
* Notes:
    * Reference set at vault deployment.
    * Typically used by external services or frontends to query vault-specific information without directly interacting with core logic.

### `function lpToValue(uint256 _bucket) public view returns (uint256)`
* Purpose: Calculates the total value (in underlying asset terms) of the vault's liquidity position in a specific Ajna bucket.
* Inputs:
    * `uint256 _bucket` - the Ajna bucket index to query.
* Outputs:
    * `uint256` - the vault's `liveWorth + fundedWorth` for this bucket, expressed in quote WAD (18 decimals).
* Notes:
    * Useful for monitoring and rebalancing, as it translates bucket-specific LP tokens into an asset-denominated value.
    * The vault reads `info.lenderPosition(pool, index, vault)`. The live portion includes pending lender interest up to each loan's cutoff, even if borrower debt continues to grow. Funded worth excludes previous quote and collateral payments and can remain positive even if the bucket has zero live LP.
    * This sum measures book value. The amounts payable in quote and collateral depend on liquidity and token precision.
    * `lps(index)` tracks the remaining lender LP reported by `pool.lenderInfo(index, vault)`. Funding reduces live bucket LP but leaves lender LP and bucket membership intact. A payment can reduce funded worth without burning LP. A final claim or forfeiture that burns all remaining LP removes the index.
    * The v2 `drain` function and `Drain` event have been removed. Integrators can drop reconciliation calls.

### `function paused() public view returns (bool)`
* Purpose: Indicates whether the vault is currently paused, disabling state-changing operations like deposits, withdrawals, and keeper moves.
* Inputs:
    * None.
* Outputs:
    * `bool` - `true` if the vault is paused, `false` if active.
* Notes:
    * Used by modifiers such as `notPaused` to enforce pause checks on sensitive functions.
    * There are two ways to pause a vault, either of which makes this return `true`:
      * Global-level pause flag - when the Admin toggles `pause()/unpause()` on VaultAuth (`AUTH.paused()`), the Vault mirrors this global admin-controlled pause.
      * Vault-level pause flag - if `removedCollateralValue > 0` occurs, meaning that this vault has had collateral removed and not yet returned by the admin or the swapper, it becomes temporarily paused until returned.
    * An Ajna withdrawal mark alone leaves the vault active.
    * Only the admin can set or clear the manual pause via `VaultAuth.pause()` and `VaultAuth.unpause()`.
