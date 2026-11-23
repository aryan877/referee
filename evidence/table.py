import csv
import glob
import os
import re
import statistics as st
import sys

Q96 = 2**96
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
    gross = val(int(s["gross0"]), int(s["gross1"]), sp)
    atk_spend = val(int(s["attackSpend0"]), int(s["attackSpend1"]), sp)
    atk_recv = val(int(s["attackRecv0"]), int(s["attackRecv1"]), sp)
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
        "gross_fees": gross * alice / supply / 1e6 if supply else 0,
        "attacker_net": (atk_recv - atk_spend) / 1e6,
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


def span(rows, key, digits=0):
    return f"{min(r[key] for r in rows):,.{digits}f} to {max(r[key] for r in rows):,.{digits}f}"


def main():
    rdir = sys.argv[1]
    found = group(rdir)
    depths = sorted({d for _, d in found})
    print("# Positive control")
    print()
    print("Real ETH/USDC swaps (Uniswap v4 pool `0xdce63943...f78d`, 0.3%, 2026-06-01 to 2026-10-31,")
    print("21,221 merged legs) replayed through the current contracts with independent LPs. Reproduce with")
    print("`evidence/run.sh`; raw per-run files go to `evidence/results/`.")
    print()
    for depth in depths:
        hold_rows = found.get((0, depth))
        hold = mean(hold_rows, "alice") if hold_rows else None
        print(f"## Independent liquidity {depth}x the vault")
        print()
        print("| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | Depositor vs do-nothing $ | Attacker net $ |")
        print("|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|")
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
                f"{mean(rows, 'net_pay'):,.0f} ({span(rows, 'net_pay')}) | {0.2 * mean(rows, 'gross_fees'):,.0f} | "
                f"{vs:+,.0f} | {mean(rows, 'attacker_net'):,.0f} |"
            )
        print()
        print("Do-nothing depositor ends at ${:,.0f}.".format(hold or 0))
        print("The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an")
        print("ordinary vault charging 20% of fees would have taken, whatever its moves did.")
        print()


if __name__ == "__main__":
    main()
