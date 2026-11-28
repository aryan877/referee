import { Footer, Header, NetworkBanner } from "./components/Chrome";
import { useRoute } from "./lib/router";
import { HowPage } from "./pages/HowPage";
import { OutsidePage } from "./pages/OutsidePage";
import { VaultPage } from "./pages/VaultPage";
import { VaultsPage } from "./pages/VaultsPage";

export function App() {
  const route = useRoute();
  return (
    <div className="flex min-h-screen flex-col">
      <Header route={route} />
      <NetworkBanner />
      <main className="mx-auto w-full max-w-[1280px] flex-1 px-6 pt-10">
        {route.page === "vaults" ? <VaultsPage /> : null}
        {route.page === "vault" ? <VaultPage address={route.address} /> : null}
        {route.page === "outside" ? <OutsidePage owner={route.owner} /> : null}
        {route.page === "how" ? <HowPage /> : null}
        {route.page === "missing" ? (
          <div className="py-24 text-center">
            <h1 className="text-[32px] font-light text-fg">Page not found</h1>
            <a href="#/" className="mt-4 inline-block text-accent">Back to vaults</a>
          </div>
        ) : null}
      </main>
      <Footer />
    </div>
  );
}
