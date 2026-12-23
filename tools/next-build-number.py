# Prints the next build number for an app: one more than the highest build ever uploaded to App
# Store Connect (Apple rejects a build number that isn't higher). Used by codemagic.yaml.
# Needs: KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID, BUNDLE_ID.
# Copyright (c) 2026 Logan Travis Scott. All rights reserved.
import json, os, sys, time, urllib.parse, urllib.request
import jwt

API = "https://api.appstoreconnect.apple.com/v1"
KEY = open(os.environ["KEY_PATH"]).read()


def call(path):
    now = int(time.time())
    token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                       KEY, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})
    req = urllib.request.Request(API + path, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req) as r:
        return json.loads(r.read())


bundle = os.environ["BUNDLE_ID"]
apps = call("/apps?" + urllib.parse.urlencode({"filter[bundleId]": bundle}))["data"]
if not apps:
    sys.exit(f"No App Store Connect app has bundle ID {bundle}.")
builds = call("/builds?" + urllib.parse.urlencode({
    "filter[app]": apps[0]["id"], "sort": "-uploadedDate", "limit": "200", "fields[builds]": "version",
}))["data"]
numbers = [int(b["attributes"]["version"]) for b in builds if str(b["attributes"].get("version", "")).isdigit()]
print(max(numbers, default=0) + 1)
