import os
HERE = os.path.dirname(os.path.abspath(__file__))
FONT = "Inter, -apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif"
MONO = "'JetBrains Mono', SFMono-Regular, Menlo, Consolas, monospace"
BG, CARD, LINE, FG, FG2, FG3 = "#0b0c0f", "#15171c", "#262931", "#f4f5f7", "#a7adb8", "#6f7580"
BLUE, GREEN, RED = "#3d7bff", "#2ec27e", "#ff5c6c"

def wrap(w, h, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" font-family="{FONT}">\n'
            f'<rect width="{w}" height="{h}" rx="24" fill="{BG}"/>\n{body}</svg>\n')

def t(x, y, s, size=15, fill=FG, weight=400, anchor="start", family=None):
    fam = f' font-family="{family}"' if family else ""
    return f'<text x="{x}" y="{y}" font-size="{size}" fill="{fill}" font-weight="{weight}" text-anchor="{anchor}"{fam}>{s}</text>\n'

# 1. one move, start to finish
b = t(40, 56, "One move, start to finish", 24, FG, 650)
b += t(40, 84, "The hook races every move against a copy of the range it left. The vault pays from the verdict.", 15, FG2)
y = 150
b += f'<line x1="70" y1="{y}" x2="1130" y2="{y}" stroke="{LINE}" stroke-width="3"/>\n'
b += f'<line x1="420" y1="{y}" x2="860" y2="{y}" stroke="{BLUE}" stroke-width="5" stroke-linecap="round"/>\n'
steps = [(70, "Commit", "a new range"), (250, "Drawn window", "a block hash picks when"), (420, "Move", "the race starts"),
         (860, "Close", "anyone can close it"), (1130, "Pay or claw back", "from the verdict")]
for x, name, sub in steps:
    col = BLUE if name in ("Move", "Close") else FG3
    b += f'<circle cx="{x}" cy="{y}" r="9" fill="{BG}" stroke="{col}" stroke-width="3"/>\n'
    anc = "start" if x == 70 else ("end" if x == 1130 else "middle")
    b += t(x, y + 36, name, 15, FG, 600, anc) + t(x, y + 57, sub, 13, FG3, 400, anc)
b += t(640, y - 16, "Race: 10 minutes, 1 day or 7 days", 13, BLUE, 600, "middle")
# lanes
ly = 260
b += t(70, ly + 27, "The vault's new range", 15, FG, 600) + t(70, ly + 47, "funded, earns real fees", 13, FG3)
b += t(70, ly + 95, "The range it left: the twin", 15, FG, 600) + t(70, ly + 115, "holds no money", 13, FG3)
b += f'<rect x="420" y="{ly}" width="440" height="56" rx="12" fill="{BLUE}" fill-opacity="0.16" stroke="{BLUE}" stroke-width="1.5"/>\n'
b += f'<rect x="420" y="{ly + 70}" width="440" height="56" rx="12" fill="none" stroke="{FG3}" stroke-width="1.5" stroke-dasharray="7 6"/>\n'
for i, x in enumerate(range(455, 860, 50)):
    b += f'<line x1="{x}" y1="{ly - 8}" x2="{x}" y2="{ly + 134}" stroke="#ffd23f" stroke-opacity="0.55" stroke-width="2"/>\n'
    b += f'<circle cx="{x}" cy="{ly + 28}" r="4" fill="#ffd23f"/><circle cx="{x}" cy="{ly + 98}" r="4" fill="#ffd23f"/>\n'
b += t(640, ly + 162, "Every swap credits both, inside the swap", 14, "#ffd23f", 600, "middle")
# verdicts
vx = 920
b += f'<path d="M860 {ly + 63} L{vx - 14} {ly + 63}" stroke="{FG3}" stroke-width="1.5"/>\n'
for i, (lab, sub, col) in enumerate([("Win", "beat the stricter credit", GREEN), ("No call", "in between", FG3), ("Loss", "below the fair credit", RED)]):
    yy = ly - 6 + i * 48
    b += f'<rect x="{vx}" y="{yy}" width="210" height="40" rx="20" fill="{col}" fill-opacity="0.13" stroke="{col}" stroke-opacity="0.6"/>\n'
    b += t(vx + 18, yy + 25, lab, 14, col, 650) + t(vx + 18 + (34 if lab == "Win" else 60 if lab == "No call" else 40), yy + 25, sub, 12.5, FG2)
# pay row
py = 470
b += f'<rect x="40" y="{py}" width="1120" height="70" rx="16" fill="{CARD}" stroke="{LINE}"/>\n'
b += t(70, py + 30, "Win", 14, GREEN, 650) + t(108, py + 30, "20% of the counted gain, at most the fees the race earned, vesting over 13 weeks", 14, FG)
b += t(70, py + 54, "Loss", 14, RED, 650) + t(108, py + 54, "unvested pay is clawed back. A record 3% below its best fires the curator for good.", 14, FG)
open(f"{HERE}/race.svg", "w").write(wrap(1200, 570, b))

# 2. why a hook
b = t(40, 56, "Every swap passes through the hook", 24, FG, 650)
b += t(40, 84, "The twin holds no money, so only code inside every swap can credit it.", 15, FG2)
callers = ["Uniswap's router", "An aggregator", "Any contract"]
for i, c in enumerate(callers):
    yy = 130 + i * 70
    b += f'<rect x="40" y="{yy}" width="210" height="52" rx="12" fill="{CARD}" stroke="{LINE}"/>\n' + t(62, yy + 32, c, 15, FG, 600)
    b += f'<path d="M250 {yy + 26} C 300 {yy + 26}, 300 231, 350 231" stroke="{FG3}" stroke-width="1.5" fill="none"/>\n'
b += f'<rect x="350" y="118" width="440" height="226" rx="16" fill="{CARD}" stroke="{LINE}"/>\n'
b += t(374, 146, "POOLMANAGER.SWAP", 12, FG3, 700)
b += f'<rect x="372" y="160" width="396" height="58" rx="10" fill="#22252c"/>\n' + t(392, 185, "beforeSwap", 14, FG, 700, family=MONO) + t(392, 206, "reads price, fee growth and the watched positions", 13, FG2)
b += t(392, 241, "the swap runs", 13, FG3)
b += f'<rect x="372" y="258" width="396" height="66" rx="10" fill="#0052ff"/>\n' + t(392, 284, "afterSwap", 14, "#ffffff", 700, family=MONO) + t(392, 307, "credits the real position and the twin", 13, "#dbe6ff")
for i, (lab, sub, col, fill) in enumerate([("Real position", "paid by the pool", BLUE, "#0052ff22"), ("Twin", "credited by the hook, holds nothing", FG, "none")]):
    yy = 150 + i * 96
    b += f'<path d="M790 291 C 830 291, 830 {yy + 34}, 870 {yy + 34}" stroke="{FG3}" stroke-width="1.5" fill="none"/>\n'
    dash = ' stroke-dasharray="7 6"' if lab == "Twin" else ""
    b += f'<rect x="870" y="{yy}" width="290" height="68" rx="12" fill="{fill}" stroke="{col if lab != "Twin" else FG3}"{dash}/>\n'
    b += t(892, yy + 30, lab, 15, col, 650) + t(892, yy + 52, sub, 13, FG2)
b += t(40, 384, "Four hook functions: afterInitialize, beforeSwap, afterSwap, beforeDonate. None on liquidity, so it can never block a deposit or an exit.", 13.5, FG3)
open(f"{HERE}/hook.svg", "w").write(wrap(1200, 410, b))

# 3. wash test
def bars(title, sub, rows, note, h):
    b = t(40, 56, title, 24, FG, 650) + t(40, 84, sub, 15, FG2)
    for i, (lab, val, frac, col) in enumerate(rows):
        yy = 130 + i * 72
        b += t(40, yy, lab, 15, FG, 600) + t(1160, yy + 2, val, 26, col, 650, "end")
        b += f'<rect x="40" y="{yy + 16}" width="1120" height="12" rx="6" fill="#22252c"/>\n'
        if frac > 0:
            b += f'<rect x="40" y="{yy + 16}" width="{max(12, 1120 * frac):.0f}" height="12" rx="6" fill="{col}"/>\n'
    b += t(40, h - 26, note, 13, FG3)
    return wrap(1200, h, b)
open(f"{HERE}/wash.svg", "w").write(bars("Wash trading can't buy a score", "Forty wash swaps through a range that holds only dust",
    [("Fees the wash actually paid", "1×", 1 / 122, FG2), ("A dust-probe shadow credits", "122×", 1.0, RED), ("Referee's twin credits", "0", 0, GREEN)],
    "From test_naiveShadow_inflatedByWash and test_twin_unmovedBySameWash in test/differential/ShadowFixture.t.sol", 380))
open(f"{HERE}/money.svg", "w").write(bars("A flat fee pays for moves that lose money", "One honest re-centring manager, five months of real ETH/USDC swaps (June to October 2026)",
    [("A flat 20% of fees paid it", "$35,935", 35935 / 129188, FG2), ("Referee paid it", "$723", 723 / 129188, BLUE), ("What its moves cost depositors, against doing nothing", "−$129,188", 1.0, RED)],
    "Means over 8 draws, from evidence/RESULTS.md. Pay is a transfer: Referee stops paying for those moves, it does not undo them.", 380))
print("ok")
