#!/usr/bin/env python3
"""Secure SCANOVA GitHub-secrets + TestFlight dispatch.

Prerequisite: custom connector `custom.github-api` holding a fine-grained PAT
(repo abotbr9-glitch/scanova only; Secrets/Actions/Contents/Workflows RW),
entered by the user via the Secure Vault card. The PAT never appears here;
dynamic_credentials supplies a surrogate swapped only for api.github.com.

Secrets are encrypted locally with the repo's libsodium sealed-box public key
(PyNaCl) and PUT to GitHub. The ASC .p8 is read from its restricted local
path, base64-encoded in memory, encrypted, and never printed or logged.
"""
import base64, glob, json, sys, urllib.request, urllib.error
sys.path.insert(0, "/opt/muse/skills/custom-connector-setup/bin")
from dynamic_credentials import add_surrogate_to_request, read_json_response
from nacl import public, encoding

OWNER, REPO = "abotbr9-glitch", "scanova"
API = f"https://api.github.com/repos/{OWNER}/{REPO}"
ISSUER_ID = "8ca76739-4edd-42dc-acbc-98d627f866b6"  # identifier, not secret
TEAM_ID = "79JHHJ38JQ"  # identifier, not secret
BUILD_NUMBER = "2612231645"

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a):
        raise RuntimeError("redirect refused")

def call(method, url, body=None):
    req = urllib.request.Request(url, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Accept": "application/vnd.github+json",
                 "X-GitHub-Api-Version": "2022-11-28",
                 "Content-Type": "application/json"})
    add_surrogate_to_request(req, "custom.github-api", allowed_hosts=["api.github.com"])
    try:
        with urllib.request.build_opener(NoRedirect()).open(req, timeout=60) as r:
            raw = r.read()
            return r.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        return e.code, {"error": e.read().decode(errors="replace")[:300]}

def main():
    # 1. Repo public key for sealed-box encryption
    st, pk = call("GET", f"{API}/actions/secrets/public-key")
    assert st == 200, f"public-key {st} {pk}"
    box = public.SealedBox(public.PublicKey(pk["key"].encode(), encoding.Base64Encoder()))

    # 2. ASC key: locate file, derive key ID from filename, read in memory only
    files = glob.glob("/home/hatch/workspace/private/app-store-connect/*AuthKey_*.p8")
    assert len(files) == 1, f"expected 1 .p8, found {len(files)}"
    key_id = files[0].split("AuthKey_")[1].split(".p8")[0]
    p8_b64 = base64.b64encode(open(files[0], "rb").read()).decode()

    secrets = {"ASC_KEY_ID": key_id, "ASC_ISSUER_ID": ISSUER_ID,
               "ASC_KEY_P8_BASE64": p8_b64, "APPLE_TEAM_ID": TEAM_ID}
    for name, value in secrets.items():
        enc = base64.b64encode(box.encrypt(value.encode())).decode()
        st, resp = call("PUT", f"{API}/actions/secrets/{name}",
                        {"encrypted_value": enc, "key_id": pk["key_id"]})
        assert st in (201, 204), f"secret {name} {st} {resp}"
        print(f"secret {name}: set ({st})")
    del p8_b64, secrets

    # 3. Create/update signed workflow file via Contents API (needs Workflows RW)
    wf = open("/home/hatch/workspace/scanova/.github/workflows/testflight.yml", "rb").read()
    st, cur = call("GET", f"{API}/contents/.github/workflows/testflight.yml")
    body = {"message": "Add signed TestFlight workflow (shield build)",
            "content": base64.b64encode(wf).decode(), "branch": "main"}
    if st == 200:
        body["sha"] = cur["sha"]
    st, resp = call("PUT", f"{API}/contents/.github/workflows/testflight.yml", body)
    assert st in (200, 201), f"workflow put {st} {resp}"
    print(f"workflow file: {st}")

    # 4. Dispatch with unique build number
    st, resp = call("POST", f"{API}/actions/workflows/testflight.yml/dispatches",
                    {"ref": "main", "inputs": {"build_number": BUILD_NUMBER,
                                                "marketing_version": "1.0"}})
    assert st == 204, f"dispatch {st} {resp}"
    print(f"dispatched build {BUILD_NUMBER}; watch {API.replace('api.github.com/repos','github.com')}/actions")

if __name__ == "__main__":
    main()
