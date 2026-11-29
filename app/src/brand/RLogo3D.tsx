import { Canvas, useFrame, useThree } from "@react-three/fiber";
import { useEffect, useLayoutEffect, useMemo, useRef } from "react";
import {
  BufferAttribute,
  BufferGeometry,
  Color,
  DoubleSide,
  ExtrudeGeometry,
  Group,
  Mesh,
  MeshBasicMaterial,
  NeutralToneMapping,
  Path,
  PlaneGeometry,
  PMREMGenerator,
  RingGeometry,
  Scene,
  Shape,
  Vector3,
  type Path as PathT,
} from "three";
import { toCreasedNormals } from "three/examples/jsm/utils/BufferGeometryUtils.js";
import { R_COUNTER, R_OUTER, type Cmd } from "./glyph";

const SCALE = 0.0215;
const SPEED = 0.42;
const START = -0.62;

function trace(target: PathT, cmds: Cmd[]) {
  for (const c of cmds) {
    if (c.k === "M") target.moveTo(c.p[0], c.p[1]);
    else if (c.k === "L") target.lineTo(c.p[0], c.p[1]);
    else if (c.k === "Q") target.quadraticCurveTo(c.c[0], c.c[1], c.p[0], c.p[1]);
    else target.absarc(c.c[0], c.c[1], c.r, c.a0, c.a1, c.cw);
  }
}

function flattenCaps(geometry: BufferGeometry) {
  const pos = geometry.getAttribute("position");
  const normal = geometry.getAttribute("normal");
  const a = new Vector3();
  const b = new Vector3();
  const c = new Vector3();
  const n = new Vector3();
  for (let i = 0; i < pos.count; i += 3) {
    a.fromBufferAttribute(pos, i);
    b.fromBufferAttribute(pos, i + 1);
    c.fromBufferAttribute(pos, i + 2);
    n.subVectors(c, b).cross(a.clone().sub(b)).normalize();
    if (Math.abs(n.z) < 0.9999) continue;
    const z = Math.sign(n.z);
    for (let k = 0; k < 3; k++) normal.setXYZ(i + k, 0, 0, z);
  }
  normal.needsUpdate = true;
}

function shade(geometry: BufferGeometry) {
  geometry.computeBoundingBox();
  const box = geometry.boundingBox!;
  const pos = geometry.getAttribute("position");
  const colors = new Float32Array(pos.count * 3);
  const top = new Color("#4d86ff");
  const bottom = new Color("#0038d6");
  const mix = new Color();
  for (let i = 0; i < pos.count; i++) {
    const t = (pos.getY(i) - box.min.y) / (box.max.y - box.min.y);
    mix.copy(bottom).lerp(top, t * 0.85 + (pos.getX(i) < 0 ? 0.08 : 0));
    colors.set([mix.r, mix.g, mix.b], i * 3);
  }
  geometry.setAttribute("color", new BufferAttribute(colors, 3));
}

function useRGeometry() {
  const geometry = useMemo(() => {
    const shape = new Shape();
    trace(shape, R_OUTER);
    const counter = new Path();
    trace(counter, R_COUNTER);
    shape.holes.push(counter);
    const raw = new ExtrudeGeometry(shape, {
      depth: 22,
      bevelEnabled: true,
      bevelThickness: 6,
      bevelSize: 4.2,
      bevelOffset: -1.2,
      bevelSegments: 12,
      curveSegments: 40,
    });
    raw.center();
    raw.scale(SCALE, SCALE, SCALE);
    const smooth = toCreasedNormals(raw, Math.PI / 4.5);
    raw.dispose();
    flattenCaps(smooth);
    shade(smooth);
    return smooth;
  }, []);
  useEffect(() => () => geometry.dispose(), [geometry]);
  return geometry;
}

function Letter({ spin }: { spin: boolean }) {
  const group = useRef<Group>(null);
  const geometry = useRGeometry();
  useFrame((_, delta) => {
    if (spin && group.current) group.current.rotation.y += Math.min(delta, 0.05) * SPEED;
  });
  return (
    <group ref={group} rotation={[0, START, 0]}>
      <mesh geometry={geometry} rotation={[0.06, 0, 0]}>
        <meshPhysicalMaterial vertexColors roughness={0.24} metalness={0} clearcoat={1} clearcoatRoughness={0.03} envMapIntensity={1.25} emissive="#0b3cff" emissiveIntensity={0.32} />
      </mesh>
    </group>
  );
}

type Light = { at: [number, number, number]; color: string; intensity: number };

const LIGHTS: (Light & { w: number; h: number; ring?: boolean })[] = [
  { at: [0, 6, 1.5], w: 10, h: 2.4, color: "#ffffff", intensity: 4.2 },
  { at: [-6, 0.6, 1.8], w: 1.1, h: 9, color: "#ffffff", intensity: 6 },
  { at: [6, 0, 0.6], w: 0.8, h: 8, color: "#e6edff", intensity: 3.2 },
  { at: [0, -5.5, 2], w: 10, h: 1.4, color: "#6f97ff", intensity: 1.4 },
  { at: [0, 2.5, -6], w: 0, h: 0, ring: true, color: "#ffffff", intensity: 2.2 },
  { at: [2.5, 1.5, 7], w: 3.5, h: 3.5, color: "#c9d8ff", intensity: 0.32 },
];

function Studio() {
  const get = useThree((s) => s.get);
  useLayoutEffect(() => {
    const { gl, scene } = get();
    const env = new Scene();
    env.background = new Color("#0b0f1a");
    const geos = LIGHTS.map((l) => (l.ring ? new RingGeometry(1.2, 1.7, 64) : new PlaneGeometry(l.w, l.h)));
    const mats: MeshBasicMaterial[] = [];
    LIGHTS.forEach((l, i) => {
      const mat = new MeshBasicMaterial({ color: new Color(l.color).multiplyScalar(l.intensity), side: DoubleSide, toneMapped: false });
      mats.push(mat);
      const mesh = new Mesh(geos[i], mat);
      mesh.position.set(...l.at);
      mesh.lookAt(0, 0, 0);
      env.add(mesh);
    });
    const pmrem = new PMREMGenerator(gl);
    const target = pmrem.fromScene(env, 0, 0.1, 100);
    scene.environment = target.texture;
    return () => {
      scene.environment = null;
      target.dispose();
      pmrem.dispose();
      geos.forEach((g) => g.dispose());
      mats.forEach((m) => m.dispose());
    };
  }, [get]);
  return null;
}

export default function RLogo3D({ active, spin, onReady }: { active: boolean; spin: boolean; onReady: () => void }) {
  return (
    <Canvas
      data-testid="logo-canvas"
      frameloop={active && spin ? "always" : "demand"}
      dpr={[1, 2]}
      camera={{ fov: 28, position: [0, 0, 6.2], near: 0.1, far: 50 }}
      gl={{ antialias: true, alpha: true, powerPreference: "high-performance", toneMapping: NeutralToneMapping, toneMappingExposure: 1.1 }}
      onCreated={() => requestAnimationFrame(() => requestAnimationFrame(onReady))}
      style={{ position: "absolute", inset: 0 }}
      aria-hidden="true"
    >
      <Studio />
      <Letter spin={spin} />
    </Canvas>
  );
}
