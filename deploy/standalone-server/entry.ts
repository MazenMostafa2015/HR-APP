import "dotenv/config";
import express from "express";
import { createServer } from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createExpressMiddleware } from "@trpc/server/adapters/express";
import { registerOAuthRoutes } from "../../server/_core/oauth";
import { publicPlatformScript } from "../../server/_core/publicConfig";
import { registerStorageProxy } from "../../server/_core/storageProxy";
import { appRouter } from "../../server/routers";
import { createContext } from "../../server/_core/context";

const app = express();
const server = createServer(app);
app.set("trust proxy", 1);
app.use(express.json({ limit: "50mb" }));
app.use(express.urlencoded({ limit: "50mb", extended: true }));
app.get("/api/health", (_req, res) => res.json({ status: "ok" }));
app.get("/api/platform/config.js", (_req, res) => {
  res.set("Cache-Control", "no-store").type("application/javascript").send(publicPlatformScript());
});
registerOAuthRoutes(app);
registerStorageProxy(app);
app.use(
  "/api/trpc",
  createExpressMiddleware({ router: appRouter, createContext }),
);

const publicDirectory = path.join(path.dirname(fileURLToPath(import.meta.url)), "public");
app.use(express.static(publicDirectory, {
  setHeaders: (response, filePath) => {
    const fileName = path.basename(filePath).toLowerCase();
    if (fileName === "manifest.webmanifest") {
      response.setHeader("Content-Type", "application/manifest+json; charset=utf-8");
    } else if (fileName === "sw.js") {
      response.setHeader("Content-Type", "application/javascript; charset=utf-8");
      response.setHeader("Cache-Control", "no-cache");
    }
  },
}));
app.use("*", (_req, res) => res.sendFile(path.join(publicDirectory, "index.html")));

const port = Number(process.env.PORT || "3000");
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("Invalid PORT");
server.on("error", (error) => {
  console.error("ELMS server failed:", error.message);
  process.exit(1);
});
server.listen(port, "0.0.0.0", () => console.log(`ELMS server listening on port ${port}`));
