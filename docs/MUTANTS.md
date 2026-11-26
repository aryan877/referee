# Planted mutants

Each mutant replaces one critical line of `src/`, runs its named test through the `mutant` profile (legacy
codegen, sparse build) and restores the file (`python3 -I test/mutants/run.py`, which takes row ids to run a subset).

The last column is the commit each row was last run on.

- 256 rows are in files changed since the last complete run on 5bf0fa6: `RefereeHook`, `RefereeReader`, `Layout`,
  `RaceLib`, `RangeMath`, `ScoredVault` and `VaultPlanner`. They were run again on f6d8f25: 252 killed and 4 survived
  (M130, M131, M402, M431): on the current code their tests no longer reached the lines those four change. New tests
  do, and the four were run again on 5a207d4 against them: all killed.
- 86 rows are in files unchanged since 5bf0fa6 and keep their result from that complete run.

| Id | Mutant | File | Caught by | Result | Run on |
|---|---|---|---|---|---|
| M01 | No 1.5x cap: a wash through dust is credited | `src/core/libraries/CreditMath.sol` | `test_twin_unmovedBySameWash` | KILLED | 5bf0fa6 |
| M02 | Cap at 2x the trade share instead of 1.5x | `src/core/libraries/CreditMath.sol` | `test_creditMath_capBindsAboveOneAndAHalf` | KILLED | 5bf0fa6 |
| M03 | Conservative credit is the trade share only | `src/core/libraries/CreditMath.sol` | `test_creditMath_capBindsAboveOneAndAHalf` | KILLED | 5bf0fa6 |
| M04 | Trade share ignores the twin's other range where the two overlap | `src/core/libraries/CreditMath.sol` | `test_twin_twoRange_arrakisShape_equalsMirrorLP_toTheWei` | KILLED | 5bf0fa6 |
| M05 | Twin credit per unit of twin liquidity uses the pool's liquidity | `src/core/libraries/CreditMath.sol` | `test_twin_oneRange_equalsMirrorLP_toTheWei` | KILLED | 5bf0fa6 |
| M06 | Twin credited on the owner's own swap | `src/core/RefereeHook.sol` | `test_self_ownersOwnSwapNotCredited` | KILLED | f6d8f25 |
| M07 | Race freezes one second after its horizon | `src/core/RefereeHook.sol` | `test_freeze_firstSwapAtExactlyH` | KILLED | f6d8f25 |
| M08 | A touch after H applies the move before closing the race | `src/core/libraries/RaceLib.sol` | `test_moveAtHPlus1s_scoresPreMovePositions_opensNewRace` | KILLED | f6d8f25 |
| M09 | Mark at the settle-time spot tick instead of the latched TWAP | `src/core/libraries/ScoreLib.sol` | `test_mark_computedFromLatches_matchesHandTwap` | KILLED | 5bf0fa6 |
| M10 | Mark window starts at half its length | `src/core/libraries/RaceLib.sol` | `test_race_isExactlyH_markWindowLatched` | KILLED | f6d8f25 |
| M12 | A change nobody synced is still compared | `src/core/RefereeHook.sol` | `test_aHeldStep_countsItsLoss` | KILLED | f6d8f25 |
| M13 | Past the replay cap the race is not APPROX | `src/core/RefereeHook.sol` | `test_approx_firesAboveFourCrossings` | KILLED | f6d8f25 |
| M14 | MARK threshold 2,000 ticks instead of 200 | `src/core/libraries/ScoreLib.sol` | `test_mark_spotPushedAtHorizon` | KILLED | 5bf0fa6 |
| M16 | Unseasoned twin not flagged: the bait | `src/core/libraries/RaceLib.sol` | `test_unseasoned_firesOnFirstRace_andBlocksTheGain` | KILLED | f6d8f25 |
| M17 | Any held set counts as seasoned | `src/core/libraries/RaceLib.sol` | `test_execute_firstMoveBeforeH_isUnseasoned` | KILLED | f6d8f25 |
| M18 | The owner's own swap is not SELF | `src/core/RefereeHook.sol` | `test_self_ownersOwnSwapNotCredited` | KILLED | f6d8f25 |
| M19 | Gains counted on flagged races | `src/core/libraries/ScoreLib.sol` | `test_verdict_everyGainFlagBlocksTheGainOnly` | KILLED | 5bf0fa6 |
| M20 | Win decided on the trade bound | `src/core/libraries/ScoreLib.sol` | `test_verdict_winLossNoCall` | KILLED | 5bf0fa6 |
| M21 | Losses not counted | `src/core/libraries/ScoreLib.sol` | `test_lapseRace_lossCounts` | KILLED | 5bf0fa6 |
| M23 | Series mark follows the cumulative down | `src/core/libraries/RaceLib.sol` | `test_series_markNeverResets_andCardsAppend` | KILLED | f6d8f25 |
| M24 | Pay is the whole rise instead of 20% | `src/vault/libraries/PayMath.sol` | `test_pay_twentyPercentOfMarkRise_asAFractionOfTheVault` | KILLED | 5bf0fa6 |
| M25 | No claw-back after a loss | `src/vault/libraries/PayMath.sol` | `test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent` | KILLED | 5bf0fa6 |
| M26 | Claw-back does not lower the pay mark | `src/vault/libraries/PayMath.sol` | `test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent` | KILLED | 5bf0fa6 |
| M27 | Claw-back before vesting takes vested pay | `src/vault/ScoredVault.sol` | `test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent` | KILLED | f6d8f25 |
| M28 | Exit burns liquidity rounded up | `src/vault/ScoredVault.sol` | `test_withdraw_burnsProRataLiquidityRoundedDown` | KILLED | f6d8f25 |
| M29 | Exit rounds the fees and claims slice up, for the exiter | `src/vault/ScoredVault.sol` | `testFuzz_exit_proRata` | KILLED | f6d8f25 |
| M30 | Exit reads and settles pay through the hook | `src/vault/ScoredVault.sol` | `test_withdraw_worksWhileHookRevertsEveryCall` | KILLED | f6d8f25 |
| M31 | Deposit claims slice rounded down | `src/vault/ScoredVault.sol` | `test_deposit_proRataInKind_touchesNoSnapshot` | KILLED | f6d8f25 |
| M32 | New range centred on spot | `src/vault/VaultPlanner.sol` | `test_pushWithinGuard_doesNotMoveCentre` | KILLED | f6d8f25 |
| M37 | Window can open before c + 10 | `src/vault/libraries/DrawLib.sol` | `test_window_ignoresDueHashesBeforeMinWait` | KILLED | 5bf0fa6 |
| M39 | A second arm overwrites a pending lapse | `src/core/libraries/RaceLib.sol` | `test_lapse_onlySeatZeroAndAFutureLapseBlock` | KILLED | f6d8f25 |
| M41 | Twin value-matched at the execute block's price | `src/core/libraries/RaceLib.sol` | `test_twinValueMatchedAtWindowOpeningPrice` | KILLED | f6d8f25 |
| M43 | No 2% floor | `src/core/libraries/Layout.sol` | `test_enrol_refusesBelowTwoPercent` | KILLED | f6d8f25 |
| M44 | Displacement needs only a larger share | `src/core/RefereeReader.sol` | `test_displace_needsMoreThanTwiceShare` | KILLED | f6d8f25 |
| M46 | Anyone can launch and seed | `src/vault/ScoredVault.sol` | `test_launch_onlyDeployerOnce` | KILLED | f6d8f25 |
| M47 | Donations accepted | `src/core/RefereeHook.sol` | `test_beforeDonate_reverts` | KILLED | f6d8f25 |
| M48 | Kept share ignores the manager's fee | `src/periphery/ArrakisAdapter.sol` | `test_adapter_keptPips` | KILLED | 5bf0fa6 |
| M49 | Touches run while PoolManager is unlocked | `src/core/RefereeHook.sol` | `test_touchesRefuseWhilePoolManagerUnlocked` | KILLED | f6d8f25 |
| M50 | No vault reentrancy lock | `src/vault/ScoredVault.sol` | `test_nativeExitReentry_cannotSnapshotOrAccrue` | KILLED | f6d8f25 |
| M51 | A zero-value race may count a gain | `src/core/libraries/RaceLib.sol` | `test_aZeroValueHoldingOpensUnseasoned` | KILLED | f6d8f25 |
| M52 | Any contract takes seat 0 | `src/core/RefereeHook.sol` | `test_contractNotFromTheFactory_cannotTakeSeatZeroOrNameACurator` | KILLED | f6d8f25 |
| M55 | The Arrakis adapter accepts any module | `src/periphery/ArrakisAdapter.sol` | `test_arrakisAdapterAcceptsOnlyFactoryModulesPointingBack` | KILLED | 5bf0fa6 |
| M58 | SELF swaps credit the twin | `src/core/RefereeHook.sol` | `test_selfSwap_leftOutOfBothArms` | KILLED | f6d8f25 |
| M59 | Excluded real fees stay in the real arm | `src/core/libraries/ScoreLib.sol` | `test_excludedFeesAreOutOfTheRealArm` | KILLED | 5bf0fa6 |
| M65 | Twin matched after the move | `src/core/libraries/RaceLib.sol` | `test_aMoveNeverStartsTheRealArmAheadOfTheTwin` | KILLED | f6d8f25 |
| M68 | A lapse range at the tick bound collapses | `src/core/libraries/RangeMath.sol` | `test_lapseAtTheTickBound_clampsInsteadOfReverting` | KILLED | f6d8f25 |
| M70 | A small owner is evicted | `src/core/RefereeHook.sol` | `test_noInTransactionFigureCanEvict_onlyZeroLiquidity` | KILLED | f6d8f25 |
| M71 | Enrol reads active liquidity at the pushed tick | `src/core/RefereeReader.sol` | `test_aPushDownAcrossAnEdge_cannotLiftAShareOverTwoPercent` | KILLED | f6d8f25 |
| M77 | Claw-back burns rounded down | `src/vault/VaultPlanner.sol` | `test_clawbackBurnsSharesRoundedAgainstTheCurator` | KILLED | f6d8f25 |
| M78 | Unbounded amounts in valuation | `src/core/libraries/RangeMath.sol` | `testFuzz_closeNeverRevertsOnAnyStoredState` | KILLED | f6d8f25 |
| M82 | The tail is not walked: a swap past the replay's reach credits only its replayed steps | `src/core/RefereeReplay.sol` | `test_approximateSwap_creditsItsTailInBothArms` | KILLED | 5bf0fa6 |
| M83 | The card loses how many blocks after the lapse block the race opened | `src/core/libraries/RaceLib.sol` | `test_aLapseNobodyCalls_opensAtTheFirstSwapAnyway` | KILLED | f6d8f25 |
| M84 | A piece is scored at its deepest liquidity whoever holds more | `src/core/RefereeReplay.sol` | `testFuzz_aPiece_neverScoresTheOwnerAboveAStepInsideIt` | KILLED | 5bf0fa6 |
| M87 | A step across a virtual twin edge uses the other range's activity at its start | `src/core/libraries/CreditMath.sol` | `test_aStepAcrossAVirtualTwinBoundary_usesEachSidesLiquidity` | KILLED | 5bf0fa6 |
| M88 | No swap opens an armed lapse | `src/core/RefereeHook.sol` | `test_aLateLapseCall_scoresTheSameAsAPromptOne` | KILLED | f6d8f25 |
| M93 | An in-block push from a moved market does not refuse the move | `src/vault/VaultPlanner.sol` | `test_aPushBackToTheReference_isRefusedWhenTheMarketMoved` | KILLED | f6d8f25 |
| M94 | A reference far from the commit tick runs | `src/vault/VaultPlanner.sol` | `test_aReferenceOver120TicksFromTheCommitTick_isRefused` | KILLED | f6d8f25 |
| M95 | An executed move that keeps its ticks is a flow | `src/core/libraries/RaceLib.sol` | `test_aMoveThatRecreatesTheSameTicks_opensARace` | KILLED | f6d8f25 |
| M96 | The twin ignores the value before the move: a mint off the reference costs nothing | `src/core/libraries/RaceLib.sol` | `test_aMintOffTheReference_staysInTheRealArm` | KILLED | f6d8f25 |
| M98 | An outside race is not marked unpaid | `src/core/libraries/RaceLib.sol` | `test_anOutsideWin_isRecordedWithBothBounds_andMarkedUnpaid` | KILLED | f6d8f25 |
| M100 | An exit does not accrue pay first | `src/vault/ScoredVault.sol` | `test_anExitBeforeAccrual_bearsItsShareOfPay` | KILLED | f6d8f25 |
| M105 | The refund ignores the balance the call started with | `src/vault/ScoredVault.sol` | `test_forcedEth_neverBlocksAContractCaller` | KILLED | f6d8f25 |
| M106 | Claw-back vests up to now | `src/vault/ScoredVault.sol` | `test_aLateSettle_clawsBackAsMuchAsAPromptOne` | KILLED | f6d8f25 |
| M107 | New blocks by timestamp | `src/core/RefereeHook.sol` | `test_aNewBlockWithTheSameTimestamp_isObserved` | KILLED | f6d8f25 |
| M110 | The adapter asks an unset factory | `src/periphery/ArrakisAdapter.sol` | `test_adapterWithoutAFactory_acceptsNothingWithoutReverting` | KILLED | 5bf0fa6 |
| M112 | No concentration clip | `src/core/libraries/CreditMath.sol` | `test_anAffiliateBesideAConcentratedVault_payGainAtMostATenthOfItsFees` | KILLED | 5bf0fa6 |
| M113 | The clip starts later than where the cap binds | `src/core/libraries/CreditMath.sol` | `testFuzz_addedLiquidity_payGainAtMostATenthOfItsOwnFees` | KILLED | 5bf0fa6 |
| M114 | The fast path ignores the clip | `src/core/RefereeHook.sol` | `test_anAffiliateBesideAConcentratedVault_payGainAtMostATenthOfItsFees` | KILLED | f6d8f25 |
| M115 | The replay ignores the clip | `src/core/RefereeReplay.sol` | `test_anAffiliateBesideAConcentratedVault_payGainAtMostATenthOfItsFees` | KILLED | 5bf0fa6 |
| M120 | A sync opens seat 0's race | `src/core/libraries/RaceLib.sol` | `test_aSyncOfASeatZeroMove_opensNothing` | KILLED | f6d8f25 |
| M130 | The first left-out write keeps the last race's excluded fees | `src/core/RefereeHook.sol` | `test_aFirstLeftOutStepWithNoExcludedFee_clearsTheLastRacesExcludedFees` | KILLED | 5a207d4 |
| M131 | The first left-out write keeps the last race's left-out credit | `src/core/RefereeHook.sol` | `test_aFirstLeftOutStepWithNoTwinCredit_clearsTheLastRacesLeftOutCredit` | KILLED | 5a207d4 |
| M134 | Crossed ticks undone with the wrong sign | `src/core/RefereeReader.sol` | `test_aPushDownAcrossAnEdge_cannotLiftAShareOverTwoPercent` | KILLED | f6d8f25 |
| M138 | THIN set while the twin is off | `src/core/RefereeHook.sol` | `test_aThinStepWithTheTwinOff_isNotFlaggedThin` | KILLED | f6d8f25 |
| M139 | Native payments spend forced ETH | `src/vault/ScoredVault.sol` | `test_forcedEth_isNotSpendableByADepositor` | KILLED | f6d8f25 |
| M140 | A tranche gives back more than it paid | `src/vault/VaultPlanner.sol` | `test_aClawbackTakesFromATrancheAtMostWhatItPaid` | KILLED | f6d8f25 |
| M141 | The claw-back burns the whole tranche | `src/vault/VaultPlanner.sol` | `test_aClawbackBurnsThatFractionOfTheTranche` | KILLED | f6d8f25 |
| M145 | A VOID race still counts | `src/core/libraries/ScoreLib.sol` | `test_aFullRealLaneSaturatesAndVoids` | KILLED | 5bf0fa6 |
| M154 | A left-out step counts no loss | `src/core/RefereeHook.sol` | `test_aThinStep_countsItsLossCapped` | KILLED | f6d8f25 |
| M155 | A left-out step can add a gain: its real fee is counted | `src/core/RefereeHook.sol` | `test_aSelfSwap_countsALossNeverAGain` | KILLED | f6d8f25 |
| M156 | A thin step's loss is not capped at 1.5x | `src/core/libraries/CreditMath.sol` | `test_aThinStep_countsItsLossCapped` | KILLED | 5bf0fa6 |
| M157 | A replayed left-out step counts no loss | `src/core/RefereeReplay.sol` | `test_aReplayedThinStep_countsItsLossCapped` | KILLED | 5bf0fa6 |
| M158 | A piece's key ignores the twin: where only the twin trades, nothing is credited | `src/core/RefereeReplay.sol` | `test_dustBeforeTheRange_leavesANoCallAsTheHonestRun` | KILLED | 5bf0fa6 |
| M159 | The path bound rounds down | `src/core/libraries/CreditMath.sol` | `testFuzz_theConservativeCreditIsNeverBelowEitherBound` | KILLED | 5bf0fa6 |
| M160 | The trade bound rounds down | `src/core/libraries/CreditMath.sol` | `testFuzz_theConservativeCreditIsNeverBelowEitherBound` | KILLED | 5bf0fa6 |
| M164 | A saturated lane does not void the race | `src/core/RefereeHook.sol` | `test_aFullRealLaneSaturatesAndVoids` | KILLED | f6d8f25 |
| M171 | A refused move runs anyway | `src/vault/ScoredVault.sol` | `test_aRefusedExecute_changesNothing` | KILLED | f6d8f25 |
| M178 | The in-block guard ignores the fee | `src/vault/VaultPlanner.sol` | `test_theGuardIsTheHalfFeeFactor_withItsCap` | KILLED | f6d8f25 |
| M179 | The in-block guard has no ceiling | `src/vault/VaultPlanner.sol` | `testFuzz_theGuardBoundsALogPushByTheFee` | KILLED | f6d8f25 |
| M180 | The in-block guard ignores a push up | `src/vault/VaultPlanner.sol` | `testFuzz_theGuardBoundsALogPushByTheFee` | KILLED | f6d8f25 |
| M181 | The in-block guard ignores a push down | `src/vault/VaultPlanner.sol` | `testFuzz_theGuardBoundsALogPushByTheFee` | KILLED | f6d8f25 |
| M200 | Anyone may execute | `src/vault/ScoredVault.sol` | `test_onlyTheCuratorExecutes` | KILLED | f6d8f25 |
| M201 | A refused guard runs the move | `src/vault/ScoredVault.sol` | `test_aRefusedGuard_revertsAndChangesNothing` | KILLED | f6d8f25 |
| M202 | A gain ignores the five-times-fees cap | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainOnTopOfFees_countsUpToFiveTimesTheFees` | KILLED | 5bf0fa6 |
| M204 | Excluded fees count in the fee edge | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainOnClippedFees_countsFiveTimesTheFeesLeft` | KILLED | 5bf0fa6 |
| M205 | The twin's credit does not reduce the fee edge | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainOnTopOfFees_countsUpToFiveTimesTheFees` | KILLED | 5bf0fa6 |
| M206 | The fee edge counts the manager's share | `src/core/libraries/ScoreLib.sol` | `test_theGainCapIsAtTheKeptShare` | KILLED | 5bf0fa6 |
| M209 | Fees outside the twin are not clipped in the fast path | `src/core/libraries/CreditMath.sol` | `test_aStepOutsideItsTwinBesideOtherLiquidity_isClippedAtHalfTheirFees` | KILLED | 5bf0fa6 |
| M210 | Fees outside the twin are not clipped in the replay | `src/core/libraries/CreditMath.sol` | `test_aVaultOnlyPool_aCrossingSwapOutsideTheTwin_countsNoGain` | KILLED | 5bf0fa6 |
| M211 | A clip with no others and no twin divides by zero and reverts a swap | `src/core/libraries/CreditMath.sol` | `test_aVaultOnlyPool_outsideTheTwin_countsNoGain` | KILLED | 5bf0fa6 |
| M241 | A thin step's trade share is out of the verdict | `src/core/libraries/ScoreLib.sol` | `test_aThinLoss_readsAsALoss` | KILLED | 5bf0fa6 |
| M242 | Claw-back counts tranche age at the accrual, not at the loss | `src/vault/VaultPlanner.sol` | `test_aDormantVault_stillClawsPayOlderThanThirteenWeeks` | KILLED | f6d8f25 |
| M243 | Vesting uses the newest race closed | `src/vault/VaultPlanner.sol` | `test_twoRacesBeforeAnAccrual_vestOnlyToTheEarlier` | KILLED | f6d8f25 |
| M244 | The card count is not kept | `src/vault/ScoredVault.sol` | `test_anEarlierAccrual_movesTheCutoffForward` | KILLED | f6d8f25 |
| M249 | A left-out word carries into the other token | `src/core/RefereeHook.sol` | `test_aLeftOutWord_saturatesInsteadOfCarrying` | KILLED | f6d8f25 |
| M253 | The LP key may be a curator key | `script/Deploy.s.sol` | `test_theLpKeyMustDifferFromTheCuratorKey` | KILLED | 5bf0fa6 |
| M256 | The factory launches on any hook | `src/vault/VaultFactory.sol` | `test_createRevertsOnAnyOtherHook` | KILLED | 5bf0fa6 |
| M257 | Anyone can pin the hook | `src/vault/VaultFactory.sol` | `test_theHookIsPinnedOnce_byTheDeployerOnly` | KILLED | 5bf0fa6 |
| M258 | The hook can be pinned twice | `src/vault/VaultFactory.sol` | `test_theHookIsPinnedOnce_byTheDeployerOnly` | KILLED | 5bf0fa6 |
| M400 | A flow is ignored at a step: the real arm is credited at its live size | `src/core/RefereeHook.sol` | `test_aFlow_leavesTheLanesPerOpeningUnit` | KILLED | f6d8f25 |
| M401 | c = 0 still credits | `src/core/RefereeHook.sol` | `test_zeroForAnOutsideOwner_noCreditNoRevert` | KILLED | f6d8f25 |
| M402 | c = 0 is not held | `src/core/RefereeHook.sol` | `test_zeroForTheVault_noCreditNoRevert` | KILLED | 5a207d4 |
| M403 | A shape change is taken for a flow | `src/core/RefereeHook.sol` | `test_aNonProportionalChange_isHeldAtASwapAndBlockedAtTheClose` | KILLED | f6d8f25 |
| M404 | A step after a flow is credited at the live size | `src/core/RefereeHook.sol` | `test_aFlow_leavesTheLanesPerOpeningUnit` | KILLED | f6d8f25 |
| M406 | Flows are never seen: a step after a flow is scored at the live size | `src/core/RefereeHook.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | f6d8f25 |
| M408 | The replay is not told the snapshot | `src/core/RefereeHook.sol` | `test_aCrossingSwapAfterAFlow_isTheSwapOfItsOpeningSize` | KILLED | f6d8f25 |
| M409 | The replay ignores the scale | `src/core/RefereeReplay.sol` | `testFuzz_replay_matchesTheFastPathAtAnyScale` | KILLED | 5bf0fa6 |
| M411 | The replay's real fee is not per opening unit | `src/core/RefereeReplay.sol` | `testFuzz_replay_matchesTheFastPathAtAnyScale` | KILLED | 5bf0fa6 |
| M414 | The opening-size step fee rounds down | `src/core/libraries/CreditMath.sol` | `test_theStepAtTheOpeningSize_isTheStepWhenNothingFlowed_andRoundsItsFeeUp` | KILLED | 5bf0fa6 |
| M416 | A fraction of a loss rounds down | `src/core/libraries/ScoreLib.sol` | `test_bounds_aLossRoundsUpAndAGainRoundsDown` | KILLED | 5bf0fa6 |
| M417 | A fraction of a gain rounds up | `src/core/libraries/ScoreLib.sol` | `test_bounds_aLossRoundsUpAndAGainRoundsDown` | KILLED | 5bf0fa6 |
| M418 | A credit above the larger arm goes out of bounds | `src/core/libraries/ScoreLib.sol` | `test_bounds_aLossRoundsUpAndAGainRoundsDown` | KILLED | 5bf0fa6 |
| M419 | A zero denominator reverts | `src/core/libraries/ScoreLib.sol` | `testFuzz_bounds_fractionsStayInBounds` | KILLED | 5bf0fa6 |
| M420 | D is the real arm alone: a loss goes out of bounds | `src/core/libraries/ScoreLib.sol` | `test_aResultIsItsFractionOfTheLargerArm` | KILLED | 5bf0fa6 |
| M421 | The card's cons is not a fraction of the larger arm | `src/core/libraries/ScoreLib.sol` | `test_aResultIsItsFractionOfTheLargerArm` | KILLED | 5bf0fa6 |
| M423 | An outside owner's move mid-race replaces the snapshot | `src/core/libraries/RaceLib.sol` | `test_anOutsideOwnersMoveAtASync_isBlindAndKeepsTheSnapshot` | KILLED | f6d8f25 |
| M424 | An outside owner's move mid-race is not blind | `src/core/libraries/RaceLib.sol` | `test_anOutsideOwnersMoveAtASync_isBlindAndKeepsTheSnapshot` | KILLED | f6d8f25 |
| M429 | The first notifyFrom opens a race | `src/core/libraries/RaceLib.sol` | `test_notify_firstSnapshotOpensNothing` | KILLED | f6d8f25 |
| M430 | Any shape is proportional | `src/core/libraries/RangeMath.sol` | `test_aNonProportionalChange_isHeldAtASwapAndBlockedAtTheClose` | KILLED | f6d8f25 |
| M431 | An empty range is proportional | `src/core/libraries/RangeMath.sol` | `test_anOutsideOwnerEmptyingItsRange_isAMoveAtASync` | KILLED | 5a207d4 |
| M432 | A deposit writes the hook | `src/vault/ScoredVault.sol` | `test_noHookWrites_onADepositOrAWithdrawal` | KILLED | f6d8f25 |
| M433 | The mint follows a late whale up | `src/vault/ScoredVault.sol` | `test_aLateWhale_cannotRaiseAMint` | KILLED | f6d8f25 |
| M434 | The mint ignores shares burned since the commit | `src/vault/ScoredVault.sol` | `test_aBurnAfterACommit_lowersWhatAMintIsSizedOn` | KILLED | f6d8f25 |
| M435 | A commit does not write S_ref | `src/vault/ScoredVault.sol` | `test_theCommitWordIsWrittenAtLaunchAndAtACommit` | KILLED | f6d8f25 |
| M436 | A launch does not write S_ref | `src/vault/ScoredVault.sol` | `test_theCommitWordIsWrittenAtLaunchAndAtACommit` | KILLED | f6d8f25 |
| M437 | A mint ignores its own dilution | `src/vault/ScoredVault.sol` | `test_aGainMintsSRefTimesItsFifthOverOneLessIt` | KILLED | f6d8f25 |
| M443 | Zero main liquidity is minted anyway | `src/vault/ScoredVault.sol` | `test_oneSidedHoldings_goToTheSideRange_noRevert` | KILLED | f6d8f25 |
| M444 | The side range is dropped: its tokens sit idle | `src/vault/ScoredVault.sol` | `test_acrossExecute_noTokenMovesButThroughThePoolManager` | KILLED | f6d8f25 |
| M445 | A failed guard does not stop the move | `src/vault/ScoredVault.sol` | `test_theGuardsRunBeforeAnyBurn` | KILLED | f6d8f25 |
| M446 | The side range above the price may pass the top tick | `src/vault/VaultPlanner.sol` | `test_theSideRange_atTheTopAndBottomTicks` | KILLED | f6d8f25 |
| M447 | The side range below the price may pass the bottom tick | `src/vault/VaultPlanner.sol` | `test_theSideRange_atTheTopAndBottomTicks` | KILLED | f6d8f25 |
| M500 | Seat 0 can move in a running race | `src/core/libraries/RaceLib.sol` | `test_seatZeroCannotMoveInARace_andCannotArmInOne` | KILLED | f6d8f25 |
| M501 | A commit opens while a race runs | `src/core/libraries/RaceLib.sol` | `test_aCommitWhileARaceRuns_reverts_untilItCloses` | KILLED | f6d8f25 |
| M502 | A lapse race does not block a commit | `src/core/libraries/RaceLib.sol` | `test_aLapseRaceRunning_alsoBlocksACommit` | KILLED | f6d8f25 |
| M503 | A second commit replaces an armed one | `src/core/libraries/RaceLib.sol` | `test_recommitReverts_whilePending` | KILLED | f6d8f25 |
| M504 | An exit does not lower the mint base | `src/vault/ScoredVault.sol` | `test_theWord_isSetAtACommit_andOnlyEverFalls` | KILLED | f6d8f25 |
| M505 | A victim arriving after a rig is charged the mint | `src/vault/ScoredVault.sol` | `test_aRumpRigThenAVictimsDeposit_costsTheVictimNothing` | KILLED | f6d8f25 |
| M506 | No cap on what one race mints | `src/vault/ScoredVault.sol` | `test_oneRaceMints_atMostAHundredthOfTheSupply_theRestIsForfeit` | KILLED | f6d8f25 |
| M507 | The cap is a tenth of supply | `src/vault/ScoredVault.sol` | `test_justBelowAndAtTheCap` | KILLED | f6d8f25 |
| M508 | A capped mint leaves the mark behind, so pay stays owed | `src/vault/libraries/PayMath.sol` | `test_oneRaceMints_atMostAHundredthOfTheSupply_theRestIsForfeit` | KILLED | 5bf0fa6 |
| M509 | Deposits run in the mark window | `src/vault/ScoredVault.sol` | `test_noDeposit_fromTheMarkWindowUntilTheClose_exitsUntouched` | KILLED | f6d8f25 |
| M510 | The window starts a second late | `src/vault/ScoredVault.sol` | `test_noDeposit_fromTheMarkWindowUntilTheClose_exitsUntouched` | KILLED | f6d8f25 |
| M511 | The refusal starts at H, not at the window | `src/vault/ScoredVault.sol` | `test_noDeposit_fromTheMarkWindowUntilTheClose_exitsUntouched` | KILLED | f6d8f25 |
| M512 | The vault takes any window | `src/core/libraries/Layout.sol` | `test_theVaultsConstructorHasTheFloor` | KILLED | f6d8f25 |
| M513 | The hook takes any window | `src/core/RefereeHook.sol` | `test_theHookHasTheFloor` | KILLED | f6d8f25 |
| M514 | No checkpoint is written | `src/core/RefereeHook.sol` | `test_theCheckpointsMoveAtMostOncePer15Minutes_atTheFirstSwapOfABlock` | KILLED | f6d8f25 |
| M515 | The next checkpoint is never scheduled | `src/core/RefereeHook.sol` | `test_theCheckpointsMoveAtMostOncePer15Minutes_atTheFirstSwapOfABlock` | KILLED | f6d8f25 |
| M516 | The older never moves | `src/core/RefereeHook.sol` | `test_theCheckpointsMoveAtMostOncePer15Minutes_atTheFirstSwapOfABlock` | KILLED | f6d8f25 |
| M517 | A young anchor is accepted | `src/core/libraries/RaceLib.sol` | `test_aFirstCommit_waitsFifteenMinutes` | KILLED | f6d8f25 |
| M518 | No anchor at a commit | `src/core/libraries/RaceLib.sol` | `test_aCommitOver60TicksFromTheMean_isRefused_andARestoreLetsItRetry` | KILLED | f6d8f25 |
| M519 | The anchor band is wider | `src/core/libraries/Layout.sol` | `test_aCommitOver60TicksFromTheMean_isRefused_andARestoreLetsItRetry` | KILLED | f6d8f25 |
| M520 | The anchor band is narrower | `src/core/libraries/Layout.sol` | `test_exactlyAt60Ticks_passes_atBothSides` | KILLED | f6d8f25 |
| M521 | The cumulative is not extended to now | `src/core/libraries/RaceLib.sol` | `test_aPoolWithNoSwapsSinceItsCheckpoint_extendsAtTheCurrentTick` | KILLED | f6d8f25 |
| M522 | The checkpoints are not seeded | `src/core/RefereeHook.sol` | `test_aFirstCommit_waitsFifteenMinutes` | KILLED | f6d8f25 |
| M523 | The mean runs from the newer checkpoint | `src/core/libraries/RaceLib.sol` | `test_aHeldPush_movesTheMeanOnlyByItsLength` | KILLED | f6d8f25 |
| M524 | The reference is this block, not the drawn one | `src/vault/VaultPlanner.sol` | `test_openingPrice_isTheDrawnBlocks` | KILLED | f6d8f25 |
| M525 | The guard is not checked against the reference | `src/vault/VaultPlanner.sol` | `test_spotPastTheFeeFromTheReference_isRefused_inALaterBlockToo` | KILLED | f6d8f25 |
| M526 | The guard is the whole fee in square-root price | `src/vault/VaultPlanner.sol` | `test_theGuardIsTheHalfFeeFactor_withItsCap` | KILLED | f6d8f25 |
| M527 | The guard has no cap | `src/vault/VaultPlanner.sol` | `test_theGuardIsTheHalfFeeFactor_withItsCap` | KILLED | f6d8f25 |
| M528 | Any fee is accepted | `src/vault/ScoredVault.sol` | `test_aFeeBelowTheFloor_isRefusedAtCreate` | KILLED | f6d8f25 |
| M529 | The fee floor is 1 bp higher | `src/vault/ScoredVault.sol` | `test_aFeeBelowTheFloor_isRefusedAtCreate` | KILLED | f6d8f25 |
| M532 | A vault-only step outside its twin counts its fee as a loss | `src/core/RefereeHook.sol` | `test_aVaultOnlyStepOutsideItsTwin_isExcludedAndCountsNoLoss` | KILLED | f6d8f25 |
| M533 | A saturated excluded word does not void | `src/core/RefereeHook.sol` | `test_aSaturatedExcludedWord_voids` | KILLED | f6d8f25 |
| M534 | A short settle passes | `src/vault/ScoredVault.sol` | `test_aFeeOnTransferToken_isRefusedAtADeposit_andExitsStillRun` | KILLED | f6d8f25 |
| M535 | The shape tolerance is the whole amount | `src/core/libraries/RangeMath.sol` | `testFuzz_proportionalAtAnyScale_upToARoundingUnit` | KILLED | f6d8f25 |
| M536 | No rounding allowance in the shape test | `src/core/libraries/RangeMath.sol` | `testFuzz_proportionalAtAnyScale_upToARoundingUnit` | KILLED | f6d8f25 |
| M537 | Seat 0 goes through the shape test again | `src/core/RefereeHook.sol` | `test_seatZerosOnlyShapeRule_isDead` | KILLED | f6d8f25 |
| M539 | The reference band is wider by a tick | `src/core/libraries/Layout.sol` | `test_aReferenceOver120TicksFromTheCommitTick_isRefused` | KILLED | f6d8f25 |
| M540 | The reference band is narrower by a tick | `src/core/libraries/Layout.sol` | `test_aReferenceAt120TicksFromTheCommitTick_runs` | KILLED | f6d8f25 |
| M541 | The step is twice H / 180 | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | f6d8f25 |
| M542 | No floor on the step | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | f6d8f25 |
| M543 | No cap on the step | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | f6d8f25 |
| M544 | The step can be under two spacings | `src/vault/ScoredVault.sol` | `test_theStep_atEachHorizon` | KILLED | f6d8f25 |
| M545 | The span is not seeded at the launch | `src/vault/ScoredVault.sol` | `test_theSpan_seedsFromTheLaunch_andFollowsTheHolding` | KILLED | f6d8f25 |
| M546 | The span never follows the holding | `src/vault/ScoredVault.sol` | `test_theSpan_seedsFromTheLaunch_andFollowsTheHolding` | KILLED | f6d8f25 |
| M547 | A wide main range of dust widens the span | `src/vault/ScoredVault.sol` | `test_aWideRangeOfDust_doesNotWidenTheSpan` | KILLED | f6d8f25 |
| M548 | A side range of dust widens the span | `src/vault/ScoredVault.sol` | `test_aSideRangeOfDust_doesNotWidenTheSpan` | KILLED | f6d8f25 |
| M549 | An empty holding rewrites the span | `src/vault/ScoredVault.sol` | `test_anEmptyHolding_keepsTheLastTicks` | KILLED | f6d8f25 |
| M550 | A vault jumps: today's move anywhere | `src/vault/VaultPlanner.sol` | `test_theEmptyPoolAttack_takesAtMostOneStep_atAnySize` | KILLED | f6d8f25 |
| M551 | A full-range commit past the step runs | `src/vault/VaultPlanner.sol` | `test_aFullRangeCommitPastTheStep_refuses_andWithinItRuns` | KILLED | f6d8f25 |
| M552 | A bid is referenced at the pushed price | `src/vault/VaultPlanner.sol` | `test_theRaceStoresTheMovesCentre` | KILLED | f6d8f25 |
| M553 | A bid also places the side range | `src/vault/ScoredVault.sol` | `test_aBidLeavesTheOtherTokenIdle` | KILLED | f6d8f25 |
| M554 | A bid ends past the step | `src/vault/VaultPlanner.sol` | `test_aTickPastTheStep_onlyBids` | KILLED | f6d8f25 |
| M555 | The mirror bid starts past the step | `src/vault/VaultPlanner.sol` | `test_theMirror_belowTheSpan` | KILLED | f6d8f25 |
| M556 | The guard on the block's open is the whole fee | `src/vault/VaultPlanner.sol` | `test_aPushToTheOldEdge_isRefusedInItsBlock` | KILLED | f6d8f25 |
| M557 | Token0's side range ignores the reference | `src/vault/VaultPlanner.sol` | `test_theSideRange_startsBeyondTheHigherOrTheLower` | KILLED | f6d8f25 |
| M558 | Token1's side range ignores the reference | `src/vault/VaultPlanner.sol` | `test_theSideRange_startsBeyondTheHigherOrTheLower` | KILLED | f6d8f25 |
| M559 | Fees are valued at the mark | `src/core/libraries/ScoreLib.sol` | `test_aFreeMark_cannotPriceAFeeUp` | KILLED | 5bf0fa6 |
| M560 | The centre is spot, not the move's reference | `src/core/libraries/RaceLib.sol` | `test_theRaceStoresTheMovesCentre` | KILLED | f6d8f25 |
| M561 | The centre is not stored | `src/core/libraries/RaceLib.sol` | `test_aNormalMovesCentre_isItsReference` | KILLED | f6d8f25 |
| M562 | Odds of 1 in 48 again | `src/vault/libraries/DrawLib.sol` | `test_constantsWithinBlockhashRange` | KILLED | 5bf0fa6 |
| M563 | A forced draw at c + 200 | `src/vault/libraries/DrawLib.sol` | `test_noHitByTheLastDrawBlock_hasNoDraw_andTheCommitLapses` | KILLED | 5bf0fa6 |
| M564 | A lapse centres on spot | `src/core/libraries/RaceLib.sol` | `test_aOneBoundaryPush_cannotHideAScoredLapsesLoss` | KILLED | f6d8f25 |
| M565 | A lapse values at spot | `src/core/libraries/RaceLib.sol` | `test_aLapseValuesAtThatMean` | KILLED | f6d8f25 |
| M566 | A lapse range around spot | `src/core/libraries/RaceLib.sol` | `test_aLapseCentresOnTheAnchorMean_inASwapToo` | KILLED | f6d8f25 |
| M567 | The side range counts by the remainder, not by what it placed | `src/vault/ScoredVault.sol` | `test_theSpanCountsWhatTheSideRangePlaced_notTheRemainder` | KILLED | f6d8f25 |
| M568 | The side range places token0 first, whatever the value | `src/vault/VaultPlanner.sol` | `test_aDustSideRange_cannotCarryTheSpan_atALowPrice` | KILLED | f6d8f25 |
| M569 | The side range places the smaller remainder by value | `src/vault/VaultPlanner.sol` | `test_aDustSideRange_cannotCarryTheSpan_atALowPrice` | KILLED | f6d8f25 |
| M570 | What is left is valued before the side range takes its tokens | `src/vault/ScoredVault.sol` | `test_theSpan_seedsFromTheLaunch_andFollowsTheHolding` | KILLED | f6d8f25 |
| M571 | An empty adapter address is accepted | `src/core/RefereeHook.sol` | `test_enrol_refusesWithoutAnAdapter` | KILLED | f6d8f25 |
| M618 | A thin step blocks the gain again | `src/core/libraries/Layout.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | f6d8f25 |
| M619 | The gain cap ignores the left-out credit | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | 5bf0fa6 |
| M620 | Left-out credit weighs one fee, not twenty | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | 5bf0fa6 |
| M621 | Token1's left-out credit comes off token0's fees | `src/core/libraries/ScoreLib.sol` | `test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit` | KILLED | 5bf0fa6 |
| M622 | A first holding is seasoned like a move | `src/core/libraries/RaceLib.sol` | `test_aBadLaunchOffCentre_thenARecentre_earnsNothing` | KILLED | f6d8f25 |
| M623 | A first holding keeps its launch-time seasoning | `src/core/libraries/RaceLib.sol` | `test_aBadLaunchOffCentre_thenARecentre_earnsNothing` | KILLED | f6d8f25 |
| M624 | An outside win counts no gain again | `src/core/libraries/Layout.sol` | `test_anOutsideWin_isRecordedWithBothBounds_andMarkedUnpaid` | KILLED | f6d8f25 |
| M625 | A book is read through the Arrakis adapter | `src/core/libraries/RaceLib.sol` | `test_aMove_opensARaceAgainstTheBookItLeft_firstOneUnseasoned` | KILLED | f6d8f25 |
| M626 | A book's positions are looked up under its owner | `src/core/libraries/RaceLib.sol` | `test_aMove_opensARaceAgainstTheBookItLeft_firstOneUnseasoned` | KILLED | f6d8f25 |
| M627 | An outside race opens with no floor | `src/core/libraries/RaceLib.sol` | `test_aMoveToDust_opensNoRace_andAnIdleSeatAddsNoSwapWork` | KILLED | f6d8f25 |
| M628 | A race opens on a book changed in this block | `src/core/libraries/RaceLib.sol` | `test_aRaceOpensOnlyInALaterBlock` | KILLED | f6d8f25 |
| M629 | A race opens on dust | `src/core/libraries/RaceLib.sol` | `test_aMoveToDustOrOutOfRange_opensNoRace` | KILLED | f6d8f25 |
| M630 | A holding's size is not taken against active liquidity | `src/core/RefereeReader.sol` | `test_aMoveToDustOrOutOfRange_opensNoRace` | KILLED | f6d8f25 |
| M631 | A race opens where nothing is active | `src/core/RefereeReader.sol` | `test_aRaceCannotOpenWhereThePoolHasNoActiveLiquidity` | KILLED | f6d8f25 |
| M632 | A book's snapshot is looked up under its owner | `src/core/RefereeReader.sol` | `test_aPositionBook_isEnrolledThroughThePositionAdapter` | KILLED | f6d8f25 |
| M633 | A seated book's share is read under its owner | `src/core/RefereeReader.sol` | `test_aLargeBook_isNotDisplacedByASmallerOne` | KILLED | f6d8f25 |
| M634 | A book is seated without its route | `src/core/RefereeReader.sol` | `test_aPositionBook_isEnrolledThroughThePositionAdapter` | KILLED | f6d8f25 |
| M635 | An enrolled holding is seasoned from enrolment | `src/core/RefereeReader.sol` | `test_aMove_opensARaceAgainstTheBookItLeft_firstOneUnseasoned` | KILLED | f6d8f25 |
| M636 | A swap reads a book's positions under its owner | `src/core/RefereeHook.sol` | `test_anOutsideWin_isRecordedWithBothBounds_andMarkedUnpaid` | KILLED | f6d8f25 |
| M637 | Anyone enrols a book | `src/core/RefereeHook.sol` | `test_onlyTheOwnerOrItsOperator_mayEnrolABook` | KILLED | f6d8f25 |
| M638 | The owner itself cannot enrol its book | `src/core/RefereeHook.sol` | `test_onlyTheOwnerOrItsOperator_mayEnrolABook` | KILLED | f6d8f25 |
| M639 | Evict reads a book through the Arrakis adapter | `src/core/RefereeHook.sol` | `test_aTransferMidRace_keepsTheRace_thenTheSeatIsFree` | KILLED | f6d8f25 |
| M640 | Evict looks a book up under its owner | `src/core/RefereeHook.sol` | `test_aLiveBook_cannotBeEvicted` | KILLED | f6d8f25 |
| M641 | The lens hides a book's route | `src/periphery/RefereeLens.sol` | `test_aPositionBook_isEnrolledThroughThePositionAdapter` | KILLED | 5bf0fa6 |
| M642 | A third token joins a book | `src/periphery/PositionAdapter.sol` | `test_aBook_holdsTheOwnersSubscribedTokens_atMostTwo` | KILLED | 5bf0fa6 |
| M643 | A book spans two pools | `src/periphery/PositionAdapter.sol` | `test_aBook_staysInOnePool` | KILLED | 5bf0fa6 |
| M644 | A token id wider than the salt field joins a book | `src/periphery/PositionAdapter.sol` | `test_tokenIdsWiderThanTheSaltField_areRefused` | KILLED | 5bf0fa6 |
| M645 | A book changed in this block is accepted | `src/periphery/PositionAdapter.sol` | `test_aBookChangedInThisBlock_isNotAccepted` | KILLED | 5bf0fa6 |
| M646 | A liquidity change leaves the book unmarked | `src/periphery/PositionAdapter.sol` | `test_aLiquidityChangeInThisBlock_isNotAccepted` | KILLED | 5bf0fa6 |
| M647 | An unsubscribed token is still read | `src/periphery/PositionAdapter.sol` | `test_aLostUnsubscribeNotice_neverCountsAnUnsubscribedPosition` | KILLED | 5bf0fa6 |
| M648 | A transferred token is still read | `src/periphery/PositionAdapter.sol` | `test_aLostTransferNotice_neverCountsATokenResubscribedByItsNewOwner` | KILLED | 5bf0fa6 |
| M649 | A burned token stays in the book | `src/periphery/PositionAdapter.sol` | `test_anEmptiedBook_isNotAcceptedInLaterBlocks` | KILLED | 5bf0fa6 |
| M650 | A commit with no drawn block reads the ring as if block 0 were drawn | `src/vault/VaultPlanner.sol` | `test_aCommitWithNoDrawLapses` | KILLED | f6d8f25 |
| M651 | A fresh draw is queued while the window is still open | `src/vault/VaultPlanner.sol` | `test_aRedrawOpensAtTheWindowsLastBlock_andEndsBeforeTheLapseBlock` | KILLED | f6d8f25 |
| M652 | A fresh draw only after the window's last block | `src/vault/VaultPlanner.sol` | `test_aRedrawOpensAtTheWindowsLastBlock_andEndsBeforeTheLapseBlock` | KILLED | f6d8f25 |
| M653 | A reference past the commit-tick band queues a fresh draw | `src/vault/VaultPlanner.sol` | `test_aCommitQueuesAFreshDraw_onlyWhenItsReferenceWasInTheBand_andNoLaterBlockLetTheGuardsPass` | KILLED | f6d8f25 |
| M654 | A ring that no longer reaches the drawn block still counts | `src/vault/VaultPlanner.sol` | `test_aRedrawNeedsTheRingToReachBackToTheDrawnBlock` | KILLED | f6d8f25 |
| M655 | A block counts as refused when only its open is past the fee, though a quarter-fee swap back would pass | `src/vault/VaultPlanner.sol` | `test_aCommitQueuesAFreshDraw_onlyWhenItsReferenceWasInTheBand_andNoLaterBlockLetTheGuardsPass` | KILLED | f6d8f25 |
| M656 | The window's last opens are skipped | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | f6d8f25 |
| M657 | The in-block guard taken at the whole fee | `src/vault/VaultPlanner.sol` | `test_reachable_isBothGuardsAtTheirEdges` | KILLED | f6d8f25 |
| M658 | The in-block guard uncapped | `src/vault/VaultPlanner.sol` | `test_reachable_isBothGuardsAtTheirEdges` | KILLED | f6d8f25 |
| M659 | Reach checked on one side only | `src/vault/VaultPlanner.sol` | `test_reachable_isBothGuardsAtTheirEdges` | KILLED | f6d8f25 |
| M660 | A price after the window's last open counts for the window | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | f6d8f25 |
| M661 | The blocks after the window's last swap are not read | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | f6d8f25 |
| M662 | The window's last opens read from spot instead of the first entry after the window | `src/vault/VaultPlanner.sol` | `test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot` | KILLED | f6d8f25 |
| M663 | A window block's own open is not read | `src/vault/VaultPlanner.sol` | `test_aCommitQueuesAFreshDraw_onlyWhenItsReferenceWasInTheBand_andNoLaterBlockLetTheGuardsPass` | KILLED | f6d8f25 |
| M664 | An older block's open taken as the reference when the drawn block had no swap | `src/vault/VaultPlanner.sol` | `test_aDrawnBlockWithNoSwap_opensItsNextBlockAtTheReference_andNeverQueues` | KILLED | f6d8f25 |
| M665 | Any commit may queue a fresh draw | `src/vault/ScoredVault.sol` | `test_anyOtherCommitLapsesExactlyAsToday_aCuratorThatDoesNotExecuteWhileTheGuardsPass` | KILLED | f6d8f25 |
| M666 | A fresh draw keeps the old id | `src/vault/ScoredVault.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | f6d8f25 |
| M667 | A fresh draw keeps the old commit block, so no new window | `src/vault/ScoredVault.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | f6d8f25 |
| M668 | A fresh draw leaves the armed lapse block where it was | `src/vault/ScoredVault.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | f6d8f25 |
| M669 | A commit stays pending past its lapse block | `src/vault/ScoredVault.sol` | `test_aCommitIsPending_acrossAFreshDraw_untilTheMoveOrTheLapseBlock` | KILLED | f6d8f25 |
| M670 | An outside seat moves the vault's armed lapse | `src/core/libraries/RaceLib.sol` | `test_anOutsideSeat_cannotRearmThePoolsLapse` | KILLED | f6d8f25 |
| M671 | A lapse block rearmed with nothing armed | `src/core/libraries/RaceLib.sol` | `test_aMovedCommit_cannotBeRearmed` | KILLED | f6d8f25 |
| M672 | A due lapse rearmed | `src/core/libraries/RaceLib.sol` | `test_onlyTheVaultMayRearmItsLapse_andOnlyLater` | KILLED | f6d8f25 |
| M673 | A lapse block rearmed earlier | `src/core/libraries/RaceLib.sol` | `test_onlyTheVaultMayRearmItsLapse_andOnlyLater` | KILLED | f6d8f25 |
| M674 | The new lapse block is written over the old one's bits | `src/core/libraries/RaceLib.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | f6d8f25 |
| M675 | No fee cap at create | `src/vault/VaultFactory.sol` | `test_aFeeAboveSixtyBasisPoints_isRefusedAtCreate` | KILLED | 5bf0fa6 |
| M676 | The fee cap one pip higher | `src/vault/VaultFactory.sol` | `test_aFeeAboveSixtyBasisPoints_isRefusedAtCreate` | KILLED | 5bf0fa6 |
| M677 | The hook's rearm does nothing | `src/core/RefereeHook.sol` | `test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock` | KILLED | f6d8f25 |
| M700 | A step after a flow is scored at the live size, fast path | `src/core/RefereeHook.sol` | `test_huntA_aHeldDeposit_2xPool_wideMove_changesNothingBeyondRounding` | KILLED | f6d8f25 |
| M701 | The pool keeps the vault's live liquidity: the twin's share and THIN move with a flow | `src/core/RefereeHook.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | f6d8f25 |
| M702 | The step's pool stays at its live size | `src/core/libraries/CreditMath.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | 5bf0fa6 |
| M703 | The step's fee stays the live pool's | `src/core/libraries/CreditMath.sol` | `test_theStepAtTheOpeningSize_isTheStepWhenNothingFlowed_andRoundsItsFeeUp` | KILLED | 5bf0fa6 |
| M704 | The opening-size pool is not capped and truncates | `src/core/libraries/CreditMath.sol` | `testFuzz_theStepAtTheOpeningSize_neverOverflows_insideThePoolManagersLimits` | KILLED | 5bf0fa6 |
| M705 | The real lane takes the live liquidity | `src/core/RefereeHook.sol` | `test_aFlow_leavesTheLanesPerOpeningUnit` | KILLED | f6d8f25 |
| M706 | The twin's denominators take the real arm's live liquidity | `src/core/RefereeHook.sol` | `test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize` | KILLED | f6d8f25 |
| M707 | A clip is rescaled by the live size, as before the fix | `src/core/RefereeHook.sol` | `test_aClippedStepAfterAFlow_isTheStepOfItsOpeningSize` | KILLED | f6d8f25 |
| M708 | A replayed step after a flow is scored at the live size | `src/core/RefereeReplay.sol` | `testFuzz_replay_matchesTheFastPathAtAnyScale` | KILLED | 5bf0fa6 |
| M709 | The replay keeps the vault's live liquidity in the pool | `src/core/RefereeReplay.sol` | `test_aCrossingSwapAfterAFlow_isTheSwapOfItsOpeningSize` | KILLED | 5bf0fa6 |
| M710 | Deposits run while a commit is pending | `src/vault/ScoredVault.sol` | `test_aDeposit_isRefusedWhileACommitIsPending_andExitsStayOpen` | KILLED | f6d8f25 |
| M711 | The refusal outlasts the lapse block | `src/vault/ScoredVault.sol` | `test_aDeposit_staysRefusedAcrossAQueuedRedraw_untilItsLapseBlock` | KILLED | f6d8f25 |
| M712 | Exits are refused too while a commit is pending | `src/vault/ScoredVault.sol` | `test_aDeposit_isRefusedWhileACommitIsPending_andExitsStayOpen` | KILLED | f6d8f25 |
| M713 | A deposit runs behind a push in its own block | `src/vault/ScoredVault.sol` | `test_aDepositSandwichedInItsOwnBlock_isRefused` | KILLED | f6d8f25 |
| M714 | The deposit guard is the whole fee, not a quarter | `src/vault/ScoredVault.sol` | `test_aDepositSandwichedInItsOwnBlock_isRefused` | KILLED | f6d8f25 |
| M715 | MARK tests the one-block tick at H again | `src/core/libraries/ScoreLib.sol` | `test_aOneBlockPushAcrossTheHorizon_keepsAPaidWin` | KILLED | 5bf0fa6 |
| M716 | The short window's start is latched at the swap, not at H - sw | `src/core/RefereeHook.sol` | `test_mark_shortLatch_isTheCumulativeAtTheShortWindowsStart` | KILLED | f6d8f25 |
| M717 | The short window is the whole mark window | `src/core/libraries/Layout.sol` | `test_aPushHeldThroughTheShortWindow_stillSetsMark` | KILLED | f6d8f25 |
| M718 | No event is due at the short window's start | `src/core/libraries/Layout.sol` | `test_theShortWindowsStart_isLatchedByTheFirstSwapAfterIt` | KILLED | f6d8f25 |
| M719 | The walk ignores the twin's edges, so a piece can straddle one | `src/core/RefereeReplay.sol` | `test_dustAtTheTwinsEdges_splitsAThinStep_theTailAddsNothing_stated` | KILLED | 5bf0fa6 |
| M720 | The walk applies a crossed tick's liquidity the wrong way | `src/core/RefereeReplay.sol` | `test_aTailAcrossADepthChange_creditsTheTwinAsTheExactReplay` | KILLED | 5bf0fa6 |
| M721 | The walk never cuts a piece where the liquidity changes | `src/core/RefereeReplay.sol` | `testFuzz_dust_leavesTheResult_whereTheOtherLiquidityVaries` | KILLED | 5bf0fa6 |
| M722 | A seat merges its pieces across a change of liquidity | `src/core/RefereeReplay.sol` | `testFuzz_dust_leavesTheResult_whereTheOtherLiquidityVaries` | KILLED | 5bf0fa6 |
| M723 | A tail counts the exact fee, the PoolManager's rounding included | `src/core/RefereeReplay.sol` | `test_aRumpsOneWeiTicks_cannotInflateItsTailFee` | KILLED | 5bf0fa6 |
| M724 | The real arm books the steps' estimate, not the exact fee | `src/core/RefereeReplay.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | 5bf0fa6 |
| M725 | Growth inside, with the tick below the range, taken the wrong way round | `src/core/libraries/CreditMath.sol` | `test_growthInside_acrossCrossingsBothWays` | KILLED | 5bf0fa6 |
| M726 | A tick on the upper edge counted inside the range | `src/core/libraries/CreditMath.sol` | `test_growthInside_atTheRangesEdges` | KILLED | 5bf0fa6 |
| M727 | Before a swap, token0's growth outside is read whatever token pays the fee | `src/core/RefereeHook.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | f6d8f25 |
| M728 | After a swap, the other token's growth outside is read | `src/core/RefereeReplay.sol` | `testFuzz_realArm_isThePositionsOwnFee_throughTails` | KILLED | 5bf0fa6 |
| M729 | Before a swap, the edges' growth outside are swapped | `src/core/RefereeHook.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | f6d8f25 |
| M730 | The replay is not given the growth inside before the swap | `src/core/RefereeHook.sol` | `testFuzz_realArm_isThePositionsOwnFee_swapBySwap` | KILLED | f6d8f25 |
| M731 | A piece is scored at its thinnest liquidity whoever holds more | `src/core/RefereeReplay.sol` | `testFuzz_aPiece_neverScoresTheOwnerAboveAStepInsideIt` | KILLED | 5bf0fa6 |
| M732 | Depth cuts count where no racing seat holds anything, so one-wei ticks there use them up | `src/core/RefereeReplay.sol` | `test_oneWeiTicksInAnEmptyStretch_cannotUseUpTheCuts` | KILLED | 5bf0fa6 |
| M734 | A close forgets the next checkpoint | `src/core/libraries/RaceLib.sol` | `test_theCheckpointStaysScheduled_acrossARaceThatOpensAndCloses` | KILLED | f6d8f25 |
| M735 | An outside race counts liquidity wherever its ranges sit | `src/core/RefereeReader.sol` | `test_aSquatterOutOfRange_opensNoRace_andALargerOwnerTakesTheSeat` | KILLED | f6d8f25 |
| M736 | An outside seat that withdrew is still present | `src/core/RefereeHook.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | f6d8f25 |
| M737 | An absent seat is still read by every swap | `src/core/RefereeHook.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | f6d8f25 |
| M738 | Absence is measured on the total, not on each range | `src/core/libraries/RangeMath.sol` | `test_emptyingOneRangeOfTwo_isAbsentToo` | KILLED | f6d8f25 |
| M739 | Absent only under a quarter of its size at the move | `src/core/libraries/RangeMath.sol` | `test_keepingHalf_staysRead_andLessIsAbsent` | KILLED | f6d8f25 |
| M740 | Exactly half its size at the move is absent | `src/core/libraries/RangeMath.sol` | `test_keepingHalf_staysRead_andLessIsAbsent` | KILLED | f6d8f25 |
| M741 | The vault's exits can mark it absent | `src/core/RefereeHook.sol` | `test_theVaultIsNeverAbsent_whateverItsSize` | KILLED | f6d8f25 |
| M742 | An absent seat races again at once | `src/core/libraries/RaceLib.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | f6d8f25 |
| M743 | The sit-out lasts a horizon, not a mark window | `src/core/libraries/RaceLib.sol` | `test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow` | KILLED | f6d8f25 |
| M744 | A race out of range at its own mark is present | `src/core/libraries/RaceLib.sol` | `test_aRaceThePriceLeftByItsMark_closesAbsent_andOneStillInRangeDoesNot` | KILLED | f6d8f25 |
| M745 | The vault can close absent | `src/core/libraries/RaceLib.sol` | `test_aRaceThePriceLeftByItsMark_closesAbsent_andOneStillInRangeDoesNot` | KILLED | f6d8f25 |
| M746 | At the mark, a far range that never was in range counts against the holding | `src/core/libraries/RaceLib.sol` | `test_aRaceThePriceLeftByItsMark_closesAbsent_andOneStillInRangeDoesNot` | KILLED | f6d8f25 |
| M800 | Lapses count toward firing | `src/vault/VaultPlanner.sol` | `test_aLapse_neverMovesTheDrawdown` | KILLED | f6d8f25 |
| M801 | A loss counts at the stricter credit instead of the fair share | `src/vault/VaultPlanner.sol` | `test_aLoss_addsItsFairLoss_cappedAtOnePercent` | KILLED | f6d8f25 |
| M802 | Every fall of the series counts, a no call's shortfall too | `src/vault/ScoredVault.sol` | `test_aNoCallShortfall_neverMovesTheDrawdown` | KILLED | f6d8f25 |
| M803 | No 1% cap a race | `src/vault/VaultPlanner.sol` | `test_threeOnePercentLosses_passTheFloor_twoDoNot` | KILLED | f6d8f25 |
| M804 | Gains never lower the drawdown | `src/vault/ScoredVault.sol` | `test_aCountedGain_winsBackTheDrawdown_butBanksNothingBelowZero` | KILLED | f6d8f25 |
| M805 | A gain larger than the drawdown leaves it | `src/vault/ScoredVault.sol` | `test_aCountedGain_winsBackTheDrawdown_butBanksNothingBelowZero` | KILLED | f6d8f25 |
| M806 | The floor at > instead of >= | `src/vault/ScoredVault.sol` | `test_threeOnePercentLosses_passTheFloor_twoDoNot` | KILLED | f6d8f25 |
| M807 | A fired curator may still commit | `src/vault/ScoredVault.sol` | `test_pastTheFloor_commitAndDepositRevertFired_withdrawPays` | KILLED | f6d8f25 |
| M808 | A fired vault still takes deposits | `src/vault/ScoredVault.sol` | `test_pastTheFloor_commitAndDepositRevertFired_withdrawPays` | KILLED | f6d8f25 |
| M809 | fire() without the floor | `src/vault/ScoredVault.sol` | `test_fire_refusedAboveTheFloor_andTwice` | KILLED | f6d8f25 |
| M810 | fire() runs again on a parked vault | `src/vault/ScoredVault.sol` | `test_fire_refusedAboveTheFloor_andTwice` | KILLED | f6d8f25 |
| M811 | fire() never marks the vault parked | `src/vault/ScoredVault.sol` | `test_fire_refusedAboveTheFloor_andTwice` | KILLED | f6d8f25 |
| M812 | fire() leaves the ranges in the pool | `src/vault/ScoredVault.sol` | `test_fire_isAnyones_burnsBothRangesIntoClaims_andEveryHolderExitsAtItsShare` | KILLED | f6d8f25 |
| M813 | An exit is refused past the floor | `src/vault/ScoredVault.sol` | `test_pastTheFloor_commitAndDepositRevertFired_withdrawPays` | KILLED | f6d8f25 |
| M814 | The planner reads the first unseen card instead of the newest | `src/vault/VaultPlanner.sol` | `test_aZeroDeltaCardBeforeALoss_theLossIsReadFromTheNewestCard` | KILLED | f6d8f25 |
| M815 | A gain after the floor unfires the curator | `src/vault/ScoredVault.sol` | `test_aFiredVault_staysFired_whateverTheRecordDoesNext` | KILLED | f6d8f25 |
| M816 | The drawdown is never scored | `src/vault/ScoredVault.sol` | `test_threeOnePercentLosses_passTheFloor_twoDoNot` | KILLED | f6d8f25 |
| M820 | Capacity ignores pay | `src/vault/ScoredVault.sol` | `test_aPaidWin_raisesCapacityByAHundredTimesItsPay` | KILLED | f6d8f25 |
| M821 | A claw-back leaves the pay it burned in capacity | `src/vault/ScoredVault.sol` | `test_vesting_keepsCapacity_aClawBackLowersIt` | KILLED | f6d8f25 |
| M822 | A deposit exactly to capacity is refused | `src/vault/ScoredVault.sol` | `test_aDepositExactlyToCapacity_passes_oneMoreShareRevertsOverCap` | KILLED | f6d8f25 |
| M823 | No cap on deposits | `src/vault/ScoredVault.sol` | `test_aDepositExactlyToCapacity_passes_oneMoreShareRevertsOverCap` | KILLED | f6d8f25 |
| M824 | An exit is refused over capacity | `src/vault/ScoredVault.sol` | `test_overCapacity_depositsWait_exitsStayOpen` | KILLED | f6d8f25 |
| M825 | Vesting takes capacity away | `src/vault/ScoredVault.sol` | `test_vesting_keepsCapacity_aClawBackLowersIt` | KILLED | f6d8f25 |
| M826 | The launch base is a hundred seeds | `src/vault/ScoredVault.sol` | `test_capacity_startsAtTenTimesTheLaunch` | KILLED | f6d8f25 |
| M827 | A thousand shares of capacity per pay share | `src/vault/ScoredVault.sol` | `test_aPaidWin_raisesCapacityByAHundredTimesItsPay` | KILLED | f6d8f25 |
| M828 | A pay mint does not count as kept | `src/vault/ScoredVault.sol` | `test_aPaidWin_raisesCapacityByAHundredTimesItsPay` | KILLED | f6d8f25 |

342 of 342 mutants killed: 256 rerun on f6d8f25 (four of them on 5a207d4, with their new tests) and 86 on 5bf0fa6.
