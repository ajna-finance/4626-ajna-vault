## Risks
The ERC-4626 vault introduces several operational, economic and configuration risks that operators, integrators and users should be aware of.

**Keeper Risk:**
The system relies on permissioned keepers to perform rebalancing and initiate irreversible exits. The admin or swapper handles collateral recovery. If these keepers experience outage or misconfiguration, rebalancing may be delayed or halted, leading to reduced liquidity availability, longer withdrawal times, and wider pricing gaps during volatile markets. Key considerations also include:
* Bucket Selection: Keepers choose which buckets to target when moving liquidity. Although the keeper is bounded by admin-configured parameters, there is discretion within those bounds. Poor bucket selection can expose the vault to suboptimal yield or increased risk if liquidity is concentrated too high or too low in the curve.
* Admin Bounds: Admins set parameters that restrict where keepers can move liquidity. If bounds are too loose, keepers may exercise broad discretion leading to misaligned allocations. If bounds are too tight, keeper rebalancing may be blocked when conditions change, leaving the vault unable to adapt in stressed markets. It is therefore important that operators manage the admin settings in line with the volatility of the target market.
* Movement Costs: Frequent moves cost gas. Newly supplied quote can take up to 20 minutes to become lendable, so moving funds can also delay interest income.

**Admin Risk:**
The system relies on a central admin role to set parameters, and manage authorizations. If the admin role is compromised, user funds could be lost or mismanaged. Aside from being compromised, the Admin can change permissions, pause contracts, or collude with keepers to drain liquidity from the vault.

**Liquidity Risk:**
Vault users share the same fundamental risks as participants in the underlying Ajna protocol. While the vault introduces a buffer to improve withdrawal availability, it cannot mitigate risks arising from the underlying pool - including bad debt that may accumulate from unfavorable liquidations or collateral swaps, or issues arising from thin liquidity. To maintain usability, the operator should calibrate buffer limits carefully, knowing that over-allocating to buckets increases withdrawal risk, while over-allocating to the buffer reduces yield.

**ERC-4626 Limits and Previews:**
A preview estimates the exchange at the current share price. All four previews can return positive amounts while the vault is paused. The corresponding transactions still revert and all four limits return zero. Check `paused()` and the matching `maxDeposit`, `maxMint`, `maxWithdraw` or `maxRedeem` limit before submitting a transaction.
* Euler Earn: The metavault values its strategy shares through `previewRedeem`. An admin pause or pending collateral settlement leaves this valuation active so the pause alone does not register as a loss. The preview includes pending collateral at the bucket price and deducts withdrawal tax. If settlement returns less quote than the pending value, the preview reflects the shortfall.
* Rounding: After a realized loss, rounding can put `maxRedeem(owner)` one share unit below the owner's balance even when `maxWithdraw(owner)` covers all remaining assets. Check the share limit before requesting a full redemption.

**Exit Liquidity and Rounding:**
Marking irrevocably commits every vault LP in the selected bucket. The vault cannot add to the position or move it between buckets until the mark clears. Funding can be immediate, partial or delayed. Funded LP stops earning interest. Quote and collateral entitlements are independent. Both can be payable, and a collateral payment may be available even when its quote value rounds to zero.
* Lender Interest: A loan can stop earning interest for live LP while the borrower's debt keeps growing. If a call leaves no collateral for the borrower, the caller receives at least 2% of the pledged collateral rounded down to whole token units. Any top-up comes from the pool's share of that payout first and can reduce the collateral left for lenders.
* Claims: A payment can reduce funded worth without changing lender LP or the queue cursor. Conversely, a maximum claim can burn funded LP with no payment. Check receipts and refresh both entitlements. A positive Buffer ratio limits the request even for a funded claim. Immediate ERC-4626 withdrawals depend on local Buffer quote at any ratio.
* Token Precision: On a direct exit, Ajna can burn the last LP and report a fraction of a raw quote unit that the token cannot transfer. The vault drops that fraction from each Buffer credit and `MoveToBuffer` event. The full LP burn still applies. This accounting assumes fixed token decimals and exact transfers.

**Forfeiture Risk:**
An unpayable mark can block an index indefinitely. The default `maxForfeitWorth` of zero disables explicit forfeiture, including a loss Ajna values at zero. Automatic clearance through ordinary claims still applies. A positive cap in quote WAD wei gives the admin and every authorized keeper standing permission to give up one eligible position per call. The admin can lower or disable the cap on the vault. Repeated calls can realize a larger total loss.
* Loss Limits: The vault checks live plus unpaid funded book value before the pool tries funding. Ajna checks its own loss measure afterward. For example, Ajna can count a waiting balance below `10^12` quote WAD wei as zero, or value the final LP at the full remaining assets. Both checks use protocol accounting. Neither limits the market value lost. Forfeiture can reduce share value without increasing available cash.
* Claim Checks: Prefer ordinary payments and automatic clearance. A full Buffer or an unavailable swapper cannot make a payable entitlement eligible. Confirm a burn with the pool’s `ExitForfeited` for the vault and recheck the position. A successful `(0, 0)` means the pool advanced funding and preserved the mark. Check for payment before any further action.

**Collateral Settlement Risk:**
The vault values recovered collateral at the bucket price. Actual sale proceeds may differ. A positive pending balance pauses user flows and keeper claims, including quote collection. The admin or swapper can recover more collateral while Auth is unpaused. Confirm a viable return bucket before recovery, especially for partial claims. A single successful quote return clears the aggregate for all recoveries without checking that proceeds cover it. Reconcile the entire amount before settlement.

**Asset Type Risk:**
For non-like assets (e.g. USDC:wBTC) that are prone to experiencing higher volatility, there is a risk that prices could move too fast thereby forcing the admin to carry out more collateral management than would be necessary on like-assets (e.g. USDC:USDT). As mentioned in the Keeper section, a more active vault would also result in higher operational gas costs and could introduce Ajna costs for bucket management, impacting the depositor.

**Economic/Market Risk:**
In volatile markets the keeper risks not being responsive enough to update vault positions. If it reacts too slowly, asset pricing can fall out of sync with broader market conditions, leading to reduced yields, potential arbitrage, or less favorable withdrawal outcomes. The keeper therefore should be sufficiently responsive relative to the market or assets held. This also holds true for mispositioned buckets or delayed moves that could trap liquidity away from the yield-optimal bucket, lowering returns and impairing withdrawals.
