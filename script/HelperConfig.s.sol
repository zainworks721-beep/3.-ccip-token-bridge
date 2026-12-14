// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";

/// @title HelperConfig
/// @notice Network configuration for CCIP Token Bridge deployments on Ethereum Sepolia and Arbitrum Sepolia.
/// @dev Addresses are taken directly from the official Chainlink CCIP Directory / chainlink-local RegisterData.
contract HelperConfig is Script {
    struct NetworkConfig {
        uint64 chainSelector;
        address router;
        address linkToken;
        address ccipBnM;
        address rmnProxy;
        address registryModuleOwnerCustom;
        address tokenAdminRegistry;
        uint256 deployerKey;
    }

    // Default Anvil account #0 key for local simulation only (never use with real funds).
    uint256 public constant DEFAULT_ANVIL_PRIVATE_KEY =
        0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    // Official Chainlink CCIP Ethereum Sepolia (chainId 11155111)
    uint64 public constant SEPOLIA_CHAIN_SELECTOR = 16015286601757825753;
    address public constant SEPOLIA_ROUTER = 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59;
    address public constant SEPOLIA_LINK = 0x779877A7B0D9E8603169DdbD7836e478b4624789;
    address public constant SEPOLIA_CCIP_BNM = 0xFd57b4ddBf88a4e07fF4e34C487b99af2Fe82a05;
    address public constant SEPOLIA_RMN_PROXY = 0xba3f6251de62dED61Ff98590cB2fDf6871FbB991;
    address public constant SEPOLIA_REGISTRY_MODULE_OWNER_CUSTOM = 0xa3c796d480638d7476792230da1E2ADa86e031b0;
    address public constant SEPOLIA_TOKEN_ADMIN_REGISTRY = 0x95F29FEE11c5C55d26cCcf1DB6772DE953B37B82;

    // Official Chainlink CCIP Arbitrum Sepolia (chainId 421614)
    uint64 public constant ARBITRUM_SEPOLIA_CHAIN_SELECTOR = 3478487238524512106;
    address public constant ARBITRUM_SEPOLIA_ROUTER = 0x2a9C5afB0d0e4BAb2BCdaE109EC4b0c4Be15a165;
    address public constant ARBITRUM_SEPOLIA_LINK = 0xb1D4538B4571d411F07960EF2838Ce337FE1E80E;
    address public constant ARBITRUM_SEPOLIA_CCIP_BNM = 0xA8C0c11bf64AF62CDCA6f93D3769B88BdD7cb93D;
    address public constant ARBITRUM_SEPOLIA_RMN_PROXY = 0x9527E2d01A3064ef6b50c1Da1C0cC523803BCFF2;
    address public constant ARBITRUM_SEPOLIA_REGISTRY_MODULE_OWNER_CUSTOM = 0xaD417c0611dBD225471D31F056b8B6beC1CBC153;
    address public constant ARBITRUM_SEPOLIA_TOKEN_ADMIN_REGISTRY = 0x8126bE56454B628a88C17849B9ED99dd5a11Bd2f;

    error HelperConfig__UnsupportedChain(uint256 chainId);

    function getActiveNetworkConfig() public view returns (NetworkConfig memory) {
        if (block.chainid == 11155111) {
            return getSepoliaConfig();
        }
        if (block.chainid == 421614) {
            return getArbitrumSepoliaConfig();
        }
        if (block.chainid == 31337) {
            return NetworkConfig({
                chainSelector: SEPOLIA_CHAIN_SELECTOR,
                router: vm.envOr("SOURCE_CCIP_ROUTER", SEPOLIA_ROUTER),
                linkToken: vm.envOr("SOURCE_LINK_TOKEN", SEPOLIA_LINK),
                ccipBnM: vm.envOr("SOURCE_TOKEN_ADDRESS", SEPOLIA_CCIP_BNM),
                rmnProxy: SEPOLIA_RMN_PROXY,
                registryModuleOwnerCustom: SEPOLIA_REGISTRY_MODULE_OWNER_CUSTOM,
                tokenAdminRegistry: SEPOLIA_TOKEN_ADMIN_REGISTRY,
                deployerKey: vm.envOr("PRIVATE_KEY", DEFAULT_ANVIL_PRIVATE_KEY)
            });
        }
        revert HelperConfig__UnsupportedChain(block.chainid);
    }

    function getSepoliaConfig() public view returns (NetworkConfig memory) {
        return NetworkConfig({
            chainSelector: SEPOLIA_CHAIN_SELECTOR,
            router: SEPOLIA_ROUTER,
            linkToken: SEPOLIA_LINK,
            ccipBnM: SEPOLIA_CCIP_BNM,
            rmnProxy: SEPOLIA_RMN_PROXY,
            registryModuleOwnerCustom: SEPOLIA_REGISTRY_MODULE_OWNER_CUSTOM,
            tokenAdminRegistry: SEPOLIA_TOKEN_ADMIN_REGISTRY,
            deployerKey: vm.envOr("PRIVATE_KEY", uint256(0))
        });
    }

    function getArbitrumSepoliaConfig() public view returns (NetworkConfig memory) {
        return NetworkConfig({
            chainSelector: ARBITRUM_SEPOLIA_CHAIN_SELECTOR,
            router: ARBITRUM_SEPOLIA_ROUTER,
            linkToken: ARBITRUM_SEPOLIA_LINK,
            ccipBnM: ARBITRUM_SEPOLIA_CCIP_BNM,
            rmnProxy: ARBITRUM_SEPOLIA_RMN_PROXY,
            registryModuleOwnerCustom: ARBITRUM_SEPOLIA_REGISTRY_MODULE_OWNER_CUSTOM,
            tokenAdminRegistry: ARBITRUM_SEPOLIA_TOKEN_ADMIN_REGISTRY,
            deployerKey: vm.envOr("PRIVATE_KEY", uint256(0))
        });
    }
}
