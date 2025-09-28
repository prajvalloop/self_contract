#!/usr/bin/env bash
# Deploy Proof of Human Contract (Celo / Celo Sepolia)
# - jq-free (uses Node to parse JSON)
# - Works well in Git Bash on Windows
# - Verifies via Sourcify; falls back to Blockscout

set -e

# -----------------------------
# Colors & Helpers
# -----------------------------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
print_info()    { echo -e "${BLUE}ℹ️  $1${NC}"; }
print_success() { echo -e "${GREEN}✅ $1${NC}"; }
print_warning() { echo -e "${YELLOW}⚠️  $1${NC}"; }
print_error()   { echo -e "${RED}❌ $1${NC}"; }

# -----------------------------
# Pre-flight
# -----------------------------
if [ ! -f ".env" ]; then
  print_error ".env file not found. Copy .env.example to .env and configure it."
  exit 1
fi
source .env

# Required env
REQUIRED_VARS=("PRIVATE_KEY")
print_info "Checking required environment variables..."
for var in "${REQUIRED_VARS[@]}"; do
  if [ -z "${!var:-}" ]; then
    print_error "Required environment variable $var is not set"
    exit 1
  fi
done

# Optional env + defaults
PLACEHOLDER_SCOPE=${PLACEHOLDER_SCOPE:-1}
NETWORK=${NETWORK:-"celo-sepolia"}
DEPLOY_SCRIPT=${DEPLOY_SCRIPT:-"script/DeployProofOfHuman.s.sol:DeployProofOfHuman"}
CONTRACT_FQN=${CONTRACT_FQN:-"src/ProofOfHuman.sol:ProofOfHuman"}
OFAC_ENABLED=${OFAC_ENABLED:-false}
FORBIDDEN_COUNTRIES_JSON=${FORBIDDEN_COUNTRIES_JSON:-'["USA"]'}  # JSON array string

# -----------------------------
# Network config
# -----------------------------
case "$NETWORK" in
  "celo-mainnet")
    IDENTITY_VERIFICATION_HUB_ADDRESS=${IDENTITY_VERIFICATION_HUB_ADDRESS:-"0xe57F4773bd9c9d8b6Cd70431117d353298B9f5BF"}
    RPC_URL=${RPC_URL:-"https://forno.celo.org"}
    NETWORK_NAME="celo-mainnet"
    CHAIN_ID="42220"
    EXPLORER_URL="https://celoscan.io"
    BLOCKSCOUT_API="https://celoscan.io/api?"            # Celoscan is Etherscan-like; Sourcify still recommended
    ;;
  "celo-sepolia")
    IDENTITY_VERIFICATION_HUB_ADDRESS=${IDENTITY_VERIFICATION_HUB_ADDRESS:-"0x16ECBA51e18a4a7e61fdC417f0d47AFEeDfbed74"}
    # IDENTITY_VERIFICATION_HUB_ADDRESS=${IDENTITY_VERIFICATION_HUB_ADDRESS:-"0x68c931C9a534D37aa78094877F46fE46a49F1A51"}
    RPC_URL=${RPC_URL:-"https://forno.celo-sepolia.celo-testnet.org"}
    # RPC_URL=${RPC_URL:-"https://celo-alfajores.g.alchemy.com/v2/oIYpahzrgNt5HRj3VtqwTwdYsJyc9ymZ"}
    NETWORK_NAME="celo-sepolia"
    CHAIN_ID="11142220"
    # CHAIN_ID="44787"
    EXPLORER_URL="https://celo-sepolia.blockscout.com"
    BLOCKSCOUT_API="https://celo-sepolia.blockscout.com/api?"
    ;;
  *)
    print_error "Unsupported network: $NETWORK. Use 'celo-mainnet' or 'celo-sepolia'."
    exit 1
    ;;
esac

print_success "Network configured: $NETWORK_NAME"
print_info "Hub Address: $IDENTITY_VERIFICATION_HUB_ADDRESS"
print_info "RPC URL: $RPC_URL"

# -----------------------------
# Validation
# -----------------------------
validate_address() {
  [[ $1 =~ ^0x[a-fA-F0-9]{40}$ ]]
}
if ! validate_address "$IDENTITY_VERIFICATION_HUB_ADDRESS"; then
  print_error "Invalid hub address: $IDENTITY_VERIFICATION_HUB_ADDRESS"
  exit 1
fi

print_info "Building Solidity contracts..."
forge build
print_success "Contract compilation successful!"

export IDENTITY_VERIFICATION_HUB_ADDRESS

# -----------------------------
# Deploy
# -----------------------------
print_info "Deploying ProofOfHuman contract with placeholder scope..."
DEPLOY_CMD="forge script \"$DEPLOY_SCRIPT\" --rpc-url \"$RPC_URL\" --private-key \"$PRIVATE_KEY\" --broadcast"
echo "🚀 Step 1: Executing deployment..."
# Use `eval` for Windows paths with spaces safety
set +e
DEPLOY_OUTPUT=$(
  eval "$DEPLOY_CMD" 2>&1
)
DEPLOY_EXIT=$?
set -e
echo "$DEPLOY_OUTPUT"

# If forge non-zero but artifacts present, continue
BROADCAST_DIR="broadcast/$(basename "${DEPLOY_SCRIPT%%:*}").s.sol/$CHAIN_ID"
RUN_FILE="$BROADCAST_DIR/run-latest.json"
if [ $DEPLOY_EXIT -ne 0 ] && [ ! -f "$RUN_FILE" ]; then
  print_error "Contract deployment failed"
  exit 1
fi

# -----------------------------
# Extract contract address (jq-free)
# -----------------------------
if [ -f "$RUN_FILE" ]; then
  CONTRACT_ADDRESS=$(node -e "
    const fs = require('fs');
    try {
      const p = '$RUN_FILE'.replace(/\\\\/g,'/');
      const j = JSON.parse(fs.readFileSync(p,'utf8'));
      const tx = (j.transactions||[]).find(t => t.contractName === 'ProofOfHuman' && t.contractAddress);
      if (!tx) process.exit(1);
      console.log(tx.contractAddress);
    } catch { process.exit(2); }
  " || true)
fi

# Fallback: try to grep from stdout (Foundry prints a 'deployed to:' line)
if [ -z "$CONTRACT_ADDRESS" ]; then
  CONTRACT_ADDRESS=$(echo "$DEPLOY_OUTPUT" | sed -n 's/.*deployed to: \([0-9a-fA-Fx]\{42\}\).*/\1/p' | tail -n1)
fi

if [ -z "$CONTRACT_ADDRESS" ]; then
  print_error "Could not extract contract address from deployment output/artifacts"
  exit 1
fi

print_success "Contract deployed at: $CONTRACT_ADDRESS"
print_info "View on explorer: $EXPLORER_URL/address/$CONTRACT_ADDRESS"

# -----------------------------
# Calculate & set scope (optional)
# -----------------------------
if [ -n "${SCOPE_SEED:-}" ]; then
  print_info "Calculating actual scope using deployed address..."
  # Check Node availability
  if ! command -v node >/dev/null 2>&1; then
    print_warning "Node.js not found; skipping scope calculation."
  else
    # Checksum normalize address (ethers v5 signature)
    CONTRACT_ADDRESS_CHECKSUM=$(node -e "
      try {
        const { utils } = require('ethers');
        console.log(utils.getAddress('$CONTRACT_ADDRESS'));
      } catch (e) {
        try {
          // ethers v6
          const { getAddress } = require('ethers');
          console.log(getAddress('$CONTRACT_ADDRESS'));
        } catch {
          process.exit(1);
        }
      }
    " || true)

    if [ -z "$CONTRACT_ADDRESS_CHECKSUM" ]; then
      print_warning "Could not checksum address; using raw address."
      CONTRACT_ADDRESS_CHECKSUM="$CONTRACT_ADDRESS"
    fi

    # Compute scope using @selfxyz/core
    SCOPE_VALUE=$(node -e "
      try {
        const { hashEndpointWithScope } = require('@selfxyz/core');
        const hash = hashEndpointWithScope('$CONTRACT_ADDRESS_CHECKSUM', '$SCOPE_SEED');
        console.log(hash.toString()); // already uint256 string
      } catch (e) {
        console.error('Error calculating scope:', e.message);
        process.exit(1);
      }
    " || true)

    if [ -n "$SCOPE_VALUE" ]; then
      print_success "Calculated scope value: $SCOPE_VALUE"
      print_info "Setting scope value on deployed contract..."
      cast send "$CONTRACT_ADDRESS" "setScope(uint256)" "$SCOPE_VALUE" --rpc-url "$RPC_URL" --private-key "$PRIVATE_KEY"
      print_success "Scope value set successfully!"
    else
      print_warning "Failed to calculate scope; skipping setScope() call."
    fi
  fi
else
  print_warning "SCOPE_SEED not provided; skipping scope calculation and setScope()."
fi

# -----------------------------
# Prepare constructor args (for verification fallback)
# Constructor signature:
#   constructor(address _identityVerificationHubV2Address, uint256 _scope, (uint256,string[],bool) verificationConfig)
#   default verificationConfig: olderThan=18, forbiddenCountries=FORBIDDEN_COUNTRIES_JSON, ofacEnabled=OFAC_ENABLED
# -----------------------------
print_info "Encoding constructor args for Blockscout fallback..."
CONSTRUCTOR_ARGS=$(cast abi-encode \
  "constructor(address,uint256,(uint256,string[],bool))" \
  "$IDENTITY_VERIFICATION_HUB_ADDRESS" \
  "$PLACEHOLDER_SCOPE" \
  "(18,$FORBIDDEN_COUNTRIES_JSON,$OFAC_ENABLED)")

# -----------------------------
# Verify (Sourcify, then Blockscout)
# -----------------------------
print_info "Verifying contract (Sourcify)..."
set +e
forge verify-contract \
  --verifier sourcify \
  --chain-id "$CHAIN_ID" \
  "$CONTRACT_ADDRESS" "$CONTRACT_FQN"
SOURCIFY_EXIT=$?
set -e

if [ $SOURCIFY_EXIT -eq 0 ]; then
  print_success "Verified on Sourcify ✅"
else
  print_warning "Sourcify verification failed; trying Blockscout..."
  forge verify-contract \
    --verifier blockscout \
    --verifier-url "$BLOCKSCOUT_API" \
    --chain-id "$CHAIN_ID" \
    "$CONTRACT_ADDRESS" "$CONTRACT_FQN" \
    --constructor-args "$CONSTRUCTOR_ARGS" || {
      print_warning "Blockscout verification failed. You can verify manually:"
      print_info "$EXPLORER_URL/verifyContract"
    }
fi

# -----------------------------
# Summary
# -----------------------------
echo
print_success "🎉 Deployment Successful!"
echo
echo "Quick Links:"
echo "- Contract Address: $CONTRACT_ADDRESS"
echo "- View on Explorer: $EXPLORER_URL/address/$CONTRACT_ADDRESS"
echo
echo "Deployment Details:"
echo "| Parameter           | Value                                        |"
echo "|---------------------|----------------------------------------------|"
echo "| Network             | $NETWORK_NAME                                 |"
echo "| Chain ID            | $CHAIN_ID                                     |"
echo "| Contract Address    | $CONTRACT_ADDRESS                             |"
echo "| Hub Address         | $IDENTITY_VERIFICATION_HUB_ADDRESS            |"
echo "| RPC URL             | $RPC_URL                                      |"
echo "| Placeholder Scope   | $PLACEHOLDER_SCOPE                            |"
echo "| Forbidden Countries | $FORBIDDEN_COUNTRIES_JSON                     |"
echo "| OFAC Enabled        | $OFAC_ENABLED                                 |"
if [ -n "${SCOPE_SEED:-}" ] && [ -n "${SCOPE_VALUE:-}" ]; then
  echo "| Scope Value         | $SCOPE_VALUE                                  |"
fi
echo
print_success "✅ Deployment Complete"
