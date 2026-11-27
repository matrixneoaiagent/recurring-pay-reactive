# Deployments

`script/deploy.sh` writes `deployments/addresses.json` here after a successful
deployment. The file is gitignored because every run produces fresh addresses.

Expected shape:

```json
{
  "network": {
    "origin": "base-sepolia",
    "originChainId": 84532,
    "reactive": "lasna",
    "reactiveChainId": 5318007,
    "destination": "base-sepolia",
    "destinationChainId": 84532
  },
  "deployer": "0x...",
  "mockUsd": "0x...",
  "hub": "0x...",
  "reactive": "0x...",
  "callback": "0x...",
  "callbackProxy": "0x476F44b11F5C942c58f4c8E3d0300E5710743585",
  "topic0": "0xfaf6db12f22d80fc8f2a70661b768f83d279bd1df0a6250b67ae75341b0d9d55",
  "callbackGasLimit": 500000
}
```

After deployment, copy the core three addresses into `README.md` and
`SUBMISSION.md` (they contain explicit placeholders).
