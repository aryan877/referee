# For reviewers

Six claims you can check in a few minutes. Each names the test that proves it and the command that runs it.

Sparse mode is on in `foundry.toml`, so each command compiles only the files its test needs, with via-IR as deployed.
All six at once, from a fresh clone, compiled in 132 seconds and peaked at 3.3 GB; the one command is in the
[README](README.md#run-it). Prefixing `FOUNDRY_PROFILE=mutant` builds with legacy codegen instead, which is lighter and
gives the same results but not the published gas.

## 1. Exits cannot be blocked

A withdrawal works even when the hook reverts every call: the hook has no liquidity flags, and the vault calls it only
inside `try` during a withdrawal.

```sh
forge test --match-path test/vault/Vault.t.sol --match-test test_withdraw_worksWhileHookRevertsEveryCall
```

## 2. The twin is credited like a real LP, to the wei

The twin, which holds no money, earns what a real LP holding the same range earns in a hookless mirror pool on the
same swaps.

```sh
forge test --match-path test/differential/TwinEqualsMirrorLP.t.sol
```

## 3. A wash through dust does not move the twin

Forty wash swaps through a range holding only dust credit a shadow priced as fee growth times its liquidity about 122
times what the wash paid. On the same swaps the twin's trade credit stays at zero and the race counts no gain.

```sh
forge test --match-path test/differential/ShadowFixture.t.sol --match-test 'test_naiveShadow_inflatedByWash|test_twin_unmovedBySameWash' -vv
```

## 4. Pay on a race is at most that race's fees

A counted gain is at most five times the fees the race really earned, and the vault pays 20% of a counted gain.

```sh
forge test --match-path test/unit/ScoreLib.t.sol --match-test testFuzz_aGainNeverAboveFiveTimesTheRealFees
```

## 5. A stranger cannot hold an outside seat with liquidity that leaves or never trades

An outside race opens only with 2% of the active liquidity in range at the block's opening tick, a seat whose
liquidity leaves stops costing swaps at the next swap, and a seat whose race was absent sits out a mark window while a
larger owner can take it. A fuzzed stranger cannot make an honest owner absent or take its racing seat.

```sh
forge test --match-path test/attack/SeatSquat.t.sol
forge test --match-path test/hook/Enrol.t.sol --match-test test_aSquatterOutOfRange_opensNoRace_andALargerOwnerTakesTheSeat
```

## 6. A curator that keeps losing is fired, and its depositors still leave

A curator whose record falls 3% below its best, three losing races at the least, can no longer commit or take deposits,
and anyone can take its ranges out of the pool as idle claims; every holder then exits with its share, even when the
hook reverts every call.

```sh
forge test --match-path test/attack/RecordAttacks.t.sol --match-test test_aRecklessCurator_losingThreeRaces_isFired_andDepositorsExitAtFullValue
forge test --match-path test/vault/Vault.t.sol --match-test test_withdraw_worksWhileHookRevertsEveryCall_afterFire
```

Everything else, with the number of each kind of check, is in [`docs/TESTING.md`](docs/TESTING.md): 760 tests (7 more on a mainnet fork), and
342 of 342 planted mutants killed ([`docs/MUTANTS.md`](docs/MUTANTS.md) gives the commit each row last ran on). The
limits and what each costs are in [`docs/SECURITY.md`](docs/SECURITY.md). The same outcomes on Unichain Sepolia, each with
its transactions, are in [`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md#outcomes-on-chain).
