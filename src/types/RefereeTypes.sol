// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

struct Step {
    uint160 sqrtPriceStart;
    uint160 sqrtPriceEnd;
    int24 tickStart;
    int24 tickEnd;
    uint128 liquidity;
    uint256 fee;
    uint256 feeGrowth;
}

struct TwinRanges {
    int24[2] lower;
    int24[2] upper;
    uint256[2] liquidity;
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
    uint256 count;
    uint256 liquidity;
    uint256 twinWord;
    uint256 liquidityAtMove;
    uint256[2] growthInsideBefore;
}

struct ReplayIn {
    uint256 stateSlot;
    uint256 preSwap;
    uint256 slot0Post;
    uint256 liquidityBefore;
    uint256 feeGrowthDelta;
    int256 amountSpecified;
    uint256 sqrtPriceLimit;
    uint256 tickSpacing;
    bool zeroForOne;
    uint256 feeGrowthAfter;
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

struct Snapshot {
    uint256 count;
    uint256 ticks;
    uint256 salts;
    uint256 liquidity;
    uint256 fees0;
    uint256 fees1;
    uint256 idle0;
    uint256 idle1;
    uint256 keptPips;
}

struct CloseIn {
    uint256 raceWord;
    uint256 twinWord;
    uint256[4] twinGrowth;
    uint256 credit0;
    uint256 credit1;
    uint256 latch;
    uint256 liquidity;
    uint256 leftOutWord;
    uint256 excludedWord;
    uint256 openWord;
    uint256 seatWord;
    uint256 positionsWord;
    uint256 idleWord;
    uint256 header;
    uint256 markWindow;
    int256 tickNow;
}

struct CloseOut {
    uint256 verdict;
    uint256 flags;
    int256 trade;
    int256 cons;
    int256 delta;
    uint256 realValue;
    uint256 tradeValue;
    uint256 consValue;
    int256 markTick;
    int256 tickAtEnd;
}
