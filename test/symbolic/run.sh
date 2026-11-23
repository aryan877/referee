#!/bin/zsh
cd ${0:A:h:h:h}
export FOUNDRY_PROFILE=halmos
fail=0
prove() {
  ${=WRAP:-} halmos --forge-build-out out-halmos --contract BoundsSpec --function $1 --solver $2 --loop 4 \
    --solver-timeout-assertion 120s --solver-threads 2 || fail=1
}
prove check_credit_consWithinCapUnlessThin cvc5-int
prove check_credit_capBindsOnlyNearTheExactCondition bitwuzla
prove check_pay_nextLowersByFiveTimesClawbackAndPaysAFifthOfAnyRise cvc5-int
prove check_pay_netPayAtMostOneFifthOfHighestGain bitwuzla
prove check_pay_aCappedMintKeepsNetPayAtMostOneFifth bitwuzla
prove check_pay_clawbackAtMostOneFifthOfTheFall cvc5-int
exit $fail
