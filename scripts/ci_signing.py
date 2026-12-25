#!/usr/bin/env python3
"""Create ephemeral Apple Distribution cert + App Store profile via ASC API,
install into temp keychain. Writes SIGNING_* to GITHUB_ENV. Cleanup mode revokes."""
import base64, json, os, subprocess, sys, time, urllib.request, urllib.error, plistlib, uuid

def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def jwt():
    kid, iss, key = os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"], os.environ["ASC_KEY_PATH"]
    now = int(time.time())
    signing = b64u(json.dumps({"alg":"ES256","kid":kid,"typ":"JWT"}).encode()) + "." + \
              b64u(json.dumps({"iss":iss,"iat":now,"exp":now+900,"aud":"appstoreconnect-v1"}).encode())
    der = subprocess.run(["openssl","dgst","-sha256","-sign",key], input=signing.encode(),
                         capture_output=True, check=True).stdout
    # DER ECDSA -> raw r||s
    assert der[0] == 0x30
    i = 2
    if der[1] & 0x80: i += der[1] & 0x7f
    assert der[i] == 0x02; rl = der[i+1]; r = der[i+2:i+2+rl].lstrip(b"\x00").rjust(32,b"\x00"); i += 2+rl
    assert der[i] == 0x02; sl = der[i+1]; s = der[i+2:i+2+sl].lstrip(b"\x00").rjust(32,b"\x00")
    return signing + "." + b64u(r+s)
TOK = None
def api(method, path, body=None):
    global TOK
    if TOK is None: TOK = jwt()
    req = urllib.request.Request("https://api.appstoreconnect.apple.com"+path, method=method,
        data=json.dumps(body).encode() if body else None,
        headers={"Authorization":"Bearer "+TOK,"Content-Type":"application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read(); return r.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        return e.code, {"error": e.read().decode(errors="replace")[:400]}

tmp = os.environ["RUNNER_TEMP"]
if len(sys.argv) > 1 and sys.argv[1] == "cleanup":
    for kind, env in [("profiles","SIGNING_PROFILE_ID"),("certificates","SIGNING_CERT_ID")]:
        if os.environ.get(env):
            st,_ = api("DELETE", f"/v1/{kind}/{os.environ[env]}"); print("cleanup",kind,st)
    sys.exit(0)

subprocess.run(["openssl","genrsa","-out",f"{tmp}/dist.key","2048"],check=True,capture_output=True)
subprocess.run(["openssl","req","-new","-key",f"{tmp}/dist.key","-out",f"{tmp}/dist.csr",
                "-subj","/CN=PAXDOC CI/O=PAXDOC/C=SA"],check=True,capture_output=True)
csr = open(f"{tmp}/dist.csr").read()
st, cert = api("POST","/v1/certificates",{"data":{"type":"certificates","attributes":
    {"certificateType":"DISTRIBUTION","csrContent":csr}}})
assert st == 201, f"cert {st} {cert}"
cert_id = cert["data"]["id"]; cert_der = base64.b64decode(cert["data"]["attributes"]["certificateContent"])
open(f"{tmp}/dist.cer","wb").write(cert_der)
subprocess.run(["openssl","x509","-inform","DER","-in",f"{tmp}/dist.cer","-out",f"{tmp}/dist.pem"],check=True)
subprocess.run(["openssl","pkcs12","-export","-inkey",f"{tmp}/dist.key","-in",f"{tmp}/dist.pem",
                "-out",f"{tmp}/dist.p12","-passout","pass:ci","-legacy"],check=True,capture_output=True)

st, bids = api("GET","/v1/bundleIds?filter[identifier]=com.sultan509.scanova")
assert st == 200 and bids["data"], f"bundleId {st} {bids}"
bid = bids["data"][0]["id"]
name = "PAXDOC CI " + uuid.uuid4().hex[:8]
st, prof = api("POST","/v1/profiles",{"data":{"type":"profiles","attributes":
    {"name":name,"profileType":"IOS_APP_STORE"},
    "relationships":{"bundleId":{"data":{"type":"bundleIds","id":bid}},
                     "certificates":{"data":[{"type":"certificates","id":cert_id}]}}}})
assert st == 201, f"profile {st} {prof}"
prof_id = prof["data"]["id"]
prof_bytes = base64.b64decode(prof["data"]["attributes"]["profileContent"])
# extract UUID via security cms
open(f"{tmp}/ci.mobileprovision","wb").write(prof_bytes)
plist_bytes = subprocess.run(["security","cms","-D","-i",f"{tmp}/ci.mobileprovision"],
                             capture_output=True,check=True).stdout
puuid = plistlib.loads(plist_bytes)["UUID"]
dest = os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles")
os.makedirs(dest, exist_ok=True)
open(f"{dest}/{puuid}.mobileprovision","wb").write(prof_bytes)

kc = f"{tmp}/ci.keychain-db"
subprocess.run(["security","create-keychain","-p","ci",kc],check=True)
subprocess.run(["security","unlock-keychain","-p","ci",kc],check=True)
subprocess.run(["security","import",f"{tmp}/dist.p12","-k",kc,"-P","ci","-T","/usr/bin/codesign"],check=True)
subprocess.run(["security","set-key-partition-list","-S","apple-tool:,apple:","-s","-k","ci",kc],check=True,capture_output=True)
subprocess.run(["security","list-keychains","-d","user","-s",kc,
                os.path.expanduser("~/Library/Keychains/login.keychain-db")],check=True)
with open(os.environ["GITHUB_ENV"],"a") as f:
    f.write(f"SIGNING_PROFILE_NAME={name}\nSIGNING_PROFILE_ID={prof_id}\nSIGNING_CERT_ID={cert_id}\n")
print("signing ready:", name)
