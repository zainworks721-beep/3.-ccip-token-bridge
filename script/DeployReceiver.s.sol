// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {CCIPTokenReceiver} from "../src/CCIPTokenReceiver.sol";
import {HelperConfig} from "./HelperConfig.s.sol";

/// @notice Deploys CCIPTokenReceiver on the destination chain and optionally configures the trusted source chain & sender.
contract DeployReceiver is Script {
    error DeployReceiver__MissingPrivateKey();

    function deployWithConfig(address router, uint64 sourceChainSelector, address sourceSender, uint256 deployerKey)
        public
        returns (CCIPTokenReceiver receiver)
    {
        address owner = vm.addr(deployerKey);

        vm.startBroadcast(deployerKey);
        receiver = new CCIPTokenReceiver(router, owner);
        if (sourceChainSelector != 0) {
            receiver.allowlistSourceChain(sourceChainSelector, true);
        }
        if (sourceChainSelector != 0 && sourceSender != address(0)) {
            receiver.allowlistSender(sourceChainSelector, sourceSender, true);
        }
        vm.stopBroadcast();
    }

    function run() external returns (CCIPTokenReceiver receiver) {
        HelperConfig helperConfig = new HelperConfig();
        HelperConfig.NetworkConfig memory config = helperConfig.getActiveNetworkConfig();
        if (config.deployerKey == 0) {
            revert DeployReceiver__MissingPrivateKey();
        }

        uint64 sourceChainSelector = uint64(vm.envOr("SOURCE_CHAIN_SELECTOR", uint256(0)));
        address sourceSender = vm.envOr("SENDER_CONTRACT_ADDRESS", address(0));

        return deployWithConfig(config.router, sourceChainSelector, sourceSender, config.deployerKey);
    }
}
