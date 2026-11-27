# DoraHacks submission — Recurring Pay

**Reactive Omni Buildathon · Track: Set It and Forget It**

> **Track fit in one sentence:** Recurring Pay is the literal "set it and forget
> it" primitive — the subscriber approves a token once, and a Reactive contract
> turns every due period into an executed payment with no keeper, cron job or
> off-chain signer.

## Short description (paste into DoraHacks)

Recurring Pay lets anyone create an on-chain subscription with a single token
approval. The subscriber calls `createPlan(token, merchant, amount, period)` and
`approve` once. When a period is due, `SubscriptionHub` emits `Due(...)` on Base
Sepolia. A Reactive contract on Lasna observes that event, validates the plan
payload and requests a callback on Base Sepolia. The callback — guarded by both
the official proxy and the registered Reactive contract — calls
`executePull(...)`, which transfers the token through the existing allowance and
emits `Paid(...)`.

The result is a complete origin → Reactive → callback loop with no keeper
infrastructure: the only recurring authority is the ERC-20 allowance, and every
payment is bounded by the plan's merchant, amount, token and period. The
repository includes the origin hub, the Omni Reactive contract, the Omni
callback receiver, a self-contained mock stablecoin with a faucet, 28 Foundry
tests, deploy scripts and a one-command demo that prints all three explorer
links and JSON receipts.

## Links

| Item | Value |
|---|---|
| Repository | `https://github.com/<your-org>/recurring-pay-omni` *(placeholder)* |
| Demo video (<3 min) | `https://...` *(placeholder)* |
| Track | **Set It and Forget It** |
| Origin / destination | Base Sepolia, chain **84532** |
| Reactive network | Lasna, chain **5318007** |

## Deployed addresses

| Contract | Network | Address |
|---|---|---|
| `SubscriptionHub` | Base Sepolia (84532) | `0x0000000000000000000000000000000000000000` *(placeholder)* |
| `RecurringReactive` | Lasna (5318007) | `0x0000000000000000000000000000000000000000` *(placeholder)* |
| `RecurringCallback` | Base Sepolia (84532) | `0x0000000000000000000000000000000000000000` *(placeholder)* |
| `MockUSD` (demo token) | Base Sepolia (84532) | `0x0000000000000000000000000000000000000000` *(placeholder)* |
| Callback proxy (official) | Base Sepolia (84532) | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |

## The three transactions (Execution proof)

Replace these with the hashes printed by `demo/run-loop.mjs` on the final
deployment. The demo's JSON has them under `receipts`.

| Hop | Chain | Transaction | Explorer |
|---|---|---|---|
| Origin: `payNow` → `Due` | Base Sepolia | `0x0000000000000000000000000000000000000000000000000000000000000000` *(placeholder)* | `https://sepolia.basescan.org/tx/…` |
| Reactive: `react` → `requestCallbackV_1_0` | Lasna | `0x0000000000000000000000000000000000000000000000000000000000000000` *(placeholder)* | `https://lasna.reactscan.net/tx/…` |
| Callback: `executeRecurring` → `Paid` | Base Sepolia | `0x0000000000000000000000000000000000000000000000000000000000000000` *(placeholder)* | `https://sepolia.basescan.org/tx/…` |

Optional supporting hashes: `createPlan`, `approve`, and a second scheduled
cycle via `markDue` (recommended to show recurrence, not just one immediate
payment).

## What the judges can verify on-chain

1. **Origin event.** The Base Sepolia origin tx emits
   `Due(planId, subscriber, merchant, amount, token, nonce)` from the hub.
2. **Reactive tx.** The Lasna tx is sent to `RecurringReactive`, emits
   `ReactionRequested(planId, nonce, originTxHash, destChainId, callback,
   payloadHash)`, and contains a `CallbackRequest` / `requestCallbackV_1_0`
   system interaction targeting Base Sepolia.
3. **Callback tx.** The Base Sepolia tx is sent to `RecurringCallback`, calls
   `SubscriptionHub.executePull`, and emits `Paid(...)` plus
   `CallbackExecuted(...)`. The merchant's MockUSD balance increases by the plan
   amount and the subscriber's decreases.
4. **Idempotency.** Replaying the same nonce reverts with
   `NonceNotExecutable(planId, nonce)`; the hub never pays a nonce twice.
5. **Authorization.** A random EOA calling `executePull` reverts with
   `NotCallback`; a random EOA calling the callback reverts with
   `NotAuthorized`; a proxy call with the wrong RC reverts with
   `CallbackNotAuthorized`.

## Demo video shot list (<3 minutes)

| Time | Shot |
|---|---|
| 0:00–0:20 | **Problem.** "Every on-chain subscription needs a keeper or a monthly signature. I want to approve once and forget it." Show the plan parameters. |
| 0:20–0:40 | **Architecture.** One diagram: Base Sepolia `Due` → Lasna Reactive `react` → Base Sepolia callback `executePull` → `Paid`. Name the three contracts. |
| 0:40–1:05 | **Set up once.** Basescan: `MockUSD.faucet`, `approve(hub, 25 mUSD)`, `SubscriptionHub.createPlan(token, merchant, 25, 60)`. Show `PlanCreated` and `nextDue`. |
| 1:05–1:25 | **Trigger.** Call `payNow(1)` (or wait 60 s and call the permissionless `markDue(1)`). Show the `Due` event in the origin receipt. |
| 1:25–1:55 | **Reactive hop.** Open the Lasna tx from the demo output. Show `ReactionRequested`, the `CallbackRequest`, destination chain 84532 and the callback address. |
| 1:55–2:20 | **Callback hop.** Open the Base Sepolia callback tx. Show `executeRecurring`, `executePull`, `Paid(planId, subscriber, merchant, 25 mUSD, nonce)`, and the merchant balance delta. |
| 2:20–2:40 | **Forget it.** Show the plan's `nextDue` and the RC subscription still active. Optionally run a second cycle with `markDue` after the period and show a second `Paid` with nonce 2. |
| 2:40–2:55 | **Close.** Show the three explorer links side by side, the test suite passing, and the repo. One sentence: "Approval once; the Reactive Network does the recurring work." |

Keep the video under 3:00; the on-chain proof is the point, not slides.

## Judging map

| Criterion | Evidence in this submission |
|---|---|
| **Execution** | The three live transactions above: origin `Due`, Lasna `ReactionRequested` + callback request, Base Sepolia `Paid`. The demo JSON prints all three hashes and the block numbers. |
| **Integration** | Genuine Omni integration: `AbstractReactive`, `SYSTEM.subscribe` with `REACTIVE_IGNORE`, `react(LogRecord calldata) external onlySystem`, `SYSTEM.requestCallbackV_1_0`, `AbstractCallback` with `onlyServiceProvider` + `onlyCallbackSender`. No Legacy `vmOnly` / `emit Callback` code. |
| **Usefulness** | A reusable subscription primitive: the same hub can serve any ERC-20, any merchant, any period. The subscriber's only recurring authority is a bounded allowance. |
| **Craft** | Pinned `reactive-lib-omni@3ade0dc`, solc 0.8.29, 28 passing Foundry tests including both Omni guards, payload validation, duplicate-callback and cooldown tests, checks-effects-interactions, explicit limitations, reproducible deploy/demo scripts. |

## Reproduce in one minute

```bash
git clone <repo> && cd recurring-pay-omni
forge build
forge test -vv          # 28 tests

cp script/config.example.env .env.deploy
# set ACCOUNT (keystore) and MERCHANT
set -a; source .env.deploy; set +a
./script/deploy.sh      # writes deployments/addresses.json

node demo/run-loop.mjs  # prints the three explorer links + JSON receipts
```

Contract and demo details, the exact command sequence, the security model and
the known limitations are in `README.md`.

## Honest notes

- `markDue` is permissionless and period-gated; it is the origin trigger, not a
  privileged keeper. A production deployment can add a Reactive cron
  subscription (`sweepDue`) or have the merchant's checkout emit the poke for a
  fully zero-touch schedule.
- Reactive callbacks are not retried. A failed pull consumes the period; the
  subscriber can restore the allowance and call `payNow` to retry.
- The deployer is the testnet owner and can rotate the callback/pause. A
  production version should use a timelock and/or freeze the wiring.
- `MockUSD` is an open-mint test token, not a stablecoin.
- End-to-end latency is not claimed as a measured number in this repository;
  the demo records both block numbers so it can be computed from the receipts.

## License

MIT.
