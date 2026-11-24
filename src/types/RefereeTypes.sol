// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

struct Step {
    uint160 sA;
    uint160 sB;
    int24 tA;
    int24 tB;
    uint128 liq;
    uint256 fee;
    uint256 g;
}

struct TwinRanges {
    int24[2] lo;
    int24[2] hi;
    uint256[2] l;
}

struct StepCredit {
    uint256[2] growth;
    uint256 cons;
    uint256 trade;
    bool thin;
    uint256 excess;
    uint256 capped;
    uint256 covered;
}

struct ReplaySeat {
    uint256 ticks;
    uint256 positions;
    uint256 live;
    uint256 hot;
    uint256 scaleDen;
    uint256[2] insidePre;
}

struct ReplayIn {
    uint256 stateSlot;
    uint256 packed;
    uint256 slot0Post;
    uint256 liquidityPre;
    uint256 feeGrowthDelta;
    int256 amountSpecified;
    uint256 sqrtPriceLimit;
    uint256 tickSpacing;
    bool zeroForOne;
    uint256 feeGrowthGlobal;
    ReplaySeat[3] seats;
}

struct SeatCredit {
    uint256[2] growth;
    uint256 cons;
    uint256 real;
    uint256 leftOutTrade;
    uint256 excluded;
}

struct ReplayOut {
    SeatCredit[3] seats;
    bool exact;
    uint256 thinSeats;
    uint256 clippedSeats;
}

struct Snap {
    uint256 n;
    uint256 ticks;
    uint256 salts;
    uint256 live;
    uint256 f0;
    uint256 f1;
    uint256 i0;
    uint256 i1;
    uint256 kept;
}

struct CloseIn {
    uint256 r0;
    uint256 rh;
    uint256[4] tg;
    uint256 cr0;
    uint256 cr1;
    uint256 latch;
    uint256 realL;
    uint256 thin;
    uint256 xf;
    uint256 ropen;
    uint256 s0;
    uint256 s1;
    uint256 s2;
    uint256 h;
    uint256 mw;
    int256 tickNow;
}

struct CloseOut {
    uint256 verdict;
    uint256 flags;
    int256 trade;
    int256 cons;
    int256 delta;
    uint256 realV;
    uint256 tradeV;
    uint256 consV;
    int256 markTick;
    int256 tickAtH;
}
