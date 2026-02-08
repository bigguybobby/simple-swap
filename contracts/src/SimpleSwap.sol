// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title SimpleSwap — Constant product AMM (x*y=k)
/// @notice Add/remove liquidity, swap tokens. 0.3% fee. LP shares track ownership.
interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

contract SimpleSwap {
    IERC20 public immutable tokenA;
    IERC20 public immutable tokenB;

    uint256 public reserveA;
    uint256 public reserveB;
    uint256 public totalLiquidity;
    mapping(address => uint256) public liquidity;

    uint256 private constant FEE_NUM = 997; // 0.3% fee
    uint256 private constant FEE_DEN = 1000;

    uint256 private _unlocked = 1;
    modifier lock() { require(_unlocked == 1, "locked"); _unlocked = 2; _; _unlocked = 1; }

    event LiquidityAdded(address indexed provider, uint256 amountA, uint256 amountB, uint256 shares);
    event LiquidityRemoved(address indexed provider, uint256 amountA, uint256 amountB, uint256 shares);
    event Swap(address indexed user, address indexed tokenIn, uint256 amountIn, uint256 amountOut);

    constructor(address _tokenA, address _tokenB) {
        require(_tokenA != address(0) && _tokenB != address(0), "zero token");
        require(_tokenA != _tokenB, "same token");
        tokenA = IERC20(_tokenA);
        tokenB = IERC20(_tokenB);
    }

    function addLiquidity(uint256 _amountA, uint256 _amountB) external lock returns (uint256 shares) {
        require(_amountA > 0 && _amountB > 0, "zero amount");

        if (totalLiquidity == 0) {
            shares = sqrt(_amountA * _amountB);
            require(shares > 0, "insufficient initial");
        } else {
            uint256 shareA = (_amountA * totalLiquidity) / reserveA;
            uint256 shareB = (_amountB * totalLiquidity) / reserveB;
            shares = shareA < shareB ? shareA : shareB;
        }
        require(shares > 0, "zero shares");

        require(tokenA.transferFrom(msg.sender, address(this), _amountA), "transferA failed");
        require(tokenB.transferFrom(msg.sender, address(this), _amountB), "transferB failed");

        reserveA += _amountA;
        reserveB += _amountB;
        totalLiquidity += shares;
        liquidity[msg.sender] += shares;

        emit LiquidityAdded(msg.sender, _amountA, _amountB, shares);
    }

    function removeLiquidity(uint256 _shares) external lock returns (uint256 amountA, uint256 amountB) {
        require(_shares > 0, "zero shares");
        require(liquidity[msg.sender] >= _shares, "insufficient liquidity");

        amountA = (_shares * reserveA) / totalLiquidity;
        amountB = (_shares * reserveB) / totalLiquidity;
        require(amountA > 0 && amountB > 0, "zero output");

        liquidity[msg.sender] -= _shares;
        totalLiquidity -= _shares;
        reserveA -= amountA;
        reserveB -= amountB;

        require(tokenA.transfer(msg.sender, amountA), "transferA failed");
        require(tokenB.transfer(msg.sender, amountB), "transferB failed");

        emit LiquidityRemoved(msg.sender, amountA, amountB, _shares);
    }

    function swapAForB(uint256 _amountIn) external lock returns (uint256 amountOut) {
        require(_amountIn > 0, "zero input");
        amountOut = getAmountOut(_amountIn, reserveA, reserveB);
        require(amountOut > 0, "zero output");

        require(tokenA.transferFrom(msg.sender, address(this), _amountIn), "transfer failed");
        require(tokenB.transfer(msg.sender, amountOut), "transfer failed");

        reserveA += _amountIn;
        reserveB -= amountOut;

        emit Swap(msg.sender, address(tokenA), _amountIn, amountOut);
    }

    function swapBForA(uint256 _amountIn) external lock returns (uint256 amountOut) {
        require(_amountIn > 0, "zero input");
        amountOut = getAmountOut(_amountIn, reserveB, reserveA);
        require(amountOut > 0, "zero output");

        require(tokenB.transferFrom(msg.sender, address(this), _amountIn), "transfer failed");
        require(tokenA.transfer(msg.sender, amountOut), "transfer failed");

        reserveB += _amountIn;
        reserveA -= amountOut;

        emit Swap(msg.sender, address(tokenB), _amountIn, amountOut);
    }

    function getAmountOut(uint256 _in, uint256 _resIn, uint256 _resOut) public pure returns (uint256) {
        if (_in == 0 || _resIn == 0 || _resOut == 0) return 0;
        uint256 inWithFee = _in * FEE_NUM;
        return (inWithFee * _resOut) / (_resIn * FEE_DEN + inWithFee);
    }

    function getPrice(bool _aToB) external view returns (uint256) {
        if (reserveA == 0 || reserveB == 0) return 0;
        return _aToB ? (reserveB * 1e18) / reserveA : (reserveA * 1e18) / reserveB;
    }

    function sqrt(uint256 x) internal pure returns (uint256 z) {
        if (x == 0) return 0;
        z = x;
        uint256 y = x / 2 + 1;
        while (y < z) { z = y; y = (x / y + y) / 2; }
    }
}
