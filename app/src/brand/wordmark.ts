import { R_HEIGHT, R_WIDTH, rPath } from "./glyph";

const X = 72;
const OVER = 1.5;
const STEM = 17;
const THICK = 14;
const BAR = 11.5;
const ASC = 101;
const TOP = ASC;
const BOTTOM = -OVER;
const SOFT = 2.2;

type Pt = [number, number];

const toward = (from: Pt, to: Pt, d: number): Pt => {
  const len = Math.hypot(to[0] - from[0], to[1] - from[1]);
  return [from[0] + ((to[0] - from[0]) / len) * d, from[1] + ((to[1] - from[1]) / len) * d];
};

class Pen {
  private parts: string[] = [];
  private at: Pt = [0, 0];
  constructor(private readonly ox: number) {}
  private f(n: number) {
    return Number(n.toFixed(2)).toString();
  }
  private pt([x, y]: Pt) {
    return `${this.f(this.ox + x)} ${this.f(TOP - y)}`;
  }
  M(p: Pt) {
    this.parts.push(`M${this.pt(p)}`);
    this.at = p;
    return this;
  }
  L(p: Pt) {
    this.parts.push(`L${this.pt(p)}`);
    this.at = p;
    return this;
  }
  corner(p: Pt, next: Pt, r = SOFT) {
    const a = toward(p, this.at, r);
    const b = toward(p, next, r);
    this.parts.push(`L${this.pt(a)}Q${this.pt(p)} ${this.pt(b)}`);
    this.at = b;
    return this;
  }
  arc(c: Pt, rx: number, ry: number, t0: number, t1: number) {
    const steps = Math.max(1, Math.ceil(Math.abs(t1 - t0) / (Math.PI / 2)));
    const d = (t1 - t0) / steps;
    const k = (4 / 3) * Math.tan(d / 4);
    for (let i = 0; i < steps; i++) {
      const a = t0 + d * i;
      const b = a + d;
      const p0: Pt = [c[0] + rx * Math.cos(a), c[1] + ry * Math.sin(a)];
      const p3: Pt = [c[0] + rx * Math.cos(b), c[1] + ry * Math.sin(b)];
      const p1: Pt = [p0[0] - k * rx * Math.sin(a), p0[1] + k * ry * Math.cos(a)];
      const p2: Pt = [p3[0] + k * rx * Math.sin(b), p3[1] - k * ry * Math.cos(b)];
      this.parts.push(`C${this.pt(p1)} ${this.pt(p2)} ${this.pt(p3)}`);
      this.at = p3;
    }
    return this;
  }
  Z() {
    this.parts.push("Z");
    return this;
  }
  toString() {
    return this.parts.join("");
  }
}

const on = (c: Pt, rx: number, ry: number, t: number): Pt => [c[0] + rx * Math.cos(t), c[1] + ry * Math.sin(t)];

const E_W = 65;

function e(ox: number): string {
  const c: Pt = [E_W / 2, X / 2];
  const Rx = E_W / 2;
  const Ry = X / 2 + OVER;
  const rx = Rx - STEM - 0.8;
  const ry = Ry - THICK;
  const yb = c[1] - 1;
  const yt = yb + BAR;
  const tA = Math.asin((yb - c[1]) / Ry);
  const tL = Math.PI - Math.asin((yb - c[1]) / ry);
  const tEye = Math.asin((yt - c[1]) / ry);
  const to = 2 * Math.PI - 0.66;
  const ti = 2 * Math.PI - 0.9;
  const outer = new Pen(ox).M(on(c, Rx, Ry, tA)).arc(c, Rx, Ry, tA, to).L(on(c, rx, ry, ti)).arc(c, rx, ry, ti, tL).Z();
  const eye = new Pen(ox)
    .M(on(c, rx, ry, Math.PI - tEye))
    .arc(c, rx, ry, Math.PI - tEye, tEye)
    .Z();
  return `${outer}${eye}`;
}

const F_LEFT = 8;
const F_W = 44;

function f(ox: number): string {
  const x0 = F_LEFT;
  const hx = 23;
  const hy = 21;
  const c: Pt = [x0 + hx, ASC - hy];
  const ix = hx - STEM;
  const iy = hy - THICK;
  const tx = x0 + hx + 11;
  const top = X;
  const bot = X - BAR - 0.5;
  const right = x0 + STEM + 15;
  const left = x0 - F_LEFT;
  return new Pen(ox)
    .M([x0 + STEM / 2, 0])
    .corner([x0 + STEM, 0], [x0 + STEM, bot])
    .L([x0 + STEM, bot])
    .corner([right, bot], [right, top])
    .corner([right, top], [x0 + STEM, top])
    .L([x0 + STEM, top])
    .L([x0 + STEM, c[1]])
    .arc(c, ix, iy, Math.PI, Math.PI / 2)
    .corner([tx, c[1] + iy], [tx, ASC])
    .corner([tx, ASC], [c[0], ASC])
    .L([c[0], ASC])
    .arc(c, hx, hy, Math.PI / 2, Math.PI)
    .L([x0, top])
    .corner([left, top], [left, bot])
    .corner([left, bot], [x0, bot])
    .L([x0, bot])
    .corner([x0, 0], [x0 + STEM, 0])
    .Z()
    .toString();
}

const R_W = 44;

function r(ox: number): string {
  const c: Pt = [33, 38];
  const Rx = 31;
  const Ry = X + OVER - c[1];
  const rx = Rx - 15.5;
  const ry = Ry - THICK;
  const to = 1.02;
  const ti = 1.2;
  const stem = new Pen(ox)
    .M([STEM / 2, 0])
    .corner([STEM, 0], [STEM, X])
    .L([STEM, X])
    .corner([0, X], [0, 0])
    .corner([0, 0], [STEM, 0])
    .Z();
  const arch = new Pen(ox)
    .M(on(c, Rx, Ry, to))
    .arc(c, Rx, Ry, to, Math.PI)
    .L(on(c, rx, ry, Math.PI))
    .arc(c, rx, ry, Math.PI, ti)
    .Z();
  return `${stem}${arch}`;
}

export type WordmarkPaths = { r: string; rest: string; width: number; height: number };

const SPACE = { Re: 2.5, ef: 0.5, fe: 0, er: 5, re: 1.5, ee: 4 };

export function wordmark(): WordmarkPaths {
  let x = R_WIDTH + SPACE.Re;
  const parts: string[] = [];
  parts.push(e(x));
  x += E_W + SPACE.ef;
  parts.push(f(x));
  x += F_W + SPACE.fe;
  parts.push(e(x));
  x += E_W + SPACE.er;
  parts.push(r(x));
  x += R_W + SPACE.re;
  parts.push(e(x));
  x += E_W + SPACE.ee;
  parts.push(e(x));
  x += E_W;
  return { r: rPath(0, TOP - R_HEIGHT), rest: parts.join(""), width: x, height: TOP - BOTTOM };
}
