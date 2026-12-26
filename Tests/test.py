"""Ende-zu-Ende-Test mit erfundenen Konten. Entschlüsselt die KDBX-Datei unabhängig vom Swift-Code mit openssl."""
import base64, glob, hashlib, hmac, json, os, re, shutil, struct, subprocess, sys, tempfile
import xml.etree.ElementTree as ET
from urllib.parse import quote, urlsplit, parse_qs, unquote

here = os.path.dirname(os.path.abspath(__file__))
tmp = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp()
PW = "Test-Pässwort 1"

def vi(n):
    out = b""
    while n > 127: out += bytes([n & 127 | 128]); n >>= 7
    return out + bytes([n])
num = lambda f, v: vi(f << 3) + vi(v)
raw = lambda f, b: vi(f << 3 | 2) + vi(len(b)) + b
def acc(secret, name, issuer, algo=1, digits=1, typ=2):
    return raw(1, raw(1, secret) + raw(2, name.encode()) + raw(3, issuer.encode()) + num(4, algo) + num(5, digits) + num(6, typ))

A = [(bytes(range(20)), "GitHub:anna", "GitHub"), (b"\xff\xfe\xfb" * 7, "Müller & Söhne:max@example.com", ""),
     (b"x" * 32, "a<b>", "Bank ÄÖ/?&=", 2, 2)]
A += [(hashlib.sha1(b"%d" % i).digest(), "user%d@example.com" % i, "Dienst %d" % i) for i in range(7)]
B = [(b"y" * 64, "lang", "S512", 3), (b"zaehler".ljust(10), "hotp", "Alt", 1, 1, 1), (b"\x01" * 10, "nur-konto", ""), (b"\x02" * 11, "", "Ohne Konto"),
     (b"\x03" * 20, "{REF:P@T:Bank}", "{CMD:/calc.exe/}")]
uris = []
for i, group in enumerate((A, B)):
    payload = b"".join(acc(*a) for a in group) + num(2, 1) + num(3, 2) + num(4, i) + num(5, 123456789)
    uris.append("otpauth-migration://offline?data=" + quote(base64.b64encode(payload).decode(), safe=""))

# --- Übersetzungen: jeder Text im Code muss in jeder Sprache vorhanden sein, mit denselben Platzhaltern ---
loc = os.path.join(tmp, "loc"); shutil.rmtree(loc, ignore_errors=True); os.makedirs(loc)
swift = sorted(glob.glob(os.path.join(here, "../Sources/*.swift")))
subprocess.run(["swiftc", "-swift-version", "5", "-parse-as-library", "-c", "-emit-localized-strings", "-emit-localized-strings-path", loc, *swift], check=True, cwd=loc)
used = {e["key"] for f in glob.glob(loc + "/*.stringsdata") for t in json.load(open(f))["tables"].values() for e in t} - {"TOTP-Import"}
assert len(used) > 40
for lang in ("de", "en", "fr", "es", "it"):
    path = os.path.join(here, "../Resources", lang + ".lproj/")
    table = json.loads(subprocess.run(["plutil", "-convert", "json", "-o", "-", path + "Localizable.strings"], check=True, stdout=subprocess.PIPE).stdout)
    assert set(table) == used, (lang, "fehlt:", used - set(table), "überflüssig:", set(table) - used)
    for k, v in table.items():
        assert v and re.findall("%(?:@|lld)", k) == re.findall("%(?:@|lld)", v), (lang, k)
        assert lang != "de" or k == v
    subprocess.run(["plutil", "-lint", "-s", path + "InfoPlist.strings"], check=True)
print("OK: %d Texte in 5 Sprachen vollständig" % len(used))

exe, db = os.path.join(tmp, "test"), os.path.join(tmp, "test.kdbx")
src = [os.path.join(here, "../Sources", f) for f in ("Migration.swift", "KDBX.swift", "QR.swift", "Model.swift")]
subprocess.run(["swiftc", "-O", "-swift-version", "5", "-o", exe, *src, os.path.join(here, "main.swift")], check=True)
print(subprocess.run([exe, db, PW, *uris], check=True, stdout=subprocess.PIPE, text=True).stdout.strip())

# --- unabhängige Entschlüsselung ---
def ssl(mode, key, data, *extra):
    return subprocess.run(["openssl", "enc", mode, "-K", key.hex(), *extra], input=data, stdout=subprocess.PIPE, check=True).stdout
sha = lambda b: hashlib.sha256(b).digest()
def chacha(key64, length):
    hh = hashlib.sha512(key64).digest(); out = b""; ctr = 0; M = 0xffffffff
    while len(out) < length:
        s = list(struct.unpack("<4I", b"expand 32-byte k") + struct.unpack("<8I", hh[:32]) + (ctr,) + struct.unpack("<3I", hh[32:44])); w = s[:]
        for r in range(20):
            for j in range(4):
                a, b, c_, d = (j, 4 + j, 8 + j, 12 + j) if r % 2 == 0 else (j, 4 + (j + 1) % 4, 8 + (j + 2) % 4, 12 + (j + 3) % 4)
                for u, v, z, rot in ((a, b, d, 16), (c_, d, b, 12), (a, b, d, 8), (c_, d, b, 7)):
                    w[u] = (w[u] + w[v]) & M; y = w[z] ^ w[u]; w[z] = (y << rot | y >> (32 - rot)) & M
        out += struct.pack("<16I", *((m + n) & M for m, n in zip(w, s))); ctr += 1
    return out

def check_keepassxc(h, kd, ih, root):
    """Regeln, bei deren Verletzung KeePassXC 2.7.12 die Datei ablehnt (KdbxReader, Kdbx4Reader, KdbxXmlReader, Kdf)."""
    assert not set(h) & {5, 6, 8, 9, 10}, "alte KDBX-3-Felder"
    assert h[2].hex() == "31c1f2e6bf714350be5805216afc5aff" and len(h[3]) == 4 and len(h[4]) == 32 and len(h[7]) == 16
    assert kd[b"$UUID"].hex() == "c9d9f39a628a4460bf740d08c18a4fea" and len(kd[b"S"]) == 32
    assert 1 <= struct.unpack("<Q", kd[b"R"])[0] < 2**31 - 1
    assert len(ih[1]) == 4 and len(ih[2]) == 64
    assert root.tag == "KeePassFile" and len(root.findall("Root")) == 1 and len(root.findall("Root/Group")) == 1
    assert root.find("Meta/CustomData") is None  # sonst könnte das Zusammenführen Daten im Ziel ersetzen
    uuids = [base64.b64decode(u.text, validate=True) for u in root.iter("UUID")]
    assert all(len(u) == 16 and any(u) for u in uuids) and len(set(uuids)) == len(uuids)
    assert all(int(i.text) >= 0 for i in root.iter("IconID"))
    for t in root.iter("Times"):
        assert all(len(base64.b64decode(x.text, validate=True)) == 8 for x in t if x.tag.endswith(("Time", "Changed")))
    for e in root.iter("Entry"):
        keys = [x.find("Key").text for x in e.findall("String")]
        assert len(keys) == len(set(keys)) and all(x.find("Value") is not None for x in e.findall("String"))
        for x in e.findall("String"):  # Secrets müssen geschützt gespeichert sein
            if x.find("Key").text in ("otp", "TimeOtp-Secret-Base32"): assert x.find("Value").get("Protected") == "True"

def read_db(path):
    f = open(path, "rb").read()
    assert struct.unpack("<III", f[:12]) == (0x9AA2D903, 0xB54BFB67, 0x40000)
    p, h = 12, {}
    while True:
        k, n = struct.unpack_from("<BI", f, p); h[k] = f[p + 5:p + 5 + n]; p += 5 + n
        if k == 0: break
    head = f[:p]; assert f[p:p + 32] == sha(head)
    kd, q = {}, 2
    while h[11][q]:
        n, = struct.unpack_from("<I", h[11], q + 1); key = h[11][q + 5:q + 5 + n]; q += 5 + n
        n, = struct.unpack_from("<I", h[11], q); kd[key] = h[11][q + 4:q + 4 + n]; q += 4 + n
    rounds, = struct.unpack("<Q", kd[b"R"])
    c = sha(sha(PW.encode())); t = b""
    for half in (c[:16], c[16:]):
        t += ssl("-aes-256-cbc", kd[b"S"], bytes(16 * rounds), "-iv", half.hex(), "-nopad")[-16:]
    t = sha(t); base = hashlib.sha512(h[4] + t + b"\1").digest()
    mac = lambda i, m: hmac.new(hashlib.sha512(struct.pack("<Q", i) + base).digest(), m, "sha256").digest()
    assert f[p + 32:p + 64] == mac(2**64 - 1, head)
    p += 64; enc = b""; i = 0
    while True:
        n, = struct.unpack_from("<I", f, p + 32); block = f[p + 36:p + 36 + n]
        assert f[p:p + 32] == mac(i, struct.pack("<QI", i, n) + block)
        p += 36 + n; i += 1; enc += block
        if n == 0: break
    assert p == len(f)
    x = ssl("-aes-256-cbc", sha(h[4] + t), enc, "-d", "-iv", h[7].hex())
    p, ih = 0, {}
    while True:
        k, n = struct.unpack_from("<BI", x, p); ih[k] = x[p + 5:p + 5 + n]; p += 5 + n
        if k == 0: break
    assert ih[1] == struct.pack("<I", 3)
    root = ET.fromstring(x[p:])
    prot = [v for v in root.iter("Value") if v.get("Protected") == "True"]
    blobs = [base64.b64decode(v.text or "") for v in prot]
    ks = chacha(ih[2], sum(map(len, blobs)))
    for v, b in zip(prot, blobs):
        v.text = bytes(m ^ n for m, n in zip(b, ks)).decode(); ks = ks[len(b):]

    check_keepassxc(h, kd, ih, root)
    return [{s.find("Key").text: s.find("Value").text or "" for s in e.findall("String")} for e in root.iter("Entry")]

entries = read_db(db)
expected = [a for a in A + B if len(a) < 6]  # HOTP wird übersprungen
assert len(entries) == len(expected) == 14
for e, a in zip(entries, expected):
    u = urlsplit(e["otp"]); qs = parse_qs(u.query); s = qs["secret"][0]
    assert u.scheme == "otpauth" and u.netloc == "totp"
    assert base64.b32decode(s + "=" * (-len(s) % 8)) == a[0], e["Title"]
    assert qs["algorithm"] == [["", "SHA1", "SHA256", "SHA512"][a[3] if len(a) > 3 else 1]]
    assert qs["digits"] == ["8" if len(a) > 4 and a[4] == 2 else "6"] and qs["period"] == ["30"]
assert (entries[0]["Title"], entries[0]["UserName"]) == ("GitHub", "anna")
assert (entries[1]["Title"], entries[1]["UserName"]) == ("Müller & Söhne", "max@example.com")
assert (entries[2]["Title"], entries[2]["UserName"]) == ("Bank ÄÖ/?&=", "a<b>")
assert parse_qs(urlsplit(entries[2]["otp"]).query)["issuer"] == ["Bank ÄÖ/?&="]
assert entries[-3]["Title"] == "nur-konto"
assert entries[-2]["UserName"] == "" and urlsplit(entries[-2]["otp"]).path == "/Ohne%20Konto:none"
print("OK: %d Einträge unabhängig entschlüsselt und verglichen" % len(entries))

# Platzhalter aus fremden Namen sind entschärft
assert (entries[-1]["Title"], entries[-1]["UserName"]) == ("(CMD:/calc.exe/)", "(REF:P@T:Bank)")

# --- KeePass 2.x: Codes allein aus den TimeOtp-Feldern berechnen und mit den Ausgangsdaten vergleichen ---
def totp(secret, digits, algo, period, now):
    m = hmac.new(secret, struct.pack(">Q", int(now) // period), algo).digest(); o = m[-1] & 15
    return str((struct.unpack(">I", m[o:o + 4])[0] & 0x7fffffff) % 10 ** digits).zfill(digits)
kp = read_db(db + ".keepass2")
assert len(kp) == len(expected)
ALGO = {"HMAC-SHA-1": "sha1", "HMAC-SHA-256": "sha256", "HMAC-SHA-512": "sha512"}
for e, x, a in zip(kp, entries, expected):
    assert not any(c in v for d in (e, x) for v in d.values() for c in "{}")
    assert "otp" not in e and not any(n.startswith("TimeOtp") for n in x)
    assert (e["Title"], e["UserName"]) == (x["Title"], x["UserName"])
    s = e["TimeOtp-Secret-Base32"]
    got = totp(base64.b32decode(s + "=" * (-len(s) % 8)), int(e["TimeOtp-Length"]), ALGO[e["TimeOtp-Algorithm"]], int(e["TimeOtp-Period"]), 1111111111)
    want = totp(a[0], 8 if len(a) > 4 and a[4] == 2 else 6, ["", "sha1", "sha256", "sha512"][a[3] if len(a) > 3 else 1], 30, 1111111111)
    assert got == want, e["Title"]
print("OK: %d Einträge im KeePass-2.x-Format, Codes stimmen überein" % len(kp))
