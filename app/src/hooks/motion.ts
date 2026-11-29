import { useEffect, useRef, useState, useSyncExternalStore, type RefObject } from "react";

const QUERY = "(prefers-reduced-motion: reduce)";

function subscribeMotion(cb: () => void) {
  const mq = window.matchMedia(QUERY);
  mq.addEventListener("change", cb);
  return () => mq.removeEventListener("change", cb);
}

export function useReducedMotion(): boolean {
  return useSyncExternalStore(subscribeMotion, () => window.matchMedia(QUERY).matches, () => false);
}

export function useInView(ref: RefObject<Element | null>, rootMargin = "0px", once = false): boolean {
  const [inView, setInView] = useState(() => typeof IntersectionObserver === "undefined");
  useEffect(() => {
    const el = ref.current;
    if (!el || typeof IntersectionObserver === "undefined") return;
    const io = new IntersectionObserver(
      ([entry]) => {
        const visible = !!entry?.isIntersecting;
        if (once && !visible) return;
        setInView(visible);
        if (visible && once) io.disconnect();
      },
      { rootMargin },
    );
    io.observe(el);
    return () => io.disconnect();
  }, [ref, rootMargin, once]);
  return inView;
}

export function useLoop(durationMs: number, playing: boolean, reduced: boolean, resetKey?: unknown): number {
  const [t, setT] = useState(0);
  const [key, setKey] = useState(resetKey);
  const elapsed = useRef(0);
  if (key !== resetKey) {
    setKey(resetKey);
    setT(0);
  }
  useEffect(() => {
    elapsed.current = 0;
  }, [resetKey]);
  useEffect(() => {
    if (reduced || !playing) return;
    let frame = 0;
    let last = performance.now();
    const step = (now: number) => {
      elapsed.current = (elapsed.current + Math.min(now - last, 64)) % durationMs;
      last = now;
      setT(elapsed.current / durationMs);
      frame = requestAnimationFrame(step);
    };
    frame = requestAnimationFrame(step);
    return () => cancelAnimationFrame(frame);
  }, [durationMs, playing, reduced]);
  return reduced ? 1 : t;
}
