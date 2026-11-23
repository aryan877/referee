from __future__ import annotations

import json
import math
import urllib.request
from dataclasses import dataclass
from typing import Callable, Protocol

from web3 import Web3

from .tape import TICK_LOG, TapeClock


class NoPrice(Exception):
    pass


def fee_ticks(fee_pips: int) -> int:
    return max(1, math.ceil(math.log(1 + fee_pips / 1_000_000) / TICK_LOG))


@dataclass(frozen=True)
class GateResult:
    ok: bool
    pool_tick: int
    outside_tick: int
    limit_ticks: int
    reason: str

    @property
    def difference(self) -> int:
        return abs(self.pool_tick - self.outside_tick)


class PriceSource(Protocol):
    name: str

    def outside_tick(self, chain_ts: int) -> int: ...


class PriceGate:
    def __init__(self, source: PriceSource):
        self.source = source

    def check(self, pool_tick: int, chain_ts: int, fee_pips: int) -> GateResult:
        limit = fee_ticks(fee_pips)
        try:
            outside = self.source.outside_tick(chain_ts)
        except NoPrice as exc:
            return GateResult(False, pool_tick, pool_tick, limit, f"no outside price: {exc}")
        difference = abs(pool_tick - outside)
        if difference > limit:
            return GateResult(
                False,
                pool_tick,
                outside,
                limit,
                f"pool tick {pool_tick} is {difference} ticks from outside tick {outside} (limit {limit})",
            )
        return GateResult(True, pool_tick, outside, limit, "agrees")


class TapePrice:
    name = "tape"

    def __init__(self, clock: TapeClock):
        self.clock = clock

    def outside_tick(self, chain_ts: int) -> int:
        return self.clock.tape.tick_at(self.clock.tape_ts(chain_ts))


AGGREGATOR_ABI = [
    {
        "inputs": [],
        "name": "latestRoundData",
        "outputs": [
            {"internalType": "uint80", "name": "roundId", "type": "uint80"},
            {"internalType": "int256", "name": "answer", "type": "int256"},
            {"internalType": "uint256", "name": "startedAt", "type": "uint256"},
            {"internalType": "uint256", "name": "updatedAt", "type": "uint256"},
            {"internalType": "uint80", "name": "answeredInRound", "type": "uint80"},
        ],
        "stateMutability": "view",
        "type": "function",
    }
]


def _coinbase_spot(pair: str) -> float:
    with urllib.request.urlopen(f"https://api.coinbase.com/v2/prices/{pair}/spot", timeout=5) as resp:
        return float(json.load(resp)["data"]["amount"])


class ChainlinkExchangePrice:
    name = "chainlink+exchange"

    def __init__(
        self,
        rpc_url: str,
        feed: str,
        feed_decimals: int,
        decimals_token0: int,
        decimals_token1: int,
        invert: bool = False,
        pair: str = "ETH-USD",
        max_age: int = 3600,
        max_disagreement: float = 0.01,
        exchange_fetch: Callable[[str], float] = _coinbase_spot,
        web3_factory: Callable[[str], Web3] = lambda url: Web3(Web3.HTTPProvider(url)),
    ):
        self.w3 = web3_factory(rpc_url)
        self.feed = self.w3.eth.contract(address=Web3.to_checksum_address(feed), abi=AGGREGATOR_ABI)
        self.feed_decimals = feed_decimals
        self.decimals_token0 = decimals_token0
        self.decimals_token1 = decimals_token1
        self.invert = invert
        self.pair = pair
        self.max_age = max_age
        self.max_disagreement = max_disagreement
        self.exchange_fetch = exchange_fetch

    def _chainlink_price(self, chain_ts: int) -> float:
        _, answer, _, updated_at, _ = self.feed.functions.latestRoundData().call()
        if answer <= 0:
            raise NoPrice("non-positive answer")
        if chain_ts - updated_at > self.max_age:
            raise NoPrice("feed is stale")
        return answer / 10**self.feed_decimals

    def _to_tick(self, price_usd: float) -> int:
        price = 1 / price_usd if self.invert else price_usd
        raw = price * 10 ** (self.decimals_token1 - self.decimals_token0)
        return math.floor(math.log(raw) / TICK_LOG)

    def outside_tick(self, chain_ts: int) -> int:
        chainlink = self._chainlink_price(chain_ts)
        exchange = self.exchange_fetch(self.pair)
        if abs(chainlink - exchange) / chainlink > self.max_disagreement:
            raise NoPrice("Chainlink and the exchange disagree")
        return self._to_tick(exchange)
