# Every build runs on a fresh Mac, so Xcode makes a new Apple Development certificate each time and
# Apple's limit fills up ("reached the maximum number of certificates"). This revokes the ones earlier
# builds made ("Created via API"). Development certificates only; TestFlight builds aren't affected.
# Needs: KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID.
# Copyright (c) 2026 Logan Travis Scott. All rights reserved.
import json, os, time, urllib.request
import jwt

key = open(os.environ["KEY_PATH"]).read()
token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": int(time.time()), "exp": int(time.time()) + 600,
                    "aud": "appstoreconnect-v1"}, key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})


def call(method, url):
    req = urllib.request.Request(url, method=method, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req) as r:
        body = r.read()
        return json.loads(body) if body else None


for c in call("GET", "https://api.appstoreconnect.apple.com/v1/certificates?limit=200")["data"]:
    a = c["attributes"]
    if a["certificateType"] in ("DEVELOPMENT", "IOS_DEVELOPMENT") and "Created via API" in (a.get("displayName") or a["name"]):
        call("DELETE", f"https://api.appstoreconnect.apple.com/v1/certificates/{c['id']}")
        print("revoked", a["name"], a["expirationDate"])
