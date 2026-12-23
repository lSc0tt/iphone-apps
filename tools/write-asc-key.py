# Writes the App Store Connect API key (the ASC_KEY_P8 secret) to a .p8 file in the strict PEM
# form Xcode's CryptoKit reader needs: Unix line endings, a BEGIN/END header, the base64 body wrapped
# at 64 characters and a final newline. Secrets pasted with Windows line endings, literal "\n"s, on
# one line or without the header otherwise fail with "invalidPEMDocument" (PyJWT accepts them all,
# which is why the certificate step worked while the archive step failed).
# Usage: python3 tools/write-asc-key.py <output path>   (reads ASC_KEY_P8 from the environment)
import os
import re
import sys

raw = os.environ["ASC_KEY_P8"].replace("\\n", "\n").replace("\r", "").strip()
m = re.search(r"-----BEGIN ([A-Z ]+)-----(.*?)-----END \1-----", raw, re.S)
label, body = (m.group(1), m.group(2)) if m else ("PRIVATE KEY", raw)
body = re.sub(r"[^A-Za-z0-9+/=]", "", body)
if not body:
    sys.exit("ASC_KEY_P8 is empty")
lines = [body[i:i + 64] for i in range(0, len(body), 64)]
pem = f"-----BEGIN {label}-----\n" + "\n".join(lines) + f"\n-----END {label}-----\n"
with open(sys.argv[1], "w", newline="\n") as f:
    f.write(pem)
print(f"wrote {label} key, {len(body)} base64 characters")
