// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {IBurnMintERC20} from "chainlink-brownie-contracts/contracts/src/v0.8/shared/token/ERC20/IBurnMintERC20.sol";
import {BurnMintTokenPool} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/pools/BurnMintTokenPool.sol";
import {
    RegistryModuleOwnerCustom
} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/tokenAdminRegistry/RegistryModuleOwnerCustom.sol";
import {
    TokenAdminRegistry
} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/tokenAdminRegistry/TokenAdminRegistry.sol";
import {CCIPBridgeToken} from "../src/CCIPBridgeToken.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

/// @notice Deploys a CCIP-compatible BurnMintERC677 token + BurnMintTokenPool, grants mint/burn
///         permissions to the pool, and registers the token/pool in CCIP's TokenAdminRegistry.
contract DeployTokenAndPool is Script {
    error DeployTokenAndPool__MissingPrivateKey();

    function deployAndRegister(
        address rmnProxy,
        address router,
        address registryModuleOwnerCustom,
        address tokenAdminRegistry,
        bool registerInAdminRegistry,
        uint256 deployerKey
    ) public returns (CCIPBridgeToken token, BurnMintTokenPool pool) {
        vm.startBroadcast(deployerKey);

        token = new CCIPBridgeToken("CCIP Bridge Token", "CBRID", 18, 0);

        // Permissionless pool (empty allowlist) so CCIP router ramps can call lockOrBurn / releaseOrMint.
        address[] memory allowlist = new address[](0);
        pool = new BurnMintTokenPool(IBurnMintERC20(address(token)), allowlist, rmnProxy, router);

        // Critical CCT step: grant the BurnMintTokenPool both mint and burn roles on the token.
        token.grantMintAndBurnRoles(address(pool));

        // On live CCIP testnets/mainnets, register token admin and link the pool in TokenAdminRegistry.
        if (registerInAdminRegistry) {
            RegistryModuleOwnerCustom(registryModuleOwnerCustom).registerAdminViaOwner(address(token));
            TokenAdminRegistry(tokenAdminRegistry).acceptAdminRole(address(token));
            TokenAdminRegistry(tokenAdminRegistry).setPool(address(token), address(pool));
        }

        vm.stopBroadcast();
    }

    function run() external returns (CCIPBridgeToken token, BurnMintTokenPool pool) {
        HelperConfig helperConfig = new HelperConfig();
        HelperConfig.NetworkConfig memory config = helperConfig.getActiveNetworkConfig();
        if (config.deployerKey == 0) {
            revert DeployTokenAndPool__MissingPrivateKey();
        }

        bool registerOnChain = block.chainid == 11155111 || block.chainid == 421614;
        return deployAndRegister(
            config.rmnProxy,
            config.router,
            config.registryModuleOwnerCustom,
            config.tokenAdminRegistry,
            registerOnChain,
            config.deployerKey
        );
    }
}
