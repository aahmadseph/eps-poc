#!/bin/bash
# Generate RSA keypair and a test JWT for the Istio lab.
# Usage: ./generate-jwt.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KEY_DIR="$SCRIPT_DIR/../keys"
mkdir -p "$KEY_DIR"

echo "=== Generating RSA-256 keypair ==="
openssl genrsa -out "$KEY_DIR/private.pem" 2048 2>/dev/null
openssl rsa -in "$KEY_DIR/private.pem" -pubout -out "$KEY_DIR/public.pem" 2>/dev/null

# Extract modulus and exponent for JWKS
MOD=$(openssl rsa -in "$KEY_DIR/private.pem" -pubout -outform DER 2>/dev/null \
  | openssl asn1parse -inform DER -offset 24 -noout -out /dev/stdout \
  | openssl asn1parse -inform DER -noout -out /dev/stdout \
  | head -c 257 | tail -c 256 \
  | xxd -p -c 256)

# Simpler approach: use python to build JWKS and JWT
python3 - "$KEY_DIR" <<'PYEOF'
import sys, json, base64, hashlib, time, struct

key_dir = sys.argv[1]

# Read the private key
from subprocess import run, PIPE

# Extract modulus and exponent using openssl
result = run(["openssl", "rsa", "-in", f"{key_dir}/private.pem", "-text", "-noout"],
             capture_output=True, text=True)
lines = result.stdout

# Parse modulus hex
in_mod = False
mod_hex = ""
for line in lines.split("\n"):
    if "modulus:" in line.lower():
        in_mod = True
        continue
    if "publicexponent:" in line.lower().replace(" ", ""):
        in_mod = False
        exp_line = line
        continue
    if in_mod:
        mod_hex += line.strip().replace(":", "")

mod_bytes = bytes.fromhex(mod_hex)
# Remove leading zero byte if present
if mod_bytes[0] == 0:
    mod_bytes = mod_bytes[1:]

# publicExponent: 65537 (0x10001)
exp_str = exp_line.split(":")[1].strip().split(" ")[0].strip()
exp = int(exp_str)
exp_bytes = exp.to_bytes((exp.bit_length() + 7) // 8, "big")

def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()

kid = "eps-lab-key-1"

# Build JWKS
jwks = {
    "keys": [{
        "kty": "RSA",
        "kid": kid,
        "use": "sig",
        "alg": "RS256",
        "n": b64url(mod_bytes),
        "e": b64url(exp_bytes)
    }]
}

with open(f"{key_dir}/jwks.json", "w") as f:
    json.dump(jwks, f, indent=2)
print(f"JWKS written to {key_dir}/jwks.json")

# Build JWT (header.payload.signature)
header = {"alg": "RS256", "typ": "JWT", "kid": kid}
now = int(time.time())
payload = {
    "iss": "https://eps-lab.sephora.local",
    "sub": "9434816875201152",
    "aud": "eps-profile-service",
    "exp": now + 86400,  # 24 hours
    "iat": now,
    "sephora/profile_id": "123456",
    "sephora/status": 4,
    "sephora/region": "US",
    "scope": "eps:read eps:write"
}

header_b64 = b64url(json.dumps(header, separators=(",", ":")).encode())
payload_b64 = b64url(json.dumps(payload, separators=(",", ":")).encode())
signing_input = f"{header_b64}.{payload_b64}"

# Sign with openssl
import subprocess
proc = subprocess.run(
    ["openssl", "dgst", "-sha256", "-sign", f"{key_dir}/private.pem"],
    input=signing_input.encode(),
    capture_output=True
)
signature = b64url(proc.stdout)

token = f"{signing_input}.{signature}"

with open(f"{key_dir}/test-token.txt", "w") as f:
    f.write(token)

print(f"Test JWT written to {key_dir}/test-token.txt")
print(f"\nToken (use with curl):")
print(f"export TOKEN='{token}'")
print(f"\nPayload:")
print(json.dumps(payload, indent=2))
PYEOF

# Update the JWKS ConfigMap in the K8s manifest
JWKS_YAML="$SCRIPT_DIR/../k8s/05-jwks-server.yaml"
if [ -f "$JWKS_YAML" ]; then
    JWKS_ONELINE=$(python3 -c "import json; print(json.dumps(json.load(open('$KEY_DIR/jwks.json')), separators=(',', ':')))")
    # Replace the jwks.json line in the YAML (the line after "jwks.json: |")
    sed -i '' "s|^    {\"keys\":\[.*\]}$|    ${JWKS_ONELINE}|" "$JWKS_YAML"
    echo ""
    echo "Updated $JWKS_YAML with new JWKS public key."
fi
