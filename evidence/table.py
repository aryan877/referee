import csv
import glob
import os
import re
import statistics as st
import sys

Q96 = 2**96
Q128 = 2**128
FLAGS = {"LAPSE": 32768, "THIN": 32, "MARK": 1024}
NAMES = {
    0: "Do nothing",
    1: "Honest re-centre",
    2: "Lazy, commits and abandons",
    3: "Lazy, moves every 2 days",
    4: "Wash, second wallet",
    5: "Flash deposit, own LP, wash",
    6: "Griefer, flash LP in the twin",
    7: "Foresight, tightest range",
    8: "Foresight, same width",
}
ORDER = [0, 1, 2, 3, 4, 5, 6, 7, 8]
LV = 2e17


def val(a0, a1, sqrt_price):
    return a1 + a0 * (sqrt_price / Q96) * (sqrt_price / Q96)


def load_summary(path):
    data = {}
    for line in open(path):
        line = line.strip()
        if "=" not in line or line.startswith("label"):
            continue
        for part in line.split(","):
            key, value = part.split("=")
            data[key] = value
    return data


def metrics(rdir, label):
    rows_path = os.path.join(rdir, label + ".csv")
    rows = list(csv.DictReader(open(rows_path))) if os.path.getsize(rows_path) else []
    s = load_summary(os.path.join(rdir, label + ".summary"))
    sp = int(s["sqrtEnd"])
    verdicts = [int(r["verdict"]) for r in rows]
    minted = sum(max(0, int(r["supplyAfter"]) - int(r["supplyBefore"])) for r in rows)
    burned = sum(max(0, int(r["supplyBefore"]) - int(r["supplyAfter"])) for r in rows)
    alice_out = val(int(s["aliceOut0"]), int(s["aliceOut1"]), sp)
    vault_out = val(int(s["vaultOut0"]), int(s["vaultOut1"]), sp)
    supply = int(s["totalSupply"])
    alice = int(s["aliceShares"])
    pay_shares = int(s["escrowShares"]) + int(s["curatorShares"]) - int(s["curatorSeed"])
    share_value = vault_out / supply if supply else 0
    no_pay = vault_out * alice / (supply - pay_shares) if supply > pay_shares else 0
    atk_spend = val(int(s["attackSpend0"]), int(s["attackSpend1"]), sp)
    atk_recv = val(int(s["attackRecv0"]), int(s["attackRecv1"]), sp)
    fees = val(int(s["depositorFees0"]), int(s["depositorFees1"]), sp)
    p0 = int(s["P0"]) / Q96
    capital = int(s["aliceIn1"]) + int(s["aliceIn0"]) * p0 * p0
    l_par = capital / (2 * p0)
    dfg0 = (int(s["feeGrowth0End"]) - int(s["feeGrowth0Start"])) % 2**256
    dfg1 = (int(s["feeGrowth1End"]) - int(s["feeGrowth1Start"])) % 2**256
    par_fees = val(l_par * dfg0 / Q128, l_par * dfg1 / Q128, sp)
    par_value = 2 * l_par * sp / Q96 + par_fees
    return {
        "races": len(rows),
        "W": verdicts.count(1),
        "L": verdicts.count(2),
        "NC": verdicts.count(3),
        "lapse": sum(1 for r in rows if int(r["flags"]) & FLAGS["LAPSE"]),
        "thin": sum(1 for r in rows if int(r["flags"]) & FLAGS["THIN"]),
        "mark": sum(1 for r in rows if int(r["flags"]) & FLAGS["MARK"]),
        "series": int(s["seriesCum"]) / 1e18 * 100,
        "minted": minted / LV * 100,
        "clawed": burned / LV * 100,
        "net_pay": pay_shares * share_value / 1e6,
        "alice": alice_out / 1e6,
        "alice_no_pay": no_pay / 1e6,
        "depositor_fees": fees / 1e6,
        "par_fees": par_fees / 1e6,
        "fee_par_pay": 0.2 * max(0.0, fees - par_fees) / 1e6,
        "value_par_pay": 0.2 * max(0.0, no_pay - par_value) / 1e6,
        "attacker_net": (atk_recv - atk_spend) / 1e6,
        "fired": int(s.get("firedAtRace", "0")),
    }


def group(rdir):
    found = {}
    for path in glob.glob(os.path.join(rdir, "k*_d*_s*.summary")):
        label = os.path.basename(path)[:-8]
        m = re.match(r"k(\d+)_d(\d+)_s(\d+)$", label)
        if not m:
            continue
        kind, depth, seed = int(m[1]), int(m[2]), int(m[3])
        found.setdefault((kind, depth), []).append(metrics(rdir, label))
    return found


def mean(rows, key):
    return st.mean(r[key] for r in rows)


def fired(rows):
    at = [r["fired"] for r in rows if r["fired"]]
    if not at:
        return "-"
    races = f"race {min(at)}" if min(at) == max(at) else f"races {min(at)} to {max(at)}"
    return f"{len(at)} of {len(rows)}, {races}"


def span(rows, key, digits=0):
    return f"{min(r[key] for r in rows):,.{digits}f} to {max(r[key] for r in rows):,.{digits}f}"


def main():
    rdir = sys.argv[1]
    found = group(rdir)
    depths = sorted({d for _, d in found})
    print("# Positive control")
    print()
    print("Real ETH/USDC swaps (Uniswap v4 pool `0xdce63943...f78d`, 0.3%, 2026-06-01 to 2026-10-31,")
    print("21,221 merged legs) replayed through the current contracts with independent LPs. Reproduce every")
    print("table, the par columns included, with `evidence/run.sh`; raw per-run files go to `evidence/results/`, and")
    print("`python3 evidence/table.py evidence/results > evidence/RESULTS.md` rebuilds this file from them.")
    print()
    for depth in depths:
        hold_rows = found.get((0, depth))
        hold = mean(hold_rows, "alice") if hold_rows else None
        print(f"## Independent liquidity {depth}x the vault")
        print()
        print("| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | 20% of fees above full-range par $ | Depositor vs do-nothing $ | Attacker net $ | Fired |")
        print("|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|---:|---|")
        for kind in ORDER:
            rows = found.get((kind, depth))
            if not rows:
                continue
            races = mean(rows, "races")
            wl = f"{mean(rows, 'W'):.1f} / {mean(rows, 'L'):.1f} / {mean(rows, 'NC'):.1f}"
            flags = f"{mean(rows, 'thin'):.1f}, {mean(rows, 'mark'):.1f}"
            vs = mean(rows, "alice") - hold if hold is not None else 0
            print(
                f"| {NAMES[kind]} | {len(rows)} | {races:.1f} | {wl} | {mean(rows, 'lapse'):.1f} | {flags} | "
                f"{mean(rows, 'series'):.2f} | {mean(rows, 'minted'):.4f} | {mean(rows, 'clawed'):.4f} | "
                f"{mean(rows, 'net_pay'):,.0f} ({span(rows, 'net_pay')}) | {0.2 * mean(rows, 'depositor_fees'):,.0f} | "
                f"{mean(rows, 'fee_par_pay'):,.0f} | {vs:+,.0f} | {mean(rows, 'attacker_net'):,.0f} | {fired(rows)} |"
            )
        print()
        print("Do-nothing depositor ends at ${:,.0f}.".format(hold or 0))
        print("The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an")
        print("ordinary vault charging 20% of fees would have taken, whatever its moves did. The par column is a fifth")
        print("of those fees above what a passive full-range LP of the same capital earned (next table).")
        print("Fired: runs whose curator the vault fired, three races' worth of losses below its record's best, and the")
        print("race at which it was fired; a keeper then parks the ranges as idle claims for the rest of the run.")
        print("The harness lifts the deposit cap, since its depositor puts in 99 times the curator's seed: these runs")
        print("measure the score, pay and firing, not the cap.")
        print()
        pay_schemes(found, depth, hold)


def pay_schemes(found, depth, hold):
    print(f"### Three ways to pay the same curators, {depth}x")
    print()
    print("| Curator | Depositor vs do-nothing $ | Fees the depositor's share earned $ | Full-range LP of the same capital earned $ | A flat 20% of fees $ | 20% of fees above full-range par $ | 20% of value above full-range par $ | Referee net pay $ |")
    print("|---|---:|---:|---:|---:|---:|---:|---:|")
    for kind in ORDER:
        rows = found.get((kind, depth))
        if not rows:
            continue
        vs = mean(rows, "alice") - hold if hold is not None else 0
        print(
            f"| {NAMES[kind]} | {vs:+,.0f} | {mean(rows, 'depositor_fees'):,.0f} | {mean(rows, 'par_fees'):,.0f} | "
            f"{0.2 * mean(rows, 'depositor_fees'):,.0f} | {mean(rows, 'fee_par_pay'):,.0f} | {mean(rows, 'value_par_pay'):,.0f} | "
            f"{mean(rows, 'net_pay'):,.0f} |"
        )
    print()
    print("Every column comes from the same runs. The full-range LP holds the depositor's deposit value at the opening")
    print("price in one full-range position and is credited with the pool's fee growth from start to end, read from the")
    print("pool, without diluting anyone, the way the twin is credited. Fees above par: a fifth of the depositor's fees")
    print("minus the full-range LP's, floored at zero. Value above par: a fifth of the depositor's value before any pay")
    print("minus the full-range LP's value at the end price (its tokens plus its fees), floored at zero. Both settle once")
    print("over the whole run; settling per period, with or without a high-water mark, pays at least as much, because a")
    print("sum of positive parts is never below the positive part of the sum. Each column is a mean over the row's runs.")
    print()


if __name__ == "__main__":
    main()
