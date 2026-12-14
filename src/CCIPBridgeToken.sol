// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BurnMintERC677} from "chainlink-brownie-contracts/contracts/src/v0.8/shared/token/ERC677/BurnMintERC677.sol";

/// @title CCIPBridgeToken
/// @notice CCIP-compatible ERC-677/ERC-20 token with explicit mint and burn role permissions.
/// @dev A standard ERC-20 token is NOT automatically CCIP-compatible: CCIP requires a registered
///      TokenPool (such as BurnMintTokenPool) plus mint/burn permissions granted to that pool.
contract CCIPBridgeToken is BurnMintERC677 {
    constructor(string memory name_, string memory symbol_, uint8 decimals_, uint256 maxSupply_)
        BurnMintERC677(name_, symbol_, decimals_, maxSupply_)
    {}
}
