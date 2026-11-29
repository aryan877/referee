import { useEffect, useState } from "react";

export type Route =
  | { page: "landing" }
  | { page: "vaults" }
  | { page: "vault"; address: string }
  | { page: "outside"; owner?: string }
  | { page: "how" }
  | { page: "missing" };

const NAVIGATE = "referee:navigate";

export function parse(pathname: string): Route {
  const parts = pathname.replace(/\/+$/, "").split("/").filter(Boolean);
  if (parts.length === 0) return { page: "landing" };
  if ((parts[0] === "app" || parts[0] === "vaults") && parts.length === 1) return { page: "vaults" };
  if (parts[0] === "vault" && parts[1]) return { page: "vault", address: parts[1] };
  if (parts[0] === "outside") return parts[1] ? { page: "outside", owner: parts[1] } : { page: "outside" };
  if (parts[0] === "how") return { page: "how" };
  return { page: "missing" };
}

export function href(route: Route): string {
  switch (route.page) {
    case "landing":
      return "/";
    case "vaults":
      return "/app";
    case "vault":
      return `/vault/${route.address}`;
    case "outside":
      return route.owner ? `/outside/${route.owner}` : "/outside";
    case "how":
      return "/how";
    default:
      return "/app";
  }
}

export function legacyHashPath(hash: string): string | null {
  if (!hash.startsWith("#/")) return null;
  const path = hash.slice(1).replace(/\/+$/, "");
  return path === "" ? "/app" : path;
}

export function navigate(to: string, replace = false) {
  if (to === window.location.pathname + window.location.search + window.location.hash) return;
  if (replace) window.history.replaceState(null, "", to);
  else window.history.pushState(null, "", to);
  window.dispatchEvent(new Event(NAVIGATE));
}

function current(): Route {
  const legacy = legacyHashPath(window.location.hash);
  if (legacy) window.history.replaceState(null, "", legacy);
  return parse(window.location.pathname);
}

function onLinkClick(e: MouseEvent) {
  if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
  const a = (e.target as Element | null)?.closest?.("a");
  if (!a || (a.target && a.target !== "_self") || a.hasAttribute("download")) return;
  const raw = a.getAttribute("href");
  if (!raw || !raw.startsWith("/") || raw.startsWith("//")) return;
  e.preventDefault();
  const [path, hash] = raw.split("#");
  if (path === window.location.pathname && hash) {
    document.getElementById(hash)?.scrollIntoView({ behavior: "smooth", block: "start" });
    window.history.replaceState(null, "", raw);
    return;
  }
  navigate(raw);
  if (hash) requestAnimationFrame(() => document.getElementById(hash)?.scrollIntoView({ block: "start" }));
  else window.scrollTo({ top: 0 });
}

export function useRoute(): Route {
  const [route, setRoute] = useState(current);
  useEffect(() => {
    const sync = () => setRoute(current());
    window.addEventListener(NAVIGATE, sync);
    window.addEventListener("popstate", sync);
    window.addEventListener("hashchange", sync);
    document.addEventListener("click", onLinkClick);
    return () => {
      window.removeEventListener(NAVIGATE, sync);
      window.removeEventListener("popstate", sync);
      window.removeEventListener("hashchange", sync);
      document.removeEventListener("click", onLinkClick);
    };
  }, []);
  return route;
}
