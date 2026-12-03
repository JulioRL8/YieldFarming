# Yield Farming

A Solidity and Foundry portfolio project by [Julio Rodríguez Luengo](https://github.com/JulioRL8). It explores how ERC-20 staking pools distribute time-based rewards and how Solidity's packed ABI encoding can represent pool data.

## How it works

The owner creates pools with a staking token and a reward rate expressed in reward-token base units per second. Each pool accounts for deposits independently and pays rewards in the same ERC-20 token. The reward balance is funded by transferring that token to the contract.

Users approve the contract to spend their staking tokens and call `stake` with a pool ID and amount. They can query `pendingRewards`, claim rewards explicitly, or withdraw their deposit. Adding to an existing position or withdrawing also settles accrued rewards.

Each pool tracks cumulative rewards per staked unit. The account's reward debt tracks the portion already accounted for. The pool checkpoints the previous rate before applying a rate change, and rewards only accrue while a pool has deposits.

## Pool identifiers and encoding

- `createPool` hashes the staking token, initial reward rate, block timestamp and chain ID with `keccak256(abi.encodePacked(...))`. The ID is scoped to the deployment's pool mapping. Repeating the same inputs at the same timestamp produces the same ID and reverts on a duplicate.
- `getPoolEncodedData` returns the stored checkpoint in 149 bytes. The field order is token address (20 bytes), total staked, reward rate, last update time and accumulated rewards per staked unit (32 bytes each), then the active flag (1 byte).
- `getUserHash` derives a deterministic identifier from a pool ID, a user address and the `YIELD_FARMING_USER` suffix.

## Run locally

Install [Foundry](https://getfoundry.sh/) and run these commands from the project root.

```bash
forge install foundry-rs/forge-std@v1.10.0 OpenZeppelin/openzeppelin-contracts@v5.4.0 --no-git
forge fmt --check
forge build
forge test
```

The Foundry suite covers pool creation, staking, reward accrual and claims, two-user reward distribution, withdrawals, rate changes, packed encoding and selected revert cases.

| File | Purpose |
| --- | --- |
| `src/YieldFarmingPool.sol` | Pool creation, stake accounting, rewards and packed data |
| `src/MockToken.sol` | Mintable ERC-20 used in local tests |
| `test/YieldFarmingPool.t.sol` | Foundry tests for pool behavior and encoding |

## Scope

This is an educational example for local testing. The payout is capped at the contract's reward-token balance, and settling an underfunded payout clears the full accrued amount. The owner can transfer tokens held by the contract through `emergencyWithdraw`, including staked principal.

## Credits

Adapted from the Blockchain Accelerator exercise *Bloque 14: Yield Farming con ABI Encoding*. The Solidity source files carry MIT SPDX identifiers.
