#!/bin/bash
# Makes licence codes to sell or give away. The secret here must match the one in
# Sources/Licensing.swift (Licensing.secret), or the app rejects the code.
#
#   ./scripts/make-license-code.sh          one code
#   ./scripts/make-license-code.sh 20       twenty codes, one per line
#
# A code is 16 digits: 12 random digits, then 4 check digits made with the secret key. A number
# someone invents has about a 1 in 10,000 chance of passing, so make codes here only.
set -euo pipefail

SECRET="spindle-licence-v1-c1f4b8a2e79d"
COUNT="${1:-1}"

exec python3 - "$SECRET" "$COUNT" <<'PY'
import hashlib, hmac, secrets, sys

secret = sys.argv[1].encode()
count = int(sys.argv[2])

for _ in range(count):
    payload = "".join(str(secrets.randbelow(10)) for _ in range(12))
    mac = hmac.new(secret, payload.encode(), hashlib.sha256).digest()
    check = f"{(mac[0] << 8 | mac[1]) % 10000:04d}"
    digits = payload + check
    print("-".join(digits[i:i + 4] for i in range(0, 16, 4)))
PY
