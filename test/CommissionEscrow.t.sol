// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {CommissionEscrow} from "../src/CommissionEscrow.sol";

contract CommissionEscrowTest is Test {
    CommissionEscrow escrow;

    address collector = makeAddr("collector");
    address artisan = makeAddr("artisan");
    address arbiter = makeAddr("arbiter");
    address stranger = makeAddr("stranger");

    uint256 constant DEADLINE = 1_000_000; // far in the future relative to default block.timestamp
    uint256 constant AMOUNT = 1 ether;

    function setUp() public {
        escrow = new CommissionEscrow();
        vm.deal(collector, 100 ether);
    }

    function _createDefault() internal returns (uint256 id) {
        vm.prank(collector);
        id = escrow.createCommission{value: AMOUNT}(artisan, arbiter, DEADLINE);
    }

    // ------------------------------------------------------------------
    // Creation and validation
    // ------------------------------------------------------------------

    function test_creationLocksFundsIntoContractBalance() public {
        uint256 id = _createDefault();

        // Funds are actually held by the contract, not just recorded.
        assertEq(address(escrow).balance, AMOUNT, "funds not locked into contract");

        (address cCollector,,, uint256 deadline, uint256 amount, CommissionEscrow.Status status) =
            escrow.commissions(id);
        assertEq(amount, AMOUNT);
        assertEq(cCollector, collector);
        assertEq(deadline, DEADLINE);
        assertEq(uint256(status), uint256(CommissionEscrow.Status.Created));
    }

    function test_storedAmountEqualsMsgValueNotArgument() public {
        // createCommission has no amount argument, so the only source of the
        // stored amount is msg.value. Verify it matches the exact value sent.
        uint256 sent = 3.5 ether;
        vm.prank(collector);
        uint256 id = escrow.createCommission{value: sent}(artisan, arbiter, DEADLINE);

        (,,,, uint256 amount,) = escrow.commissions(id);
        assertEq(amount, sent);
        assertEq(address(escrow).balance, sent);
    }

    function test_RevertWhen_CreateWithZeroValue() public {
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.ZeroValue.selector);
        escrow.createCommission{value: 0}(artisan, arbiter, DEADLINE);
    }

    function test_RevertWhen_ArtisanIsZero() public {
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.InvalidAddress.selector);
        escrow.createCommission{value: AMOUNT}(address(0), arbiter, DEADLINE);
    }

    function test_RevertWhen_ArbiterIsZero() public {
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.InvalidAddress.selector);
        escrow.createCommission{value: AMOUNT}(artisan, address(0), DEADLINE);
    }

    function test_RevertWhen_ArtisanEqualsCollector() public {
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.InvalidAddress.selector);
        escrow.createCommission{value: AMOUNT}(collector, arbiter, DEADLINE);
    }

    function test_RevertWhen_ArbiterEqualsCollector() public {
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.InvalidAddress.selector);
        escrow.createCommission{value: AMOUNT}(artisan, collector, DEADLINE);
    }

    function test_RevertWhen_ArtisanEqualsArbiter() public {
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.InvalidAddress.selector);
        escrow.createCommission{value: AMOUNT}(arbiter, arbiter, DEADLINE);
    }

    function test_RevertWhen_DeadlineInPast() public {
        vm.warp(10_000);
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.DeadlineMustBeFuture.selector);
        escrow.createCommission{value: AMOUNT}(artisan, arbiter, 5_000);
    }

    function test_RevertWhen_DeadlineEqualsNow() public {
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.DeadlineMustBeFuture.selector);
        escrow.createCommission{value: AMOUNT}(artisan, arbiter, block.timestamp);
    }

    // ------------------------------------------------------------------
    // Delivery confirmation + release
    // ------------------------------------------------------------------

    function test_confirmDelivery_byArtisan() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.confirmDelivery(id);

        assertEq(uint256(_statusOf(id)), uint256(CommissionEscrow.Status.DeliveryConfirmed));
    }

    function test_RevertWhen_ConfirmByNonArtisan() public {
        uint256 id = _createDefault();

        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.NotArtisan.selector);
        escrow.confirmDelivery(id);
    }

    function test_RevertWhen_ReleaseBeforeDeliveryConfirmed_byArtisan() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        vm.expectRevert(CommissionEscrow.DeliveryNotConfirmed.selector);
        escrow.release(id);
    }

    function test_RevertWhen_ReleaseBeforeDeliveryConfirmed_byCollector() public {
        // The collector must NEVER be able to force release without delivery.
        uint256 id = _createDefault();

        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.NotArtisan.selector);
        escrow.release(id);

        // Even after confirming, the collector still cannot release.
        vm.prank(artisan);
        escrow.confirmDelivery(id);

        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.NotArtisan.selector);
        escrow.release(id);
    }

    function test_ReleasePaysArtisanAfterConfirmation() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.confirmDelivery(id);

        uint256 artisanBefore = artisan.balance;
        vm.prank(artisan);
        escrow.release(id);

        assertEq(artisan.balance, artisanBefore + AMOUNT, "artisan not paid");
        assertEq(address(escrow).balance, 0, "contract not emptied");
        assertEq(uint256(_statusOf(id)), uint256(CommissionEscrow.Status.Released));
    }

    function test_RevertWhen_ReleaseSecondTimeOnTerminal() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.confirmDelivery(id);
        vm.prank(artisan);
        escrow.release(id);

        // Second release on the now-terminal commission must revert.
        vm.prank(artisan);
        vm.expectRevert(CommissionEscrow.DeliveryNotConfirmed.selector);
        escrow.release(id);

        assertEq(address(escrow).balance, 0, "no double spending");
    }

    // ------------------------------------------------------------------
    // Refund / timeout path
    // ------------------------------------------------------------------

    function test_RevertWhen_RefundBeforeDeadline() public {
        uint256 id = _createDefault();

        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.DeadlineNotPassed.selector);
        escrow.refund(id);
    }

    function test_RefundAfterDeadline_ReturnsFundsToCollector() public {
        uint256 id = _createDefault();

        vm.warp(DEADLINE + 1);

        uint256 collectorBefore = collector.balance;
        vm.prank(collector);
        escrow.refund(id);

        assertEq(collector.balance, collectorBefore + AMOUNT, "collector not refunded");
        assertEq(address(escrow).balance, 0);
        assertEq(uint256(_statusOf(id)), uint256(CommissionEscrow.Status.Refunded));
    }

    function test_RevertWhen_RefundByNonCollector() public {
        uint256 id = _createDefault();

        vm.warp(DEADLINE + 1);
        vm.prank(artisan);
        vm.expectRevert(CommissionEscrow.NotCollector.selector);
        escrow.refund(id);
    }

    function test_RevertWhen_RefundAfterDeliveryConfirmed() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.confirmDelivery(id);

        vm.warp(DEADLINE + 1);
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.NotActive.selector);
        escrow.refund(id);
    }

    function test_RevertWhen_RefundSecondTimeOnTerminal() public {
        uint256 id = _createDefault();

        vm.warp(DEADLINE + 1);
        vm.prank(collector);
        escrow.refund(id);

        vm.warp(DEADLINE + 100);
        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.NotActive.selector);
        escrow.refund(id);

        assertEq(address(escrow).balance, 0, "no double payout");
    }

    // ------------------------------------------------------------------
    // Dispute path
    // ------------------------------------------------------------------

    function test_RaiseDispute_byCollectorAndArtisan() public {
        uint256 id = _createDefault();

        vm.prank(collector);
        escrow.raiseDispute(id);
        assertEq(uint256(_statusOf(id)), uint256(CommissionEscrow.Status.Disputed));

        // Create a second commission raised by the artisan.
        uint256 id2;
        vm.prank(collector);
        id2 = escrow.createCommission{value: AMOUNT}(artisan, arbiter, DEADLINE);
        vm.prank(artisan);
        escrow.raiseDispute(id2);
        assertEq(uint256(_statusOf(id2)), uint256(CommissionEscrow.Status.Disputed));
    }

    function test_RaiseDispute_afterDeliveryConfirmed() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.confirmDelivery(id);

        vm.prank(collector);
        escrow.raiseDispute(id);
        assertEq(uint256(_statusOf(id)), uint256(CommissionEscrow.Status.Disputed));
    }

    function test_RevertWhen_RaiseDisputeByStranger() public {
        uint256 id = _createDefault();

        vm.prank(stranger);
        vm.expectRevert(CommissionEscrow.NotParticipant.selector);
        escrow.raiseDispute(id);
    }

    function test_RevertWhen_RaiseDisputeOnTerminal() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.confirmDelivery(id);
        vm.prank(artisan);
        escrow.release(id);

        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.NotActive.selector);
        escrow.raiseDispute(id);
    }

    // --- resolveDispute access control ---

    function test_RevertWhen_CollectorResolvesDispute() public {
        uint256 id = _createDefault();

        vm.prank(collector);
        escrow.raiseDispute(id);

        vm.prank(collector);
        vm.expectRevert(CommissionEscrow.NotArbiter.selector);
        escrow.resolveDispute(id, true);
    }

    function test_RevertWhen_ArtisanResolvesDispute() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.raiseDispute(id);

        vm.prank(artisan);
        vm.expectRevert(CommissionEscrow.NotArbiter.selector);
        escrow.resolveDispute(id, true);
    }

    // --- resolveDispute payouts ---

    function test_ResolveDispute_paysArtisanWhenDecidedSo() public {
        uint256 id = _createDefault();

        vm.prank(collector);
        escrow.raiseDispute(id);

        uint256 artisanBefore = artisan.balance;
        vm.prank(arbiter);
        escrow.resolveDispute(id, true);

        assertEq(artisan.balance, artisanBefore + AMOUNT, "arbiter routed to artisan");
        assertEq(address(escrow).balance, 0);
        assertEq(uint256(_statusOf(id)), uint256(CommissionEscrow.Status.Released));
    }

    function test_ResolveDispute_refundsCollectorWhenDecidedSo() public {
        uint256 id = _createDefault();

        vm.prank(artisan);
        escrow.raiseDispute(id);

        uint256 collectorBefore = collector.balance;
        vm.prank(arbiter);
        escrow.resolveDispute(id, false);

        assertEq(collector.balance, collectorBefore + AMOUNT, "arbiter routed to collector");
        assertEq(address(escrow).balance, 0);
        assertEq(uint256(_statusOf(id)), uint256(CommissionEscrow.Status.Refunded));
    }

    function test_RevertWhen_ResolveDisputeNotDisputed() public {
        uint256 id = _createDefault();

        vm.prank(arbiter);
        vm.expectRevert(CommissionEscrow.NotActive.selector);
        escrow.resolveDispute(id, true);
    }

    function test_RevertWhen_ResolveDisputeSecondTime() public {
        uint256 id = _createDefault();

        vm.prank(collector);
        escrow.raiseDispute(id);
        vm.prank(arbiter);
        escrow.resolveDispute(id, true);

        // Contract balance already drained; a second resolution must revert.
        vm.prank(arbiter);
        vm.expectRevert(CommissionEscrow.NotActive.selector);
        escrow.resolveDispute(id, false);

        assertEq(address(escrow).balance, 0, "no double payout");
    }

    function _statusOf(uint256 id) internal view returns (CommissionEscrow.Status) {
        (,,,,, CommissionEscrow.Status status) = escrow.commissions(id);
        return status;
    }
}
