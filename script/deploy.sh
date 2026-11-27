#!/usr/bin/env bash
# Deploys the full Recurring Pay loop and wires the contracts together.
#
# Signing is delegated to Foundry: set ACCOUNT to a keystore name, or pass
# SIGNER_FLAGS (for example "--ledger" or "--private-key 0x...") in the
# environment. No key material is stored in this repository.
#
# Usage:
#   cp script/config.example.env .env.deploy   # edit it, do not commit
#   set -a; source .env.deploy; set +a
#   ./script/deploy.sh
#
# Outputs deployments/addresses.json and prints the same JSON on stdout.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BASE_RPC="${BASE_RPC:-https://sepolia.base.org}"
LASNA_RPC="${LASNA_RPC:-https://lasna-rpc.rnk.dev/}"
ORIGIN_CHAIN_ID="${ORIGIN_CHAIN_ID:-84532}"
DEST_CHAIN_ID="${DEST_CHAIN_ID:-84532}"
CALLBACK_PROXY="${CALLBACK_PROXY:-0x476F44b11F5C942c58f4c8E3d0300E5710743585}"
# keccak256("Due(uint256,address,address,uint256,address,uint256)")
TOPIC0="${TOPIC0:-0xfaf6db12f22d80fc8f2a70661b768f83d279bd1df0a6250b67ae75341b0d9d55}"
RC_FUND="${RC_FUND:-0.5ether}"
CALLBACK_FUND="${CALLBACK_FUND:-0.002ether}"

command -v forge >/dev/null 2>&1 || { echo "forge not found in PATH" >&2; exit 1; }
command -v cast >/dev/null 2>&1 || { echo "cast not found in PATH" >&2; exit 1; }

if [[ -n "${SIGNER_FLAGS:-}" ]]; then
  # shellcheck disable=SC2206
  SIGNER=(${SIGNER_FLAGS})
elif [[ -n "${ACCOUNT:-}" ]]; then
  SIGNER=(--account "${ACCOUNT}")
else
  echo "Set ACCOUNT (Foundry keystore name) or SIGNER_FLAGS." >&2
  exit 1
fi

if [[ -z "${OWNER:-}" ]]; then
  if [[ -z "${ACCOUNT:-}" ]]; then
    echo "Set OWNER when using SIGNER_FLAGS instead of ACCOUNT." >&2
    exit 1
  fi
  OWNER="$(cast wallet address --account "${ACCOUNT}")"
fi

deploy() {
  local label="$1"
  shift
  local output address

  echo "==> deploying ${label}" >&2
  if ! output="$(forge create "$@" --broadcast "${SIGNER[@]}" 2>&1)"; then
    echo "${output}" >&2
    echo "deployment failed: ${label}" >&2
    exit 1
  fi
  echo "${output}" >&2

  address="$(printf '%s\n' "${output}" | sed -n 's/^Deployed to: \(0x[0-9a-fA-F]\{40\}\)$/\1/p' | tail -n 1)"
  if [[ -z "${address}" ]]; then
    echo "could not parse the deployed address for ${label}" >&2
    exit 1
  fi
  printf '%s' "${address}"
}

MOCK_USD="$(deploy "MockUSD (Base Sepolia)" \
  contracts/MockUSD.sol:MockUSD \
  --rpc-url "${BASE_RPC}" --chain "${ORIGIN_CHAIN_ID}")"

HUB="$(deploy "SubscriptionHub (Base Sepolia)" \
  contracts/SubscriptionHub.sol:SubscriptionHub \
  --rpc-url "${BASE_RPC}" --chain "${ORIGIN_CHAIN_ID}" \
  --constructor-args "${OWNER}")"

REACTIVE="$(deploy "RecurringReactive (Lasna)" \
  contracts/RecurringReactive.sol:RecurringReactive \
  --rpc-url "${LASNA_RPC}" --chain 5318007 \
  --value "${RC_FUND}" \
  --constructor-args "${ORIGIN_CHAIN_ID}" "${HUB}" "${TOPIC0}" "${DEST_CHAIN_ID}")"

CALLBACK="$(deploy "RecurringCallback (Base Sepolia)" \
  contracts/RecurringCallback.sol:RecurringCallback \
  --rpc-url "${BASE_RPC}" --chain "${ORIGIN_CHAIN_ID}" \
  --constructor-args "${CALLBACK_PROXY}" "${REACTIVE}" "${HUB}")"

echo "==> wiring callback into the hub (Base Sepolia)" >&2
cast send "${HUB}" "setCallback(address)" "${CALLBACK}" \
  --rpc-url "${BASE_RPC}" "${SIGNER[@]}" --json >/dev/null

echo "==> wiring callback into the reactive contract (Lasna)" >&2
cast send "${REACTIVE}" "setCallback(address)" "${CALLBACK}" \
  --rpc-url "${LASNA_RPC}" "${SIGNER[@]}" --json >/dev/null

echo "==> funding the callback at the Base Sepolia proxy" >&2
cast send "${CALLBACK_PROXY}" "depositTo(address)" "${CALLBACK}" \
  --value "${CALLBACK_FUND}" --rpc-url "${BASE_RPC}" "${SIGNER[@]}" --json >/dev/null

mkdir -p deployments
node - "${MOCK_USD}" "${HUB}" "${REACTIVE}" "${CALLBACK}" "${CALLBACK_PROXY}" "${TOPIC0}" "${OWNER}" \
  "${ORIGIN_CHAIN_ID}" "${DEST_CHAIN_ID}" <<'NODE' > deployments/addresses.json
const [mockUsd, hub, reactive, callback, callbackProxy, topic0, owner, originChainId, destChainId] =
  process.argv.slice(2);
const out = {
  network: {
    origin: "base-sepolia",
    originChainId: Number(originChainId),
    reactive: "lasna",
    reactiveChainId: 5318007,
    destination: "base-sepolia",
    destinationChainId: Number(destChainId),
  },
  deployer: owner,
  mockUsd,
  hub,
  reactive,
  callback,
  callbackProxy,
  topic0,
  callbackGasLimit: 500000,
};
process.stdout.write(JSON.stringify(out, null, 2) + "\n");
NODE

cat deployments/addresses.json
echo >&2
echo "Deployment complete. Next: MERCHANT=0x... node demo/run-loop.mjs" >&2
