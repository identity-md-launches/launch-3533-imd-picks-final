# IMD PICKS V14: atomic checkout without a verifier key

## The blocker, exactly

The deployed escrow `0xa1988b43…8e98` holds the burn and developer shares until `settle`. `settle` needs an attestation
from its immutable `VERIFIER` (`0x3322e6dd…4d69`), and only the Worker could sign that, with `VERIFIER_PRIVATE_KEY`
(`web/worker/src/chain.ts`). Without the key, no order can ever settle. Every escrowed share would sit until its refund
deadline and then go back. The escrow's verifier is immutable and has no setter, so this cannot be fixed on the
deployed contract.

## What was restored

The 14-fight UFC report was bought by calling the IdentityMD Intake directly: `request(job.open@job-1, body, …, IMD, 0.5 IMD)`.
V14 keeps that same genuine call. It is now made by one small immutable contract, `ImdPicksCheckout`
(`contracts/src/ImdPicksCheckout.sol`, with a byte-identical copy in `src/`). In **one customer transaction** the contract:

1. pulls exactly the tier price from the customer (approved for exactly that amount),
2. calls `Intake.request` with exactly 0.5 IMD and no callback. The Intake forwards the 0.5 IMD to its Swarm treasury and emits `Requested` with the job body,
3. sends the burn to `0x…dEaD` and each developer reward to its wallet,
4. records `requestId → customer`, and `customer → clientOrderId → requestId`, then emits `Purchased`.

If any step fails, the whole transaction reverts and nothing is charged.

| Events | Price | Swarm | Burn | Developer 1 | Developer 2 |
|---|---|---|---|---|---|
| 1–4 | 1 IMD | 0.5 | 0.25 | 0.125 | 0.125 |
| 5–9 | 1.5 IMD | 0.5 | 0.5 | 0.25 | 0.25 |
| 10–14 | 2 IMD | 0.5 | 0.75 | 0.375 | 0.375 |

The contract has no owner, admin, verifier, keeper, pause, upgrade, setter, withdraw, payable function or constructor
argument. It holds no IMD between transactions; the end of every `buy` checks this. Stray IMD sent to it by mistake
stays there, and no function can move it.

## Intake verification (read from the Sourcify-verified source and from Mainnet)

- **ABI:** `request(bytes32,bytes,(address,bytes4),address,uint256)` charges `msg.sender` with `safeTransferFrom` to `payTo`.
  It records `requests[id].payer = msg.sender` and emits `Requested`. With `callback.target == 0`, `complete` makes no
  call and emits `Completed(id, status, resultHash, uri, false)`. Body limit: 16,384 bytes.
- **Fee:** `priceOf(job.open@job-1, IMD)` = 0.5 IMD (5e17) on Mainnet. It was checked by the fork test and the SDK fork test.
  `buy` reverts, charging nothing, if the price is 0 or above 0.5 IMD.
- **Job ownership:** the Intake records the checkout contract as payer. The customer is recorded by the checkout
  (`orders(requestId).customer`, `Purchased.customer`). `orderCount` and `orderIdsOf` list a wallet's jobs from storage,
  so recovery works on any device and needs no log range.
- **Report retrieval:** the Swarm writer's `Completed` log carries `resultHash` and `uri`. The existing report page
  (`#/r/<requestId>/<block>`) downloads the report, checks its hash and renders it. It is unchanged, and it is the same
  path that shows the recovered 14-fight UFC report.
- **Duplicate charges:** the site derives `clientOrderId` from the selected events. A second `buy` with the same id from the
  same wallet reverts with `AlreadyPurchased(requestId)`, and the checkout reopens that job's report instead.

## Deployment (owner-executed, one transaction, no key export)

The contract is deployed through Arachnid's deterministic deployment proxy `0x4e59b44847b379578588920cA78FbF26c0B4956C`
(its code is on Mainnet) with salt `imd-picks.checkout.v14`. The address is fixed before deployment and already compiled
into the site:

**`0x7Ab255626b971f65CFFa1778400653B48140AeF1`** (runtime hash `0xd2ff4621…1969`, init code hash `0xba04d611…f02d`; see `contracts/checkout.deployment.json`)

Prerequisites: a wallet on Ethereum Mainnet with ETH for about 1.4 million gas (the fork deployment used 1,384,133 gas
including the test's checks). No IMD, no key export and no constructor values are needed.

Pick one way:

- **Website:** sign in at `#/admin` with developer wallet 1 or 2. The "Checkout contract (V14)" card shows "not deployed
  yet". Press **Deploy the checkout contract** and confirm in MetaMask or Rabby.
- **Any wallet with hex data:** `bash contracts/checkout.sh calldata` prints `{to, data}`. Send 0 ETH to `to` with that `data`.
- **Foundry with a hardware wallet:** `cast send 0x4e59b44847b379578588920cA78FbF26c0B4956C <data> --ledger --rpc-url <mainnet rpc>`.

Anyone can send this transaction. The code is fixed and has no owner, so who sends it changes nothing. The site opens
payment only when the code at the address hashes to the committed runtime hash (`web/src/live.ts`). After deploying,
verify on Sourcify or Etherscan with the settings in `contracts/checkout.deployment.json`
(solc 0.8.28, cancun, optimizer 200, bytecode_hash none).

No rebuild, environment variable, Worker, D1 binding or `PAYMENTS_OPEN` change is needed. The committed `dist/`
detects the deployment by itself.

## What did not change

- Cloudflare Pages project `launch-3500-imd-picks-complete`, `dist/`, `imdpicks.com` and DNS: same structure, same relative-URL export.
- Worker `imd-picks-settlement` and D1 `imd-picks` (binding `DB`): untouched. The new checkout does not need them. They remain
  for the old escrow's archive and status. Worker #1927 is not referenced or modified.
- The old escrow `0xa198…8e98` and reserve `0xc93f…2584`: My Research still lists escrow orders, and their refunds work as before.
- Swap, wallets (EIP-6963, MetaMask/Rabby), the 11 languages, saved language preference and the design.

## Refund limitations (disclosed in checkout before payment)

Payment is final. Every share is paid in the same transaction as the Swarm request, so the contract has nothing to refund
if the Swarm later refuses the job or never delivers. A failed transaction charges nothing. The same selection cannot be
charged twice from one wallet. The research deadline shown on each event still applies before payment. Old escrow
orders keep their own refund rules.

## Tests: simulated vs live

| Test | Kind | Result |
|---|---|---|
| `contracts/test/ImdPicksCheckout.t.sol`, 15 unit/fuzz tests on a line-for-line model of the Intake's request/complete | simulated | 15/15 pass (fuzz 1,000 runs) |
| Same file, `test_fork_realIntakeJobAndSplit`: real IMD, real Intake bytecode, real writer completes the job | Mainnet **fork** (local, nothing broadcast) | pass |
| Same file, `test_fork_deterministicDeployment`: real CREATE2 proxy deploys at the predicted address | Mainnet fork | pass |
| `web/tests/checkout.test.mjs`, 6 offline SDK tests (address, pricing, ids, event parsing, code check) | offline | 6/6 pass |
| Same file, SDK end to end on an anvil Mainnet fork: deploy, `quote`, `approveExact`, `buy`, exact split, Intake record, duplicate refused, writer `complete`, `ordersOf`, `purchaseBlock` | Mainnet fork | pass |
| Live Mainnet purchase | **live** | **not performed**: the contract is not deployed, and this job deploys nothing |

## Remaining activation requirements

1. **Deploy the contract once**, as above. Until then the checkout sheet says "The checkout contract is not on Ethereum
   yet, so nothing can be charged." and nothing can be paid.
2. **One live purchase test by the owner:** select 1 event, pay 1 IMD and confirm on Etherscan. The `Purchased` log and the
   Intake `Requested` log appear in the same transaction. The treasury receives 0.5, `0x…dEaD` 0.25 and each developer 0.125.
   Then wait for the Intake's `Completed` log and open the report from My Research.
3. **Swarm-side behaviour cannot be tested from here.** The Swarm writer must complete jobs whose Intake payer is a contract.
   The Intake source makes no distinction, and the fork test completed one as the real writer. Whether the off-chain Swarm
   chooses to work on such jobs is only proven by the live test in step 2.
