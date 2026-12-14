// Artist Sphere for the web and desktop. Served at artistsphere.app/app and installable as an app
// (Chrome and Edge: Install; Safari: Add to Dock). See README → "Artist Sphere on the web".

import { render } from "preact";
import "./app.css";
import { App } from "./ui/app";
import { Session } from "./data/session";
import { Push, serviceWorker } from "./data/push";

Session.start(() => Push.stop());
void serviceWorker();
render(<App />, document.getElementById("app")!);
