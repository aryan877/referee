import math
import random

TICK = math.log(1.0001)
EXECUTE_BAND = 120 * TICK
COMMIT_BAND = 60 * TICK
WINDOW_ATTEMPTS = 31
MIN_WAIT = 10
MAX_WAIT = 200
DRAW_ODDS = 24
MEAN_WINDOW_SECONDS = 1800


def execute(fee_bp, block_s, vol, trials, swap_first=0.5):
    f = fee_bp * 1e-4
    guard = min(f, 0.006)
    open_guard = min(f / 4, 0.006)
    sig = vol / math.sqrt(31536000 / block_s)
    first = lapsed = redrawn = 0
    for _ in range(trials):
        market = random.uniform(-f, f)
        pool = 0.0
        commit = pool
        wait = MIN_WAIT
        while wait < MAX_WAIT and random.random() > 1 / DRAW_ODDS:
            wait += 1
        if wait == MAX_WAIT:
            lapsed += 1
            continue
        for _ in range(wait):
            market += random.gauss(0, sig)
            pool = max(market - f, min(pool, market + f))
        ref = pool
        if abs(ref - commit) > EXECUTE_BAND:
            lapsed += 1
            continue
        ran = False
        for attempt in range(WINDOW_ATTEMPTS):
            block_open = pool
            market += random.gauss(0, sig)
            next_pool = max(market - f, min(pool, market + f))
            spot = next_pool if random.random() < swap_first else pool
            ok = abs(spot - block_open) <= open_guard and abs(spot - ref) <= guard
            first += attempt == 0 and not ok
            pool = next_pool
            if ok:
                ran = True
                break
        redrawn += not ran
    return 100 * first / trials, 100 * redrawn / trials, 100 * lapsed / trials


def commit_far(block_s, vol, trials):
    sig = vol / math.sqrt(31536000 / block_s)
    steps = max(1, int(MEAN_WINDOW_SECONDS / block_s))
    far = 0
    for _ in range(trials):
        x = total = 0.0
        for _ in range(steps):
            x += random.gauss(0, sig)
            total += x
        far += abs(x - total / steps) > COMMIT_BAND
    return 100 * far / trials


def main():
    random.seed(13)
    print("execute: fee_bp block_s vol first_attempt_refused_pct window_refused_by_the_guards_redrawn_pct lapsed_pct")
    for fee in (5, 30, 60):
        for block_s in (1, 2, 12):
            for vol in (0.6, 2.0):
                a, b, c = execute(fee, block_s, vol, 8000)
                print(fee, block_s, vol, f"{a:.2f}", f"{b:.2f}", f"{c:.2f}")
    print("commit: block_s vol refused_pct")
    for block_s in (1, 2, 12):
        for vol in (0.6, 2.0):
            print(block_s, vol, f"{commit_far(block_s, vol, 4000):.2f}")


if __name__ == "__main__":
    main()
