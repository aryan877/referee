import { useEffect, useState } from "react";

export type Route =
  | { page: "vaults" }
  | { page: "vault"; address: string }
  | { page: "outside"; owner?: string }
  | { page: "how" }
  | { page: "missing" };

export function parse(hash: string): Route {
  const path = hash.replace(/^#/, "").replace(/\/+$/, "") || "/";
  const parts = path.split("/").filter(Boolean);
  if (parts.length === 0) return { page: "vaults" };
  if (parts[0] === "vault" && parts[1]) return { page: "vault", address: parts[1] };
  if (parts[0] === "outside") return parts[1] ? { page: "outside", owner: parts[1] } : { page: "outside" };
  if (parts[0] === "how") return { page: "how" };
  return { page: "missing" };
}

export function href(route: Route): string {
  switch (route.page) {
    case "vaults":
      return "#/";
    case "vault":
      return `#/vault/${route.address}`;
    case "outside":
      return route.owner ? `#/outside/${route.owner}` : "#/outside";
    case "how":
      return "#/how";
    default:
      return "#/";
  }
}

export function useRoute(): Route {
  const [route, setRoute] = useState(() => parse(window.location.hash));
  useEffect(() => {
    const onChange = () => {
      setRoute(parse(window.location.hash));
      window.scrollTo({ top: 0 });
    };
    window.addEventListener("hashchange", onChange);
    return () => window.removeEventListener("hashchange", onChange);
  }, []);
  return route;
}
