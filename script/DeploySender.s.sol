// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {CCIPTokenSender} from "../src/CCIPTokenSender.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

/// @notice Deploys CCIPTokenSender on the source chain and optionally configures the destination chain & receiver.
contract DeploySender is Script {
    error DeploySender__MissingPrivateKey();

    function deployWithConfig(
        address router,
        address linkToken,
        uint64 destChainSelector,
        address destReceiver,
        uint256 deployerKey
    ) public returns (CCIPTokenSender sender) {
        address owner = vm.addr(deployerKey);

        vm.startBroadcast(deployerKey);
        sender = new CCIPTokenSender(router, linkToken, owner);
        if (destChainSelector != 0) {
            sender.allowlistDestinationChain(destChainSelector, true);
        }
        if (destChainSelector != 0 && destReceiver != address(0)) {
            sender.setDestinationReceiver(destChainSelector, destReceiver);
        }
        vm.stopBroadcast();
    }

    function run() external returns (CCIPTokenSender sender) {
        HelperConfig helperConfig = new HelperConfig();
        HelperConfig.NetworkConfig memory config = helperConfig.getActiveNetworkConfig();
        if (config.deployerKey == 0) {
            revert DeploySender__MissingPrivateKey();
        }

        uint64 destChainSelector = uint64(vm.envOr("DESTINATION_CHAIN_SELECTOR", uint256(0)));
        address destReceiver = vm.envOr("RECEIVER_CONTRACT_ADDRESS", address(0));

        return deployWithConfig(config.router, config.linkToken, destChainSelector, destReceiver, config.deployerKey);
    }
}
