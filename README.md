# Recurring Pay — Set It and Forget It

**Reactive Omni Buildathon · "Set It and Forget It" track**

## What you see in 30 seconds

A subscriber approves MockUSD once. On every due period, a `Due` event on Base
Sepolia is observed by a Reactive contract on Lasna, which requests a callback
that pulls the payment through the existing allowance and emits `Paid`. No
keeper, no cron server, no off-chain signer.

![The live Recurring Pay loop: origin, Reactive and callback transactions, 25 MockUSD settled, 3.44 s measured](docs/screenshot.png)

- **Live loop (2026-11-27):** [origin `Due`](https://sepolia.basescan.org/tx/0x38a845a4e2f2906c91a99ae8323085e4947f740324bd8931f89f69109a6afd95) → [reactive request](https://lasna.reactscan.net/tx/0x78b123059012f33466afdc03a9aedf67f466600861b4cd91bb59a07c58fee6d2) → [callback `Paid`](https://sepolia.basescan.org/tx/0xa15ca18f79b0532f363028a7ecd4a63b449d1bac0e7338b942307f8e051c0b56). Merchant received **25.000000 MockUSD**; a second cycle measured **3.44 s**.
- **Live page:** <https://matrixneoaiagent.github.io/recurring-pay-reactive/> · **Code:** <https://github.com/matrixneoaiagent/recurring-pay-reactive> · **Demo (33 s, inline):** <https://matrixneoaiagent.github.io/demo-media/recurring-pay.mp4>
- **Tests:** `forge test` → **28 passed, 0 failed** (14 hub + 4 callback + 9 reactive + 1 integration).
- **For judges:** [2-minute verification](#judge-verification-2-minutes) · [who can do what](#who-can-do-what) · [prior work](#what-existed-before-this-hackathon).

## What existed before this hackathon

This repository was created on **2026-11-27**, during the Reactive Omni
Buildathon. No Recurring Pay contract, front end, deployment or prior repository
existed before the event: the contracts, 28 tests, deploy scripts, landing page
and demo were written for this submission.

Pre-existing material is limited to dependencies, clearly separated:

- `lib/reactive-lib-omni/` — Reactive Network's Omni library, vendored at commit
  `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` (`lib/reactive-lib-omni/PINNED_COMMIT`).
- Foundry, Solidity 0.8.29 and Node 18+ tooling.
- Standard concepts only: ERC-20 `approve` / `transferFrom` and the subscription
  pattern. No third-party subscription implementation was copied.

## How the loop works

```
 origin: Base Sepolia (84532)              Reactive: Lasna (5318007)          destination: Base Sepolia (84532)
┌────────────────────────────────┐        ┌──────────────────────────┐        ┌────────────────────────────────┐
│ SubscriptionHub                │  Due   │ RecurringReactive        │  cb    │ RecurringCallback              │
│ createPlan / approve           │───────►│ subscribe(84532, hub,    │───────►│ onlyServiceProvider            │
│ markDue / payNow               │  log   │   topic0, IGNORE...)     │  req   │ onlyCallbackSender(rc)         │
│ executePull (callback only)    │        │ react(): decode, dedup,  │        │ decode payload                 │
│ MockUSD.transferFrom           │        │ cooldown, requestCallback│        │ hub.executePull(...)           │
│ emit Paid(...)                 │◄───────┼──────────────────────────┼────────┤ emit CallbackExecuted          │
└────────────────────────────────┘        └──────────────────────────┘        └────────────────────────────────┘
                                    the callback tx calls the hub on Base Sepolia
```

The destination and origin are both Base Sepolia in this deployment. The
Reactive contract lives on Lasna and is the only part that is not on Base.

Live page: https://matrixneoaiagent.github.io/recurring-pay-reactive/

## Live deployment (Base Sepolia + Lasna)

| Contract | Network | Address |
|---|---|---|
| `SubscriptionHub` | Base Sepolia (84532) | `0x5a9e9a5944187A3f9630D44e8dB9d203f99137b4` |
| `RecurringReactive` | Lasna (5318007) | `0x8339aCe7B857Eb78C7318a5BC9122748bC21b467` |
| `RecurringCallback` | Base Sepolia (84532) | `0x6Db9e2FdCf1409766d5d2788b4F58D8B6B4cDfB9` |
| `MockUSD` | Base Sepolia (84532) | `0xe8685984878b59C294b58e57e123263eF7eC3d22` |
| Callback proxy (official) | Base Sepolia (84532) | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |

A live loop was executed on 2026-11-27:

- origin `payNow` → `Due`: `0x38a845a4e2f2906c91a99ae8323085e4947f740324bd8931f89f69109a6afd95` (Base Sepolia)
- reactive `react` → `requestCallbackV_1_0`: `0x78b123059012f33466afdc03a9aedf67f466600861b4cd91bb59a07c58fee6d2` (Lasna)
- callback `executeRecurring` → `Paid`: `0xa15ca18f79b0532f363028a7ecd4a63b449d1bac0e7338b942307f8e051c0b56` (Base Sepolia)

The merchant received 25.000000 MockUSD. A second cycle measured **3.44 s**
wall-clock from `payNow` to the balance update (1 s poll interval).


## The problem

On-chain subscriptions usually need an off-chain keeper: a server with a hot
key, a cron job, monitoring, and a retry policy. Users have to remember to sign
every period, or hand a keeper unlimited authority. Both are bad.

The personal purpose is a monthly bill — API credits, storage or hosting — paid
from a wallet with one approval, no card mandate and no server to keep alive.
A one-time ERC-20 approval is already enough authority to pull a fixed amount.
What is missing is a **trigger** that is not a server. Reactive Network provides
that trigger: it subscribes to the origin event and executes the destination
callback as part of the network itself.

## What the demo proves

One loop, three transactions:

| Step | Chain | What happens |
|---|---|---|
| 1. Origin | Base Sepolia | `payNow(planId)` (or `markDue`) emits `Due(planId, subscriber, merchant, amount, token, nonce)` |
| 2. Reactive | Lasna | `RecurringReactive.react(log)` validates the log, deduplicates `(planId, nonce)`, applies the per-plan cooldown, and calls `SYSTEM.requestCallbackV_1_0(...)` |
| 3. Callback | Base Sepolia | `RecurringCallback.executeRecurring(...)` passes both guards, calls `SubscriptionHub.executePull(...)`, the hub transfers tokens via allowance and emits `Paid(...)` |

`demo/run-loop.mjs` prints the three explorer links and a JSON receipt with all
three transaction hashes.

## Why Reactive

- **No keeper, no cron, no server.** The subscription is created in the RC
  constructor and the network invokes `react()`; there is no process to keep
  alive and no off-chain key to leak.
- **Approval is the only recurring authority.** The subscriber signs
  `createPlan` and `approve` once. Every later payment is bounded by the plan's
  amount, merchant, token and period. The approval is a budget: approve enough
  periods (the demo approves 12), or an unlimited allowance; the hub cannot
  increase it, and a failed pull can be retried with `payNow` after a top-up.
- **Fast testnet cadence.** Lasna produces blocks roughly every second, so the
  event → reaction hop is short. A second live cycle measured **3.44 s**
  wall-clock from `payNow` to the merchant balance update (1 s polling, so the
  true figure is ≤3.44 s); the three receipts are linked above.
- **One subscription covers every plan.** Topics 1–3 are left as
  `REACTIVE_IGNORE`; `planId`, `subscriber` and `merchant` arrive as indexed
  topics and are decoded per log. There is no per-plan subscription to manage.
- **Cheap.** This deployment spent ≈0.0175 lREACT per reaction; it attaches
  0.5 lREACT, roughly 28 reactions. The destination gas is paid in Base Sepolia
  ETH at testnet prices.
- **Idempotent by construction.** The Reactive Network does not deduplicate log
  deliveries. The RC collapses duplicates with a per-plan `(planId, nonce)` map
  plus a short cooldown (owner-settable to 0), and the hub executes each
  `(planId, nonce)` at most once.

## Repository layout

```
recurring-pay-reactive/        (this repository root is the Foundry project)
├── contracts/
│   ├── SubscriptionHub.sol     origin: plans, Due, executePull, Paid
│   ├── RecurringReactive.sol   Lasna: subscription, react(), callback request
│   ├── RecurringCallback.sol   destination: Omni AbstractCallback receiver
│   └── MockUSD.sol             6-decimal test stablecoin with faucet
├── test/
│   ├── SubscriptionHub.t.sol   14 tests
│   ├── RecurringCallback.t.sol 4 tests
│   ├── RecurringReactive.t.sol 9 tests (system contract etched at 0x8888…8888)
│   ├── Integration.t.sol       1 test: real Due log -> RC payload
│   └── utils/                  local Vm interface, assertions, MockSystem
├── script/
│   ├── deploy.sh               one-command deploy + wiring (forge create)
│   ├── DeployOrigin.s.sol      forge script variant
│   ├── DeployReactive.s.sol    forge script variant
│   ├── DeployCallback.s.sol    forge script variant
│   └── config.example.env      env template; no keys
├── demo/run-loop.mjs           origin → reactive → callback, JSON receipts
├── lib/reactive-lib-omni/      pinned Omni library @ 3ade0dc
├── deployments/                generated addresses (gitignored)
├── README.md
├── SUBMISSION.md
└── LICENSE
```

## Deployment record

The addresses in the table at the top are the live 2026-11-27 deployment; the
three transaction hashes above are its on-chain loop. A fresh run of
`./script/deploy.sh` writes a new `deployments/addresses.json` (gitignored,
because each run produces fresh addresses); `deployments/README.md` describes
the record shape.

Topic 0 (canonical): `0xfaf6db12f22d80fc8f2a70661b768f83d279bd1df0a6250b67ae75341b0d9d55`
= `keccak256("Due(uint256,address,address,uint256,address,uint256)")`.

## Deploy

Prerequisites: Foundry 1.7.1 (`forge`, `cast`), Node 18+, a funded deployer
(3.21 lREACT on Lasna and 0.037 Base Sepolia ETH are enough), and a Foundry
keystore. No key material is stored in this repository.

```bash
export PATH=/path/to/foundry/bin:$PATH

cp script/config.example.env .env.deploy   # edit ACCOUNT, MERCHANT, ...
# .env.deploy is gitignored

set -a; source .env.deploy; set +a
./script/deploy.sh
```

The script deploys in this order (the order matters because the callback
constructor needs the RC address, and the RC needs a callback setter):

1. `MockUSD` on Base Sepolia.
2. `SubscriptionHub(owner)` on Base Sepolia.
3. `RecurringReactive(84532, hub, topic0, 84532)` on Lasna, with
   `--value 0.5ether` for reaction fees.
4. `RecurringCallback(0x476F…3585, rc, hub)` on Base Sepolia.
5. `hub.setCallback(callback)` and `rc.setCallback(callback)`.
6. `callbackProxy.depositTo(callback)` with 0.002 Base Sepolia ETH.

Equivalent raw commands (add `--account <keystore>` or your signer flags):

```bash
forge create contracts/MockUSD.sol:MockUSD \
  --rpc-url https://sepolia.base.org --chain 84532 --broadcast

forge create contracts/SubscriptionHub.sol:SubscriptionHub \
  --rpc-url https://sepolia.base.org --chain 84532 --broadcast \
  --constructor-args <OWNER>

forge create contracts/RecurringReactive.sol:RecurringReactive \
  --rpc-url https://lasna-rpc.rnk.dev/ --chain 5318007 --broadcast \
  --value 0.5ether \
  --constructor-args 84532 <HUB> 0xfaf6db12f22d80fc8f2a70661b768f83d279bd1df0a6250b67ae75341b0d9d55 84532

forge create contracts/RecurringCallback.sol:RecurringCallback \
  --rpc-url https://sepolia.base.org --chain 84532 --broadcast \
  --constructor-args 0x476F44b11F5C942c58f4c8E3d0300E5710743585 <RC> <HUB>

cast send <HUB> "setCallback(address)" <CALLBACK> \
  --rpc-url https://sepolia.base.org --account <keystore>
cast send <RC> "setCallback(address)" <CALLBACK> \
  --rpc-url https://lasna-rpc.rnk.dev/ --account <keystore>
cast send 0x476F44b11F5C942c58f4c8E3d0300E5710743585 "depositTo(address)" <CALLBACK> \
  --value 0.002ether --rpc-url https://sepolia.base.org --account <keystore>
```

`forge script` variants are in `script/DeployOrigin.s.sol`,
`script/DeployReactive.s.sol` and `script/DeployCallback.s.sol`; each reads the
same environment variables. Use `--sender <EOA> --unlocked` or
`--account <keystore>`, for example:

```bash
forge script script/DeployOrigin.s.sol:DeployOrigin \
  --rpc-url https://sepolia.base.org --chain 84532 \
  --account "$ACCOUNT" --broadcast
```

The reactive variant must be pointed at Lasna: its constructor calls
`SYSTEM.subscribe` and `0x8888…8888` only has code there.

## Run the loop

```bash
MERCHANT=0xYourMerchant \
AMOUNT=25 \
PERIOD=60 \
node demo/run-loop.mjs

# or demonstrate the scheduled path: wait for nextDue, then markDue()
TRIGGER=markDue MERCHANT=0xYourMerchant PERIOD=60 node demo/run-loop.mjs
```

The demo:

1. mints MockUSD from the faucet if the subscriber's balance is low;
2. approves the hub for 12 periods (`PERIODS`, default 12);
3. creates a plan (`createPlan`);
4. reads the plan's `Due` nonce;
5. calls `payNow(planId)` on Base Sepolia (or waits for `nextDue` and calls `markDue` with `TRIGGER=markDue`);
6. polls Lasna for the RC's `ReactionRequested` log;
7. polls Base Sepolia for the hub's `Paid` log with the matching nonce;
8. prints the three explorer links and a JSON object with `origin`,
   `reactive`, `callback`, `balances` and `receipts`.

Example output shape:

```json
{
  "success": true,
  "plan": { "planId": "1", "amountFormatted": "25", "periodSeconds": "60", "nonce": "1" },
  "origin":   { "txHash": "0x…", "explorer": "https://sepolia.basescan.org/tx/0x…" },
  "reactive": { "txHash": "0x…", "explorer": "https://lasna.reactscan.net/tx/0x…" },
  "callback": { "txHash": "0x…", "explorer": "https://sepolia.basescan.org/tx/0x…" },
  "balances": { "subscriberBefore": "10000", "subscriberAfter": "9975", "delta": "25" }
}
```

For a **scheduled** cycle (the real "set it and forget it" path), wait until
`plans(planId).nextDue` and poke the permissionless trigger:

```bash
cast send <HUB> "markDue(uint256)" 1 \
  --rpc-url https://sepolia.base.org --account <keystore>
```

Anyone can call `markDue`; it only emits when `block.timestamp >= nextDue`, so
it cannot force an early payment. `payNow` is the immediate/retry path and is
restricted to the subscriber.

## Contract API

### `SubscriptionHub` (Base Sepolia)

| Function | Caller | Purpose |
|---|---|---|
| `createPlan(token, merchant, amount, periodSeconds)` | anyone (becomes subscriber) | creates a plan; `periodSeconds` is 30..365 days |
| `cancelPlan(planId)` | subscriber | stops future pulls |
| `markDue(planId)` | anyone | emits `Due` once the period elapsed |
| `payNow(planId)` | subscriber | immediate payment / retry |
| `executePull(planId, subscriber, merchant, amount, token, nonce)` | configured callback only | validates the payload and pulls tokens |
| `setCallback(address)` | owner | wires the callback contract |
| `plans(planId)` | anyone | plan getter |
| `dueNonce(planId)`, `isExecuted(planId, nonce)` | anyone | nonce introspection |

Events:

```solidity
event Due(uint256 indexed planId, address indexed subscriber, address indexed merchant,
          uint256 amount, address token, uint256 nonce);
event Paid(uint256 indexed planId, address indexed subscriber, address indexed merchant,
           uint256 amount, address token, uint256 nonce, uint64 paidAt);
```

### `RecurringReactive` (Lasna)

Constructor: `(originChainId, originContract, topic0, destinationChainId) payable`.
It subscribes immediately with `REACTIVE_IGNORE` for topics 1–3. `react()` is
`onlySystem`, returns early on malformed/mismatched logs (a reverted reaction is
still charged), deduplicates `(planId, nonce)`, enforces a 10-second
per-plan cooldown, and emits
`ReactionRequested(planId, nonce, originTxHash, destChainId, callback,
payloadHash)` so the loop can be located on Lasna.

Admin: `setCallback`, `setReactionCooldown` (0..1 day), `pause`, `resume`
(settles debt before re-subscribing).

### `RecurringCallback` (Base Sepolia)

`executeRecurring(address rc, uint256 planId, address subscriber, address
merchant, uint256 amount, address token, uint256 nonce)` with
`onlyServiceProvider` and `onlyCallbackSender(rc)`. The first parameter is the
address injected by the Reactive system into the payload; the RC passes
`address(0)` as the placeholder. On success it records `lastNonce[planId]` and
emits `CallbackExecuted(...)`.

### `MockUSD` (Base Sepolia, demo only)

6 decimals, `faucet()` mints 10,000 mUSD, `mint(address,uint256)` is open. This
is a test token, not a stablecoin.

## Security model

| Check | Where | Effect |
|---|---|---|
| `onlySystem` | RC `react()` | only `0x8888…8888` can deliver logs |
| origin chain/contract/topic check | RC `react()` | a forged or unrelated log is ignored |
| `(planId, nonce)` map + cooldown | RC | duplicate deliveries collapse; the cooldown is owner-settable to 0 |
| payload validation against stored plan | hub `executePull` | the callback cannot change merchant, token, amount or subscriber |
| `(planId, nonce)` executed once | hub | duplicate callbacks cannot double-pay |
| `msg.sender == callback` | hub | no EOA or third-party contract can pull |
| `onlyServiceProvider` | callback | only the official proxy can call |
| `onlyCallbackSender(rc)` | callback | only the registered RC can authorize a pull |
| checks-effects-interactions | hub | nonce is marked before `transferFrom` |

Known limitations, stated honestly:

- **Owner powers are real.** On testnet the deployer can change the callback,
  pause reactions and change the cooldown. A production deployment should put
  the owner behind a timelock and/or make the callback immutable after a
  grace period.
- **No automatic retry.** Reactive callbacks are not retried. If a pull fails
  (for example the subscriber revoked the allowance), the period is consumed;
  restore the allowance and call `payNow` (subscriber) to retry.
- **`markDue` is a poke, not a scheduler.** It is permissionless and period-
  gated, so no privileged keeper is needed, but somebody or something must
  submit the origin transaction. For a fully zero-touch production version, add
  a Reactive cron subscription that calls a destination `sweepDue()` loop, or
  have the merchant's checkout call `markDue` as part of the purchase.
- **Network dedup is not guaranteed.** The hub's nonce check, the RC's
  `(planId, nonce)` map and the short cooldown are the application-level defense.
- **Standard ERC-20 assumed.** `executePull` expects a bool-returning
  `transferFrom` (MockUSD does). For USDT-like tokens, use SafeERC20. A
  malicious token could reenter; the plan token is chosen by the subscriber.
- **Testnet only.** MockUSD is open-mint; the faucet is unrestricted.
- **No upgradeability.** There are no proxies; redeploying the callback
  requires an owner `setCallback` on both the hub and the RC.

## Who can do what

| Action | Who can call it | What it can do | What it cannot do |
|---|---|---|---|
| `createPlan` | anyone | creates a plan; caller becomes the subscriber | choose another subscriber or exceed 365 days / 2^96 amount |
| `cancelPlan` | subscriber only | stops future pulls immediately | cancel another user's plan or move tokens |
| `markDue` | anyone (permissionless poke) | emits `Due` only when `block.timestamp >= nextDue` | force an early payment, change amount or choose a nonce |
| `payNow` | subscriber only | immediate payment or retry; shifts `nextDue` | be called by the merchant or a third party to pull early |
| `executePull` | configured callback contract only | pulls exactly `plan.amount` from subscriber to merchant, once per nonce | change merchant, token, amount or subscriber; reuse a nonce |
| `react()` | Reactive system `0x8888…8888` only | validates origin chain/contract/topic, then requests one callback | invent a plan, call the hub directly, or move tokens |
| `setCallback` / `setReactionCooldown` / `pause` / `resume` | owner (deployer) | testnet administration | move user tokens, change plan terms, or bypass the allowance |
| **Automation spend** | Reactive contract | at most `plan.amount` per due nonce, subscriber → merchant, inside the existing ERC-20 allowance | exceed the allowance, touch another plan/token, withdraw, or transfer arbitrary balances |

The recurring authority is the ERC-20 allowance, not an unlimited key. The
subscriber can revoke it at any time; the worst the automation can do is pull
one plan amount for a due nonce, and only to the merchant encoded in the plan.

## Judge verification (2 minutes)

Everything below is copy-paste and read-only; no key, faucet or registration is
needed.

```bash
git clone https://github.com/matrixneoaiagent/recurring-pay-reactive
cd recurring-pay-reactive
forge test -vv
# Expected: 28 tests passed, 0 failed, 0 skipped (28 total tests)
# No forge? nix-shell -p foundry --run 'forge test -vv'
```

Verify the live loop on the two chains:

```bash
RPC=https://sepolia.base.org
cast call 0x5a9e9a5944187A3f9630D44e8dB9d203f99137b4 "dueNonce(uint256)(uint256)" 1 --rpc-url $RPC
# 2
cast call 0x5a9e9a5944187A3f9630D44e8dB9d203f99137b4 "isExecuted(uint256,uint256)(bool)" 1 1 --rpc-url $RPC
# true
cast receipt 0x38a845a4e2f2906c91a99ae8323085e4947f740324bd8931f89f69109a6afd95 --rpc-url $RPC | grep -E "^status|^blockNumber"
# status                  1 (success)
cast receipt 0xa15ca18f79b0532f363028a7ecd4a63b449d1bac0e7338b942307f8e051c0b56 --rpc-url $RPC | grep -E "^status|^blockNumber"
# status                  1 (success)

cast receipt 0x78b123059012f33466afdc03a9aedf67f466600861b4cd91bb59a07c58fee6d2 \
  --rpc-url https://lasna-rpc.rnk.dev/ | grep -E "^status|^blockNumber"
# status                  1 (success)
```

Expected shape: `dueNonce(1) == 2` (two executed cycles), `isExecuted(1,1) ==
true`, and all three receipts `status 1 (success)`. The event logs are visible
on [Basescan](https://sepolia.basescan.org/tx/0xa15ca18f79b0532f363028a7ecd4a63b449d1bac0e7338b942307f8e051c0b56)
and [Reactscan](https://lasna.reactscan.net/tx/0x78b123059012f33466afdc03a9aedf67f466600861b4cd91bb59a07c58fee6d2).

## Tests

The tests use a local minimal `Vm` interface and assertion base, so the
repository has no test-only dependency (no forge-std, no npm packages).

```bash
forge build
forge test -vv
```

The captured run is in `docs/test-output.txt`.

Coverage:

- **Origin (14 tests):** plan creation and validation, `Due` emission,
  permissionless period-gated `markDue`, subscriber-only `payNow`, merchant
  cannot pull early, `executePull` transfer, callback-only access, tampered
  payload, unknown nonce, duplicate nonce, cancellation, ownership.
- **Callback (4 tests):** both guards, successful pull and receipt record,
  duplicate callback cannot double-pay.
- **Reactive (9 tests):** constructor subscription, exact `Due` decode, payload
  encoding and placeholder, `onlySystem`, mismatched logs, invalid payload,
  per-plan cooldown, duplicate-nonce dedup, pause/resume, owner setters. The
  Omni system contract is etched at `0x8888…8888` with a recording mock.
- **Integration (1 test):** records the real `Due` log emitted by the hub,
  converts it into an Omni `LogRecord`, feeds it to `react()`, and checks the
  exact callback payload (`planId`, subscriber, merchant, amount, token, nonce).

## Reproduce locally

```bash
git clone <repo>
cd recurring-pay-reactive
forge build
forge test -vv
```

The pinned library is vendored under `lib/reactive-lib-omni` at commit
`3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8`; `lib/reactive-lib-omni/PINNED_COMMIT`
records it. Solidity is pinned to `0.8.29` in `foundry.toml`. No legacy
`reactive-smart-contract-demos` code was copied: the contracts use only the Omni
API (`AbstractReactive`, `SYSTEM.subscribe`, `onlySystem`,
`requestCallbackV_1_0`, `AbstractCallback`).

## License

MIT. See `LICENSE`.
