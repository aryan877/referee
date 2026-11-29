import "@fontsource-variable/inter/opsz.css";
import "@fontsource-variable/jetbrains-mono";
import "@rainbow-me/rainbowkit/styles.css";
import "./styles.css";
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { loadDeployment } from "./lib/deployment";
import { Root } from "./Root";

const container = document.getElementById("root")!;
const root = createRoot(container);

loadDeployment()
  .then((dep) => {
    root.render(
      <StrictMode>
        <Root dep={dep} />
      </StrictMode>,
    );
  })
  .catch((error: unknown) => {
    const message = error instanceof Error ? error.message : String(error);
    root.render(
      <main className="mx-auto max-w-xl px-6 py-24 text-center">
        <h1 className="display text-[32px] text-fg">Referee</h1>
        <p className="mt-3 text-[15px] text-fg-2" data-testid="boot-error">{message}</p>
      </main>,
    );
  });
