# usage: python3 evidence/legs.py <clock.json> <swaps.jsonl> <out.bin> <start YYYY-MM-DD> <end YYYY-MM-DD> [maxspan=300] [maxticks=30]
import bisect
import datetime as dt
import json
import struct
import sys

clock = json.load(open(sys.argv[1]))
raw, out = sys.argv[2], sys.argv[3]
start, end = sys.argv[4], sys.argv[5]
maxspan = int(sys.argv[6]) if len(sys.argv) > 6 else 300
maxticks = int(sys.argv[7]) if len(sys.argv) > 7 else 30
bs = [c[0] for c in clock]; ts = [c[1] for c in clock]
def ts_of(b):
    i = min(max(bisect.bisect_right(bs, b) - 1, 0), len(bs) - 2)
    return ts[i] + (ts[i+1]-ts[i]) * (b-bs[i]) // (bs[i+1]-bs[i])
t0 = int(dt.datetime.strptime(start, "%Y-%m-%d").replace(tzinfo=dt.timezone.utc).timestamp())
t1 = int(dt.datetime.strptime(end, "%Y-%m-%d").replace(tzinfo=dt.timezone.utc).timestamp())
sws = []
for line in open(raw):
    bn, li, tx, a0, a1, sq, L, tick, fee = json.loads(line)
    t = ts_of(bn)
    if t < t0 or t >= t1: continue
    sws.append((t, int(sq), tick, int(L)))
print("swaps", len(sws), "first", sws[0], "last", sws[-1])
legs = []
direction = 0; start_of_leg = None; tick_at_start = None
prev = None
for t, s, tick, L in sws:
    if prev is None:
        legs.append((t, s)); prev = s; start_of_leg = t; tick_at_start = tick; continue
    if s == prev: continue
    d = 1 if s > prev else -1
    if d == direction and legs and t - start_of_leg <= maxspan and abs(tick - tick_at_start) <= maxticks:
        legs[-1] = (t, s)
    else:
        legs.append((t, s)); start_of_leg = t; tick_at_start = tick
    prev = s; direction = d
print("legs", len(legs))
with open(out, "wb") as f:
    f.write(struct.pack(">Q", len(legs)))
    for t, s in legs:
        f.write(int(t).to_bytes(12, "big") + int(s).to_bytes(20, "big"))
print("wrote", out, "first", legs[0], "last", legs[-1])
