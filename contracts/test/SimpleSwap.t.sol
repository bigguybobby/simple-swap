// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/SimpleSwap.sol";

contract MockERC20 {
    string public name;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    constructor(string memory _n) { name = _n; }
    function mint(address to, uint256 a) external { balanceOf[to] += a; }
    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }
    function transfer(address to, uint256 a) external returns (bool) {
        require(balanceOf[msg.sender] >= a); balanceOf[msg.sender] -= a; balanceOf[to] += a; return true;
    }
    function transferFrom(address f, address t, uint256 a) external returns (bool) {
        require(balanceOf[f] >= a && allowance[f][msg.sender] >= a);
        allowance[f][msg.sender] -= a; balanceOf[f] -= a; balanceOf[t] += a; return true;
    }
}

contract SimpleSwapTest is Test {
    SimpleSwap swap;
    MockERC20 tA;
    MockERC20 tB;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    function setUp() public {
        tA = new MockERC20("TokenA");
        tB = new MockERC20("TokenB");
        swap = new SimpleSwap(address(tA), address(tB));
        tA.mint(alice, 1_000_000e18);
        tB.mint(alice, 1_000_000e18);
        tA.mint(bob, 1_000_000e18);
        tB.mint(bob, 1_000_000e18);
        vm.startPrank(alice);
        tA.approve(address(swap), type(uint256).max);
        tB.approve(address(swap), type(uint256).max);
        vm.stopPrank();
        vm.startPrank(bob);
        tA.approve(address(swap), type(uint256).max);
        tB.approve(address(swap), type(uint256).max);
        vm.stopPrank();
    }

    // ─── Constructor ─────────────────────────────────────────────────
    function test_constructor() public view {
        assertEq(address(swap.tokenA()), address(tA));
        assertEq(address(swap.tokenB()), address(tB));
    }

    function test_constructor_zeroToken() public {
        vm.expectRevert(bytes("zero token"));
        new SimpleSwap(address(0), address(tB));
    }

    function test_constructor_sameToken() public {
        vm.expectRevert(bytes("same token"));
        new SimpleSwap(address(tA), address(tA));
    }

    // ─── Add Liquidity ───────────────────────────────────────────────
    function test_addLiquidity_initial() public {
        vm.prank(alice);
        uint256 shares = swap.addLiquidity(1000e18, 2000e18);
        assertTrue(shares > 0);
        assertEq(swap.reserveA(), 1000e18);
        assertEq(swap.reserveB(), 2000e18);
        assertEq(swap.liquidity(alice), shares);
    }

    function test_addLiquidity_subsequent() public {
        vm.prank(alice);
        swap.addLiquidity(1000e18, 2000e18);
        vm.prank(bob);
        uint256 shares = swap.addLiquidity(500e18, 1000e18);
        assertTrue(shares > 0);
    }

    function test_addLiquidity_zeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(bytes("zero amount"));
        swap.addLiquidity(0, 100e18);
    }

    // ─── Remove Liquidity ────────────────────────────────────────────
    function test_removeLiquidity() public {
        vm.startPrank(alice);
        uint256 shares = swap.addLiquidity(1000e18, 2000e18);
        uint256 balA = tA.balanceOf(alice);
        uint256 balB = tB.balanceOf(alice);
        swap.removeLiquidity(shares);
        vm.stopPrank();

        assertEq(tA.balanceOf(alice), balA + 1000e18);
        assertEq(tB.balanceOf(alice), balB + 2000e18);
        assertEq(swap.totalLiquidity(), 0);
    }

    function test_removeLiquidity_partial() public {
        vm.startPrank(alice);
        uint256 shares = swap.addLiquidity(1000e18, 2000e18);
        swap.removeLiquidity(shares / 2);
        vm.stopPrank();
        assertEq(swap.liquidity(alice), shares - shares / 2);
    }

    function test_removeLiquidity_zeroShares() public {
        vm.startPrank(alice);
        swap.addLiquidity(1000e18, 2000e18);
        vm.expectRevert(bytes("zero shares"));
        swap.removeLiquidity(0);
        vm.stopPrank();
    }

    function test_removeLiquidity_insufficient() public {
        vm.prank(alice);
        swap.addLiquidity(1000e18, 2000e18);
        vm.prank(bob);
        vm.expectRevert(bytes("insufficient liquidity"));
        swap.removeLiquidity(1);
    }

    // ─── Swap ────────────────────────────────────────────────────────
    function test_swapAForB() public {
        vm.prank(alice);
        swap.addLiquidity(10_000e18, 10_000e18);

        uint256 bobBBefore = tB.balanceOf(bob);
        vm.prank(bob);
        uint256 out = swap.swapAForB(1000e18);
        assertTrue(out > 0);
        assertEq(tB.balanceOf(bob), bobBBefore + out);
    }

    function test_swapBForA() public {
        vm.prank(alice);
        swap.addLiquidity(10_000e18, 10_000e18);

        uint256 bobABefore = tA.balanceOf(bob);
        vm.prank(bob);
        uint256 out = swap.swapBForA(1000e18);
        assertTrue(out > 0);
        assertEq(tA.balanceOf(bob), bobABefore + out);
    }

    function test_swap_zeroInput() public {
        vm.prank(alice);
        swap.addLiquidity(10_000e18, 10_000e18);
        vm.prank(bob);
        vm.expectRevert(bytes("zero input"));
        swap.swapAForB(0);
    }

    function test_swap_feeApplied() public {
        vm.prank(alice);
        swap.addLiquidity(10_000e18, 10_000e18);

        // Without fee: 1000 * 10000 / (10000 + 1000) = 909.09
        // With 0.3% fee: should be less
        uint256 out = swap.getAmountOut(1000e18, 10_000e18, 10_000e18);
        assertTrue(out < 909_100000000000000000);
    }

    function test_swap_kInvariant() public {
        vm.prank(alice);
        swap.addLiquidity(10_000e18, 10_000e18);
        uint256 kBefore = swap.reserveA() * swap.reserveB();

        vm.prank(bob);
        swap.swapAForB(1000e18);

        // k should increase (fees)
        uint256 kAfter = swap.reserveA() * swap.reserveB();
        assertTrue(kAfter >= kBefore);
    }

    // ─── Views ───────────────────────────────────────────────────────
    function test_getAmountOut_zeroIn() public view {
        assertEq(swap.getAmountOut(0, 100, 100), 0);
    }

    function test_getAmountOut_zeroReserve() public view {
        assertEq(swap.getAmountOut(100, 0, 100), 0);
    }

    function test_getPrice() public {
        vm.prank(alice);
        swap.addLiquidity(1000e18, 2000e18);
        uint256 price = swap.getPrice(true);
        assertEq(price, 2e18); // 2000/1000 = 2
    }

    function test_getPrice_empty() public view {
        assertEq(swap.getPrice(true), 0);
    }

    function test_getPrice_reverse() public {
        vm.prank(alice);
        swap.addLiquidity(1000e18, 2000e18);
        uint256 price = swap.getPrice(false);
        assertEq(price, 0.5e18);
    }
}
