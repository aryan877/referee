export type Pt = readonly [number, number];

export type Cmd =
  | { k: "M"; p: Pt }
  | { k: "L"; p: Pt }
  | { k: "Q"; c: Pt; p: Pt }
  | { k: "A"; c: Pt; r: number; a0: number; a1: number; cw: boolean };

export const R_WIDTH = 82;
export const R_HEIGHT = 100;

const STEM = 20;
const BOWL_BOTTOM = 42;
const BOWL_CENTRE: Pt = [50, 71];
const BOWL_R = 29;
const COUNTER_R = 10;
const LEG_TOP: Pt = [36, BOWL_BOTTOM];
const LEG_FOOT_IN: Pt = [58, 0];
const LEG_FOOT_OUT: Pt = [82, 0];

function towards(from: Pt, to: Pt, d: number): Pt {
  const dx = to[0] - from[0];
  const dy = to[1] - from[1];
  const len = Math.hypot(dx, dy);
  return [from[0] + (dx / len) * d, from[1] + (dy / len) * d];
}

function corner(prev: Pt, at: Pt, next: Pt, r: number): Cmd[] {
  return [
    { k: "L", p: towards(at, prev, r) },
    { k: "Q", c: at, p: towards(at, next, r) },
  ];
}

function legMeetsBowl(): Pt {
  const dir: Pt = [LEG_TOP[0] - LEG_FOOT_IN[0], LEG_TOP[1] - LEG_FOOT_IN[1]];
  const ox = LEG_FOOT_OUT[0] - BOWL_CENTRE[0];
  const oy = LEG_FOOT_OUT[1] - BOWL_CENTRE[1];
  const a = dir[0] ** 2 + dir[1] ** 2;
  const b = 2 * (ox * dir[0] + oy * dir[1]);
  const c = ox ** 2 + oy ** 2 - BOWL_R ** 2;
  const t = (-b - Math.sqrt(b * b - 4 * a * c)) / (2 * a);
  return [LEG_FOOT_OUT[0] + dir[0] * t, LEG_FOOT_OUT[1] + dir[1] * t];
}

const JOIN = legMeetsBowl();
const JOIN_ANGLE = Math.atan2(JOIN[1] - BOWL_CENTRE[1], JOIN[0] - BOWL_CENTRE[0]);

export const R_OUTER: Cmd[] = [
  { k: "M", p: [STEM / 2, 0] },
  ...corner([0, 0], [STEM, 0], [STEM, BOWL_BOTTOM], 3),
  { k: "L", p: [STEM, BOWL_BOTTOM] },
  { k: "L", p: LEG_TOP },
  ...corner(LEG_TOP, LEG_FOOT_IN, LEG_FOOT_OUT, 3),
  ...corner(LEG_FOOT_IN, LEG_FOOT_OUT, JOIN, 3.5),
  { k: "L", p: JOIN },
  { k: "A", c: BOWL_CENTRE, r: BOWL_R, a0: JOIN_ANGLE, a1: Math.PI / 2, cw: false },
  ...corner([BOWL_CENTRE[0], R_HEIGHT], [0, R_HEIGHT], [0, 0], 7),
  ...corner([0, R_HEIGHT], [0, 0], [STEM, 0], 3),
  { k: "L", p: [STEM / 2, 0] },
];

const C_TOP = BOWL_CENTRE[1] + COUNTER_R;
const C_BOTTOM = BOWL_CENTRE[1] - COUNTER_R;

export const R_COUNTER: Cmd[] = [
  { k: "M", p: [STEM, (C_TOP + C_BOTTOM) / 2] },
  ...corner([STEM, C_BOTTOM], [STEM, C_TOP], [BOWL_CENTRE[0], C_TOP], 1.5),
  { k: "L", p: [BOWL_CENTRE[0], C_TOP] },
  { k: "A", c: BOWL_CENTRE, r: COUNTER_R, a0: Math.PI / 2, a1: 0, cw: true },
  { k: "A", c: BOWL_CENTRE, r: COUNTER_R, a0: 0, a1: -Math.PI / 2, cw: true },
  ...corner([BOWL_CENTRE[0], C_BOTTOM], [STEM, C_BOTTOM], [STEM, C_TOP], 1.5),
  { k: "L", p: [STEM, (C_TOP + C_BOTTOM) / 2] },
];

function fmt(n: number) {
  return Number(n.toFixed(3)).toString();
}

function svgFrom(cmds: Cmd[], ox: number, oy: number): string {
  const y = (v: number) => fmt(oy + R_HEIGHT - v);
  const x = (v: number) => fmt(ox + v);
  return (
    cmds
      .map((c) => {
        switch (c.k) {
          case "M":
          case "L":
            return `${c.k}${x(c.p[0])} ${y(c.p[1])}`;
          case "Q":
            return `Q${x(c.c[0])} ${y(c.c[1])} ${x(c.p[0])} ${y(c.p[1])}`;
          case "A": {
            const ex = c.c[0] + c.r * Math.cos(c.a1);
            const ey = c.c[1] + c.r * Math.sin(c.a1);
            const large = Math.abs(c.a1 - c.a0) > Math.PI ? 1 : 0;
            return `A${fmt(c.r)} ${fmt(c.r)} 0 ${large} ${c.cw ? 1 : 0} ${x(ex)} ${y(ey)}`;
          }
        }
      })
      .join("") + "Z"
  );
}

export function rPath(ox = 0, oy = 0): string {
  return svgFrom(R_OUTER, ox, oy) + svgFrom(R_COUNTER, ox, oy);
}
