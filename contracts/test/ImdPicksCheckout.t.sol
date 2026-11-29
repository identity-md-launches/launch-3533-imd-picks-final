// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ImdPicksCheckout} from "../src/ImdPicksCheckout.sol";

/// Self-contained (no forge-std): the cheatcodes used here.
interface CVm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function etch(address, bytes calldata) external;
    function prank(address) external;
    function startPrank(address) external;
    function stopPrank() external;
    function expectRevert(bytes calldata) external;
    function expectRevert(bytes4) external;
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function envOr(string calldata, string calldata) external view returns (string memory);
    function createSelectFork(string calldata) external returns (uint256);
    function skip(bool) external;
    function warp(uint256) external;
    function deal(address, uint256) external;
}

/// OpenZeppelin-v5-shaped ERC-20 with switches for hostile behaviour.
contract CToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public feeBps;
    address public blocked;
    address public hookTarget;
    bytes public hookData;
    bool public hookRan;
    bool public hookOk;

    error ERC20InvalidReceiver(address);
    error ERC20InsufficientBalance(address, uint256, uint256);
    error ERC20InsufficientAllowance(address, uint256, uint256);

    function mint(address to, uint256 v) external { balanceOf[to] += v; }
    function setFee(uint256 b) external { feeBps = b; }
    function setBlocked(address a) external { blocked = a; }
    function setHook(address t, bytes calldata d) external { hookTarget = t; hookData = d; }

    function approve(address s, uint256 v) external returns (bool) { allowance[msg.sender][s] = v; return true; }
    function transfer(address to, uint256 v) external returns (bool) { _move(msg.sender, to, v); return true; }

    function transferFrom(address f, address to, uint256 v) external returns (bool) {
        uint256 a = allowance[f][msg.sender];
        if (a < v) revert ERC20InsufficientAllowance(msg.sender, a, v);
        if (a != type(uint256).max) allowance[f][msg.sender] = a - v;
        _move(f, to, v);
        return true;
    }

    function _move(address f, address to, uint256 v) internal {
        if (to == address(0) || to == blocked) revert ERC20InvalidReceiver(to);
        uint256 b = balanceOf[f];
        if (b < v) revert ERC20InsufficientBalance(f, b, v);
        uint256 fee = (v * feeBps) / 10_000;
        balanceOf[f] = b - v;
        balanceOf[to] += v - fee;
        if (hookTarget != address(0)) {
            address t = hookTarget;
            hookTarget = address(0);
            hookRan = true;
            (hookOk,) = t.call(hookData);
        }
    }
}

/// The request/complete logic of the Sourcify-verified Intake v2 (src/Intake.sol), line for line for the ERC-20 path.
contract CIntake {
    struct Callback { address target; bytes4 selector; }
    struct Request { address payer; address callbackTarget; bytes4 callbackSelector; bool completed; }

    error ActionNotSold(bytes32 action, address asset);
    error PriceNotMet(uint256 price, uint256 amount);
    error EmptyBody();
    error BodyTooLong(uint256 length);
    error NotWriter();
    error UnknownRequest(bytes32);
    error AlreadyCompleted(bytes32);

    event Requested(bytes32 indexed requestId, address indexed payer, bytes32 indexed action, bytes body, address callbackTarget, bytes4 callbackSelector, address asset, uint256 amount);
    event Completed(bytes32 indexed requestId, uint8 status, bytes32 resultHash, string uri, bool delivered);

    address public payTo;
    address public writer;
    uint256 public nonce;
    bool public broken;
    mapping(bytes32 => mapping(address => uint256)) public priceOf;
    mapping(bytes32 => Request) public requests;

    function init(address p, address w) external { payTo = p; writer = w; }
    function setPrice(bytes32 a, address t, uint256 v) external { priceOf[a][t] = v; }
    function setBroken(bool b) external { broken = b; }

    function request(bytes32 action, bytes calldata body, Callback calldata cb, address asset, uint256 amount) external payable returns (bytes32 requestId) {
        require(!broken, "intake down");
        uint256 price = priceOf[action][asset];
        if (price == 0) revert ActionNotSold(action, asset);
        if (amount < price) revert PriceNotMet(price, amount);
        if (body.length == 0) revert EmptyBody();
        if (body.length > 16_384) revert BodyTooLong(body.length);
        requestId = keccak256(abi.encode(block.chainid, address(this), ++nonce));
        requests[requestId] = Request(msg.sender, cb.target, cb.selector, false);
        (bool ok, bytes memory ret) = asset.call(abi.encodeWithSignature("transferFrom(address,address,uint256)", msg.sender, payTo, amount));
        require(ok && (ret.length == 0 || abi.decode(ret, (bool))), "SafeERC20FailedOperation");
        emit Requested(requestId, msg.sender, action, body, cb.target, cb.selector, asset, amount);
    }

    function complete(bytes32 requestId, uint8 status, bytes32 resultHash, string calldata uri, bytes calldata) external {
        if (msg.sender != writer) revert NotWriter();
        Request storage s = requests[requestId];
        if (s.payer == address(0)) revert UnknownRequest(requestId);
        if (s.completed) revert AlreadyCompleted(requestId);
        s.completed = true;
        emit Completed(requestId, status, resultHash, uri, false); // callbackTarget is 0 for this checkout
    }
}

interface IRealIntake {
    function writer() external view returns (address);
    function payTo() external view returns (address);
    function priceOf(bytes32, address) external view returns (uint256);
    function requests(bytes32) external view returns (address, address, bytes4, bool);
    function complete(bytes32, uint8, bytes32, string calldata, bytes calldata) external;
}

interface IRealToken {
    function balanceOf(address) external view returns (uint256);
    function approve(address, uint256) external returns (bool);
    function transfer(address, uint256) external returns (bool);
    function decimals() external view returns (uint8);
}

contract ImdPicksCheckoutTest {
    CVm constant vm = CVm(address(uint160(uint256(keccak256("hevm cheat code")))));
    address constant IMD = 0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7;
    address constant INTAKE_ADDR = 0xa43e6F75ee006411F79Ac1C84120606C2330DE82;
    address constant BURN = 0x000000000000000000000000000000000000dEaD;
    address constant W1 = 0x83027AD9d0D5374335086c539dADD1db983441B0;
    address constant W2 = 0xA02c46e76283677Ca4cB7cf152474477C0f40A88;
    address constant TREASURY = address(0x7EA5);
    address constant WRITER = address(0x5A1);
    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);
    bytes32 constant ACTION = "job.open@job-1";
    /// Arachnid's deterministic deployment proxy (present on Ethereum Mainnet) and the salt the instructions use.
    address constant CREATE2_PROXY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    bytes32 constant SALT = "imd-picks.checkout.v14";

    ImdPicksCheckout c;
    CToken t;
    CIntake intake;

    function assertEq(uint256 a, uint256 b, string memory w) internal pure { require(a == b, w); }
    function assertTrue(bool x, string memory w) internal pure { require(x, w); }

    function setUp() public {
        vm.etch(IMD, address(new CToken()).code);
        vm.etch(INTAKE_ADDR, address(new CIntake()).code);
        t = CToken(IMD);
        intake = CIntake(INTAKE_ADDR);
        intake.init(TREASURY, WRITER);
        intake.setPrice(ACTION, IMD, 5e17);
        c = new ImdPicksCheckout();
        t.mint(ALICE, 100e18);
        t.mint(BOB, 100e18);
        vm.prank(ALICE);
        t.approve(address(c), type(uint256).max);
        vm.prank(BOB);
        t.approve(address(c), type(uint256).max);
    }

    function body(uint256 n) internal pure returns (bytes memory) {
        return abi.encodePacked("IMD PICKS job: analyse ", bytes1(uint8(48 + n % 10)), " events");
    }

    function _buy(address who, bytes32 id, uint8 n) internal returns (bytes32 r) {
        uint256 p = c.priceFor(n);
        vm.prank(who);
        r = c.buy(id, n, p, body(n));
    }

    // ------------------------------------------------------------ pricing

    function test_priceTiers() public view {
        for (uint256 n = 1; n <= 14; n++) {
            uint256 p = c.priceFor(n);
            uint256 want = n <= 4 ? 1e18 : n <= 9 ? 15e17 : 2e18;
            assertEq(p, want, "tier price");
            (uint256 s, uint256 b, uint256 a, uint256 d) = c.splitOf(p);
            assertEq(s + b + a + d, p, "split sums to price");
            assertEq(s, 5e17, "swarm 0.5");
            assertEq(a, d, "developers equal");
        }
        (, uint256 b1, uint256 w11, uint256 w21) = c.splitOf(1e18);
        assertEq(b1, 25e16, "t1 burn"); assertEq(w11, 125e15, "t1 w1"); assertEq(w21, 125e15, "t1 w2");
        (, uint256 b2, uint256 w12, uint256 w22) = c.splitOf(15e17);
        assertEq(b2, 5e17, "t2 burn"); assertEq(w12, 25e16, "t2 w1"); assertEq(w22, 25e16, "t2 w2");
        (, uint256 b3, uint256 w13, uint256 w23) = c.splitOf(2e18);
        assertEq(b3, 75e16, "t3 burn"); assertEq(w13, 375e15, "t3 w1"); assertEq(w23, 375e15, "t3 w2");
    }

    function test_priceOutOfRangeReverts() public {
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.BadEventCount.selector, 0));
        c.priceFor(0);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.BadEventCount.selector, 15));
        c.priceFor(15);
    }

    // ------------------------------------------------------------ the happy path, every count

    function test_buyEveryCountPaysExactSplitAndCreatesJob() public {
        for (uint8 n = 1; n <= 14; n++) _checkOne(n);
        assertEq(c.orderCount(ALICE), 14, "count");
        assertEq(c.totalOrders(), 14, "totalOrders");
        assertEq(c.totalPaid(), c.totalSwarm() + c.totalBurned() + c.totalWallet1() + c.totalWallet2(), "accounting");
        assertEq(c.totalSwarm(), 14 * 5e17, "swarm total");
        bytes32[] memory ids = c.orderIdsOf(ALICE, 10, 10);
        assertEq(ids.length, 4, "page clipped");
        assertTrue(ids[3] == c.requestOf(ALICE, bytes32(uint256(14))), "page order");
        assertEq(c.orderIdsOf(ALICE, 20, 5).length, 0, "empty page");
        assertEq(c.orderCount(BOB), 0, "bob none");
    }

    function _checkOne(uint8 n) internal {
        uint256 p = c.priceFor(n);
        (uint256 s, uint256 b, uint256 a, uint256 d) = c.splitOf(p);
        uint256[5] memory pre = [t.balanceOf(ALICE), t.balanceOf(TREASURY), t.balanceOf(BURN), t.balanceOf(W1), t.balanceOf(W2)];
        uint256 nonceBefore = intake.nonce();
        vm.recordLogs();
        bytes32 r = _buy(ALICE, bytes32(uint256(n)), n);
        CVm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(pre[0] - t.balanceOf(ALICE), p, "customer charged exactly the tier price");
        assertEq(t.balanceOf(TREASURY) - pre[1], s, "swarm treasury +0.5");
        assertEq(t.balanceOf(BURN) - pre[2], b, "burn");
        assertEq(t.balanceOf(W1) - pre[3], a, "wallet 1");
        assertEq(t.balanceOf(W2) - pre[4], d, "wallet 2");
        assertEq(t.balanceOf(address(c)), 0, "checkout holds nothing");
        assertEq(intake.nonce(), nonceBefore + 1, "exactly one Intake job");
        _checkRecord(r, n, p);
        _checkLogs(logs, r);
    }

    function _checkRecord(bytes32 r, uint8 n, uint256 p) internal view {
        {
            (address payer, address cbT, bytes4 cbS, bool done) = intake.requests(r);
            assertTrue(payer == address(c) && cbT == address(0) && cbS == bytes4(0) && !done, "intake record");
        }
        {
            (address cust, uint8 ev,,,,) = c.orders(r);
            assertTrue(cust == ALICE && ev == n, "order customer");
        }
        {
            (,, uint40 at, uint96 price,,) = c.orders(r);
            assertTrue(at == block.timestamp && price == p, "order price");
        }
        {
            (,,,, bytes32 cid, bytes32 bh) = c.orders(r);
            assertTrue(cid == bytes32(uint256(n)) && bh == keccak256(body(n)), "order ids");
        }
        assertTrue(c.requestOf(ALICE, bytes32(uint256(n))) == r, "requestOf");
    }

    function _checkLogs(CVm.Log[] memory logs, bytes32 r) internal view {
        bool sawRequested;
        bool sawPurchased;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == INTAKE_ADDR && logs[i].topics[0] == CIntake.Requested.selector) {
                sawRequested = logs[i].topics[1] == r && address(uint160(uint256(logs[i].topics[2]))) == address(c) && logs[i].topics[3] == ACTION;
            }
            if (logs[i].emitter == address(c) && logs[i].topics[0] == ImdPicksCheckout.Purchased.selector) {
                sawPurchased = logs[i].topics[1] == r && address(uint160(uint256(logs[i].topics[2]))) == ALICE;
            }
        }
        assertTrue(sawRequested && sawPurchased, "events");
    }

    // ------------------------------------------------------------ duplicates and inputs

    function test_duplicateClientOrderIdRevertsAndChargesNothing() public {
        bytes32 r = _buy(ALICE, "sel-1", 3);
        uint256 bal = t.balanceOf(ALICE);
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.AlreadyPurchased.selector, r));
        c.buy("sel-1", 3, 1e18, body(3));
        assertEq(t.balanceOf(ALICE), bal, "no second charge");
        assertEq(intake.nonce(), 1, "no second job");
        // A different wallet may buy the same selection id: ownership is per wallet.
        bytes32 r2 = _buy(BOB, "sel-1", 3);
        assertTrue(r2 != r, "separate job");
    }

    function test_inputChecksRevert() public {
        vm.startPrank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.PriceMismatch.selector, 1e18, 15e17));
        c.buy("x", 5, 1e18, body(5));
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.BadEventCount.selector, 15));
        c.buy("x", 15, 2e18, body(1));
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.BadEventCount.selector, 0));
        c.buy("x", 0, 1e18, body(1));
        vm.expectRevert(ImdPicksCheckout.ZeroClientOrderId.selector);
        c.buy(bytes32(0), 1, 1e18, body(1));
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.BadBody.selector, 0));
        c.buy("x", 1, 1e18, "");
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.BadBody.selector, 16_385));
        c.buy("x", 1, 1e18, new bytes(16_385));
        vm.stopPrank();
        assertEq(t.balanceOf(ALICE), 100e18, "nothing charged");
        _buyBody(new bytes(16_384)); // the Intake's maximum is accepted
    }

    function _buyBody(bytes memory b) internal {
        vm.prank(ALICE);
        c.buy("max", 1, 1e18, b);
    }

    // ------------------------------------------------------------ atomicity

    function test_intakePriceChangeRevertsAndChargesNothing() public {
        intake.setPrice(ACTION, IMD, 6e17);
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.IntakePrice.selector, 6e17));
        c.buy("a", 1, 1e18, body(1));
        intake.setPrice(ACTION, IMD, 0);
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.IntakePrice.selector, 0));
        c.buy("a", 1, 1e18, body(1));
        assertEq(t.balanceOf(ALICE), 100e18, "nothing charged");
    }

    function test_intakeFailureRevertsEverything() public {
        intake.setBroken(true);
        vm.prank(ALICE);
        vm.expectRevert(bytes("intake down"));
        c.buy("a", 12, 2e18, body(2));
        assertEq(t.balanceOf(ALICE), 100e18, "nothing charged");
        assertEq(t.balanceOf(BURN) + t.balanceOf(W1) + t.balanceOf(W2) + t.balanceOf(TREASURY), 0, "nothing paid out");
        assertEq(c.orderCount(ALICE), 0, "no order");
    }

    function test_failedBurnOrRewardRevertsEverything() public {
        address[3] memory sinks = [BURN, W1, W2];
        uint256[3] memory amounts = [uint256(5e17), 25e16, 25e16];
        for (uint256 i; i < 3; i++) {
            t.setBlocked(sinks[i]);
            vm.prank(ALICE);
            vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.TokenCall.selector, sinks[i], amounts[i]));
            c.buy("a", 7, 15e17, body(7));
            assertEq(t.balanceOf(ALICE), 100e18, "nothing charged");
            assertEq(intake.nonce(), 0, "the Swarm job was rolled back too");
            assertEq(t.balanceOf(TREASURY), 0, "no swarm payment");
        }
    }

    function test_missingAllowanceOrBalanceReverts() public {
        address carol = address(0xCA201);
        t.mint(carol, 1e18);
        vm.prank(carol);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.TokenCall.selector, address(c), 1e18));
        c.buy("a", 1, 1e18, body(1));
        vm.prank(carol);
        t.approve(address(c), 2e18);
        vm.prank(carol);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.TokenCall.selector, address(c), 2e18));
        c.buy("a", 10, 2e18, body(1));
        assertEq(t.balanceOf(carol), 1e18, "nothing charged");
    }

    function test_feeOnTransferTokenRejected() public {
        t.setFee(100);
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.Residue.selector, 0, 99e16));
        c.buy("a", 1, 1e18, body(1));
    }

    function test_reentrancyBlocked() public {
        // A token hook re-enters buy() during the first transfer: the inner call fails, the outer order completes once.
        t.setHook(address(c), abi.encodeCall(ImdPicksCheckout.buy, (bytes32("inner"), 1, 1e18, body(1))));
        _buy(ALICE, "outer", 1);
        assertTrue(t.hookRan() && !t.hookOk(), "re-entry refused");
        assertEq(c.totalOrders(), 1, "one order");
        assertEq(t.balanceOf(ALICE), 99e18, "one charge");
    }

    function test_strayIMDDoesNotBreakOrMove() public {
        t.mint(address(c), 3e18); // someone sends IMD to the contract by mistake
        _buy(ALICE, "a", 1);
        assertEq(t.balanceOf(address(c)), 3e18, "untouched; no function can move it");
        assertEq(t.balanceOf(ALICE), 99e18, "exact charge");
    }

    function test_noEtherNoOwnerSurface() public {
        (bool ok,) = address(c).call{value: 1}("");
        assertTrue(!ok, "rejects ETH");
        (ok,) = address(c).call(abi.encodeWithSignature("owner()"));
        assertTrue(!ok, "no owner");
        (ok,) = address(c).call(abi.encodeWithSignature("withdraw(address,uint256)", ALICE, 1));
        assertTrue(!ok, "no withdraw");
    }

    // ------------------------------------------------------------ delivery and recovery (simulated Swarm writer)

    function test_deliveryIsReadableAndChangesNothingHere() public {
        bytes32 r = _buy(ALICE, "ufc-14", 14);
        vm.recordLogs();
        vm.prank(WRITER);
        intake.complete(r, 0, keccak256("report"), "ipfs://bafyreport", "");
        CVm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "only the Intake's Completed");
        (,,, bool done) = intake.requests(r);
        assertTrue(done, "completed");
        (address cust,,,,,) = c.orders(r);
        assertTrue(cust == ALICE, "ownership kept for recovery");
        assertTrue(c.orderIdsOf(ALICE, 0, 1)[0] == r, "recoverable from storage on any device");
        vm.prank(WRITER);
        vm.expectRevert(abi.encodeWithSelector(CIntake.AlreadyCompleted.selector, r));
        intake.complete(r, 0, keccak256("other"), "ipfs://x", "");
    }

    function testFuzz_splitConserves(uint8 n, uint8 who) public {
        n = uint8(1 + (uint256(n) % 14));
        address a = who % 2 == 0 ? ALICE : BOB;
        uint256 before = t.balanceOf(a);
        _buy(a, keccak256(abi.encode(n, who)), n);
        assertEq(before - t.balanceOf(a), c.priceFor(n), "charge");
        assertEq(t.balanceOf(TREASURY) + t.balanceOf(BURN) + t.balanceOf(W1) + t.balanceOf(W2), c.priceFor(n), "conserved");
    }

    // ------------------------------------------------------------ Ethereum Mainnet fork: real IMD, real Intake v2

    function _fork() internal returns (bool) {
        string memory url = vm.envOr("FORK_URL", string(""));
        if (bytes(url).length == 0) { vm.skip(true); return false; }
        vm.createSelectFork(url);
        return true;
    }

    function test_fork_realIntakeJobAndSplit() public {
        if (!_fork()) return;
        IRealIntake I = IRealIntake(INTAKE_ADDR);
        IRealToken T = IRealToken(IMD);
        assertEq(T.decimals(), 18, "IMD decimals");
        assertEq(I.priceOf(ACTION, IMD), 5e17, "Intake price 0.5 IMD for job.open@job-1");
        address treasury = I.payTo();
        ImdPicksCheckout k = new ImdPicksCheckout();
        address cust = address(0xC057);
        vm.prank(treasury); // fund the test customer from the treasury's own balance (fork only)
        T.transfer(cust, 10e18);
        vm.prank(cust);
        T.approve(address(k), 10e18);
        uint256[4] memory pre = [T.balanceOf(treasury), T.balanceOf(BURN), T.balanceOf(W1), T.balanceOf(W2)];
        bytes memory b = bytes("IMD PICKS fork test: 14 UFC events (fork only, never broadcast)");
        vm.prank(cust);
        bytes32 r = k.buy("fork-14", 14, 2e18, b);
        assertEq(T.balanceOf(cust), 8e18, "charged 2 IMD");
        assertEq(T.balanceOf(treasury) - pre[0], 5e17, "treasury +0.5");
        assertEq(T.balanceOf(BURN) - pre[1], 75e16, "burn +0.75");
        assertEq(T.balanceOf(W1) - pre[2], 375e15, "w1 +0.375");
        assertEq(T.balanceOf(W2) - pre[3], 375e15, "w2 +0.375");
        (address payer,,, bool done) = I.requests(r);
        assertTrue(payer == address(k) && !done, "real Intake recorded the job");
        vm.prank(I.writer());
        I.complete(r, 0, keccak256("fork report"), "ipfs://fork", "");
        (,,, done) = I.requests(r);
        assertTrue(done, "real writer can complete it; no callback needed");
        vm.prank(cust);
        vm.expectRevert(abi.encodeWithSelector(ImdPicksCheckout.AlreadyPurchased.selector, r));
        k.buy("fork-14", 14, 2e18, b);
    }

    function test_fork_deterministicDeployment() public {
        if (!_fork()) return;
        bytes memory init = type(ImdPicksCheckout).creationCode;
        address predicted = address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), CREATE2_PROXY, SALT, keccak256(init))))));
        assertTrue(CREATE2_PROXY.code.length > 0, "proxy present on Mainnet");
        (bool ok, bytes memory ret) = CREATE2_PROXY.call(abi.encodePacked(SALT, init));
        assertTrue(ok && ret.length == 20 && address(bytes20(ret)) == predicted, "deployed at the predicted address");
        assertTrue(keccak256(predicted.code) == keccak256(address(new ImdPicksCheckout()).code), "same runtime code");
    }
}
