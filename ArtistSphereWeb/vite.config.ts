import { defineConfig } from "vite";
import preact from "@preact/preset-vite";

// Builds into the website (firebase/site/app/), served at artistsphere.app/app.
// `npm run build`, then `firebase deploy --only hosting` from firebase/.
export default defineConfig({
  base: "/app/",
  plugins: [preact()],
  build: {
    outDir: "../firebase/site/app",
    emptyOutDir: true,
    target: "es2022",
    chunkSizeWarningLimit: 1500,
  },
  server: { port: 5173, headers: { "Service-Worker-Allowed": "/app" } },
  test: { environment: "node" },
});
