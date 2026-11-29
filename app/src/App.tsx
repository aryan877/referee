import { Footer, Header, NetworkBanner } from "./components/Chrome";
import { buttonClass } from "./components/button";
import { useRoute } from "./lib/router";
import { HowPage } from "./pages/HowPage";
import { Landing } from "./pages/Landing";
import { OutsidePage } from "./pages/OutsidePage";
import { VaultPage } from "./pages/VaultPage";
import { VaultsPage } from "./pages/VaultsPage";

export function App() {
  const route = useRoute();
  if (route.page === "landing") return <Landing />;
  return (
    <div className="flex min-h-screen flex-col" data-testid="app-shell">
      <Header route={route} />
      <NetworkBanner />
      <main className="mx-auto w-full max-w-[1360px] flex-1 px-6 pt-12">
        {route.page === "vaults" ? <VaultsPage /> : null}
        {route.page === "vault" ? <VaultPage address={route.address} /> : null}
        {route.page === "outside" ? <OutsidePage owner={route.owner} /> : null}
        {route.page === "how" ? <HowPage /> : null}
        {route.page === "missing" ? (
          <div className="py-24 text-center">
            <h1 className="display text-[40px] text-fg">Page not found</h1>
            <a href="/app" className={buttonClass("secondary", "md", "mt-6")}>
              Back to vaults
            </a>
          </div>
        ) : null}
      </main>
      <Footer />
    </div>
  );
}
