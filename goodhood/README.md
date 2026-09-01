# Goodhood (GOOD)

An ERC-20 whose buy fee is converted into a tokenized HOOD position held by a one-way
reserve contract. Every buy funds the reserve; the reserve can never be drained.

```
buy on the AMM
      │
      ├── 95%  ──────────────────────────────────────────►  buyer
      │
      └──  5%  fee, accrues in GOOD on the token contract
                     │
                     │  swapped to USDC on the next sell (or any processFees() call)
                     ▼
              ┌──────────────┐
              │  50%         │──►  HoodReserve ──► adapter ──► buys tokenized HOOD,
              │              │                                 holds it permanently
              │  50%         │──►  treasury
              └──────────────┘
```

## Read this before deploying

**Robinhood Chain is not a deployable target today.** It is an announced
Arbitrum-Orbit L2 for tokenized real-world assets, aimed at institutions and EU
tokenized-equity distribution. There is no public RPC endpoint, chain ID, faucet, or
permissionless deploy path. These contracts are ordinary EVM Solidity, so they port to
an Orbit rollup unchanged — but right now the only place you can actually run them is a
public chain such as Arbitrum or Base. `hardhat.config.js` has a placeholder comment
where the network entry goes.

**Robinhood-issued tokenized stock is transfer-restricted.** Those instruments limit
transfers to KYC-verified, whitelisted holders in eligible jurisdictions. A permissionless
smart contract almost certainly cannot hold or acquire them. That is why the purchase leg
sits behind [`IEquityAdapter`](contracts/interfaces/IEquityAdapter.sol):

- `DexEquityAdapter` works **today** against a permissionless tokenized-equity wrapper
  (an xStocks/Backed-style `HOODx`) trading in a Uniswap-V2-style pool.
- A permissioned adapter implementing the same interface can be dropped in later, if and
  when a venue exists that will sell restricted shares to a contract address.

The reserve tolerates the venue being unavailable: capital sits idle and anyone can retry
with `poke()`. It never blocks trading.

**Legal.** A token that takes a fee from buyers and uses it to accumulate equity exposure
on their behalf looks a great deal like a pooled investment vehicle, and the backing asset
is itself a security. In the US that implicates the Securities Act and the Investment
Company Act; distribution of tokenized equities is separately restricted by jurisdiction.
This repository is code, not legal cover. Get securities counsel before launching this
publicly.

## Design

| Contract | Role |
| --- | --- |
| `GoodhoodToken` | ERC-20, fee collection, fee swap, split routing |
| `HoodReserve` | One-way vault: converts settlement into tokenized HOOD and holds it |
| `DexEquityAdapter` | Buys the equity from a V2-style pool |
| `IEquityAdapter` | Interface any replacement venue must satisfy |

### Parameters

| Parameter | Default | Bound |
| --- | --- | --- |
| Total supply | 1,000,000,000 GOOD | Minted once in the constructor; no mint path exists |
| Buy fee | 5% | `MAX_TAX_BPS` = 5%, a `constant` |
| Sell fee | 5% | `MAX_TAX_BPS` = 5%, a `constant` |
| Reserve share of fees | 50% | 0–100%, owner-settable |
| Fee swap slippage | 5% | ≤ 20% |
| Reserve slippage | 3% | ≤ 10% |

### What the owner deliberately cannot do

These are enforced in code and covered by tests, not promised in prose:

- **Mint.** Supply is fixed at construction. There is no `mint` function.
- **Raise fees past 5%.** `MAX_TAX_BPS` is a `constant`; `setTaxes` reverts above it.
- **Touch the reserve.** `HoodReserve.rescue` reverts for the settlement asset and for
  every equity token the reserve has ever held — the `isReserveAsset` latch means
  repointing the adapter cannot unlock previously acquired backing.
- **Take accrued fees.** `GoodhoodToken.rescue` reverts for GOOD itself.
- **Blacklist, pause, or block selling.** No such function exists; a test asserts their
  absence. Wallet-to-wallet transfers are never taxed.

Ownership is `Ownable2Step`, so a fat-fingered transfer cannot orphan the contracts.
Point it at a multisig or timelock after deployment.

## Usage

```bash
npm install
npx hardhat compile
npx hardhat test
```

Deployment:

```bash
export DEPLOYER_KEY=0x...
export SETTLEMENT_TOKEN=0x...   # USDC
export EQUITY_TOKEN=0x...       # tokenized HOOD
export ROUTER=0x...             # V2-style router
export TREASURY=0x...
npx hardhat run scripts/deploy.js --network arbitrumSepolia
```

Fees stay inert until `setAmmPair(<pair>, true)` is called — the token cannot tell a buy
from an ordinary transfer until it knows the pair address.

### Compiler note

This environment's egress policy blocks `binaries.soliditylang.org`, so `hardhat.config.js`
overrides the compiler-download subtask to use the `solc` npm package instead. On a normal
machine that override is harmless; delete it if you would rather Hardhat manage the
compiler itself.

## Known limitations

- The fee swap uses a router quote taken in the same transaction for its slippage bound,
  which a sandwich can move. `maxFeeSwap` caps the damage per swap rather than preventing
  it; a TWAP oracle would be the real fix.
- `averageCostBasis` reports what the reserve paid, not what the position is worth. There
  is no price oracle, so there is no honest mark-to-market on-chain.
- Holders have no claim on the reserve. It is backing and a public accounting trail, not a
  redemption right — adding redemption would strengthen the case that GOOD is a security.
- `DexEquityAdapter` assumes a V2-style router. A V3/V4 or RFQ venue needs its own adapter.
