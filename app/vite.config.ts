import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  server: { host: "127.0.0.1", hmr: { overlay: false } },
  preview: { host: "127.0.0.1" },
  build: {
    target: "es2022",
    sourcemap: false,
    chunkSizeWarningLimit: 900,
    rollupOptions: {
      output: {
        manualChunks: {
          wallet: ["@rainbow-me/rainbowkit", "wagmi", "@tanstack/react-query"],
          viem: ["viem"],
          three: ["three"],
        },
      },
    },
  },
});
