// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {
    CCIPLocalSimulator,
    IRouterClient,
    LinkToken,
    BurnMintERC677Helper
} from "@chainlink/local/src/ccip/CCIPLocalSimulator.sol";
import {CCIPLocalRouter} from "@chainlink/local/src/ccip/CCIPLocalRouter.sol";
import {Client} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/libraries/Client.sol";
import {CCIPReceiver} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/applications/CCIPReceiver.sol";
import {BurnMintTokenPool} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/pools/BurnMintTokenPool.sol";
import {TokenPool} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/pools/TokenPool.sol";
import {RateLimiter} from "chainlink-brownie-contracts/contracts/src/v0.8/ccip/libraries/RateLimiter.sol";
import {CCIPTokenSender} from "../src/CCIPTokenSender.sol";
import {CCIPTokenReceiver} from "../src/CCIPTokenReceiver.sol";
import {CCIPBridgeToken} from "../src/CCIPBridgeToken.sol";
import {DeploySender} from "../script/DeploySender.s.sol";
import {DeployReceiver} from "../script/DeployReceiver.s.sol";
import {DeployTokenAndPool} from "../script/DeployTokenAndPool.s.sol";
import {HelperConfig} from "../script/HelperConfig.s.sol";

contract CCIPTokenBridgeTest is Test {
    CCIPLocalSimulator public ccipLocalSimulator;
    CCIPTokenSender public sender;
    CCIPTokenReceiver public receiver;

    uint64 public chainSelector;
    IRouterClient public sourceRouter;
    IRouterClient public destinationRouter;
    LinkToken public linkToken;
    BurnMintERC677Helper public ccipBnM;

    address public owner = makeAddr("owner");
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public attacker = makeAddr("attacker");

    uint256 public constant TRANSFER_AMOUNT = 0.5 ether;
    uint256 public constant LINK_FEE_BUFFER = 5 ether;

    function setUp() public {
        ccipLocalSimulator = new CCIPLocalSimulator();
        (chainSelector, sourceRouter, destinationRouter,, linkToken, ccipBnM,) = ccipLocalSimulator.configuration();

        vm.startPrank(owner);
        sender = new CCIPTokenSender(address(sourceRouter), address(linkToken), owner);
        receiver = new CCIPTokenReceiver(address(destinationRouter), owner);

        // Configure source -> destination trust on both contracts.
        sender.allowlistDestinationChain(chainSelector, true);
        sender.setDestinationReceiver(chainSelector, address(receiver));

        receiver.allowlistSourceChain(chainSelector, true);
        receiver.allowlistSender(chainSelector, address(sender), true);
        vm.stopPrank();

        // Give Alice 1 CCIP-BnM test token (1e18) and LINK for fees.
        ccipBnM.drip(alice);
        ccipLocalSimulator.requestLinkFromFaucet(alice, LINK_FEE_BUFFER);
    }

    // --------------------------------------------------
    // REQUIRED CCIP BRIDGE TESTS (1 - 11)
    // --------------------------------------------------

    function testTokenApproval() public {
        vm.prank(alice);
        ccipBnM.approve(address(sender), TRANSFER_AMOUNT);

        assertEq(ccipBnM.allowance(alice, address(sender)), TRANSFER_AMOUNT);
    }

    function testSuccessfulSourceToDestinationCCIPTransfer() public {
        // Test non-zero fee in local router so fee collection is exercised end-to-end.
        uint256 mockFee = 0.1 ether;
        CCIPLocalRouter(address(sourceRouter)).setFee(mockFee);

        uint256 aliceTokenBefore = ccipBnM.balanceOf(alice);
        uint256 bobTokenBefore = ccipBnM.balanceOf(bob);
        uint256 aliceLinkBefore = linkToken.balanceOf(alice);

        vm.startPrank(alice);
        ccipBnM.approve(address(sender), TRANSFER_AMOUNT);
        linkToken.approve(address(sender), mockFee);

        bytes32 messageId = sender.sendTokensPayLINK(chainSelector, bob, address(ccipBnM), TRANSFER_AMOUNT);
        vm.stopPrank();

        // 1. Source-chain request recorded with correct selector, recipient, token, amount, and message ID.
        assertTrue(messageId != bytes32(0));
        assertEq(sender.lastSentMessageId(), messageId);

        {
            (
                uint64 recordedSelector,
                address recordedReceiverContract,
                address recordedSender,
                address recordedRecipient,
                address recordedToken,
                uint256 recordedAmount,
                address recordedFeeToken,
                uint256 recordedFees
            ) = sender.sentMessages(messageId);

            assertEq(recordedSelector, chainSelector);
            assertEq(recordedReceiverContract, address(receiver));
            assertEq(recordedSender, alice);
            assertEq(recordedRecipient, bob);
            assertEq(recordedToken, address(ccipBnM));
            assertEq(recordedAmount, TRANSFER_AMOUNT);
            assertEq(recordedFeeToken, address(linkToken));
            assertEq(recordedFees, mockFee);
        }

        // 2. Destination receiver executed and forwarded tokens to Bob.
        {
            (bytes32 lastMsgId, address lastRecipient, address lastToken, uint256 lastAmount) =
                receiver.getLastReceivedDetails();
            assertEq(lastMsgId, messageId);
            assertEq(lastRecipient, bob);
            assertEq(lastToken, address(ccipBnM));
            assertEq(lastAmount, TRANSFER_AMOUNT);
            assertTrue(receiver.processedMessages(messageId));
        }

        // 3. Token and LINK fee balances updated accurately.
        assertEq(ccipBnM.balanceOf(alice), aliceTokenBefore - TRANSFER_AMOUNT);
        assertEq(ccipBnM.balanceOf(bob), bobTokenBefore + TRANSFER_AMOUNT);
        assertEq(ccipBnM.balanceOf(address(receiver)), 0);
        assertEq(linkToken.balanceOf(alice), aliceLinkBefore - mockFee);
    }

    function testSendTokensPayNativeAndRefundsExcess() public {
        uint256 mockFee = 0.05 ether;
        CCIPLocalRouter(address(sourceRouter)).setFee(mockFee);

        vm.deal(alice, 1 ether);
        uint256 aliceEthBefore = alice.balance;
        uint256 bobBefore = ccipBnM.balanceOf(bob);

        vm.startPrank(alice);
        ccipBnM.approve(address(sender), TRANSFER_AMOUNT);
        bytes32 messageId =
            sender.sendTokensPayNative{value: 0.2 ether}(chainSelector, bob, address(ccipBnM), TRANSFER_AMOUNT);
        vm.stopPrank();

        assertTrue(messageId != bytes32(0));
        assertEq(ccipBnM.balanceOf(bob), bobBefore + TRANSFER_AMOUNT);
        // Only `mockFee` ETH was spent; 0.15 ETH excess was refunded.
        assertEq(alice.balance, aliceEthBefore - mockFee);
    }

    function testInvalidSourceSenderIsRejected() public {
        // Deploy an untrusted sender contract pointing to the same receiver.
        vm.prank(attacker);
        CCIPTokenSender untrustedSender = new CCIPTokenSender(address(sourceRouter), address(linkToken), attacker);

        vm.startPrank(attacker);
        untrustedSender.allowlistDestinationChain(chainSelector, true);
        untrustedSender.setDestinationReceiver(chainSelector, address(receiver));
        vm.stopPrank();

        ccipBnM.drip(attacker);
        vm.startPrank(attacker);
        ccipBnM.approve(address(untrustedSender), TRANSFER_AMOUNT);

        // Local router wraps receiver revert into ReceiverError(SenderNotAllowlisted).
        vm.expectRevert();
        untrustedSender.sendTokensPayLINK(chainSelector, bob, address(ccipBnM), TRANSFER_AMOUNT);
        vm.stopPrank();

        assertEq(ccipBnM.balanceOf(bob), 0);
        assertEq(receiver.lastReceivedMessageId(), bytes32(0));
    }

    function testInvalidRouterCallerIsRejected() public {
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({token: address(ccipBnM), amount: TRANSFER_AMOUNT});

        Client.Any2EVMMessage memory forgedMessage = Client.Any2EVMMessage({
            messageId: keccak256("forged"),
            sourceChainSelector: chainSelector,
            sender: abi.encode(address(sender)),
            data: abi.encode(bob),
            destTokenAmounts: tokenAmounts
        });

        vm.prank(attacker);
        vm.expectRevert(abi.encodeWithSelector(CCIPReceiver.InvalidRouter.selector, attacker));
        receiver.ccipReceive(forgedMessage);

        assertEq(receiver.lastReceivedMessageId(), bytes32(0));
        assertFalse(receiver.processedMessages(forgedMessage.messageId));
    }

    function testInvalidSourceChainIsRejected() public {
        uint64 untrustedChain = 123456789;
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({token: address(ccipBnM), amount: TRANSFER_AMOUNT});

        Client.Any2EVMMessage memory badChainMessage = Client.Any2EVMMessage({
            messageId: keccak256("bad-chain"),
            sourceChainSelector: untrustedChain,
            sender: abi.encode(address(sender)),
            data: abi.encode(bob),
            destTokenAmounts: tokenAmounts
        });

        vm.prank(address(destinationRouter));
        vm.expectRevert(
            abi.encodeWithSelector(
                CCIPTokenReceiver.CCIPTokenReceiver__SourceChainNotAllowlisted.selector, untrustedChain
            )
        );
        receiver.ccipReceive(badChainMessage);

        assertFalse(receiver.processedMessages(badChainMessage.messageId));
    }

    function testInsufficientNativeFeeReverts() public {
        uint256 mockFee = 0.05 ether;
        CCIPLocalRouter(address(sourceRouter)).setFee(mockFee);

        vm.deal(alice, 1 ether);
        vm.startPrank(alice);
        ccipBnM.approve(address(sender), TRANSFER_AMOUNT);
        vm.expectRevert(
            abi.encodeWithSelector(CCIPTokenSender.CCIPTokenSender__InsufficientFee.selector, 0.01 ether, mockFee)
        );
        sender.sendTokensPayNative{value: 0.01 ether}(chainSelector, bob, address(ccipBnM), TRANSFER_AMOUNT);
        vm.stopPrank();

        assertEq(sender.lastSentMessageId(), bytes32(0));
    }

    function testRevertTransferDoesNotRecordSuccess() public {
        // Case A: Sender-side failure (unallowlisted destination chain).
        uint64 unknownSelector = 999999;
        vm.startPrank(alice);
        ccipBnM.approve(address(sender), TRANSFER_AMOUNT);
        vm.expectRevert(
            abi.encodeWithSelector(
                CCIPTokenSender.CCIPTokenSender__DestinationChainNotAllowlisted.selector, unknownSelector
            )
        );
        sender.sendTokensPayLINK(unknownSelector, bob, address(ccipBnM), TRANSFER_AMOUNT);
        vm.stopPrank();

        assertEq(sender.lastSentMessageId(), bytes32(0));
        assertEq(receiver.lastReceivedMessageId(), bytes32(0));
        assertEq(ccipBnM.balanceOf(bob), 0);

        // Case B: Receiver-side failure (zero recipient address) must not mark message processed.
        bytes32 failingMsgId = keccak256("zero-recipient-msg");
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({token: address(ccipBnM), amount: TRANSFER_AMOUNT});

        Client.Any2EVMMessage memory badMessage = Client.Any2EVMMessage({
            messageId: failingMsgId,
            sourceChainSelector: chainSelector,
            sender: abi.encode(address(sender)),
            data: abi.encode(address(0)),
            destTokenAmounts: tokenAmounts
        });

        vm.prank(address(destinationRouter));
        vm.expectRevert(CCIPTokenReceiver.CCIPTokenReceiver__ZeroAddress.selector);
        receiver.ccipReceive(badMessage);

        assertFalse(receiver.processedMessages(failingMsgId));
        assertEq(receiver.lastReceivedMessageId(), bytes32(0));
    }

    // --------------------------------------------------
    // BURN/MINT TOKEN POOL & DEPLOY SCRIPT TESTS
    // --------------------------------------------------

    function testCustomBridgeTokenAndBurnMintPoolConfiguration() public {
        address mockRmnProxy = makeAddr("mockRmnProxy");
        address remoteToken = makeAddr("remoteToken");
        address remotePool = makeAddr("remotePool");

        vm.startPrank(owner);
        CCIPBridgeToken customToken = new CCIPBridgeToken("CCIP Bridge Token", "CBRID", 18, 0);
        address[] memory allowlist = new address[](0);
        BurnMintTokenPool pool = new BurnMintTokenPool(customToken, allowlist, mockRmnProxy, address(sourceRouter));

        // Pool cannot mint or burn until explicit roles are granted.
        assertFalse(customToken.isMinter(address(pool)));
        assertFalse(customToken.isBurner(address(pool)));

        customToken.grantMintAndBurnRoles(address(pool));
        assertTrue(customToken.isMinter(address(pool)));
        assertTrue(customToken.isBurner(address(pool)));
        assertTrue(pool.isSupportedToken(address(customToken)));

        HelperConfig helperConfig = new HelperConfig();
        uint64 arbSepoliaSelector = helperConfig.ARBITRUM_SEPOLIA_CHAIN_SELECTOR();

        // Configure remote chain pool mapping on BurnMintTokenPool.
        TokenPool.ChainUpdate[] memory updates = new TokenPool.ChainUpdate[](1);
        updates[0] = TokenPool.ChainUpdate({
            remoteChainSelector: arbSepoliaSelector,
            allowed: true,
            remotePoolAddress: abi.encode(remotePool),
            remoteTokenAddress: abi.encode(remoteToken),
            outboundRateLimiterConfig: RateLimiter.Config({isEnabled: false, capacity: 0, rate: 0}),
            inboundRateLimiterConfig: RateLimiter.Config({isEnabled: false, capacity: 0, rate: 0})
        });
        pool.applyChainUpdates(updates);

        assertTrue(pool.isSupportedChain(arbSepoliaSelector));
        assertEq(pool.getRemoteToken(arbSepoliaSelector), abi.encode(remoteToken));

        // Register custom token with local simulator via owner() and transfer across local CCIP.
        ccipLocalSimulator.supportNewTokenViaOwner(address(customToken));
        customToken.grantMintRole(owner);
        customToken.mint(alice, 10 ether);
        vm.stopPrank();

        vm.startPrank(alice);
        customToken.approve(address(sender), 4 ether);
        bytes32 messageId = sender.sendTokensPayLINK(chainSelector, bob, address(customToken), 4 ether);
        vm.stopPrank();

        assertTrue(messageId != bytes32(0));
        assertEq(customToken.balanceOf(alice), 6 ether);
        assertEq(customToken.balanceOf(bob), 4 ether);
    }

    function testDeployScriptsRunCleanly() public {
        uint256 anvilKey = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

        DeployReceiver receiverDeployer = new DeployReceiver();
        CCIPTokenReceiver deployedReceiver =
            receiverDeployer.deployWithConfig(address(destinationRouter), chainSelector, address(sender), anvilKey);
        assertTrue(deployedReceiver.allowlistedSourceChains(chainSelector));
        assertTrue(deployedReceiver.allowlistedSenders(chainSelector, address(sender)));

        DeploySender senderDeployer = new DeploySender();
        CCIPTokenSender deployedSender = senderDeployer.deployWithConfig(
            address(sourceRouter), address(linkToken), chainSelector, address(deployedReceiver), anvilKey
        );
        assertTrue(deployedSender.allowlistedDestinationChains(chainSelector));
        assertEq(deployedSender.destinationReceivers(chainSelector), address(deployedReceiver));

        DeployTokenAndPool poolDeployer = new DeployTokenAndPool();
        (CCIPBridgeToken deployedToken, BurnMintTokenPool deployedPool) = poolDeployer.deployAndRegister(
            makeAddr("rmnProxy"), address(sourceRouter), address(0), address(0), false, anvilKey
        );
        assertTrue(deployedToken.isMinter(address(deployedPool)));
        assertTrue(deployedToken.isBurner(address(deployedPool)));
        assertTrue(deployedPool.isSupportedToken(address(deployedToken)));
    }
}
