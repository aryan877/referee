import { Component, lazy, Suspense, useEffect, useRef, useState, type ReactNode } from "react";
import { cx } from "../lib/cx";
import { useInView, useReducedMotion } from "../hooks/motion";
import { RGlyph } from "./Mark";

const RLogo3D = lazy(() => import("./RLogo3D"));

function webglAvailable(): boolean {
  try {
    const canvas = document.createElement("canvas");
    return !!(canvas.getContext("webgl2") ?? canvas.getContext("webgl"));
  } catch {
    return false;
  }
}

class Guard extends Component<{ children: ReactNode; onError: () => void }, { failed: boolean }> {
  state = { failed: false };
  static getDerivedStateFromError() {
    return { failed: true };
  }
  componentDidCatch() {
    this.props.onError();
  }
  render() {
    return this.state.failed ? null : this.props.children;
  }
}

export function Logo3D({ className }: { className?: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const inView = useInView(ref, "200px");
  const reduced = useReducedMotion();
  const [supported] = useState(webglAvailable);
  const [ready, setReady] = useState(false);
  const [failed, setFailed] = useState(false);
  const [mounted, setMounted] = useState(false);

  useEffect(() => {
    if (!supported) return;
    const idle = window.requestIdleCallback ?? ((cb: () => void) => window.setTimeout(cb, 120));
    const id = idle(() => setMounted(true));
    return () => (window.cancelIdleCallback ?? window.clearTimeout)(id as number);
  }, [supported]);

  const state = failed || !supported ? "fallback" : ready ? "canvas" : "loading";

  return (
    <div ref={ref} className={cx("relative aspect-square", className)} data-testid="logo-3d" data-state={state}>
      <div
        className={cx(
          "absolute inset-0 flex items-center justify-center transition-opacity duration-700",
          state === "canvas" ? "opacity-0" : "opacity-100",
        )}
        data-testid="logo-fallback"
      >
        <RGlyph className="h-[62%] w-auto drop-shadow-[0_24px_48px_rgba(0,82,255,0.28)]" />
      </div>
      {mounted && !failed ? (
        <Guard onError={() => setFailed(true)}>
          <Suspense fallback={null}>
            <div className={cx("absolute inset-0 transition-opacity duration-700", ready ? "opacity-100" : "opacity-0")}>
              <RLogo3D active={inView} spin={!reduced} onReady={() => setReady(true)} />
            </div>
          </Suspense>
        </Guard>
      ) : null}
    </div>
  );
}
