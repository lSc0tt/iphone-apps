// Artist Sphere for Windows: the web app (../ArtistSphereWeb) in its own window, with a taskbar
// icon, a Start menu entry and a desktop shortcut.
//
// The app's files ship inside the installer (./web) and are served as https://artistsphere.app/app,
// so the window has the real site's address: Firebase sign-in (including the Apple pop-up), App
// Check and Stripe all see artistsphere.app, the same as in a browser. Every other request (Firebase,
// Stripe, artistsphere.app/__/auth, etc.) goes to the internet unchanged.
//
//   npm start       build the web app and open it
//   npm run dist    build the Windows installer (dist/ArtistSphere-Setup-x.y.z.exe)
//   npm run smoke   open, take a screenshot (%TEMP%\artistsphere-smoke.png), and quit by itself

const { app, BrowserWindow, Menu, net, protocol, session, shell } = require("electron");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const HOST = "artistsphere.app";
const START = `https://${HOST}/app`;
const WEB = path.join(__dirname, "web");
const SMOKE = process.argv.includes("--smoke");

// A test run gets its own empty profile, so it never touches the real sign-in.
if (SMOKE) app.setPath("userData", fs.mkdtempSync(path.join(os.tmpdir(), "artistsphere-smoke-")));

app.setAppUserModelId("app.artistsphere.desktop"); // groups the taskbar icon and notifications

// One window: opening the shortcut again brings the open one forward.
if (!SMOKE && !app.requestSingleInstanceLock()) app.quit();

let win = null;

// MARK: Serving the app's files

const TYPES = {
  ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8", ".json": "application/json", ".webmanifest": "application/manifest+json",
  ".svg": "image/svg+xml", ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".webp": "image/webp",
  ".ico": "image/x-icon", ".woff2": "font/woff2", ".woff": "font/woff", ".txt": "text/plain; charset=utf-8",
  ".wasm": "application/wasm", ".map": "application/json",
};

const isApp = (u) => u.protocol === "https:" && u.hostname === HOST && (u.pathname === "/app" || u.pathname.startsWith("/app/"));
const isAuth = (u) => u.protocol === "https:" && u.hostname === HOST && u.pathname.startsWith("/__/auth/");

function serveApp(u) {
  const rel = decodeURIComponent(u.pathname.slice("/app".length)).replace(/^\/+/, "");
  let file = path.normalize(path.join(WEB, rel));
  if (!file.startsWith(WEB)) return new Response("Not found", { status: 404 });
  // Screens like /app/pay aren't files: they all load index.html, which reads the address.
  if (!rel || !fs.existsSync(file) || fs.statSync(file).isDirectory()) file = path.join(WEB, "index.html");
  const headers = { "Content-Type": TYPES[path.extname(file).toLowerCase()] || "application/octet-stream" };
  if (file.endsWith("sw.js")) headers["Service-Worker-Allowed"] = "/app";
  if (file.endsWith("index.html") || file.endsWith("sw.js")) headers["Cache-Control"] = "no-cache";
  return new Response(fs.readFileSync(file), { headers });
}

function serve() {
  protocol.handle("https", (req) => {
    const u = new URL(req.url);
    if (isApp(u) && (req.method === "GET" || req.method === "HEAD")) return serveApp(u);
    return net.fetch(req, { bypassCustomProtocolHandlers: true });
  });
}

// MARK: Links and pop-ups

function openOutside(url) {
  try {
    const u = new URL(url);
    if (["https:", "http:", "mailto:"].includes(u.protocol)) void shell.openExternal(url);
  } catch {}
}

function handleWindows(contents) {
  contents.setWindowOpenHandler(({ url }) => {
    // Sign in with Apple: Firebase's pop-up has to stay in the app to hand the sign-in back.
    try {
      if (isAuth(new URL(url))) {
        return {
          action: "allow",
          overrideBrowserWindowOptions: { width: 520, height: 720, parent: win, autoHideMenuBar: true, backgroundColor: "#000000" },
        };
      }
    } catch {}
    // Stripe (payouts setup, dashboard): the app opens a blank window first and fills in the
    // address once Stripe answers. Keep that window hidden and send the address to the browser.
    if (url === "about:blank") return { action: "allow", overrideBrowserWindowOptions: { show: false } };
    openOutside(url);
    return { action: "deny" };
  });

  contents.on("did-create-window", (child, { url }) => {
    if (url !== "about:blank") return;
    const done = setTimeout(() => !child.isDestroyed() && child.destroy(), 60_000);
    child.webContents.on("did-start-navigation", (e, legacyUrl) => {
      const next = e.url || legacyUrl;
      if (!next || next === "about:blank") return;
      clearTimeout(done);
      openOutside(next);
      if (!child.isDestroyed()) child.destroy();
    });
  });

  // Links that would take the app's window to another site open in the browser instead.
  contents.on("will-navigate", (e, url) => {
    try {
      const u = new URL(url);
      if (isApp(u) || isAuth(u)) return;
    } catch {}
    e.preventDefault();
    openOutside(url);
  });
}

// MARK: Permissions (camera for QR codes and photos, notifications, clipboard)

function permissions() {
  const ok = new Set(["notifications", "media", "clipboard-sanitized-write", "clipboard-read", "fullscreen", "pointerLock"]);
  const fromApp = (origin) => {
    try { return new URL(origin).hostname === HOST; } catch { return false; }
  };
  session.defaultSession.setPermissionRequestHandler((contents, permission, done, details) => {
    done(ok.has(permission) && fromApp(details.requestingUrl || contents.getURL()));
  });
  session.defaultSession.setPermissionCheckHandler((_contents, permission, origin) => ok.has(permission) && fromApp(origin));
}

// MARK: The window, and where it was last

const boundsFile = () => path.join(app.getPath("userData"), "window.json");

function savedBounds() {
  try {
    return JSON.parse(fs.readFileSync(boundsFile(), "utf8"));
  } catch {
    return { width: 1280, height: 860 };
  }
}

function createWindow() {
  const b = savedBounds();
  win = new BrowserWindow({
    x: b.x, y: b.y, width: b.width || 1280, height: b.height || 860,
    minWidth: 380, minHeight: 560,
    title: "Artist Sphere",
    icon: path.join(__dirname, "assets", "icon.png"),
    backgroundColor: "#000000",
    autoHideMenuBar: true,
    show: false,
    webPreferences: { contextIsolation: true, sandbox: true, nodeIntegration: false, spellcheck: true },
  });
  if (b.maximized) win.maximize();

  handleWindows(win.webContents);
  win.once("ready-to-show", () => win.show());

  const remember = () => {
    if (win.isDestroyed() || SMOKE) return;
    const r = win.getNormalBounds();
    try { fs.writeFileSync(boundsFile(), JSON.stringify({ ...r, maximized: win.isMaximized() })); } catch {}
  };
  win.on("close", remember);
  win.on("closed", () => { win = null; });

  void win.loadURL(START);
  return win;
}

// MARK: Test run: open, wait for the app to draw, save a screenshot, quit

function smoke(w) {
  const log = [];
  w.webContents.on("console-message", (e) => log.push(`[${e.level}] ${e.message}`));
  w.webContents.on("did-fail-load", (_e, code, desc, url) => log.push(`[load failed] ${code} ${desc} ${url}`));
  const quit = (code) => {
    console.log(log.join("\n"));
    app.exit(code);
  };
  setTimeout(() => quit(2), 40_000); // never hangs
  w.webContents.once("did-finish-load", () => {
    setTimeout(async () => {
      try {
        const img = await w.webContents.capturePage();
        const shot = path.join(os.tmpdir(), "artistsphere-smoke.png");
        fs.writeFileSync(shot, img.toPNG());
        console.log(`SCREENSHOT: ${shot}`);
        const text = await w.webContents.executeJavaScript("document.body.innerText.slice(0, 400)");
        console.log(`URL: ${w.webContents.getURL()}\nTEXT: ${text.replace(/\s+/g, " ")}`);
        quit(0);
      } catch (err) {
        log.push(String(err));
        quit(1);
      }
    }, 8000);
  });
}

// MARK: Start

app.on("second-instance", () => {
  if (!win) return;
  if (win.isMinimized()) win.restore();
  win.focus();
});

app.whenReady().then(() => {
  serve();
  permissions();
  if (app.isPackaged) Menu.setApplicationMenu(null); // keeps copy/paste shortcuts; hides the dev menu
  const w = createWindow();
  if (SMOKE) smoke(w);
});

app.on("window-all-closed", () => app.quit());
