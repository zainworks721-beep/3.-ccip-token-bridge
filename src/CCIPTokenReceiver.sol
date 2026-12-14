// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {CCIPReceiver} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/applications/CCIPReceiver.sol";
import {Client} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/libraries/Client.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title CCIPTokenReceiver
/// @notice Destination-chain CCIP receiver that authenticates the CCIP router, verifies the
///         trusted source chain and source sender, delivers bridged tokens to the target recipient,
///         and records delivery metadata + events.
contract CCIPTokenReceiver is CCIPReceiver, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct ReceivedTransfer {
        uint64 sourceChainSelector;
        address sourceSender;
        address recipient;
        address token;
        uint256 amount;
    }

    mapping(uint64 sourceChainSelector => bool allowed) public allowlistedSourceChains;
    mapping(uint64 sourceChainSelector => mapping(address sender => bool allowed)) public allowlistedSenders;
    mapping(bytes32 messageId => bool processed) public processedMessages;
    mapping(bytes32 messageId => ReceivedTransfer details) public receivedTransfers;

    bytes32 public lastReceivedMessageId;
    address public lastReceivedRecipient;
    address public lastReceivedToken;
    uint256 public lastReceivedAmount;

    error CCIPTokenReceiver__SourceChainNotAllowlisted(uint64 sourceChainSelector);
    error CCIPTokenReceiver__SenderNotAllowlisted(uint64 sourceChainSelector, address sender);
    error CCIPTokenReceiver__InvalidTokenTransferCount();
    error CCIPTokenReceiver__ZeroAddress();
    error CCIPTokenReceiver__ZeroAmount();
    error CCIPTokenReceiver__MessageAlreadyProcessed(bytes32 messageId);

    event SourceChainAllowlisted(uint64 indexed sourceChainSelector, bool allowed);
    event SenderAllowlisted(uint64 indexed sourceChainSelector, address indexed sender, bool allowed);
    event TokensDelivered(
        bytes32 indexed messageId,
        uint64 indexed sourceChainSelector,
        address indexed sourceSender,
        address recipient,
        address token,
        uint256 amount
    );

    constructor(address routerAddress, address initialOwner) CCIPReceiver(routerAddress) Ownable(initialOwner) {}

    /// @notice Enables or disables a source chain selector.
    function allowlistSourceChain(uint64 sourceChainSelector, bool allowed) external onlyOwner {
        allowlistedSourceChains[sourceChainSelector] = allowed;
        emit SourceChainAllowlisted(sourceChainSelector, allowed);
    }

    /// @notice Enables or disables a trusted sender contract for a given source chain selector.
    function allowlistSender(uint64 sourceChainSelector, address sender, bool allowed) external onlyOwner {
        if (sender == address(0)) {
            revert CCIPTokenReceiver__ZeroAddress();
        }
        allowlistedSenders[sourceChainSelector][sender] = allowed;
        emit SenderAllowlisted(sourceChainSelector, sender, allowed);
    }

    /// @notice Returns the most recently delivered CCIP transfer details.
    function getLastReceivedDetails()
        external
        view
        returns (bytes32 messageId, address recipient, address token, uint256 amount)
    {
        return (lastReceivedMessageId, lastReceivedRecipient, lastReceivedToken, lastReceivedAmount);
    }

    /// @inheritdoc CCIPReceiver
    /// @dev Called only by the official CCIP Router (enforced by `onlyRouter` on `CCIPReceiver.ccipReceive`).
    function _ccipReceive(Client.Any2EVMMessage memory any2EvmMessage) internal override nonReentrant {
        uint64 sourceChainSelector = any2EvmMessage.sourceChainSelector;
        if (!allowlistedSourceChains[sourceChainSelector]) {
            revert CCIPTokenReceiver__SourceChainNotAllowlisted(sourceChainSelector);
        }

        address sourceSender = abi.decode(any2EvmMessage.sender, (address));
        if (!allowlistedSenders[sourceChainSelector][sourceSender]) {
            revert CCIPTokenReceiver__SenderNotAllowlisted(sourceChainSelector, sourceSender);
        }

        if (any2EvmMessage.destTokenAmounts.length != 1) {
            revert CCIPTokenReceiver__InvalidTokenTransferCount();
        }

        address recipient = abi.decode(any2EvmMessage.data, (address));
        if (recipient == address(0)) {
            revert CCIPTokenReceiver__ZeroAddress();
        }

        address token = any2EvmMessage.destTokenAmounts[0].token;
        uint256 amount = any2EvmMessage.destTokenAmounts[0].amount;
        if (token == address(0)) {
            revert CCIPTokenReceiver__ZeroAddress();
        }
        if (amount == 0) {
            revert CCIPTokenReceiver__ZeroAmount();
        }

        bytes32 messageId = any2EvmMessage.messageId;
        if (processedMessages[messageId]) {
            revert CCIPTokenReceiver__MessageAlreadyProcessed(messageId);
        }

        // Effects before interactions: revert automatically rolls back these state updates if transfer fails.
        processedMessages[messageId] = true;
        receivedTransfers[messageId] = ReceivedTransfer({
            sourceChainSelector: sourceChainSelector,
            sourceSender: sourceSender,
            recipient: recipient,
            token: token,
            amount: amount
        });
        lastReceivedMessageId = messageId;
        lastReceivedRecipient = recipient;
        lastReceivedToken = token;
        lastReceivedAmount = amount;

        // Forward the bridged tokens delivered to this receiver by CCIP onto the final recipient.
        IERC20(token).safeTransfer(recipient, amount);

        emit TokensDelivered(messageId, sourceChainSelector, sourceSender, recipient, token, amount);
    }
}
