// Builds the web app (../ArtistSphereWeb) into ./web, which the desktop app ships and serves as
// https://artistsphere.app/app. Same build as the website, just a different output folder.
import { execSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const webProject = path.resolve(here, "../../ArtistSphereWeb");
const out = path.resolve(here, "../web");

execSync("npx tsc --noEmit", { cwd: webProject, stdio: "inherit" });
execSync(`npx vite build --outDir "${out}" --emptyOutDir`, { cwd: webProject, stdio: "inherit" });
