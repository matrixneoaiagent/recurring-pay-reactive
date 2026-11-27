#!/usr/bin/env node
/**
 * Runs one complete Recurring Pay loop and prints JSON receipts.
 *
 *   origin tx  : SubscriptionHub.payNow(planId) on Base Sepolia -> Due(...)
 *   reactive tx: RecurringReactive.react() on Lasna -> requestCallbackV_1_0
 *   callback tx: RecurringCallback.executeRecurring() on Base Sepolia -> Paid(...)
 *
 * Requires `cast` in PATH and a Foundry signer (ACCOUNT keystore name, or
 * SIGNER_FLAGS such as "--ledger"). No private keys are read from this repo.
 *
 * Env:
 *   HUB, TOKEN, RC, CALLBACK   addresses (default: deployments/addresses.json)
 *   MERCHANT                   required merchant address
 *   AMOUNT                     token amount per period, default "25"
 *   PERIOD                     plan period in seconds, default 60
 *   PERIODS                    number of periods to approve, default 12
 *   TRIGGER                    "payNow" (default) or "markDue" (wait for due)
 *   SENDER                     subscriber address (default: deployment owner)
 *   ACCOUNT | SIGNER_FLAGS     Foundry signer
 *   BASE_RPC, LASNA_RPC        RPC endpoints
 *   TIMEOUT_MS                 wait budget for each hop, default 300000
 */
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const BASE_RPC = process.env.BASE_RPC || "https://sepolia.base.org";
const LASNA_RPC = process.env.LASNA_RPC || "https://lasna-rpc.rnk.dev/";
const TIMEOUT_MS = Number(process.env.TIMEOUT_MS || 300_000);
const POLL_MS = 2_000;

// keccak256("ReactionRequested(uint256,uint256,bytes32,uint256,address,bytes32)")
const REACTION_TOPIC = "0xc8a1d8f55a1c8f8ed1aa65eab859691e4ed600b75f7d5e9cf4f6a24e60f87e0f";
// keccak256("Paid(uint256,address,address,uint256,address,uint256,uint64)")
const PAID_TOPIC = "0xd718a0882b3ac316b9ad9f703a2503438c5f62f07a2c29167c6af935a57d6dba";

const log = (...args) => console.error(...args);

let deployments = {};
try {
  deployments = JSON.parse(readFileSync(path.join(ROOT, "deployments/addresses.json"), "utf8"));
} catch {
  // Environment variables are enough when the file is absent.
}

function required(name, fallback) {
  const value = process.env[name] || fallback;
  if (!value) throw new Error(`missing ${name} (env or deployments/addresses.json)`);
  return value;
}

function loadConfig() {
  const sender = process.env.SENDER || deployments.deployer;
  if (!sender) throw new Error("missing SENDER (env or deployments.deployer)");
  return {
    HUB: required("HUB", deployments.hub),
    TOKEN: required("TOKEN", deployments.mockUsd),
    RC: required("RC", deployments.reactive),
    CALLBACK: required("CALLBACK", deployments.callback),
    CALLBACK_PROXY: process.env.CALLBACK_PROXY || deployments.callbackProxy,
    MERCHANT: required("MERCHANT"),
    SENDER: sender,
    SIGNER: process.env.SIGNER_FLAGS
      ? process.env.SIGNER_FLAGS.split(/\s+/).filter(Boolean)
      : ["--account", required("ACCOUNT")],
  };
}

let CONFIG;
try {
  CONFIG = loadConfig();
} catch (error) {
  console.log(JSON.stringify({ success: false, error: String(error?.message || error) }, null, 2));
  process.exit(1);
}
const { HUB, TOKEN, RC, CALLBACK, CALLBACK_PROXY, MERCHANT, SENDER, SIGNER } = CONFIG;

const now = () => new Date().toISOString();
const topic32 = (value) => "0x" + BigInt(value).toString(16).padStart(64, "0");
const toHex = (value) => "0x" + BigInt(value).toString(16);

function cast(args, { allowFailure = false } = {}) {
  try {
    return execFileSync("cast", args, {
      encoding: "utf8",
      stdio: ["inherit", "pipe", "inherit"],
      maxBuffer: 32 * 1024 * 1024,
    }).trim();
  } catch (error) {
    if (allowFailure) return null;
    throw error;
  }
}

function send(to, signature, args, { value } = {}) {
  const cli = ["send", "--rpc-url", BASE_RPC, "--json", ...SIGNER, to, signature, ...args.map(String)];
  if (value) cli.push("--value", value);
  const receipt = JSON.parse(cast(cli));
  if (receipt.status !== "0x1" && receipt.status !== 1) {
    throw new Error(`transaction reverted: ${JSON.stringify(receipt)}`);
  }
  return receipt;
}

function call(address, signature, args = [], rpc = BASE_RPC) {
  const out = cast(["call", address, signature, ...args.map(String), "--rpc-url", rpc, "--json"]);
  return JSON.parse(out);
}

async function rpc(url, method, params) {
  for (let attempt = 0; attempt < 6; attempt++) {
    try {
      const response = await fetch(url, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
      });
      const body = await response.json();
      if (body.error) throw new Error(`${method}: ${body.error.message}`);
      return body.result;
    } catch (error) {
      if (attempt === 5) throw error;
      await sleep(1_000 * (attempt + 1));
    }
  }
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function blockNumber(url) {
  return Number(await rpc(url, "eth_blockNumber", []));
}

async function getLogs(url, filter) {
  return rpc(url, "eth_getLogs", [filter]);
}

async function waitForLog(url, filter, predicate, label) {
  const deadline = Date.now() + TIMEOUT_MS;
  let lastNotice = 0;
  while (Date.now() < deadline) {
    const logs = await getLogs(url, filter);
    const match = logs.find(predicate);
    if (match) return match;
    if (Date.now() - lastNotice > 15_000) {
      log(`[${now()}] waiting for ${label}...`);
      lastNotice = Date.now();
    }
    await sleep(POLL_MS);
  }
  throw new Error(`timeout waiting for ${label} after ${TIMEOUT_MS} ms`);
}

function word(data, index) {
  const body = data.startsWith("0x") ? data.slice(2) : data;
  return BigInt("0x" + body.slice(index * 64, (index + 1) * 64));
}

function parseUnits(value, decimals) {
  const [whole, fraction = ""] = String(value).split(".");
  const padded = (fraction + "0".repeat(decimals)).slice(0, decimals);
  return BigInt(whole || "0") * 10n ** BigInt(decimals) + BigInt(padded || "0");
}

function formatUnits(value, decimals) {
  const base = 10n ** BigInt(decimals);
  const whole = value / base;
  const fraction = (value % base).toString().padStart(decimals, "0").replace(/0+$/, "");
  return fraction ? `${whole}.${fraction}` : `${whole}`;
}

const explorer = {
  origin: (hash) => `https://sepolia.basescan.org/tx/${hash}`,
  reactive: (hash) => `https://lasna.reactscan.net/tx/${hash}`,
  callback: (hash) => `https://sepolia.basescan.org/tx/${hash}`,
};

async function main() {
  log(`[${now()}] subscriber ${SENDER}`);
  log(`[${now()}] merchant   ${MERCHANT}`);
  log(`[${now()}] hub ${HUB} | token ${TOKEN} | rc ${RC} | callback ${CALLBACK}`);
  if (CALLBACK_PROXY) log(`[${now()}] callback proxy ${CALLBACK_PROXY}`);

  const decimals = Number(call(TOKEN, "decimals()(uint8)")[0]);
  const amount = parseUnits(process.env.AMOUNT || "25", decimals);
  const period = BigInt(process.env.PERIOD || "60");

  let balance = BigInt(call(TOKEN, "balanceOf(address)(uint256)", [SENDER])[0]);
  if (balance < amount) {
    log(`[${now()}] minting MockUSD from the faucet`);
    send(TOKEN, "faucet()", []);
    balance = BigInt(call(TOKEN, "balanceOf(address)(uint256)", [SENDER])[0]);
  }
  log(`[${now()}] subscriber balance ${formatUnits(balance, decimals)} mUSD`);

  const approval = amount * BigInt(process.env.PERIODS || "12");
  log(
    `[${now()}] approving ${formatUnits(approval, decimals)} mUSD to the hub ` +
      `(${process.env.PERIODS || "12"} periods)`,
  );
  send(TOKEN, "approve(address,uint256)", [HUB, approval]);

  log(`[${now()}] creating plan (${formatUnits(amount, decimals)} mUSD every ${period}s)`);
  const createReceipt = send(HUB, "createPlan(address,address,uint256,uint64)", [
    TOKEN,
    MERCHANT,
    amount,
    period,
  ]);
  const planId = BigInt(call(HUB, "planCount()(uint256)")[0]);
  const dueNonce = BigInt(call(HUB, "dueNonce(uint256)(uint256)", [planId])[0]) + 1n;
  const planBefore = call(
    HUB,
    "plans(uint256)(address,address,address,uint96,uint64,uint64,uint64,uint256,uint256,bool)",
    [planId],
  );
  log(`[${now()}] plan #${planId} created in ${createReceipt.transactionHash}`);

  const merchantBefore = BigInt(call(TOKEN, "balanceOf(address)(uint256)", [MERCHANT])[0]);

  const trigger = process.env.TRIGGER || "payNow";
  if (trigger !== "payNow" && trigger !== "markDue") {
    throw new Error(`unknown TRIGGER: ${trigger}`);
  }

  if (trigger === "markDue") {
    const dueAt = Number(planBefore[5]) * 1000;
    const waitMs = Math.max(0, dueAt - Date.now() + 2_000);
    log(`[${now()}] waiting ${Math.ceil(waitMs / 1000)}s for nextDue, then markDue(${planId})`);
    await sleep(waitMs);
  }

  // Read the start blocks immediately before the origin transaction so the
  // log ranges stay small even when TRIGGER=markDue waits for the period.
  const baseStart = await blockNumber(BASE_RPC);
  const lasnaStart = await blockNumber(LASNA_RPC);

  let originReceipt;
  if (trigger === "markDue") {
    const deadline = Date.now() + TIMEOUT_MS;
    for (;;) {
      try {
        log(`[${now()}] origin: markDue(${planId}) -> Due(...)`);
        originReceipt = send(HUB, "markDue(uint256)", [planId]);
        break;
      } catch (error) {
        if (Date.now() > deadline) throw error;
        log(`[${now()}] markDue not accepted yet (${error.message}); retrying`);
        await sleep(3_000);
      }
    }
  } else {
    log(`[${now()}] origin: payNow(${planId}) -> Due(...)`);
    originReceipt = send(HUB, "payNow(uint256)", [planId]);
  }
  const originBlock = Number(BigInt(originReceipt.blockNumber));
  if (!originReceipt.transactionHash) throw new Error("origin receipt has no transactionHash");

  log(`[${now()}] origin tx ${originReceipt.transactionHash}`);

  const reactiveLog = await waitForLog(
    LASNA_RPC,
    {
      address: RC,
      topics: [REACTION_TOPIC, topic32(planId), topic32(dueNonce)],
      fromBlock: toHex(lasnaStart),
      toBlock: "latest",
    },
    () => true,
    `Reactive tx for plan #${planId} nonce ${dueNonce}`,
  );

  const callbackLog = await waitForLog(
    BASE_RPC,
    {
      address: HUB,
      topics: [PAID_TOPIC, topic32(planId)],
      fromBlock: toHex(Math.max(0, baseStart - 5)),
      toBlock: "latest",
    },
    (entry) => word(entry.data, 2) === dueNonce,
    `Paid event for plan #${planId} nonce ${dueNonce}`,
  );

  // Re-read the callback receipt so the JSON includes status and gas.
  const callbackReceipt = JSON.parse(
    cast(["receipt", callbackLog.transactionHash, "--rpc-url", BASE_RPC, "--json"]),
  );
  const merchantAfter = BigInt(call(TOKEN, "balanceOf(address)(uint256)", [MERCHANT])[0]);
  const subscriberAfter = BigInt(call(TOKEN, "balanceOf(address)(uint256)", [SENDER])[0]);

  const plan = call(HUB, "plans(uint256)(address,address,address,uint96,uint64,uint64,uint64,uint256,uint256,bool)", [
    planId,
  ]);

  const output = {
    success: true,
    generatedAt: now(),
    plan: {
      planId: planId.toString(),
      subscriber: plan[0],
      merchant: plan[1],
      token: plan[2],
      amount: String(plan[3]),
      amountFormatted: formatUnits(BigInt(plan[3]), decimals),
      periodSeconds: String(plan[4]),
      nextDue: String(plan[5]),
      nonce: dueNonce.toString(),
    },
    origin: {
      chainId: deployments.network?.originChainId || 84532,
      txHash: originReceipt.transactionHash,
      blockNumber: originBlock,
      explorer: explorer.origin(originReceipt.transactionHash),
    },
    reactive: {
      chainId: 5318007,
      txHash: reactiveLog.transactionHash,
      blockNumber: Number(BigInt(reactiveLog.blockNumber)),
      logIndex: Number(reactiveLog.logIndex),
      explorer: explorer.reactive(reactiveLog.transactionHash),
    },
    callback: {
      chainId: deployments.network?.destinationChainId || 84532,
      txHash: callbackLog.transactionHash,
      blockNumber: Number(BigInt(callbackLog.blockNumber)),
      gasUsed: callbackReceipt.gasUsed,
      explorer: explorer.callback(callbackLog.transactionHash),
    },
    balances: {
      subscriberBefore: formatUnits(balance, decimals),
      subscriberAfter: formatUnits(subscriberAfter, decimals),
      merchantBefore: formatUnits(merchantBefore, decimals),
      merchantAfter: formatUnits(merchantAfter, decimals),
      delta: formatUnits(merchantAfter - merchantBefore, decimals),
    },
    receipts: {
      createPlan: createReceipt.transactionHash,
      payNow: originReceipt.transactionHash,
      reactive: reactiveLog.transactionHash,
      callback: callbackLog.transactionHash,
    },
  };

  log("");
  log("Origin  (Base Sepolia): " + output.origin.explorer);
  log("Reactive (Lasna)      : " + output.reactive.explorer);
  log("Callback (Base Sepolia): " + output.callback.explorer);
  log("");
  console.log(JSON.stringify(output, null, 2));
}

main().catch((error) => {
  console.log(JSON.stringify({ success: false, error: String(error?.message || error) }, null, 2));
  process.exitCode = 1;
});
