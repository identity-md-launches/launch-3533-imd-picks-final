// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @dev The ERC-20 surface used on IMD (OpenZeppelin v5 ERC20 / LayerZero OFT, 18 decimals, no burn function).
interface IImdToken {
    function balanceOf(address) external view returns (uint256);
    function allowance(address owner, address spender) external view returns (uint256);
}

/// @dev The IdentityMD Intake v2 surface used (Sourcify-verified source at 0xa43e…de82, `src/Intake.sol`).
interface IImdIntake {
    struct Callback {
        address target;
        bytes4 selector;
    }

    function priceOf(bytes32 action, address asset) external view returns (uint256);
    function request(bytes32 action, bytes calldata body, Callback calldata callback, address asset, uint256 amount)
        external
        payable
        returns (bytes32 requestId);
    function requests(bytes32 requestId)
        external
        view
        returns (address payer, address callbackTarget, bytes4 callbackSelector, bool completed);
}

/// @title IMD PICKS atomic checkout (V14)
/// @notice One customer transaction buys one genuine Swarm job and pays every share of the price, or nothing happens.
///
///   1-4 events:   1.0 IMD = Swarm 0.5 + burn 0.25 + developer 1 0.125 + developer 2 0.125
///   5-9 events:   1.5 IMD = Swarm 0.5 + burn 0.50 + developer 1 0.250 + developer 2 0.250
///   10-14 events: 2.0 IMD = Swarm 0.5 + burn 0.75 + developer 1 0.375 + developer 2 0.375
///
/// `buy` pulls exactly the tier price from the customer, calls the IdentityMD Intake's own `request` for the
/// job.open (version job-1) action with exactly 0.5 IMD (the Intake forwards it to its Swarm treasury and emits `Requested`
/// with the job body), sends the burn share to the dead address and each developer reward to its wallet, records the
/// Intake request id against the customer, and emits `Purchased`. Any failed step reverts the whole transaction, so a
/// customer is either charged the full tier price with a live Swarm job, or charged nothing.
///
/// There is no owner, admin, verifier, keeper, pause, upgrade, setter, withdraw or payable function, and no constructor
/// argument. Token, Intake, action, recipients and amounts are compile-time constants. The contract never holds IMD
/// between transactions (checked at the end of every `buy`). The Swarm delivers through the Intake's `complete`, which
/// emits `Completed(requestId, status, resultHash, uri, delivered)`; this contract asks for no callback, so nothing
/// the Intake or the Swarm does afterwards can move funds or change state here.
///
/// Duplicate charges: the customer names a `clientOrderId` (the site derives it from the selected events). A second
/// `buy` from the same wallet with the same id reverts with `AlreadyPurchased(requestId)` and charges nothing, so a
/// resent, replayed or double-clicked payment can never pay twice for the same selection.
///
/// Refunds: there are none. Every share is paid in the same transaction as the Swarm request; if the Swarm later
/// refuses or never delivers, nothing can be returned by this contract (disclosed before payment on the site).
contract ImdPicksCheckout {
    IImdToken public constant IMD = IImdToken(0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7);
    IImdIntake public constant INTAKE = IImdIntake(0xa43e6F75ee006411F79Ac1C84120606C2330DE82);
    /// @dev IMD has no burn()/burnFrom() and reverts on transfer to address(0); the dead address has no key.
    address public constant BURN = 0x000000000000000000000000000000000000dEaD;
    address public constant WALLET_1 = 0x83027AD9d0D5374335086c539dADD1db983441B0;
    address public constant WALLET_2 = 0xA02c46e76283677Ca4cB7cf152474477C0f40A88;
    /// @dev The action string (job.open, version job-1) right-padded to 32 bytes: the Intake action the original 14-fight UFC report was bought with.
    bytes32 public constant ACTION = "job.open@job-1";

    uint256 public constant PRICE_TIER_1 = 1e18;
    uint256 public constant PRICE_TIER_2 = 15e17;
    uint256 public constant PRICE_TIER_3 = 2e18;
    uint256 public constant SWARM_SHARE = 5e17;
    uint256 public constant MAX_EVENTS = 14;
    uint256 public constant MAX_BODY_BYTES = 16_384; // the Intake's own limit
    uint256 public constant VERSION = 14;

    struct Order {
        address customer; // the wallet that paid; the job's owner for recovery
        uint8 events;
        uint40 paidAt;
        uint96 price;
        bytes32 clientOrderId;
        bytes32 bodyHash; // keccak256 of the job body sent to the Intake
    }

    /// @notice Intake request id => order.
    mapping(bytes32 requestId => Order) public orders;
    /// @notice customer => clientOrderId => Intake request id (0 if not bought).
    mapping(address customer => mapping(bytes32 clientOrderId => bytes32 requestId)) public requestOf;
    mapping(address customer => bytes32[] requestIds) private _byCustomer;

    uint256 public totalOrders;
    uint256 public totalPaid;
    uint256 public totalSwarm;
    uint256 public totalBurned;
    uint256 public totalWallet1;
    uint256 public totalWallet2;

    uint256 private _locked = 1;

    event Purchased(
        bytes32 indexed requestId,
        address indexed customer,
        bytes32 indexed clientOrderId,
        uint8 events,
        uint256 price,
        uint256 swarm,
        uint256 burn,
        uint256 wallet1,
        uint256 wallet2,
        bytes32 bodyHash
    );

    error BadEventCount(uint256 events);
    error BadBody(uint256 length);
    error ZeroClientOrderId();
    error PriceMismatch(uint256 expected, uint256 price);
    error AlreadyPurchased(bytes32 requestId);
    error IntakePrice(uint256 price);
    error IntakeRecord(bytes32 requestId);
    error TokenCall(address to, uint256 amount);
    error Residue(uint256 balanceBefore, uint256 balanceAfter);
    error Reentrancy();

    modifier nonReentrant() {
        if (_locked != 1) revert Reentrancy();
        _locked = 2;
        _;
        _locked = 1;
    }

    /// @notice The tier price in IMD wei for an event count (1-14); reverts outside that range.
    function priceFor(uint256 events) public pure returns (uint256) {
        if (events == 0 || events > MAX_EVENTS) revert BadEventCount(events);
        return events >= 10 ? PRICE_TIER_3 : events >= 5 ? PRICE_TIER_2 : PRICE_TIER_1;
    }

    /// @notice The exact split of a tier price: Swarm 0.5, then the remainder 50% burn, 25% each developer.
    function splitOf(uint256 price) public pure returns (uint256 swarm, uint256 burn, uint256 wallet1, uint256 wallet2) {
        swarm = SWARM_SHARE;
        uint256 rest = price - SWARM_SHARE;
        burn = rest / 2;
        wallet1 = rest / 4;
        wallet2 = rest - burn - wallet1;
    }

    /// @notice Buy one Swarm analysis of `events` events. The caller must have approved this contract for the price.
    /// @param clientOrderId Non-zero id of this selection, unique per customer; reused ids revert.
    /// @param events Number of events in the job body (1-14).
    /// @param expectedPrice The price the customer saw; must equal `priceFor(events)`.
    /// @param body The job body for the Swarm (UTF-8 text, 1-16,384 bytes), emitted by the Intake in `Requested`.
    function buy(bytes32 clientOrderId, uint8 events, uint256 expectedPrice, bytes calldata body)
        external
        nonReentrant
        returns (bytes32 requestId)
    {
        uint256 price = priceFor(events);
        if (expectedPrice != price) revert PriceMismatch(expectedPrice, price);
        if (clientOrderId == bytes32(0)) revert ZeroClientOrderId();
        if (body.length == 0 || body.length > MAX_BODY_BYTES) revert BadBody(body.length);
        bytes32 prior = requestOf[msg.sender][clientOrderId];
        if (prior != bytes32(0)) revert AlreadyPurchased(prior);
        uint256 intakePrice = INTAKE.priceOf(ACTION, address(IMD));
        if (intakePrice == 0 || intakePrice > SWARM_SHARE) revert IntakePrice(intakePrice);

        requestId = _settle(price, body);
        _record(requestId, events, price, clientOrderId, keccak256(body));
    }

    /// @dev Pulls the price, buys the Intake job with the Swarm share and pays burn and both developers, or reverts.
    function _settle(uint256 price, bytes calldata body) private returns (bytes32 requestId) {
        uint256 before = IMD.balanceOf(address(this));
        _call(abi.encodeWithSelector(0x23b872dd, msg.sender, address(this), price), address(this), price); // transferFrom
        if (IMD.balanceOf(address(this)) != before + price) revert Residue(before, IMD.balanceOf(address(this)));

        (uint256 swarm, uint256 burn, uint256 w1, uint256 w2) = splitOf(price);
        _call(abi.encodeWithSelector(0x095ea7b3, address(INTAKE), swarm), address(INTAKE), swarm); // approve
        requestId = INTAKE.request(ACTION, body, IImdIntake.Callback(address(0), bytes4(0)), address(IMD), swarm);
        (address payer,,, bool completed) = INTAKE.requests(requestId);
        if (requestId == bytes32(0) || payer != address(this) || completed || orders[requestId].customer != address(0)) {
            revert IntakeRecord(requestId);
        }
        if (IMD.allowance(address(this), address(INTAKE)) != 0) revert TokenCall(address(INTAKE), swarm);

        _call(abi.encodeWithSelector(0xa9059cbb, BURN, burn), BURN, burn); // transfer
        _call(abi.encodeWithSelector(0xa9059cbb, WALLET_1, w1), WALLET_1, w1);
        _call(abi.encodeWithSelector(0xa9059cbb, WALLET_2, w2), WALLET_2, w2);
        uint256 afterBal = IMD.balanceOf(address(this));
        if (afterBal != before) revert Residue(before, afterBal);
    }

    function _record(bytes32 requestId, uint8 events, uint256 price, bytes32 clientOrderId, bytes32 bodyHash) private {
        (uint256 swarm, uint256 burn, uint256 w1, uint256 w2) = splitOf(price);
        orders[requestId] = Order(msg.sender, events, uint40(block.timestamp), uint96(price), clientOrderId, bodyHash);
        requestOf[msg.sender][clientOrderId] = requestId;
        _byCustomer[msg.sender].push(requestId);
        totalOrders += 1;
        totalPaid += price;
        totalSwarm += swarm;
        totalBurned += burn;
        totalWallet1 += w1;
        totalWallet2 += w2;
        emit Purchased(requestId, msg.sender, clientOrderId, events, price, swarm, burn, w1, w2, bodyHash);
    }

    /// @notice How many orders a customer has (for recovery on any device, without event logs).
    function orderCount(address customer) external view returns (uint256) {
        return _byCustomer[customer].length;
    }

    /// @notice A page of a customer's Intake request ids, oldest first.
    function orderIdsOf(address customer, uint256 start, uint256 count) external view returns (bytes32[] memory ids) {
        bytes32[] storage all = _byCustomer[customer];
        uint256 end = start + count > all.length ? all.length : start + count;
        if (start >= end) return new bytes32[](0);
        ids = new bytes32[](end - start);
        for (uint256 i = start; i < end; ++i) ids[i - start] = all[i];
    }

    /// @notice Everything the site checks before asking for a signature.
    function quote(address customer, uint8 events)
        external
        view
        returns (uint256 price, uint256 intakePrice, uint256 balance, uint256 allowance_)
    {
        price = priceFor(events);
        intakePrice = INTAKE.priceOf(ACTION, address(IMD));
        balance = IMD.balanceOf(customer);
        allowance_ = IMD.allowance(customer, address(this));
    }

    function _call(bytes memory data, address to, uint256 amount) private {
        (bool ok, bytes memory ret) = address(IMD).call(data);
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool))) || (ret.length == 0 && address(IMD).code.length == 0)) {
            revert TokenCall(to, amount);
        }
    }
}
