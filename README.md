# Chainlink CCIP Token Bridge (`ccip-token-bridge`)

A cross-chain token bridge built with Solidity, Foundry, and Chainlink CCIP (`chainlink-brownie-contracts` + `chainlink-local` v0.3.1), supporting both local simulation (`CCIPLocalSimulator`) and live testnet deployments between **Ethereum Sepolia** and **Arbitrum Sepolia**.

## Architecture

- **`src/CCIPTokenSender.sol`**: Source-chain bridge contract integrated with `IRouterClient`. Collects tokens from the user, builds `Client.EVM2AnyMessage` (encoding the destination `CCIPTokenReceiver` as `receiver` and the final end-user `recipient` in `data`), pays the router fee in **LINK** (`sendTokensPayLINK`) or **native ETH** (`sendTokensPayNative`), calls `ccipSend()`, and emits `TokensSent` with the `messageId`.
- **`src/CCIPTokenReceiver.sol`**: Destination-chain contract inheriting Chainlink `CCIPReceiver`. Authenticates the CCIP router (`onlyRouter`), verifies allowlisted `sourceChainSelector` and `sourceSender`, forwards delivered tokens to the decoded `recipient`, marks `processedMessages[messageId]` before transferring, and emits `TokensDelivered`.
- **`src/CCIPBridgeToken.sol` & `BurnMintTokenPool`**: Custom CCIP-compatible `BurnMintERC677` token paired with Chainlink's `BurnMintTokenPool` (`script/DeployTokenAndPool.s.sol`).

> **Important Note on ERC-20 CCIP Compatibility**  
> A standard ERC-20 token does **not** automatically work with CCIP. Cross-chain token transfers require either:
> 1. Using an already-registered CCIP test token such as **CCIP-BnM**, which already has official Burn/Mint TokenPools configured on Ethereum Sepolia (`0xFd57b4ddBf88a4e07fF4e34C487b99af2Fe82a05`) and Arbitrum Sepolia (`0xA8C0c11bf64AF62CDCA6f93D3769B88BdD7cb93D`), **or**
> 2. Deploying a `BurnMintERC677` (`IBurnMintERC20`) token + `BurnMintTokenPool` on both chains, granting `grantMintAndBurnRoles(pool)` on the token, registering the admin/pool via `RegistryModuleOwnerCustom` and `TokenAdminRegistry`, and calling `BurnMintTokenPool.applyChainUpdates(...)` to link remote pools.

## Official Supported Testnet Pair (Ethereum Sepolia ↔ Arbitrum Sepolia)

| Network | Chain ID | CCIP Chain Selector | CCIP Router | LINK Token | CCIP-BnM |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Ethereum Sepolia | `11155111` | `16015286601757825753` | `0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59` | `0x779877A7B0D9E8603169DdbD7836e478b4624789` | `0xFd57b4ddBf88a4e07fF4e34C487b99af2Fe82a05` |
| Arbitrum Sepolia | `421614` | `3478487238524512106` | `0x2a9C5afB0d0e4BAb2BCdaE109EC4b0c4Be15a165` | `0xb1D4538B4571d411F07960EF2838Ce337FE1E80E` | `0xA8C0c11bf64AF62CDCA6f93D3769B88BdD7cb93D` |

## Local Verification

```bash
forge fmt --check
forge build
forge test -vv
```

## Real Testnet Deployment & Transfer Verification

1. **Configure `.env`** (copy from `.env.example`, use testnet-only wallets, never commit `.env`):
   - Fill `SOURCE_RPC_URL` (Ethereum Sepolia), `DESTINATION_RPC_URL` (Arbitrum Sepolia), and `PRIVATE_KEY`.
2. **Deploy Receiver on Arbitrum Sepolia**:
   ```bash
   forge script script/DeployReceiver.s.sol:DeployReceiver --rpc-url $DESTINATION_RPC_URL --broadcast
   ```
   Record `RECEIVER_CONTRACT_ADDRESS` in `.env`.
3. **Deploy Sender on Ethereum Sepolia**:
   ```bash
   forge script script/DeploySender.s.sol:DeploySender --rpc-url $SOURCE_RPC_URL --broadcast
   ```
   Record `SENDER_CONTRACT_ADDRESS` in `.env`, then allowlist `SENDER_CONTRACT_ADDRESS` on the Arbitrum Sepolia receiver:
   ```bash
   cast send $RECEIVER_CONTRACT_ADDRESS "allowlistSender(uint64,address,bool)" $SOURCE_CHAIN_SELECTOR $SENDER_CONTRACT_ADDRESS true --rpc-url $DESTINATION_RPC_URL --private-key $PRIVATE_KEY
   ```
4. **Record Destination Balance Before Transfer**:
   ```bash
   cast call $DESTINATION_TOKEN_ADDRESS "balanceOf(address)(uint256)" <RECIPIENT_ADDRESS> --rpc-url $DESTINATION_RPC_URL
   ```
5. **Approve & Send CCIP-BnM on Ethereum Sepolia**:
   ```bash
   cast send $SOURCE_TOKEN_ADDRESS "approve(address,uint256)" $SENDER_CONTRACT_ADDRESS 100000000000000000 --rpc-url $SOURCE_RPC_URL --private-key $PRIVATE_KEY
   cast send $SENDER_CONTRACT_ADDRESS "sendTokensPayNative(uint64,address,address,uint256)" $DESTINATION_CHAIN_SELECTOR <RECIPIENT_ADDRESS> $SOURCE_TOKEN_ADDRESS 100000000000000000 --value 0.01ether --rpc-url $SOURCE_RPC_URL --private-key $PRIVATE_KEY
   ```
6. **Trace One Complete Transfer**:
   - **Source Transaction Hash**: Copy from `cast send` output and inspect on Sepolia Etherscan.
   - **CCIP Message ID**: Read the `TokensSent(bytes32 indexed messageId, ...)` log from the source receipt (`cast receipt <SOURCE_TX_HASH> --rpc-url $SOURCE_RPC_URL`).
   - **CCIP Lifecycle**: Paste the `messageId` or `SOURCE_TX_HASH` into **CCIP Explorer** (`https://ccip.chain.link`) and wait for status to move from *Wait for finality* → *Committed* → *Blessed* → *Success*.
   - **Destination Transaction Hash**: Copy the execution tx hash shown on CCIP Explorer (Arbitrum Sepolia) and verify the `TokensDelivered` event.
   - **Destination Balance After Transfer**:
     ```bash
     cast call $DESTINATION_TOKEN_ADDRESS "balanceOf(address)(uint256)" <RECIPIENT_ADDRESS> --rpc-url $DESTINATION_RPC_URL
     ```
