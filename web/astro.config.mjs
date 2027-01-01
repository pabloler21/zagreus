// @ts-check
import { defineConfig } from "astro/config";

export default defineConfig({
  output: "static",
  server: { port: 4321 },
  devToolbar: { enabled: false },
  vite: {
    // changeOrigin stays false: the API checks the browser's Origin header.
    server: {
      // Styles come from ../design, the shared design system.
      fs: { allow: [".."] },
      proxy: {
        "/api": { target: "http://127.0.0.1:8000", changeOrigin: false },
      },
    },
    worker: { format: "es" },
    // Prebundled up front, so the dev server does not reload in the middle of an analysis.
    optimizeDeps: { include: ["@mediapipe/tasks-vision"] },
  },
});
