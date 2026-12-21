"""Download Microsoft packages. No installation or account credentials."""
import argparse
import base64
import concurrent.futures as futures
import hashlib
import html
import http.client
import ipaddress
import json
from pathlib import Path
import re
import socket
import ssl
import tempfile
from urllib.parse import urlsplit
from urllib.request import build_opener, getproxies, HTTPSHandler, HTTPRedirectHandler, Request
from functools import lru_cache
from itertools import chain
from contextlib import contextmanager
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent
HASHES = {
    "GetCookie": "6ceeb91a37805cfdadd66df99ff4ef3859dfc3eaf372add0fd9ad2d3bbfdb009",
    "WUIDRequest": "2b01a7b98e92eaf39f23e5ef161613278220c913e678f024dcebb3867831b97e",
    "FE3FileUrl": "c813845bd22a441c84120a308ee2c47f921abbcb3fd4fd54de9208cef1f5bb4b",
}
CATEGORY = "20729fd0-dc58-4125-b374-faf14ca9675a"
FE = "fe3.delivery.mp.microsoft.com"
PROFILE = ("BranchReadinessLevel=CB;CurrentBranch=vb_release;FlightRing=Retail;AttrDataVer=21;"
           "InstallLanguage=zh-CN;OSUILocale=zh-CN;InstallationType=Client;OSSkuId=48;App=WU;"
           "AppVer=10.0.19045.6456;OSArchitecture=AMD64;IsFlightingEnabled=0;IsDeviceRetailDemo=0;"
           "OSVersion=10.0.19045.6456;DeviceFamily=Windows.Desktop;")


def template(name):
    raw = (ROOT / "StoreLib" / (name + ".xml")).read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(raw).hexdigest() != HASHES[name]:
        raise ValueError("Unexpected template: " + name)
    return raw.decode()


class NoRedirect(HTTPRedirectHandler):
    # Only follow explicit Microsoft HTTPS redirects in fetch().
    def http_error_302(self, req, fp, code, msg, headers):
        return fp

    http_error_301 = http_error_303 = http_error_307 = http_error_308 = http_error_302


tls_context = ssl.create_default_context()
roots = (ROOT / "certifi" / "cacert.pem").read_bytes().replace(b"\r\n", b"\n")
if hashlib.sha256(roots).hexdigest() != "bb92c6ac31c92f4f553bffd6bf093db02c858c23e111b0b4df9bafa3fdbe00d1":
    raise SystemExit("Unexpected CA bundle")
tls_context.load_verify_locations(cadata=roots.decode("ascii"))
urlopen = build_opener(NoRedirect, HTTPSHandler(context=tls_context)).open


@lru_cache(None)
def addresses(host):
    try:
        with urlopen("https://dns.alidns.com/resolve?type=A&name=" + host, timeout=8) as r:
            return [a["data"] for a in json.load(r).get("Answer", [])
                    if a["type"] == 1 and ipaddress.IPv4Address(a["data"]).is_global][:3]
    except (OSError, ValueError, http.client.HTTPException):
        return []


def routes(host):
    yield None  # Windows proxy or system resolver
    if getproxies().get('https'):
        yield host  # Direct socket with system DNS
    yield from addresses(host)


@contextmanager
def request(url, route, headers, body=None, timeout=15):
    if route is None:
        with urlopen(Request(url, data=body, headers=headers), timeout=timeout) as r:
            yield r
        return
    uri = urlsplit(url)
    tls = uri.scheme == "https"
    port = 443 if tls else 80
    c = http.client.HTTPConnection(uri.hostname, port, timeout=timeout)
    try:
        c.sock = socket.create_connection((route, port), timeout=timeout)
        if tls:
            c.sock = tls_context.wrap_socket(c.sock, server_hostname=uri.hostname)
        path = uri.path + ("?" + uri.query if uri.query else "")
        c.request("POST" if body else "GET", path, body, headers)
        with c.getresponse() as r:
            yield r
    finally:
        c.close()


NETWORK = (OSError, ValueError, http.client.HTTPException)
working = {}


def fetch(url, body=None, timeout=10, redirects=3):
    host = urlsplit(url).hostname
    for route in chain([working[host]] if host in working else [], routes(host)):
        try:
            headers = {"Content-Type": "application/soap+xml; charset=utf-8"} if body else {}
            with request(url, route, headers, body, timeout) as r:
                if r.status in (301, 302, 307, 308) and redirects and not body:
                    target = r.getheader("Location")
                    parsed = urlsplit(target)
                    if parsed.scheme == "https" and parsed.hostname.endswith(".microsoft.com"):
                        return fetch(target, timeout=timeout, redirects=redirects-1)
                if r.status != 200:
                    continue
                if body:
                    data = r.read()
                else:
                    data = bytearray()
                    total = int(r.getheader("Content-Length") or 0)
                    while chunk := r.read(1024 * 1024):
                        data.extend(chunk)
                        progress = f"{len(data) / 1048576:.1f} MB"
                        if total > 0:
                            progress += f" / {total / 1048576:.1f} MB ({100 * len(data) // total}%)"
                        print("\r" + progress, end="", flush=True)
                    print(flush=True)
                    if total and len(data) != total:
                        raise ValueError("Incomplete download")
                if body and b"Envelope" not in data:
                    continue
                working[host] = route
                return data
        except NETWORK:
            continue
    raise ValueError("Network unavailable: " + host)


def soap(body, secure=False):
    body = re.sub(r"<DeviceAttributes>.*?</DeviceAttributes>",
                  "<DeviceAttributes>" + PROFILE + "</DeviceAttributes>", body)
    path = "/ClientWebService/client.asmx" + ("/secured" if secure else "")
    return html.unescape(fetch("https://" + FE + path, body.encode()).decode())


def lookup():
    gc, sync, loc = map(template, HASHES)
    cookie = ET.fromstring(soap(gc)).findtext(".//{*}EncryptedData")
    data = soap(sync.format(cookie, CATEGORY, ""))
    files = re.findall(r'<File FileName="[^"]+\.msixbundle"[^>]+InstallerSpecificIdentifier="Facebook\.Muse_[^>]+>.*?</File>', data, re.S)
    if not files:
        raise ValueError("No Muse bundle in Windows Update")
    def version(f):
        return tuple(map(int, f.get("InstallerSpecificIdentifier").split("_")[1].split(".")))
    file = max(map(ET.fromstring, files), key=version)
    sha = file.find("AdditionalDigest")
    if sha is None or sha.get("Algorithm", "").upper() != "SHA256":
        raise ValueError("Missing SHA256")
    for chunk in data.split("<UpdateIdentity ")[1:]:
        if "SecuredFragment" not in chunk:
            continue
        uid, rev = re.search(r'UpdateID="([^"]+)" RevisionNumber="(\d+)"', chunk).groups()
        response = soap(loc.format(uid, rev, ""), True)
        for d, u in re.findall(r"<FileDigest>([^<]+)</FileDigest>.*?<Url>([^<]+)</Url>", response, re.S):
            uri = urlsplit(u)
            if (d == file.get("Digest") and uri.scheme in ("http", "https")
                    and uri.hostname.endswith(".delivery.mp.microsoft.com") and not uri.port):
                return uri, int(file.get("Size")), base64.b64decode(sha.text).hex()
    raise ValueError("Microsoft download URL unavailable")


def download(uri, size, digest):
    dest = args.output / "Muse.msixbundle"
    if not 0 < size < 2**31:
        raise ValueError("Unexpected package size")

    def read_block(start, route, timeout):
        end = min(start + 2097152, size) - 1
        headers = {"Range": "bytes=%d-%d" % (start, end),
                   "User-Agent": "Microsoft-Delivery-Optimization/10.0"}
        with request(uri.geturl(), route, headers, timeout=timeout) as r:
            if r.status == 206 and r.getheader("Content-Range") == "bytes %d-%d/%d" % (start, end, size):
                data = r.read(end - start + 2)
                if len(data) == end - start + 1:
                    return data
        raise ValueError("Incomplete range")

    for route in routes(uri.hostname):
        try:
            first = read_block(0, route, 12)
            break
        except NETWORK:
            continue
    else:
        raise ValueError("Cannot reach " + uri.hostname)

    def block(start):
        if not start:
            return first
        for candidate in chain([route, route], routes(uri.hostname)):
            try:
                return read_block(start, candidate, 25)
            except NETWORK:
                continue
        raise ValueError("Download failed at byte %d" % start)

    h = hashlib.sha256()
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        part = Path(tmp) / "download.part"
        with part.open("xb") as out, futures.ThreadPoolExecutor(8) as pool:
            for data in pool.map(block, range(0, size, 2097152)):
                h.update(data)
                out.write(data)
                print("\r%d%%" % (100 * out.tell() // size), end="", flush=True)
        if h.hexdigest() != digest:
            raise ValueError("SHA256 mismatch")
        part.rename(dest)
    print("\nSHA256 OK")


def licensing_ip(host):
    try:
        current = socket.gethostbyname(host)
        if ipaddress.IPv4Address(current) not in ipaddress.ip_network("198.18.0.0/15"):
            return "-"
    except OSError:
        pass
    for ip in addresses(host):
        if host == "dns.msftncsi.com":
            return ip
        try:
            with socket.create_connection((ip, 443), timeout=5) as sock:
                with tls_context.wrap_socket(sock, server_hostname=host):
                    return ip
        except OSError:
            continue
    return "-"


def license_routes():
    hosts = ["licensing.mp.microsoft.com", "licensing.md.mp.microsoft.com",
             "displaycatalog.mp.microsoft.com", "purchase.mp.microsoft.com",
             "storeedgefd.dsx.mp.microsoft.com", "slscr.update.microsoft.com", "dns.msftncsi.com", "login.live.com"]
    with futures.ThreadPoolExecutor(7) as pool:
        print(",".join(pool.map(licensing_ip, hosts)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--runtime", action="store_true")
    parser.add_argument("--webview", action="store_true")
    parser.add_argument("--muse", action="store_true")
    parser.add_argument("--license-network", action="store_true")
    args = parser.parse_args()
    if args.license_network:
        license_routes()
        raise SystemExit(0)
    try:
        if args.runtime:
            print("Windows App Runtime 2.7.2 ...", flush=True)
            data = fetch("https://download.microsoft.com/download/5ac018bb-e41f-46bc-a070-1d2b1672caf6/WindowsAppRuntimeInstall-x64.exe", timeout=45)
            if hashlib.sha256(data).hexdigest() != "868f590fb7c3d714f00de4131b2c2b7108147fe3f52e4c6cb00a343918305f4f":
                raise ValueError("Runtime SHA256 mismatch")
            (args.output / "runtime.exe").write_bytes(data)
        if args.webview:
            print("Microsoft Edge WebView2 ...", flush=True)
            data = fetch("https://go.microsoft.com/fwlink/p/?LinkId=2124701", timeout=40)
            (args.output / "web.exe").write_bytes(data)
        if args.muse:
            print("Microsoft Update: Muse ...", flush=True)
            url, length, checksum = lookup()
            print(url.hostname, length, checksum, flush=True)
            download(url, length, checksum)
    except Exception as e:
        raise SystemExit("%s: %s" % (type(e).__name__, str(e).split("?")[0]))
