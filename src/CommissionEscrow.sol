// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title CommissionEscrow
/// @notice Locks a collector's payment on-chain at commission creation and
///         releases it to the artisan only after delivery is confirmed,
///         resolvable by a neutral arbiter, or refundable to the collector
///         if the deadline passes with no delivery.
contract CommissionEscrow is ReentrancyGuard {
    enum Status {
        Created,
        DeliveryConfirmed,
        Released,
        Refunded,
        Disputed
    }

    struct Commission {
        address payable collector;
        address payable artisan;
        address arbiter;
        uint256 deadline;
        uint256 amount;
        Status status;
    }

    Commission[] public commissions;

    event CommissionCreated(
        uint256 indexed id,
        address indexed collector,
        address indexed artisan,
        address arbiter,
        uint256 deadline,
        uint256 amount
    );
    event DeliveryConfirmed(uint256 indexed id, address artisan);
    event Released(uint256 indexed id, address artisan, uint256 amount);
    event Refunded(uint256 indexed id, address collector, uint256 amount);
    event Disputed(uint256 indexed id, address disputant);
    event DisputeResolved(uint256 indexed id, address recipient, uint256 amount);

    error CommissionNotFound(uint256 id);
    error ZeroValue();
    error InvalidAddress();
    error DeadlineMustBeFuture();
    error NotArtisan();
    error NotCollector();
    error NotArbiter();
    error NotParticipant();
    error DeliveryNotConfirmed();
    error DeadlineNotPassed();
    error NotActive();

    modifier onlyArtisan(uint256 id) {
        _exists(id);
        if (msg.sender != commissions[id].artisan) revert NotArtisan();
        _;
    }

    modifier onlyCollector(uint256 id) {
        _exists(id);
        if (msg.sender != commissions[id].collector) revert NotCollector();
        _;
    }

    modifier onlyArbiter(uint256 id) {
        _exists(id);
        if (msg.sender != commissions[id].arbiter) revert NotArbiter();
        _;
    }

    /// @notice Create a commission and lock the payment into this contract.
    /// @dev The stored amount comes exclusively from msg.value.
    function createCommission(address artisan, address arbiter, uint256 deadline)
        external
        payable
        nonReentrant
        returns (uint256 id)
    {
        if (msg.value == 0) revert ZeroValue();
        if (artisan == address(0) || arbiter == address(0)) revert InvalidAddress();
        if (artisan == msg.sender || arbiter == msg.sender || artisan == arbiter) revert InvalidAddress();
        if (deadline <= block.timestamp) revert DeadlineMustBeFuture();

        id = commissions.length;
        commissions.push(
            Commission({
                collector: payable(msg.sender),
                artisan: payable(artisan),
                arbiter: arbiter,
                deadline: deadline,
                amount: msg.value,
                status: Status.Created
            })
        );

        emit CommissionCreated(id, msg.sender, artisan, arbiter, deadline, msg.value);
    }

    /// @notice Artisan confirms that the piece has been delivered.
    function confirmDelivery(uint256 id) external onlyArtisan(id) {
        Commission storage c = commissions[id];
        if (c.status != Status.Created) revert NotActive();

        c.status = Status.DeliveryConfirmed;
        emit DeliveryConfirmed(id, msg.sender);
    }

    /// @notice Pays the artisan after delivery confirmation. Only reachable in
    ///         DeliveryConfirmed state (never from Created).
    function release(uint256 id) external nonReentrant onlyArtisan(id) {
        Commission storage c = commissions[id];
        if (c.status != Status.DeliveryConfirmed) revert DeliveryNotConfirmed();

        c.status = Status.Released;
        uint256 amount = c.amount;

        (bool ok,) = c.artisan.call{value: amount}("");
        if (!ok) revert DeliveryNotConfirmed();

        emit Released(id, c.artisan, amount);
    }

    /// @notice Collector withdraws after the deadline if delivery was never confirmed.
    function refund(uint256 id) external nonReentrant onlyCollector(id) {
        Commission storage c = commissions[id];
        if (c.status != Status.Created) revert NotActive();
        if (block.timestamp <= c.deadline) revert DeadlineNotPassed();

        c.status = Status.Refunded;
        uint256 amount = c.amount;

        (bool ok,) = c.collector.call{value: amount}("");
        if (!ok) revert NotActive();

        emit Refunded(id, c.collector, amount);
    }

    /// @notice Either party may flag a dispute while the commission is active.
    function raiseDispute(uint256 id) external {
        _exists(id);
        Commission storage c = commissions[id];
        if (msg.sender != c.collector && msg.sender != c.artisan) revert NotParticipant();
        if (c.status != Status.Created && c.status != Status.DeliveryConfirmed) revert NotActive();

        c.status = Status.Disputed;
        emit Disputed(id, msg.sender);
    }

    /// @notice Only the arbiter may resolve a dispute, routing funds to either side.
    function resolveDispute(uint256 id, bool payArtisan) external nonReentrant onlyArbiter(id) {
        Commission storage c = commissions[id];
        if (c.status != Status.Disputed) revert NotActive();

        address payable recipient = c.collector;
        if (payArtisan) {
            recipient = c.artisan;
            c.status = Status.Released;
        } else {
            c.status = Status.Refunded;
        }

        uint256 amount = c.amount;
        (bool ok,) = recipient.call{value: amount}("");
        if (!ok) revert NotActive();

        emit DisputeResolved(id, recipient, amount);
    }

    function _exists(uint256 id) internal view {
        if (id >= commissions.length) revert CommissionNotFound(id);
    }
}
