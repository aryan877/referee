# Planted mutants

Each mutant replaces one critical line of `src/`, runs its named test through the `mutant` profile (legacy
codegen, sparse build) and restores the file (`python3 -I test/mutants/run.py`, which takes row ids to run a subset).

The last column is the commit each row was last run on.

- 256 rows are in files changed since the last complete run on 1492ee7: `RefereeHook`, `RefereeReader`, `Layout`,
  `RaceLib`, `RangeMath`, `ScoredVault` and `VaultPlanner`. They were run again on c33e6b6: 252 killed and 4 survived
  (M130, M131, M402, M431): on the current code their tests no longer reached the lines those four change. New tests
  do, and the four were run again on e15dd06 against them: all killed.
- 86 rows are in files unchanged since 1492ee7 and keep their result from that complete run.

| Id | Mutant | File | Caught by | Result | Run on |
|---|---|---|---|---|---|
| M01 | No 1.5x cap: a wash through dust is credited | `src/core/libraries/CreditMath.sol` | `test_twin_unmovedBySameWash` | KILLED | 1492ee7 |
| M02 | Cap at 2x the trade share instead of 1.5x | `src/core/libraries/CreditMath.sol` | `test_creditMath_capBindsAboveOneAndAHalf` | KILLED | 1492ee7 |
| M03 | Conservative credit is the trade share only | `src/core/libraries/CreditMath.sol` | `test_creditMath_capBindsAboveOneAndAHalf` | KILLED | 1492ee7 |
| M04 | Trade share ignores the twin's other range where the two overlap | `src/core/libraries/CreditMath.sol` | `test_twin_twoRange_arrakisShape_equalsMirrorLP_toTheWei` | KILLED | 1492ee7 |
| M05 | Twin credit per unit of twin liquidity uses the pool's liquidity | `src/core/libraries/CreditMath.sol` | `test_twin_oneRange_equalsMirrorLP_toTheWei` | KILLED | 1492ee7 |
| M06 | Twin credited on the owner's own swap | `src/core/RefereeHook.sol` | `test_self_ownersOwnSwapNotCredited` | KILLED | c33e6b6 |
| M07 | Race freezes one second after its horizon | `src/core/RefereeHook.sol` | `test_freeze_firstSwapAtExactlyH` | KILLED | c33e6b6 |
| M08 | A touch after H applies the move before closing the race | `src/core/libraries/RaceLib.sol` | `test_moveAtHPlus1s_scoresPreMovePositions_opensNewRace` | KILLED | c33e6b6 |
| M09 | Mark at the settle-time spot tick instead of the latched TWAP | `src/core/libraries/ScoreLib.sol` | `test_mark_computedFromLatches_matchesHandTwap` | KILLED | 1492ee7 |
| M10 | Mark window starts at half its length | `src/core/libraries/RaceLib.sol` | `test_race_isExactlyH_markWindowLatched` | KILLED | c33e6b6 |
| M12 | A change nobody synced is still compared | `src/core/RefereeHook.sol` | `test_aHeldStep_countsItsLoss` | KILLED | c33e6b6 |
| M13 | Past the replay cap the race is not APPROX | `src/core/RefereeHook.sol` | `test_approx_firesAboveFourCrossings` | KILLED | c33e6b6 |
| M14 | MARK threshold 2,000 ticks instead of 200 | `src/core/libraries/ScoreLib.sol` | `test_mark_spotPushedAtHorizon` | KILLED | 1492ee7 |
| M16 | Unseasoned twin not flagged: the bait | `src/core/libraries/RaceLib.sol` | `test_unseasoned_firesOnFirstRace_andBlocksTheGain` | KILLED | c33e6b6 |
| M17 | Any held set counts as seasoned | `src/core/libraries/RaceLib.sol` | `test_execute_firstMoveBeforeH_isUnseasoned` | KILLED | c33e6b6 |
| M18 | The owner's own swap is not SELF | `src/core/RefereeHook.sol` | `test_self_ownersOwnSwapNotCredited` | KILLED | c33e6b6 |
| M19 | Gains counted on flagged races | `src/core/libraries/ScoreLib.sol` | `test_verdict_everyGainFlagBlocksTheGainOnly` | KILLED | 1492ee7 |
| M20 | Win decided on the trade bound | `src/core/libraries/ScoreLib.sol` | `test_verdict_winLossNoCall` | KILLED | 1492ee7 |
| M21 | Losses not counted | `src/core/libraries/ScoreLib.sol` | `test_lapseRace_lossCounts` | KILLED | 1492ee7 |
| M23 | Series mark follows the cumulative down | `src/core/libraries/RaceLib.sol` | `test_series_markNeverResets_andCardsAppend` | KILLED | c33e6b6 |
| M24 | Pay is the whole rise instead of 20% | `src/vault/libraries/PayMath.sol` | `test_pay_twentyPercentOfMarkRise_asAFractionOfTheVault` | KILLED | 1492ee7 |
| M25 | No claw-back after a loss | `src/vault/libraries/PayMath.sol` | `test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent` | KILLED | 1492ee7 |
| M26 | Claw-back does not lower the pay mark | `src/vault/libraries/PayMath.sol` | `test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent` | KILLED | 1492ee7 |
| M27 | Claw-back before vesting takes vested pay | `src/vault/ScoredVault.sol` | `test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent` | KILLED | c33e6b6 |
| M28 | Exit burns liquidity rounded up | `src/vault/ScoredVault.sol` | `test_withdraw_burnsProRataLiquidityRoundedDown` | KILLED | c33e6b6 |
| M29 | Exit rounds the fees and claims slice up, for the exiter | `src/vault/ScoredVault.sol` | `testFuzz_exit_proRata` | KILLED | c33e6b6 |
| M30 | Exit reads and settles pay through the hook | `src/vault/ScoredVault.sol` | `test_withdraw_worksWhileHookRevertsEveryCall` | KILLED | c33e6b6 |
| M31 | Deposit claims slice rounded down | `src/vault/ScoredVault.sol` | `test_deposit_proRataInKind_touchesNoSnapshot` | KILLED | c33e6b6 |
| M32 | New range centred on spot | `src/vault/VaultPlanner.sol` | `test_pushWithinGuard_doesNotMoveCentre` | KILLED | c33e6b6 |
| M37 | Window can open before c + 10 | `src/vault/libraries/DrawLib.sol` | `test_window_ignoresDueHashesBeforeMinWait` | KILLED | 1492ee7 |
| M39 | A second arm overwrites a pending lapse | `src/core/libraries/RaceLib.sol` | `test_lapse_onlySeatZeroAndAFutureLapseBlock` | KILLED | c33e6b6 |
| M41 | Twin value-matched at the execute block's price | `src/core/libraries/RaceLib.sol` | `test_twinValueMatchedAtWindowOpeningPrice` | KILLED | c33e6b6 |
| M43 | No 2% floor | `src/core/libraries/Layout.sol` | `test_enrol_refusesBelowTwoPercent` | KILLED | c33e6b6 |
| M44 | Displacement needs only a larger share | `src/core/RefereeReader.sol` | `test_displace_needsMoreThanTwiceShare` | KILLED | c33e6b6 |
| M46 | Anyone can launch and seed | `src/vault/ScoredVault.sol` | `test_launch_onlyDeployerOnce` | KILLED | c33e6b6 |
| M47 | Donations accepted | `src/core/RefereeHook.sol` | `test_beforeDonate_reverts` | KILLED | c33e6b6 |
| M48 | Kept share ignores the manager's fee | `src/periphery/ArrakisAdapter.sol` | `test_adapter_keptPips` | KILLED | 1492ee7 |
| M49 | Touches run while PoolManager is unlocked | `src/core/RefereeHook.sol` | `test_touchesRefuseWhilePoolManagerUnlocked` | KILLED | c33e6b6 |
| M50 | No vault reentrancy lock | `src/vault/ScoredVault.sol` | `test_nativeExitReentry_cannotSnapshotOrAccrue` | KILLED | c33e6b6 |
| M51 | A zero-value race may count a gain | `src/core/libraries/RaceLib.sol` | `test_aZeroValueHoldingOpensUnseasoned` | KILLED | c33e6b6 |
| M52 | Any contract takes seat 0 | `src/core/RefereeHook.sol` | `test_contractNotFromTheFactory_cannotTakeSeatZeroOrNameACurator` | KILLED | c33e6b6 |
| M55 | The Arrakis adapter accepts any module | `src/periphery/ArrakisAdapter.sol` | `test_arrakisAdapterAcceptsOnlyFactoryModulesPointingBack` | KILLED | 1492ee7 |
| M58 | SELF swaps credit the twin | `src/core/RefereeHook.sol` | `test_selfSwap_leftOutOfBothArms` | KILLED | c33e6b6 |
| M59 | Excluded real fees stay in the real arm | `src/core/libraries/ScoreLib.sol` | `test_excludedFeesAreOutOfTheRealArm` | KILLED | 1492ee7 |
| M65 | Twin matched after the move | `src/core/libraries/RaceLib.sol` | `test_aMoveNeverStartsTheRealArmAheadOfTheTwin` | KILLED | c33e6b6 |
| M68 | A lapse range at the tick bound collapses | `src/core/libraries/RangeMath.sol` | `test_lapseAtTheTickBound_clampsInsteadOfReverting` | KILLED | c33e6b6 |
| M70 | A small owner is evicted | `src/core/RefereeHook.sol` | `test_noInTransactionFigureCanEvict_onlyZeroLiquidity` | KILLED | c33e6b6 |
| M71 | Enrol reads active liquidity at the pushed tick | `src/core/RefereeReader.sol` | `test_aPushDownAcrossAnEdge_cannotLiftAShareOverTwoPercent` | KILLED | c33e6b6 |
| M77 | Claw-back burns rounded down | `src/vault/VaultPlanner.sol` | `test_clawbackBurnsSharesRoundedAgainstTheCurator` | KILLED | c33e6b6 |
| M78 | Unbounded amounts in valuation | `src/core/libraries/RangeMath.sol` | `testFuzz_closeNeverRevertsOnAnyStoredState` | KILLED | c33e6b6 |
| M82 | The tail is not walked: a swap past the replay's reach credits only its replayed steps | `src/core/RefereeReplay.sol` | `test_approximateSwap_creditsItsTailInBothArms` | KILLED | 1492ee7 |
| M83 | The card loses how many blocks after the lapse block the race opened | `src/core/libraries/RaceLib.sol` | `test_aLapseNobodyCalls_opensAtTheFirstSwapAnyway` | KILLED | c33e6b6 |
| M84 | A piece is scored at its deepest liquidity whoever holds more | `src/core/RefereeReplay.sol` | `testFuzz_aPiece_neverScoresTheOwnerAboveAStepInsideIt` | KILLED | 1492ee7 |
| M87 | A step across a virtual twin edge uses the other range's activity at its start | `src/core/libraries/CreditMath.sol` | `test_aStepAcrossAVirtualTwinBoundary_usesEachSidesLiquidity` | KILLED | 1492ee7 |
| M88 | No swap opens an armed lapse | `src/core/RefereeHook.sol` | `test_aLateLapseCall_scoresTheSameAsAPromptOne` | KILLED | c33e6b6 |
| M93 | An in-block push from a moved market does not refuse the move | `src/vault/VaultPlanner.sol` | `test_aPushBackToTheReference_isRefusedWhenTheMarketMoved` | KILLED | c33e6b6 |
| M94 | A reference far from the commit tick runs | `src/vault/VaultPlanner.sol` | `test_aReferenceOver120TicksFromTheCommitTick_isRefused` | KILLED | c33e6b6 |
| M95 | An executed move that keeps its ticks is a flow | `src/core/libraries/RaceLib.sol` | `test_aMoveThatRecreatesTheSameTicks_opensARace` | KILLED | c33e6b6 |
| M96 | The twin ignores the value before the move: a mint off the reference costs nothing | `src/core/libraries/RaceLib.sol` | `test_aMintOffTheReference_staysInTheRealArm` | KILLED | c33e6b6 |
| M98 | An outside race is not marked unpaid | `src/core/libraries/RaceLib.sol` | `test_anOutsideWin_isRecordedWithBothBounds_andMarkedUnpaid` | KILLED | c33e6b6 |
| M100 | An exit does not accrue pay first | `src/vault/ScoredVault.sol` | `test_anExitBeforeAccrual_bearsItsShareOfPay` | KILLED | c33e6b6 |
| M105 | The refund ignores the balance the call started with | `src/vault/ScoredVault.sol` | `test_forcedEth_neverBlocksAContractCaller` | KILLED | c33e6b6 |
| M106 | Claw-back vests up to now | `src/vault/ScoredVault.sol` | `test_aLateSettle_clawsBackAsMuchAsAPromptOne` | KILLED | c33e6b6 |
| M107 | New blocks by timestamp | `src/core/RefereeHook.sol` | `test_aNewBlockWithTheSameTimestamp_isObserved` | KILLED | c33e6b6 |
| M110 | The adapter asks an unset factory | `src/periphery/ArrakisAdapter.sol` | `test_adapterWithoutAFactory_acceptsNothingWithoutReverting` | KILLED | 1492ee7 |
| M112 | No concentration clip | `src/core/libraries/CreditMath.sol` | `test_anAffiliateBesideAConcentratedVault_payGainAtMostATenthOfItsFees` | KILLED | 1492ee7 |
| M113 | The clip starts later than where the cap binds | `src/core/libraries/CreditMath.sol` | `testFuzz_addedLiquidity_payGainAtMostATenthOfItsOwnFees` | KILLED | 1492ee7 |
| M114 | The fast path ignores the clip | `src/core/RefereeHook.sol` | `test_anAffiliateBesideAConcentratedVault_payGainAtMostATenthOfItsFees` | KILLED | c33e6b6 |
| M115 | The replay ignores the clip | `src/core/RefereeReplay.sol` | `test_anAffiliateBesideAConcentratedVault_payGainAtMostATenthOfItsFees` | KILLED | 1492ee7 |
| M120 | A sync opens seat 0's race | `src/core/libraries/RaceLib.sol` | `test_aSyncOfASeatZeroMove_opensNothing` | KILLED | c33e6b6 |
| M130 | The first left-out write keeps the last race's excluded fees | `src/core/RefereeHook.sol` | `test_aFirstLeftOutStepWithNoExcludedFee_clearsTheLastRacesExcludedFees` | KILLED | e15dd06 |
| M131 | The first left-out write keeps the last race's left-out credit | `src/core/RefereeHook.sol` | `test_aFirstLeftOutStepWithNoTwinCredit_clearsTheLastRacesLeftOutCredit` | KILLED | e15dd06 |
| M134 | Crossed ticks undone with the wrong sign | `src/core/RefereeReader.sol` | `test_aPushDownAcrossAnEdge_cannotLiftAShareOverTwoPercent` | KILLED | c33e6b6 |
| M138 | THIN set while the twin is off | `src/core/RefereeHook.sol` | `test_aThinStepWithTheTwinOff_isNotFlaggedThin` | KILLED | c33e6b6 |
| M139 | Native payments spend forced ETH | `src/vault/ScoredVault.sol` | `test_forcedEth_isNotSpendableByADepositor` | KILLED | c33e6b6 |
| M140 | A tranche gives back more than it paid | `src/vault/VaultPlanner.sol` | `test_aClawbackTakesFromATrancheAtMostWhatItPaid` | KILLED | c33e6b6 |
| M141 | The claw-back burns the whole tranche | `src/vault/VaultPlanner.sol` | `test_aClawbackBurnsThatFractionOfTheTranche` | KILLED | c33e6b6 |
| M145 | A VOID race still counts | `src/core/libraries/ScoreLib.sol` | `test_aFullRealLaneSaturatesAndVoids` | KILLED | 1492ee7 |
| M154 | A left-out step counts no loss | `src/core/RefereeHook.sol` | `test_aThinStep_countsItsLossCapped` | KILLED | c33e6b6 |
| M155 | A left-out step can add a gain: its real fee is counted | `src/core/RefereeHook.sol` | `test_aSelfSwap_countsALossNeverAGain` | KILLED | c33e6b6 |
| M156 | A thin step's loss is not capped at 1.5x | `src/core/libraries/CreditMath.sol` | `test_aThinStep_countsItsLossCapped` | KILLED | 1492ee7 |
| M157 | A replayed left-out step counts no loss | `src/core/RefereeReplay.sol` | `test_aReplayedThinStep_countsItsLossCapped` | KILLED | 1492ee7 |
| M158 | A piece's key ignores the twin: where only the twin trades, nothing is credited | `src/core/RefereeReplay.sol` | `test_dustBeforeTheRange_leavesANoCallAsTheHonestRun` | KILLED | 1492ee7 |
| M159 | The path bound rounds down | `src/core/libraries/CreditMath.sol` | `testFuzz_theConservativeCreditIsNeverBelowEitherBound` | KILLED | 1492ee7 |
| M160 | The trade bound rounds down | `src/core/libraries/CreditMath.sol` | `testFuzz_theConservativeCreditIsNeverBelowEitherBound` | KILLED | 1492ee7 |
| M164 | A saturated lane does not void the race | `src/core/RefereeHook.sol` | `test_aFullRealLaneSaturatesAndVoids` | KILLED | c33e6b6 |
| M171 | A refused move runs anyway | `src/vault/ScoredVault.sol` | `test_aRefusedExecute_changesNothing` | KILLED | c33e6b6 |
| M178 | The in-block guard ignores the fee | `src/vault/VaultPlanner.sol` | `test_theGuardIsTheHalfFeeFactor_withItsCap` | KILLED | c33e6b6 |
| M179 | The in-block guard has no ceiling | `src/vault/VaultPlanner.sol` | `testFuzz_theGuardBoundsALogPushByTheFee` | KILLED | c33e6b6 |
| M180 | The in-block guard ignores a push up | `src/vault/VaultPlanner.sol` | `testFuzz_theGuardBoundsALogPushByTheFee` | KILLED | c33e6b6 |
| M181 | The in-block guard ignores a push down | `src/vault/VaultPlanner.sol` | `testFuzz_theGuardBoundsALogPushByTheFee` | KILLED | c33e6b6 |
| M200 | Anyone may execute | `src/vault/ScoredVault.sol` | `test_onlyTheCuratorExecutes` | KILLED | c33e6b6 |
| M201 | A refused guard runs the move | `src/vault/ScoredVault.sol` | `test_aRefusedGuard_revertsAndChangesNothing` | KILLED | c33e6b6 |
| M202 | A gain ignores the five-times-fees cap | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainOnTopOfFees_countsUpToFiveTimesTheFees` | KILLED | 1492ee7 |
| M204 | Excluded fees count in the fee edge | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainOnClippedFees_countsFiveTimesTheFeesLeft` | KILLED | 1492ee7 |
| M205 | The twin's credit does not reduce the fee edge | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainOnTopOfFees_countsUpToFiveTimesTheFees` | KILLED | 1492ee7 |
| M206 | The fee edge counts the manager's share | `src/core/libraries/ScoreLib.sol` | `test_theGainCapIsAtTheKeptShare` | KILLED | 1492ee7 |
| M209 | Fees outside the twin are not clipped in the fast path | `src/core/libraries/CreditMath.sol` | `test_aStepOutsideItsTwinBesideOtherLiquidity_isClippedAtHalfTheirFees` | KILLED | 1492ee7 |
| M210 | Fees outside the twin are not clipped in the replay | `src/core/libraries/CreditMath.sol` | `test_aVaultOnlyPool_aCrossingSwapOutsideTheTwin_countsNoGain` | KILLED | 1492ee7 |
| M211 | A clip with no others and no twin divides by zero and reverts a swap | `src/core/libraries/CreditMath.sol` | `test_aVaultOnlyPool_outsideTheTwin_countsNoGain` | KILLED | 1492ee7 |
| M241 | A thin step's trade share is out of the verdict | `src/core/libraries/ScoreLib.sol` | `test_aThinLoss_readsAsALoss` | KILLED | 1492ee7 |
| M242 | Claw-back counts tranche age at the accrual, not at the loss | `src/vault/VaultPlanner.sol` | `test_aDormantVault_stillClawsPayOlderThanThirteenWeeks` | KILLED | c33e6b6 |
| M243 | Vesting uses the newest race closed | `src/vault/VaultPlanner.sol` | `test_twoRacesBeforeAnAccrual_vestOnlyToTheEarlier` | KILLED | c33e6b6 |
| M244 | The card count is not kept | `src/vault/ScoredVault.sol` | `test_anEarlierAccrual_movesTheCutoffForward` | KILLED | c33e6b6 |
| M249 | A left-out word carries into the other token | `src/core/RefereeHook.sol` | `test_aLeftOutWord_saturatesInsteadOfCarrying` | KILLED | c33e6b6 |
| M253 | The LP key may be a curator key | `script/Deploy.s.sol` | `test_theLpKeyMustDifferFromTheCuratorKey` | KILLED | 1492ee7 |
| M256 | The factory launches on any hook | `src/vault/VaultFactory.sol` | `test_createRevertsOnAnyOtherHook` | KILLED | 1492ee7 |
| M257 | Anyone can pin the hook | `src/vault/VaultFactory.sol` | `test_theHookIsPinnedOnce_byTheDeployerOnly` | KILLED | 1492ee7 |
| M258 | The hook can be pinned twice | `src/vault/VaultFactory.sol` | `test_theHookIsPinnedOnce_byTheDeployerOnly` | KILLED | 1492ee7 |
| M400 | A flow is ignored at a step: the real arm is credited at its live size | `src/core/RefereeHook.sol` | `test_aFlow_leavesTheLanesPerOpeningUnit` | KILLED | c33e6b6 |
| M401 | c = 0 still credits | `src/core/RefereeHook.sol` | `test_zeroForAnOutsideOwner_noCreditNoRevert` | KILLED | c33e6b6 |
| M402 | c = 0 is not held | `src/core/RefereeHook.sol` | `test_zeroForTheVault_noCreditNoRevert` | KILLED | e15dd06 |
| M403 | A shape change is taken for a flow | `src/core/RefereeHook.sol` | `test_aNonProportionalChange_isHeldAtASwapAndBlockedAtTheClose` | KILLED | c33e6b6 |
| M404 | A step after a flow is credited at the live size | `src/core/RefereeHook.sol` | `test_aFlow_leavesTheLanesPerOpeningUnit` | KILLED | c33e6b6 |
| M406 | Flows are never seen: a step after a flow is scored at the live size | `src/core/RefereeHook.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | c33e6b6 |
| M408 | The replay is not told the snapshot | `src/core/RefereeHook.sol` | `test_aCrossingSwapAfterAFlow_isTheSwapOfItsOpeningSize` | KILLED | c33e6b6 |
| M409 | The replay ignores the scale | `src/core/RefereeReplay.sol` | `testFuzz_replay_matchesTheFastPathAtAnyScale` | KILLED | 1492ee7 |
| M411 | The replay's real fee is not per opening unit | `src/core/RefereeReplay.sol` | `testFuzz_replay_matchesTheFastPathAtAnyScale` | KILLED | 1492ee7 |
| M414 | The opening-size step fee rounds down | `src/core/libraries/CreditMath.sol` | `test_theStepAtTheOpeningSize_isTheStepWhenNothingFlowed_andRoundsItsFeeUp` | KILLED | 1492ee7 |
| M416 | A fraction of a loss rounds down | `src/core/libraries/ScoreLib.sol` | `test_bounds_aLossRoundsUpAndAGainRoundsDown` | KILLED | 1492ee7 |
| M417 | A fraction of a gain rounds up | `src/core/libraries/ScoreLib.sol` | `test_bounds_aLossRoundsUpAndAGainRoundsDown` | KILLED | 1492ee7 |
| M418 | A credit above the larger arm goes out of bounds | `src/core/libraries/ScoreLib.sol` | `test_bounds_aLossRoundsUpAndAGainRoundsDown` | KILLED | 1492ee7 |
| M419 | A zero denominator reverts | `src/core/libraries/ScoreLib.sol` | `testFuzz_bounds_fractionsStayInBounds` | KILLED | 1492ee7 |
| M420 | D is the real arm alone: a loss goes out of bounds | `src/core/libraries/ScoreLib.sol` | `test_aResultIsItsFractionOfTheLargerArm` | KILLED | 1492ee7 |
| M421 | The card's cons is not a fraction of the larger arm | `src/core/libraries/ScoreLib.sol` | `test_aResultIsItsFractionOfTheLargerArm` | KILLED | 1492ee7 |
| M423 | An outside owner's move mid-race replaces the snapshot | `src/core/libraries/RaceLib.sol` | `test_anOutsideOwnersMoveAtASync_isBlindAndKeepsTheSnapshot` | KILLED | c33e6b6 |
| M424 | An outside owner's move mid-race is not blind | `src/core/libraries/RaceLib.sol` | `test_anOutsideOwnersMoveAtASync_isBlindAndKeepsTheSnapshot` | KILLED | c33e6b6 |
| M429 | The first notifyFrom opens a race | `src/core/libraries/RaceLib.sol` | `test_notify_firstSnapshotOpensNothing` | KILLED | c33e6b6 |
| M430 | Any shape is proportional | `src/core/libraries/RangeMath.sol` | `test_aNonProportionalChange_isHeldAtASwapAndBlockedAtTheClose` | KILLED | c33e6b6 |
| M431 | An empty range is proportional | `src/core/libraries/RangeMath.sol` | `test_anOutsideOwnerEmptyingItsRange_isAMoveAtASync` | KILLED | e15dd06 |
| M432 | A deposit writes the hook | `src/vault/ScoredVault.sol` | `test_noHookWrites_onADepositOrAWithdrawal` | KILLED | c33e6b6 |
| M433 | The mint follows a late whale up | `src/vault/ScoredVault.sol` | `test_aLateWhale_cannotRaiseAMint` | KILLED | c33e6b6 |
| M434 | The mint ignores shares burned since the commit | `src/vault/ScoredVault.sol` | `test_aBurnAfterACommit_lowersWhatAMintIsSizedOn` | KILLED | c33e6b6 |
| M435 | A commit does not write S_ref | `src/vault/ScoredVault.sol` | `test_theCommitWordIsWrittenAtLaunchAndAtACommit` | KILLED | c33e6b6 |
| M436 | A launch does not write S_ref | `src/vault/ScoredVault.sol` | `test_theCommitWordIsWrittenAtLaunchAndAtACommit` | KILLED | c33e6b6 |
| M437 | A mint ignores its own dilution | `src/vault/ScoredVault.sol` | `test_aGainMintsSRefTimesItsFifthOverOneLessIt` | KILLED | c33e6b6 |
| M443 | Zero main liquidity is minted anyway | `src/vault/ScoredVault.sol` | `test_oneSidedHoldings_goToTheSideRange_noRevert` | KILLED | c33e6b6 |
| M444 | The side range is dropped: its tokens sit idle | `src/vault/ScoredVault.sol` | `test_acrossExecute_noTokenMovesButThroughThePoolManager` | KILLED | c33e6b6 |
| M445 | A failed guard does not stop the move | `src/vault/ScoredVault.sol` | `test_theGuardsRunBeforeAnyBurn` | KILLED | c33e6b6 |
| M446 | The side range above the price may pass the top tick | `src/vault/VaultPlanner.sol` | `test_theSideRange_atTheTopAndBottomTicks` | KILLED | c33e6b6 |
| M447 | The side range below the price may pass the bottom tick | `src/vault/VaultPlanner.sol` | `test_theSideRange_atTheTopAndBottomTicks` | KILLED | c33e6b6 |
| M500 | Seat 0 can move in a running race | `src/core/libraries/RaceLib.sol` | `test_seatZeroCannotMoveInARace_andCannotArmInOne` | KILLED | c33e6b6 |
| M501 | A commit opens while a race runs | `src/core/libraries/RaceLib.sol` | `test_aCommitWhileARaceRuns_reverts_untilItCloses` | KILLED | c33e6b6 |
| M502 | A lapse race does not block a commit | `src/core/libraries/RaceLib.sol` | `test_aLapseRaceRunning_alsoBlocksACommit` | KILLED | c33e6b6 |
| M503 | A second commit replaces an armed one | `src/core/libraries/RaceLib.sol` | `test_recommitReverts_whilePending` | KILLED | c33e6b6 |
| M504 | An exit does not lower the mint base | `src/vault/ScoredVault.sol` | `test_theWord_isSetAtACommit_andOnlyEverFalls` | KILLED | c33e6b6 |
| M505 | A victim arriving after a rig is charged the mint | `src/vault/ScoredVault.sol` | `test_aRumpRigThenAVictimsDeposit_costsTheVictimNothing` | KILLED | c33e6b6 |
| M506 | No cap on what one race mints | `src/vault/ScoredVault.sol` | `test_oneRaceMints_atMostAHundredthOfTheSupply_theRestIsForfeit` | KILLED | c33e6b6 |
| M507 | The cap is a tenth of supply | `src/vault/ScoredVault.sol` | `test_justBelowAndAtTheCap` | KILLED | c33e6b6 |
| M508 | A capped mint leaves the mark behind, so pay stays owed | `src/vault/libraries/PayMath.sol` | `test_oneRaceMints_atMostAHundredthOfTheSupply_theRestIsForfeit` | KILLED | 1492ee7 |
| M509 | Deposits run in the mark window | `src/vault/ScoredVault.sol` | `test_noDeposit_fromTheMarkWindowUntilTheClose_exitsUntouched` | KILLED | c33e6b6 |
| M510 | The window starts a second late | `src/vault/ScoredVault.sol` | `test_noDeposit_fromTheMarkWindowUntilTheClose_exitsUntouched` | KILLED | c33e6b6 |
| M511 | The refusal starts at H, not at the window | `src/vault/ScoredVault.sol` | `test_noDeposit_fromTheMarkWindowUntilTheClose_exitsUntouched` | KILLED | c33e6b6 |
| M512 | The vault takes any window | `src/core/libraries/Layout.sol` | `test_theVaultsConstructorHasTheFloor` | KILLED | c33e6b6 |
| M513 | The hook takes any window | `src/core/RefereeHook.sol` | `test_theHookHasTheFloor` | KILLED | c33e6b6 |
| M514 | No checkpoint is written | `src/core/RefereeHook.sol` | `test_theCheckpointsMoveAtMostOncePer15Minutes_atTheFirstSwapOfABlock` | KILLED | c33e6b6 |
| M515 | The next checkpoint is never scheduled | `src/core/RefereeHook.sol` | `test_theCheckpointsMoveAtMostOncePer15Minutes_atTheFirstSwapOfABlock` | KILLED | c33e6b6 |
| M516 | The older never moves | `src/core/RefereeHook.sol` | `test_theCheckpointsMoveAtMostOncePer15Minutes_atTheFirstSwapOfABlock` | KILLED | c33e6b6 |
| M517 | A young anchor is accepted | `src/core/libraries/RaceLib.sol` | `test_aFirstCommit_waitsFifteenMinutes` | KILLED | c33e6b6 |
| M518 | No anchor at a commit | `src/core/libraries/RaceLib.sol` | `test_aCommitOver60TicksFromTheMean_isRefused_andARestoreLetsItRetry` | KILLED | c33e6b6 |
| M519 | The anchor band is wider | `src/core/libraries/Layout.sol` | `test_aCommitOver60TicksFromTheMean_isRefused_andARestoreLetsItRetry` | KILLED | c33e6b6 |
| M520 | The anchor band is narrower | `src/core/libraries/Layout.sol` | `test_exactlyAt60Ticks_passes_atBothSides` | KILLED | c33e6b6 |
| M521 | The cumulative is not extended to now | `src/core/libraries/RaceLib.sol` | `test_aPoolWithNoSwapsSinceItsCheckpoint_extendsAtTheCurrentTick` | KILLED | c33e6b6 |
| M522 | The checkpoints are not seeded | `src/core/RefereeHook.sol` | `test_aFirstCommit_waitsFifteenMinutes` | KILLED | c33e6b6 |
| M523 | The mean runs from the newer checkpoint | `src/core/libraries/RaceLib.sol` | `test_aHeldPush_movesTheMeanOnlyByItsLength` | KILLED | c33e6b6 |
| M524 | The reference is this block, not the drawn one | `src/vault/VaultPlanner.sol` | `test_openingPrice_isTheDrawnBlocks` | KILLED | c33e6b6 |
| M525 | The guard is not checked against the reference | `src/vault/VaultPlanner.sol` | `test_spotPastTheFeeFromTheReference_isRefused_inALaterBlockToo` | KILLED | c33e6b6 |
| M526 | The guard is the whole fee in square-root price | `src/vault/VaultPlanner.sol` | `test_theGuardIsTheHalfFeeFactor_withItsCap` | KILLED | c33e6b6 |
| M527 | The guard has no cap | `src/vault/VaultPlanner.sol` | `test_theGuardIsTheHalfFeeFactor_withItsCap` | KILLED | c33e6b6 |
| M528 | Any fee is accepted | `src/vault/ScoredVault.sol` | `test_aFeeBelowTheFloor_isRefusedAtCreate` | KILLED | c33e6b6 |
| M529 | The fee floor is 1 bp higher | `src/vault/ScoredVault.sol` | `test_aFeeBelowTheFloor_isRefusedAtCreate` | KILLED | c33e6b6 |
| M532 | A vault-only step outside its twin counts its fee as a loss | `src/core/RefereeHook.sol` | `test_aVaultOnlyStepOutsideItsTwin_isExcludedAndCountsNoLoss` | KILLED | c33e6b6 |
| M533 | A saturated excluded word does not void | `src/core/RefereeHook.sol` | `test_aSaturatedExcludedWord_voids` | KILLED | c33e6b6 |
| M534 | A short settle passes | `src/vault/ScoredVault.sol` | `test_aFeeOnTransferToken_isRefusedAtADeposit_andExitsStillRun` | KILLED | c33e6b6 |
| M535 | The shape tolerance is the whole amount | `src/core/libraries/RangeMath.sol` | `testFuzz_proportionalAtAnyScale_upToARoundingUnit` | KILLED | c33e6b6 |
| M536 | No rounding allowance in the shape test | `src/core/libraries/RangeMath.sol` | `testFuzz_proportionalAtAnyScale_upToARoundingUnit` | KILLED | c33e6b6 |
| M537 | Seat 0 goes through the shape test again | `src/core/RefereeHook.sol` | `test_seatZerosOnlyShapeRule_isDead` | KILLED | c33e6b6 |
| M539 | The reference band is wider by a tick | `src/core/libraries/Layout.sol` | `test_aReferenceOver120TicksFromTheCommitTick_isRefused` | KILLED | c33e6b6 |
| M540 | The reference band is narrower by a tick | `src/core/libraries/Layout.sol` | `test_aReferenceAt120TicksFromTheCommitTick_runs` | KILLED | c33e6b6 |
| M541 | The step is twice H / 180 | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | c33e6b6 |
| M542 | No floor on the step | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | c33e6b6 |
| M543 | No cap on the step | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | c33e6b6 |
| M544 | The step can be under two spacings | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | c33e6b6 |
| M545 | The span is not seeded at the launch | `src/vault/ScoredVault.sol` | `test_theSpan_seedsFromTheLaunch_andFollowsTheHolding` | KILLED | c33e6b6 |
| M546 | The span never follows the holding | `src/vault/ScoredVault.sol` | `test_theSpan_seedsFromTheLaunch_andFollowsTheHolding` | KILLED | c33e6b6 |
| M547 | A wide main range of dust widens the span | `src/vault/ScoredVault.sol` | `test_aWideRangeOfDust_doesNotWidenTheSpan` | KILLED | c33e6b6 |
| M548 | A side range of dust widens the span | `src/vault/ScoredVault.sol` | `test_aSideRangeOfDust_doesNotWidenTheSpan` | KILLED | c33e6b6 |
| M549 | An empty holding rewrites the span | `src/vault/ScoredVault.sol` | `test_anEmptyHolding_keepsTheLastTicks` | KILLED | c33e6b6 |
| M550 | A vault jumps: today's move anywhere | `src/vault/VaultPlanner.sol` | `test_theEmptyPoolAttack_takesAtMostOneStep_atAnySize` | KILLED | c33e6b6 |
| M551 | A full-range commit past the step runs | `src/vault/VaultPlanner.sol` | `test_aFullRangeCommitPastTheStep_refuses_andWithinItRuns` | KILLED | c33e6b6 |
| M552 | A bid is referenced at the pushed price | `src/vault/VaultPlanner.sol` | `test_theRaceStoresTheMovesCentre` | KILLED | c33e6b6 |
| M553 | A bid also places the side range | `src/vault/ScoredVault.sol` | `test_aBidLeavesTheOtherTokenIdle` | KILLED | c33e6b6 |
| M554 | A bid ends past the step | `src/vault/VaultPlanner.sol` | `test_aTickPastTheStep_onlyBids` | KILLED | c33e6b6 |
| M555 | The mirror bid starts past the step | `src/vault/VaultPlanner.sol` | `test_theMirror_belowTheSpan` | KILLED | c33e6b6 |
| M556 | The guard on the block's open is the whole fee | `src/vault/VaultPlanner.sol` | `test_aPushToTheOldEdge_isRefusedInItsBlock` | KILLED | c33e6b6 |
| M557 | Token0's side range ignores the reference | `src/vault/VaultPlanner.sol` | `test_theSideRange_startsBeyondTheHigherOrTheLower` | KILLED | c33e6b6 |
| M558 | Token1's side range ignores the reference | `src/vault/VaultPlanner.sol` | `test_theSideRange_startsBeyondTheHigherOrTheLower` | KILLED | c33e6b6 |
| M559 | Fees are valued at the mark | `src/core/libraries/ScoreLib.sol` | `test_aFreeMark_cannotPriceAFeeUp` | KILLED | 1492ee7 |
| M560 | The centre is spot, not the move's reference | `src/core/libraries/RaceLib.sol` | `test_theRaceStoresTheMovesCentre` | KILLED | c33e6b6 |
| M561 | The centre is not stored | `src/core/libraries/RaceLib.sol` | `test_aNormalMovesCentre_isItsReference` | KILLED | c33e6b6 |
| M562 | Odds of 1 in 48 again | `src/vault/libraries/DrawLib.sol` | `test_constantsWithinBlockhashRange` | KILLED | 1492ee7 |
| M563 | A forced draw at c + 200 | `src/vault/libraries/DrawLib.sol` | `test_noHitByTheLastDrawBlock_hasNoDraw_andTheCommitLapses` | KILLED | 1492ee7 |
| M564 | A lapse centres on spot | `src/core/libraries/RaceLib.sol` | `test_aOneBoundaryPush_cannotHideAScoredLapsesLoss` | KILLED | c33e6b6 |
| M565 | A lapse values at spot | `src/core/libraries/RaceLib.sol` | `test_aLapseValuesAtThatMean` | KILLED | c33e6b6 |
| M566 | A lapse range around spot | `src/core/libraries/RaceLib.sol` | `test_aLapseCentresOnTheAnchorMean_inASwapToo` | KILLED | c33e6b6 |
| M567 | The side range counts by the remainder, not by what it placed | `src/vault/ScoredVault.sol` | `test_theSpanCountsWhatTheSideRangePlaced_notTheRemainder` | KILLED | c33e6b6 |
| M568 | The side range places token0 first, whatever the value | `src/vault/VaultPlanner.sol` | `test_aDustSideRange_cannotCarryTheSpan_atALowPrice` | KILLED | c33e6b6 |
| M569 | The side range places the smaller remainder by value | `src/vault/VaultPlanner.sol` | `test_aDustSideRange_cannotCarryTheSpan_atALowPrice` | KILLED | c33e6b6 |
| M570 | What is left is valued before the side range takes its tokens | `src/vault/ScoredVault.sol` | `test_theSpan_seedsFromTheLaunch_andFollowsTheHolding` | KILLED | c33e6b6 |
| M571 | An empty adapter address is accepted | `src/core/RefereeHook.sol` | `test_enrol_refusesWithoutAnAdapter` | KILLED | c33e6b6 |
| M618 | A thin step blocks the gain again | `src/core/libraries/Layout.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | c33e6b6 |
| M619 | The gain cap ignores the left-out credit | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | 1492ee7 |
| M620 | Left-out credit weighs one fee, not twenty | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | 1492ee7 |
| M621 | Token1's left-out credit comes off token0's fees | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | 1492ee7 |
| M622 | A first holding is seasoned like a move | `src/core/libraries/RaceLib.sol` | `test_aBadLaunchOffCentre_thenARecentre_earnsNothing` | KILLED | c33e6b6 |
| M623 | A first holding keeps its launch-time seasoning | `src/core/libraries/RaceLib.sol` | `test_aBadLaunchOffCentre_thenARecentre_earnsNothing` | KILLED | c33e6b6 |
| M624 | An outside win counts no gain again | `src/core/libraries/Layout.sol` | `test_anOutsideWin_isRecordedWithBothBounds_andMarkedUnpaid` | KILLED | c33e6b6 |
| M625 | A book is read through the Arrakis adapter | `src/core/libraries/RaceLib.sol` | `test_aMove_opensARaceAgainstTheBookItLeft_firstOneUnseasoned` | KILLED | c33e6b6 |
| M626 | A book's positions are looked up under its owner | `src/core/libraries/RaceLib.sol` | `test_aMove_opensARaceAgainstTheBookItLeft_firstOneUnseasoned` | KILLED | c33e6b6 |
| M627 | An outside race opens with no floor | `src/core/libraries/RaceLib.sol` | `test_aMoveToDust_opensNoRace_andAnIdleSeatAddsNoSwapWork` | KILLED | c33e6b6 |
| M628 | A race opens on a book changed in this block | `src/core/libraries/RaceLib.sol` | `test_aRaceOpensOnlyInALaterBlock` | KILLED | c33e6b6 |
| M629 | A race opens on dust | `src/core/libraries/RaceLib.sol` | `test_aMoveToDustOrOutOfRange_opensNoRace` | KILLED | c33e6b6 |
| M630 | A holding's size is not taken against active liquidity | `src/core/RefereeReader.sol` | `test_aMoveToDustOrOutOfRange_opensNoRace` | KILLED | c33e6b6 |
| M631 | A race opens where nothing is active | `src/core/RefereeReader.sol` | `test_aRaceCannotOpenWhereThePoolHasNoActiveLiquidity` | KILLED | c33e6b6 |
| M632 | A book's snapshot is looked up under its owner | `src/core/RefereeReader.sol` | `test_aPositionBook_isEnrolledThroughThePositionAdapter` | KILLED | c33e6b6 |
| M633 | A seated book's share is read under its owner | `src/core/RefereeReader.sol` | `test_aLargeBook_isNotDisplacedByASmallerOne` | KILLED | c33e6b6 |
| M634 | A book is seated without its route | `src/core/RefereeReader.sol` | `test_aPositionBook_isEnrolledThroughThePositionAdapter` | KILLED | c33e6b6 |
| M635 | An enrolled holding is seasoned from enrolment | `src/core/RefereeReader.sol` | `test_aMove_opensARaceAgainstTheBookItLeft_firstOneUnseasoned` | KILLED | c33e6b6 |
| M636 | A swap reads a book's positions under its owner | `src/core/RefereeHook.sol` | `test_anOutsideWin_isRecordedWithBothBounds_andMarkedUnpaid` | KILLED | c33e6b6 |
| M637 | Anyone enrols a book | `src/core/RefereeHook.sol` | `test_onlyTheOwnerOrItsOperator_mayEnrolABook` | KILLED | c33e6b6 |
| M638 | The owner itself cannot enrol its book | `src/core/RefereeHook.sol` | `test_onlyTheOwnerOrItsOperator_mayEnrolABook` | KILLED | c33e6b6 |
| M639 | Evict reads a book through the Arrakis adapter | `src/core/RefereeHook.sol` | `test_aTransferMidRace_keepsTheRace_thenTheSeatIsFree` | KILLED | c33e6b6 |
| M640 | Evict looks a book up under its owner | `src/core/RefereeHook.sol` | `test_aLiveBook_cannotBeEvicted` | KILLED | c33e6b6 |
| M641 | The lens hides a book's route | `src/periphery/RefereeLens.sol` | `test_aPositionBook_isEnrolledThroughThePositionAdapter` | KILLED | 1492ee7 |
| M642 | A third token joins a book | `src/periphery/PositionAdapter.sol` | `test_aBook_holdsTheOwnersSubscribedTokens_atMostTwo` | KILLED | 1492ee7 |
| M643 | A book spans two pools | `src/periphery/PositionAdapter.sol` | `test_aBook_staysInOnePool` | KILLED | 1492ee7 |
| M644 | A token id wider than the salt field joins a book | `src/periphery/PositionAdapter.sol` | `test_tokenIdsWiderThanTheSaltField_areRefused` | KILLED | 1492ee7 |
| M645 | A book changed in this block is accepted | `src/periphery/PositionAdapter.sol` | `test_aBookChangedInThisBlock_isNotAccepted` | KILLED | 1492ee7 |
| M646 | A liquidity change leaves the book unmarked | `src/periphery/PositionAdapter.sol` | `test_aLiquidityChangeInThisBlock_isNotAccepted` | KILLED | 1492ee7 |
| M647 | An unsubscribed token is still read | `src/periphery/PositionAdapter.sol` | `test_aLostUnsubscribeNotice_neverCountsAnUnsubscribedPosition` | KILLED | 1492ee7 |
| M648 | A transferred token is still read | `src/periphery/PositionAdapter.sol` | `test_aLostTransferNotice_neverCountsATokenResubscribedByItsNewOwner` | KILLED | 1492ee7 |
| M649 | A burned token stays in the book | `src/periphery/PositionAdapter.sol` | `test_anEmptiedBook_isNotAcceptedInLaterBlocks` | KILLED | 1492ee7 |
| M650 | A commit with no drawn block reads the ring as if block 0 were drawn | `src/vault/VaultPlanner.sol` | `test_aCommitWithNoDrawLapses` | KILLED | c33e6b6 |
| M651 | A fresh draw is queued while the window is still open | `src/vault/VaultPlanner.sol` | `test_aRedrawOpensAtTheWindowsLastBlock_andEndsBeforeTheLapseBlock` | KILLED | c33e6b6 |
| M652 | A fresh draw only after the window's last block | `src/vault/VaultPlanner.sol` | `test_aRedrawOpensAtTheWindowsLastBlock_andEndsBeforeTheLapseBlock` | KILLED | c33e6b6 |
| M653 | A reference past the commit-tick band queues a fresh draw | `src/vault/VaultPlanner.sol` | `test_aCommitQueuesAFreshDraw_onlyWhenItsReferenceWasInTheBand_andNoLaterBlockLetTheGuardsPass` | KILLED | c33e6b6 |
| M654 | A ring that no longer reaches the drawn block still counts | `src/vault/VaultPlanner.sol` | `test_aRedrawNeedsTheRingToReachBackToTheDrawnBlock` | KILLED | c33e6b6 |
| M655 | A block counts as refused when only its open is past the fee, though a quarter-fee swap back would pass | `src/vault/VaultPlanner.sol` | `test_aCommitQueuesAFreshDraw_onlyWhenItsReferenceWasInTheBand_andNoLaterBlockLetTheGuardsPass` | KILLED | c33e6b6 |
| M656 | The window's last opens are skipped | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | c33e6b6 |
| M657 | The in-block guard taken at the whole fee | `src/vault/VaultPlanner.sol` | `test_reachable_isBothGuardsAtTheirEdges` | KILLED | c33e6b6 |
| M658 | The in-block guard uncapped | `src/vault/VaultPlanner.sol` | `test_reachable_isBothGuardsAtTheirEdges` | KILLED | c33e6b6 |
| M659 | Reach checked on one side only | `src/vault/VaultPlanner.sol` | `test_reachable_isBothGuardsAtTheirEdges` | KILLED | c33e6b6 |
| M660 | A price after the window's last open counts for the window | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | c33e6b6 |
| M661 | The blocks after the window's last swap are not read | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | c33e6b6 |
| M662 | The window's last opens read from spot instead of the first entry after the window | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | c33e6b6 |
| M663 | A window block's own open is not read | `src/vault/VaultPlanner.sol` | `test_aCommitQueuesAFreshDraw_onlyWhenItsReferenceWasInTheBand_andNoLaterBlockLetTheGuardsPass` | KILLED | c33e6b6 |
| M664 | An older block's open taken as the reference when the drawn block had no swap | `src/vault/VaultPlanner.sol` | `test_aDrawnBlockWithNoSwap_opensItsNextBlockAtTheReference_andNeverQueues` | KILLED | c33e6b6 |
| M665 | Any commit may queue a fresh draw | `src/vault/ScoredVault.sol` | `test_anyOtherCommitLapsesExactlyAsToday_aCuratorThatDoesNotExecuteWhileTheGuardsPass` | KILLED | c33e6b6 |
| M666 | A fresh draw keeps the old id | `src/vault/ScoredVault.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | c33e6b6 |
| M667 | A fresh draw keeps the old commit block, so no new window | `src/vault/ScoredVault.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | c33e6b6 |
| M668 | A fresh draw leaves the armed lapse block where it was | `src/vault/ScoredVault.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | c33e6b6 |
| M669 | A commit stays pending past its lapse block | `src/vault/ScoredVault.sol` | `test_aCommitIsPending_acrossAFreshDraw_untilTheMoveOrTheLapseBlock` | KILLED | c33e6b6 |
| M670 | An outside seat moves the vault's armed lapse | `src/core/libraries/RaceLib.sol` | `test_anOutsideSeat_cannotRearmThePoolsLapse` | KILLED | c33e6b6 |
| M671 | A lapse block rearmed with nothing armed | `src/core/libraries/RaceLib.sol` | `test_aMovedCommit_cannotBeRearmed` | KILLED | c33e6b6 |
| M672 | A due lapse rearmed | `src/core/libraries/RaceLib.sol` | `test_onlyTheVaultMayRearmItsLapse_andOnlyLater` | KILLED | c33e6b6 |
| M673 | A lapse block rearmed earlier | `src/core/libraries/RaceLib.sol` | `test_onlyTheVaultMayRearmItsLapse_andOnlyLater` | KILLED | c33e6b6 |
| M674 | The new lapse block is written over the old one's bits | `src/core/libraries/RaceLib.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | c33e6b6 |
| M675 | No fee cap at create | `src/vault/VaultFactory.sol` | `test_aFeeAboveSixtyBasisPoints_isRefusedAtCreate` | KILLED | 1492ee7 |
| M676 | The fee cap one pip higher | `src/vault/VaultFactory.sol` | `test_aFeeAboveSixtyBasisPoints_isRefusedAtCreate` | KILLED | 1492ee7 |
| M677 | The hook's rearm does nothing | `src/core/RefereeHook.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | c33e6b6 |
| M700 | A step after a flow is scored at the live size, fast path | `src/core/RefereeHook.sol` | `test_huntA_aHeldDeposit_2xPool_wideMove_changesNothingBeyondRounding` | KILLED | c33e6b6 |
| M701 | The pool keeps the vault's live liquidity: the twin's share and THIN move with a flow | `src/core/RefereeHook.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | c33e6b6 |
| M702 | The step's pool stays at its live size | `src/core/libraries/CreditMath.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | 1492ee7 |
| M703 | The step's fee stays the live pool's | `src/core/libraries/CreditMath.sol` | `test_theStepAtTheOpeningSize_isTheStepWhenNothingFlowed_andRoundsItsFeeUp` | KILLED | 1492ee7 |
| M704 | The opening-size pool is not capped and truncates | `src/core/libraries/CreditMath.sol` | `testFuzz_theStepAtTheOpeningSize_neverOverflows_insideThePoolManagersLimits` | KILLED | 1492ee7 |
| M705 | The real lane takes the live liquidity | `src/core/RefereeHook.sol` | `test_aFlow_leavesTheLanesPerOpeningUnit` | KILLED | c33e6b6 |
| M706 | The twin's denominators take the real arm's live liquidity | `src/core/RefereeHook.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | c33e6b6 |
| M707 | A clip is rescaled by the live size, as before the fix | `src/core/RefereeHook.sol` | `test_aClippedStepAfterAFlow_isTheStepOfItsOpeningSize` | KILLED | c33e6b6 |
| M708 | A replayed step after a flow is scored at the live size | `src/core/RefereeReplay.sol` | `testFuzz_replay_matchesTheFastPathAtAnyScale` | KILLED | 1492ee7 |
| M709 | The replay keeps the vault's live liquidity in the pool | `src/core/RefereeReplay.sol` | `test_aCrossingSwapAfterAFlow_isTheSwapOfItsOpeningSize` | KILLED | 1492ee7 |
| M710 | Deposits run while a commit is pending | `src/vault/ScoredVault.sol` | `test_aDeposit_isRefusedWhileACommitIsPending_andExitsStayOpen` | KILLED | c33e6b6 |
| M711 | The refusal outlasts the lapse block | `src/vault/ScoredVault.sol` | `test_aDeposit_staysRefusedAcrossAQueuedRedraw_untilItsLapseBlock` | KILLED | c33e6b6 |
| M712 | Exits are refused too while a commit is pending | `src/vault/ScoredVault.sol` | `test_aDeposit_isRefusedWhileACommitIsPending_andExitsStayOpen` | KILLED | c33e6b6 |
| M713 | A deposit runs behind a push in its own block | `src/vault/ScoredVault.sol` | `test_aDepositSandwichedInItsOwnBlock_isRefused` | KILLED | c33e6b6 |
| M714 | The deposit guard is the whole fee, not a quarter | `src/vault/ScoredVault.sol` | `test_aDepositSandwichedInItsOwnBlock_isRefused` | KILLED | c33e6b6 |
| M715 | MARK tests the one-block tick at H again | `src/core/libraries/ScoreLib.sol` | `test_aOneBlockPushAcrossTheHorizon_keepsAPaidWin` | KILLED | 1492ee7 |
| M716 | The short window's start is latched at the swap, not at H - sw | `src/core/RefereeHook.sol` | `test_mark_shortLatch_isTheCumulativeAtTheShortWindowsStart` | KILLED | c33e6b6 |
| M717 | The short window is the whole mark window | `src/core/libraries/Layout.sol` | `test_aPushHeldThroughTheShortWindow_stillSetsMark` | KILLED | c33e6b6 |
| M718 | No event is due at the short window's start | `src/core/libraries/Layout.sol` | `test_theShortWindowsStart_isLatchedByTheFirstSwapAfterIt` | KILLED | c33e6b6 |
| M719 | The walk ignores the twin's edges, so a piece can straddle one | `src/core/RefereeReplay.sol` | `test_dustAtTheTwinsEdges_splitsAThinStep_theTailAddsNothing_stated` | KILLED | 1492ee7 |
| M720 | The walk applies a crossed tick's liquidity the wrong way | `src/core/RefereeReplay.sol` | `test_aTailAcrossADepthChange_creditsTheTwinAsTheExactReplay` | KILLED | 1492ee7 |
| M721 | The walk never cuts a piece where the liquidity changes | `src/core/RefereeReplay.sol` | `testFuzz_dust_leavesTheResult_whereTheOtherLiquidityVaries` | KILLED | 1492ee7 |
| M722 | A seat merges its pieces across a change of liquidity | `src/core/RefereeReplay.sol` | `testFuzz_dust_leavesTheResult_whereTheOtherLiquidityVaries` | KILLED | 1492ee7 |
| M723 | A tail counts the exact fee, the PoolManager's rounding included | `src/core/RefereeReplay.sol` | `test_aRumpsOneWeiTicks_cannotInflateItsTailFee` | KILLED | 1492ee7 |
| M724 | The real arm books the steps' estimate, not the exact fee | `src/core/RefereeReplay.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | 1492ee7 |
| M725 | Growth inside, with the tick below the range, taken the wrong way round | `src/core/libraries/CreditMath.sol` | `test_growthInside_acrossCrossingsBothWays` | KILLED | 1492ee7 |
| M726 | A tick on the upper edge counted inside the range | `src/core/libraries/CreditMath.sol` | `test_growthInside_atTheRangesEdges` | KILLED | 1492ee7 |
| M727 | Before a swap, token0's growth outside is read whatever token pays the fee | `src/core/RefereeHook.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | c33e6b6 |
| M728 | After a swap, the other token's growth outside is read | `src/core/RefereeReplay.sol` | `testFuzz_realArm_isThePositionsOwnFee_throughTails` | KILLED | 1492ee7 |
| M729 | Before a swap, the edges' growth outside are swapped | `src/core/RefereeHook.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | c33e6b6 |
| M730 | The replay is not given the growth inside before the swap | `src/core/RefereeHook.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | c33e6b6 |
| M731 | A piece is scored at its thinnest liquidity whoever holds more | `src/core/RefereeReplay.sol` | `testFuzz_aPiece_neverScoresTheOwnerAboveAStepInsideIt` | KILLED | 1492ee7 |
| M732 | Depth cuts count where no racing seat holds anything, so one-wei ticks there use them up | `src/core/RefereeReplay.sol` | `test_oneWeiTicksInAnEmptyStretch_cannotUseUpTheCuts` | KILLED | 1492ee7 |
| M734 | A close forgets the next checkpoint | `src/core/libraries/RaceLib.sol` | `test_theCheckpointStaysScheduled_acrossARaceThatOpensAndCloses` | KILLED | c33e6b6 |
| M735 | An outside race counts liquidity wherever its ranges sit | `src/core/RefereeReader.sol` | `test_aSquatterOutOfRange_opensNoRace_andALargerOwnerTakesTheSeat` | KILLED | c33e6b6 |
| M736 | An outside seat that withdrew is still present | `src/core/RefereeHook.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | c33e6b6 |
| M737 | An absent seat is still read by every swap | `src/core/RefereeHook.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | c33e6b6 |
| M738 | Absence is measured on the total, not on each range | `src/core/libraries/RangeMath.sol` | `test_emptyingOneRangeOfTwo_isAbsentToo` | KILLED | c33e6b6 |
| M739 | Absent only under a quarter of its size at the move | `src/core/libraries/RangeMath.sol` | `test_keepingHalf_staysRead_andLessIsAbsent` | KILLED | c33e6b6 |
| M740 | Exactly half its size at the move is absent | `src/core/libraries/RangeMath.sol` | `test_keepingHalf_staysRead_andLessIsAbsent` | KILLED | c33e6b6 |
| M741 | The vault's exits can mark it absent | `src/core/RefereeHook.sol` | `test_theVaultIsNeverAbsent_whateverItsSize` | KILLED | c33e6b6 |
| M742 | An absent seat races again at once | `src/core/libraries/RaceLib.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | c33e6b6 |
| M743 | The sit-out lasts a horizon, not a mark window | `src/core/libraries/RaceLib.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | c33e6b6 |
| M744 | A race out of range at its own mark is present | `src/core/libraries/RaceLib.sol` | `test_aRaceThePriceLeftByItsMark_closesAbsent_andOneStillInRangeDoesNot` | KILLED | c33e6b6 |
| M745 | The vault can close absent | `src/core/libraries/RaceLib.sol` | `test_aRaceThePriceLeftByItsMark_closesAbsent_andOneStillInRangeDoesNot` | KILLED | c33e6b6 |
| M746 | At the mark, a far range that never was in range counts against the holding | `src/core/libraries/RaceLib.sol` | `test_aRaceThePriceLeftByItsMark_closesAbsent_andOneStillInRangeDoesNot` | KILLED | c33e6b6 |
| M800 | Lapses count toward firing | `src/vault/VaultPlanner.sol` | `test_aLapse_neverMovesTheDrawdown` | KILLED | c33e6b6 |
| M801 | A loss counts at the stricter credit instead of the fair share | `src/vault/VaultPlanner.sol` | `test_aLoss_addsItsFairLoss_cappedAtOnePercent` | KILLED | c33e6b6 |
| M802 | Every fall of the series counts, a no call's shortfall too | `src/vault/ScoredVault.sol` | `test_aNoCallShortfall_neverMovesTheDrawdown` | KILLED | c33e6b6 |
| M803 | No 1% cap a race | `src/vault/VaultPlanner.sol` | `test_threeOnePercentLosses_passTheFloor_twoDoNot` | KILLED | c33e6b6 |
| M804 | Gains never lower the drawdown | `src/vault/ScoredVault.sol` | `test_aCountedGain_winsBackTheDrawdown_butBanksNothingBelowZero` | KILLED | c33e6b6 |
| M805 | A gain larger than the drawdown leaves it | `src/vault/ScoredVault.sol` | `test_aCountedGain_winsBackTheDrawdown_butBanksNothingBelowZero` | KILLED | c33e6b6 |
| M806 | The floor at > instead of >= | `src/vault/ScoredVault.sol` | `test_threeOnePercentLosses_passTheFloor_twoDoNot` | KILLED | c33e6b6 |
| M807 | A fired curator may still commit | `src/vault/ScoredVault.sol` | `test_pastTheFloor_commitAndDepositRevertFired_withdrawPays` | KILLED | c33e6b6 |
| M808 | A fired vault still takes deposits | `src/vault/ScoredVault.sol` | `test_pastTheFloor_commitAndDepositRevertFired_withdrawPays` | KILLED | c33e6b6 |
| M809 | fire() without the floor | `src/vault/ScoredVault.sol` | `test_fire_refusedAboveTheFloor_andTwice` | KILLED | c33e6b6 |
| M810 | fire() runs again on a parked vault | `src/vault/ScoredVault.sol` | `test_fire_refusedAboveTheFloor_andTwice` | KILLED | c33e6b6 |
| M811 | fire() never marks the vault parked | `src/vault/ScoredVault.sol` | `test_fire_refusedAboveTheFloor_andTwice` | KILLED | c33e6b6 |
| M812 | fire() leaves the ranges in the pool | `src/vault/ScoredVault.sol` | `test_fire_isAnyones_burnsBothRangesIntoClaims_andEveryHolderExitsAtItsShare` | KILLED | c33e6b6 |
| M813 | An exit is refused past the floor | `src/vault/ScoredVault.sol` | `test_pastTheFloor_commitAndDepositRevertFired_withdrawPays` | KILLED | c33e6b6 |
| M814 | The planner reads the first unseen card instead of the newest | `src/vault/VaultPlanner.sol` | `test_aZeroDeltaCardBeforeALoss_theLossIsReadFromTheNewestCard` | KILLED | c33e6b6 |
| M815 | A gain after the floor unfires the curator | `src/vault/ScoredVault.sol` | `test_aFiredVault_staysFired_whateverTheRecordDoesNext` | KILLED | c33e6b6 |
| M816 | The drawdown is never scored | `src/vault/ScoredVault.sol` | `test_threeOnePercentLosses_passTheFloor_twoDoNot` | KILLED | c33e6b6 |
| M820 | Capacity ignores pay | `src/vault/ScoredVault.sol` | `test_aPaidWin_raisesCapacityByAHundredTimesItsPay` | KILLED | c33e6b6 |
| M821 | A claw-back leaves the pay it burned in capacity | `src/vault/ScoredVault.sol` | `test_vesting_keepsCapacity_aClawBackLowersIt` | KILLED | c33e6b6 |
| M822 | A deposit exactly to capacity is refused | `src/vault/ScoredVault.sol` | `test_aDepositExactlyToCapacity_passes_oneMoreShareRevertsOverCap` | KILLED | c33e6b6 |
| M823 | No cap on deposits | `src/vault/ScoredVault.sol` | `test_aDepositExactlyToCapacity_passes_oneMoreShareRevertsOverCap` | KILLED | c33e6b6 |
| M824 | An exit is refused over capacity | `src/vault/ScoredVault.sol` | `test_overCapacity_depositsWait_exitsStayOpen` | KILLED | c33e6b6 |
| M825 | Vesting takes capacity away | `src/vault/ScoredVault.sol` | `test_vesting_keepsCapacity_aClawBackLowersIt` | KILLED | c33e6b6 |
| M826 | The launch base is a hundred seeds | `src/vault/ScoredVault.sol` | `test_capacity_startsAtTenTimesTheLaunch` | KILLED | c33e6b6 |
| M827 | A thousand shares of capacity per pay share | `src/vault/ScoredVault.sol` | `test_aPaidWin_raisesCapacityByAHundredTimesItsPay` | KILLED | c33e6b6 |
| M828 | A pay mint does not count as kept | `src/vault/ScoredVault.sol` | `test_aPaidWin_raisesCapacityByAHundredTimesItsPay` | KILLED | c33e6b6 |

342 of 342 mutants killed: 256 rerun on c33e6b6 (four of them on e15dd06, with their new tests) and 86 on 1492ee7.
