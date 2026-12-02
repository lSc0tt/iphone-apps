# After an upload: wait for Apple to finish processing the build, answer export compliance, and
# add it to every internal TestFlight group so it shows up in the TestFlight app on testers' phones.
# Run by .github/workflows/build.yml. Needs: KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID, BUNDLE_ID, BUILD_NUMBER.
import json, os, sys, time, urllib.error, urllib.request
import jwt

API = "https://api.appstoreconnect.apple.com/v1"
KEY = open(os.environ["KEY_PATH"]).read()


def token():
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      KEY, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})


def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        print(f"  {method} {path} -> HTTP {e.code}: {e.read().decode()[:600]}")
        raise


bundle = os.environ["BUNDLE_ID"]
# BUILD_NUMBER empty or "latest": use the newest processed build (for the Linux "TestFlight" workflow).
number = os.environ.get("BUILD_NUMBER", "").strip()
latest = number in ("", "latest")
apps = call("GET", f"/apps?filter%5BbundleId%5D={bundle}")["data"]
if not apps:
    sys.exit(f"No App Store Connect app has bundle ID {bundle}.")
app = apps[0]
print(f"App: {app['attributes']['name']} ({app['id']})", flush=True)


def recent_builds():
    # Every build Apple has for this app, newest first, with its marketing version.
    r = call("GET", f"/builds?filter%5Bapp%5D={app['id']}&sort=-uploadedDate&limit=50&include=preReleaseVersion")
    versions = {v["id"]: v["attributes"]["version"] for v in r.get("included", []) if v["type"] == "preReleaseVersions"}
    out = []
    for b in r["data"]:
        pre = ((b.get("relationships") or {}).get("preReleaseVersion") or {}).get("data") or {}
        out.append((b, versions.get(pre.get("id"), "?")))
    return sorted(out, key=lambda x: x[0]["attributes"].get("uploadedDate") or "", reverse=True)


builds = recent_builds()
print(f"Builds in App Store Connect: {len(builds)}")
for b, v in builds[:15]:
    a = b["attributes"]
    print(f"  {v} ({a['version']}): {a['processingState']}, uploaded {a.get('uploadedDate')}, "
          f"expired={a.get('expired')}, encryption answered={a.get('usesNonExemptEncryption') is not None}")
sys.stdout.flush()

# Processing usually takes 5-20 minutes after the upload.
build = None
for i in range(80):
    if i:
        builds = recent_builds()
    if latest:
        found = [b for b, _ in builds if not b["attributes"].get("expired")]
    else:
        found = [b for b, _ in builds if b["attributes"]["version"] == number]
    if found:
        build = found[0]
        number = build["attributes"]["version"]
        state = build["attributes"]["processingState"]
        print(f"Build {number}: {state}", flush=True)
        if state == "VALID":
            break
        if state in ("FAILED", "INVALID"):
            sys.exit(f"Apple rejected build {number} while processing it ({state}). Check the email Apple sent.")
    else:
        print(f"Build {number or 'latest'}: not in App Store Connect yet", flush=True)
    time.sleep(30)
else:
    sys.exit(f"Build {number} still isn't processed after 40 minutes. It will finish on its own; add it to the "
             "tester group in App Store Connect -> TestFlight once it does.")

if build["attributes"].get("usesNonExemptEncryption") is None:
    print("Answering export compliance: no non-exempt encryption")
    call("PATCH", f"/builds/{build['id']}",
         {"data": {"type": "builds", "id": build["id"], "attributes": {"usesNonExemptEncryption": False}}})

groups = call("GET", f"/betaGroups?filter[app]={app['id']}&limit=50")["data"]
internal = [g for g in groups if g["attributes"].get("isInternalGroup")]
if not internal:
    print("No internal tester group yet: creating 'Internal testers' with every App Store Connect user.")
    g = call("POST", "/betaGroups", {"data": {"type": "betaGroups",
             "attributes": {"name": "Internal testers", "isInternalGroup": True, "hasAccessToAllBuilds": True},
             "relationships": {"app": {"data": {"type": "apps", "id": app["id"]}}}}})["data"]
    internal = [g]
    try:
        for u in call("GET", "/users?limit=50")["data"]:
            a = u["attributes"]
            call("POST", "/betaTesters", {"data": {"type": "betaTesters",
                 "attributes": {"email": a["username"], "firstName": a.get("firstName") or "", "lastName": a.get("lastName") or ""},
                 "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": g["id"]}]}}}})
            print(f"  added {a['username']}")
    except urllib.error.HTTPError:
        print("  Couldn't add testers with this API key; add yourself in App Store Connect -> TestFlight -> Internal testers.")

for g in internal:
    name = g["attributes"]["name"]
    if g["attributes"].get("hasAccessToAllBuilds"):
        # Apple refuses (422) to add a build to these by hand; they already get every build.
        print(f"'{name}' gets every build automatically, including {number}")
    else:
        try:
            call("POST", f"/betaGroups/{g['id']}/relationships/builds", {"data": [{"type": "builds", "id": build["id"]}]})
            print(f"Build {number} is in internal group '{name}'")
        except urllib.error.HTTPError:
            print(f"Couldn't add build {number} to '{name}' (it may already be there)")
    testers = call("GET", f"/betaGroups/{g['id']}/betaTesters?limit=50")["data"]
    print(f"  '{name}' testers: {len(testers)}")
    if not testers:
        print("  This group has no testers, so nobody gets the build. Add yourself in App Store Connect -> TestFlight.")

external = [g["attributes"]["name"] for g in groups if not g["attributes"].get("isInternalGroup")]
if external:
    print("External groups (need Beta App Review, not touched):", ", ".join(external))
