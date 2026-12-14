// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IRouterClient} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/interfaces/IRouterClient.sol";
import {Client} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/libraries/Client.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title CCIPTokenSender
/// @notice Source-chain contract that collects user tokens, pays CCIP fees (LINK or native),
///         and calls `IRouterClient.ccipSend()` to bridge tokens to `CCIPTokenReceiver`.
contract CCIPTokenSender is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct SentMessageInfo {
        uint64 destinationChainSelector;
        address receiverContract;
        address sender;
        address recipient;
        address token;
        uint256 amount;
        address feeToken;
        uint256 fees;
    }

    IRouterClient public immutable i_router;
    IERC20 public immutable i_linkToken;

    uint256 public constant DEFAULT_GAS_LIMIT = 400_000;

    mapping(uint64 chainSelector => bool allowed) public allowlistedDestinationChains;
    mapping(uint64 chainSelector => address receiverContract) public destinationReceivers;
    mapping(bytes32 messageId => SentMessageInfo info) public sentMessages;
    bytes32 public lastSentMessageId;

    error CCIPTokenSender__ZeroAddress();
    error CCIPTokenSender__ZeroAmount();
    error CCIPTokenSender__DestinationChainNotAllowlisted(uint64 destinationChainSelector);
    error CCIPTokenSender__DestinationReceiverNotSet(uint64 destinationChainSelector);
    error CCIPTokenSender__InsufficientFee(uint256 provided, uint256 required);
    error CCIPTokenSender__RefundFailed();
    error CCIPTokenSender__WithdrawFailed();

    event DestinationChainAllowlisted(uint64 indexed destinationChainSelector, bool allowed);
    event DestinationReceiverUpdated(uint64 indexed destinationChainSelector, address indexed receiverContract);
    event TokensSent(
        bytes32 indexed messageId,
        uint64 indexed destinationChainSelector,
        address indexed sender,
        address receiverContract,
        address recipient,
        address token,
        uint256 amount,
        address feeToken,
        uint256 fees
    );

    constructor(address routerAddress, address linkTokenAddress, address initialOwner) Ownable(initialOwner) {
        if (routerAddress == address(0) || linkTokenAddress == address(0)) {
            revert CCIPTokenSender__ZeroAddress();
        }
        i_router = IRouterClient(routerAddress);
        i_linkToken = IERC20(linkTokenAddress);
    }

    /// @notice Enables or disables a destination chain selector for bridging.
    function allowlistDestinationChain(uint64 destinationChainSelector, bool allowed) external onlyOwner {
        allowlistedDestinationChains[destinationChainSelector] = allowed;
        emit DestinationChainAllowlisted(destinationChainSelector, allowed);
    }

    /// @notice Sets the trusted CCIPTokenReceiver address on a destination chain.
    function setDestinationReceiver(uint64 destinationChainSelector, address receiverContract) external onlyOwner {
        if (receiverContract == address(0)) {
            revert CCIPTokenSender__ZeroAddress();
        }
        destinationReceivers[destinationChainSelector] = receiverContract;
        emit DestinationReceiverUpdated(destinationChainSelector, receiverContract);
    }

    /// @notice Estimates the CCIP fee in `feeToken` (`address(i_linkToken)` for LINK, `address(0)` for native).
    function estimateFee(
        uint64 destinationChainSelector,
        address recipient,
        address token,
        uint256 amount,
        address feeToken
    ) public view returns (uint256 fee) {
        address receiverContract = destinationReceivers[destinationChainSelector];
        if (receiverContract == address(0)) {
            revert CCIPTokenSender__DestinationReceiverNotSet(destinationChainSelector);
        }
        Client.EVM2AnyMessage memory message = _buildMessage(receiverContract, recipient, token, amount, feeToken);
        return i_router.getFee(destinationChainSelector, message);
    }

    /// @notice Bridges `amount` of `token` to `recipient` on `destinationChainSelector`, paying CCIP fee in LINK.
    function sendTokensPayLINK(uint64 destinationChainSelector, address recipient, address token, uint256 amount)
        external
        nonReentrant
        returns (bytes32 messageId)
    {
        (Client.EVM2AnyMessage memory message, address receiverContract, uint256 fees) =
            _prepareTransfer(destinationChainSelector, recipient, token, amount, address(i_linkToken));

        // Collect LINK fee from caller if this contract does not already hold enough LINK.
        uint256 currentLinkBalance = i_linkToken.balanceOf(address(this));
        if (currentLinkBalance < fees) {
            i_linkToken.safeTransferFrom(msg.sender, address(this), fees - currentLinkBalance);
        }
        i_linkToken.forceApprove(address(i_router), fees);

        messageId = i_router.ccipSend(destinationChainSelector, message);

        _recordSentMessage(
            messageId, destinationChainSelector, receiverContract, recipient, token, amount, address(i_linkToken), fees
        );
    }

    /// @notice Bridges `amount` of `token` to `recipient` on `destinationChainSelector`, paying CCIP fee in native ETH.
    function sendTokensPayNative(uint64 destinationChainSelector, address recipient, address token, uint256 amount)
        external
        payable
        nonReentrant
        returns (bytes32 messageId)
    {
        (Client.EVM2AnyMessage memory message, address receiverContract, uint256 fees) =
            _prepareTransfer(destinationChainSelector, recipient, token, amount, address(0));

        if (msg.value < fees) {
            revert CCIPTokenSender__InsufficientFee(msg.value, fees);
        }

        messageId = i_router.ccipSend{value: fees}(destinationChainSelector, message);

        // Refund any excess native value sent by the user.
        uint256 excess = msg.value - fees;
        if (excess > 0) {
            (bool refunded,) = msg.sender.call{value: excess}("");
            if (!refunded) {
                revert CCIPTokenSender__RefundFailed();
            }
        }

        _recordSentMessage(
            messageId, destinationChainSelector, receiverContract, recipient, token, amount, address(0), fees
        );
    }

    /// @notice Allows the owner to withdraw leftover ERC20 tokens (e.g., LINK fee buffer).
    function withdrawToken(address token, address to, uint256 amount) external onlyOwner {
        if (token == address(0) || to == address(0)) {
            revert CCIPTokenSender__ZeroAddress();
        }
        IERC20(token).safeTransfer(to, amount);
    }

    /// @notice Allows the owner to withdraw native ETH from the contract.
    function withdrawNative(address to) external onlyOwner {
        if (to == address(0)) {
            revert CCIPTokenSender__ZeroAddress();
        }
        (bool ok,) = to.call{value: address(this).balance}("");
        if (!ok) {
            revert CCIPTokenSender__WithdrawFailed();
        }
    }

    function _prepareTransfer(
        uint64 destinationChainSelector,
        address recipient,
        address token,
        uint256 amount,
        address feeToken
    ) internal returns (Client.EVM2AnyMessage memory message, address receiverContract, uint256 fees) {
        if (!allowlistedDestinationChains[destinationChainSelector]) {
            revert CCIPTokenSender__DestinationChainNotAllowlisted(destinationChainSelector);
        }
        receiverContract = destinationReceivers[destinationChainSelector];
        if (receiverContract == address(0)) {
            revert CCIPTokenSender__DestinationReceiverNotSet(destinationChainSelector);
        }
        if (recipient == address(0) || token == address(0)) {
            revert CCIPTokenSender__ZeroAddress();
        }
        if (amount == 0) {
            revert CCIPTokenSender__ZeroAmount();
        }

        // Collect bridged tokens from the user and approve the CCIP router to pull them.
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        IERC20(token).forceApprove(address(i_router), amount);

        message = _buildMessage(receiverContract, recipient, token, amount, feeToken);
        fees = i_router.getFee(destinationChainSelector, message);
    }

    function _buildMessage(address receiverContract, address recipient, address token, uint256 amount, address feeToken)
        internal
        pure
        returns (Client.EVM2AnyMessage memory)
    {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({token: token, amount: amount});

        return Client.EVM2AnyMessage({
            receiver: abi.encode(receiverContract),
            data: abi.encode(recipient),
            tokenAmounts: tokenAmounts,
            feeToken: feeToken,
            extraArgs: Client._argsToBytes(
                Client.EVMExtraArgsV2({gasLimit: DEFAULT_GAS_LIMIT, allowOutOfOrderExecution: true})
            )
        });
    }

    function _recordSentMessage(
        bytes32 messageId,
        uint64 destinationChainSelector,
        address receiverContract,
        address recipient,
        address token,
        uint256 amount,
        address feeToken,
        uint256 fees
    ) internal {
        lastSentMessageId = messageId;
        sentMessages[messageId] = SentMessageInfo({
            destinationChainSelector: destinationChainSelector,
            receiverContract: receiverContract,
            sender: msg.sender,
            recipient: recipient,
            token: token,
            amount: amount,
            feeToken: feeToken,
            fees: fees
        });

        emit TokensSent(
            messageId, destinationChainSelector, msg.sender, receiverContract, recipient, token, amount, feeToken, fees
        );
    }
}
