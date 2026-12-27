#!/usr/bin/env python3
"""Boot an isolated fake ~zod, install Tally, and remove the pier on exit."""

import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import platform
import shutil
import signal
import socket
import subprocess
import sys
import tarfile
import tempfile
import time

HERE = Path(__file__).resolve().parent
HOST = "127.0.0.1"
VERSION = "vere-v4.6"
DIGESTS = {
    "macos-aarch64": "dbe59fc917699ae0e03749fbe50ff2ab1cbc2d5b862c13585a4c64e7e9be4a37",
    "macos-x86_64": "0bdbb881fb012b294d3dd8b3e8ce56eb9b55e33e8941d4517ccf775ebaae681e",
    "linux-aarch64": "ca2fa503e542f941021e793190b0498d4fde8d9d8856b266eaebc65e52e2d088",
    "linux-x86_64": "f332e96d66cb767f847fbf15e04b4f953fd078e610b449fbbc26629ea312a3ae",
}


def download(root):
    system = "macos" if sys.platform == "darwin" else sys.platform
    machine = platform.machine().replace("arm64", "aarch64")
    target = f"{system}-{machine}"
    if target not in DIGESTS:
        sys.exit(f"No pinned Vere download for {target}. Use --urbit PATH.")
    print(f"Downloading {VERSION} for {target}…", flush=True)
    url = f"https://github.com/urbit/vere/releases/download/{VERSION}/{target}.tgz"
    archive = root / "vere.tgz"
    subprocess.run(["curl", "-fsSL", "--proto", "=https", "--max-time", "120", "-o", archive, url], check=True)
    digest = hashlib.sha256()
    with archive.open("rb") as source:
        while chunk := source.read(65536):
            digest.update(chunk)
    if digest.hexdigest() != DIGESTS[target]:
        sys.exit("The Vere archive failed SHA-256 verification.")
    binary = root / "urbit"
    with tarfile.open(archive) as tar, binary.open("wb") as out:
        with tar.extractfile(f"{VERSION}-{target}") as source:
            shutil.copyfileobj(source, out)
    binary.chmod(0o700)
    return binary


def free_port(kind):
    with socket.socket(type=kind) as sock:
        sock.bind((HOST, 0))
        return str(sock.getsockname()[1])


def request(port, method, path, body=None, headers=None):
    conn = http.client.HTTPConnection(HOST, port, timeout=30)
    try:
        conn.request(method, path, body, headers or {})
        response = conn.getresponse()
        return response.status, response.headers, response.read()
    finally:
        conn.close()


def install(vere, pier):
    def wait_for(ready, step, seconds=30):
        deadline = time.monotonic() + seconds
        while vere.poll() is None:
            if ready():
                return
            if time.monotonic() >= deadline:
                sys.exit(f"Timed out waiting for {step}.")
            time.sleep(0.2)
        sys.exit(f"Vere exited during {step} (status {vere.returncode}).")

    ports = pier / ".http.ports"
    wait_for(lambda: ports.exists() and "public" in ports.read_text(), "Vere to boot", 180)
    addresses = {scope: int(port) for port, protocol, scope in map(str.split, ports.read_text().splitlines())
                 if protocol == "insecure"}

    def dojo(command, sink):
        body = json.dumps({"source": {"dojo": command}, "sink": sink})
        status, _, data = request(addresses["loopback"], "POST", "/", body)
        if status != 200:
            sys.exit(f"Dojo rejected {command} (HTTP {status}).")
        return json.loads(data).strip()

    hood = {"app": "hood"}
    dojo("+hood/mount %base", hood)
    dojo("+hood/mount %landscape", hood)
    dojo("+hood/new-desk %tally, =gall %.y", hood)
    dojo("+hood/mount %tally", hood)
    files = ["base/lib/server.hoon", "landscape/lib/docket.hoon", "landscape/mar/docket-0.hoon",
             "landscape/sur/docket.hoon", "tally/lib/default-agent.hoon"]
    wait_for(lambda: all((pier / path).exists() for path in files), "Clay to mount the desks")
    subprocess.run(["sh", HERE / "copy-desk.sh", pier], check=True)
    dojo("+hood/commit %tally", hood)
    dojo("+hood/install our %tally", hood)
    code = dojo("+code", {"stdout": None})
    port = addresses["public"]
    status, headers, _ = request(port, "POST", "/~/login", f"password={code}",
                                 {"Content-Type": "application/x-www-form-urlencoded"})
    if status != 200 or "Set-Cookie" not in headers:
        sys.exit(f"Could not sign in to the disposable ship (HTTP {status}).")
    auth = {"Cookie": headers["Set-Cookie"].split(";", 1)[0]}
    wait_for(lambda: request(port, "GET", "/apps/tally/aero.json", headers=auth)[0] == 200, "Tally to start")
    return port, code, auth


def check_served_manifest(env):
    root = HERE.parents[1]
    result = subprocess.run(["swift", "run", "aero-check", "tally", "1.0.0", "--desk", "tally"],
                            cwd=root, env=env, check=True, stdout=subprocess.PIPE, text=True)
    print(result.stdout, end="", flush=True)
    if "/apps/tally/aero.json" not in result.stdout or "minimum 1.0.0" not in result.stdout:
        sys.exit("aero-check did not report the installed Tally manifest path and minimum version.")
    older = subprocess.run(["swift", "run", "--skip-build", "aero-check", "tally", "0.9.0", "--desk", "tally"],
                           cwd=root, env=env, stderr=subprocess.PIPE, text=True)
    if older.returncode != 1 or "1.0.0" not in older.stderr:
        sys.exit("aero-check must reject Tally 0.9.0 and report the required version, 1.0.0.")


def run(root, args):
    binary = download(root) if args.download else shutil.which(args.urbit)
    if not binary:
        sys.exit("Vere not found. Use --download or --urbit PATH.")
    print("Starting a disposable ~zod and installing %tally…", flush=True)
    command = [Path(binary).resolve(), "-F", "zod", "-t", "--no-dock", "-b", HOST,
               "--http-port", free_port(socket.SOCK_STREAM), "-p", free_port(socket.SOCK_DGRAM)]
    with (root / "vere.log").open("wb") as log:
        vere = subprocess.Popen(command, cwd=root, stdout=log, stderr=log, start_new_session=True)
        try:
            port, code, auth = install(vere, root / "zod")
            url = f"http://{HOST}:{port}"
            if args.ui_test:
                code_file = root / "code"
                code_file.write_text(code)
                code_file.chmod(0o600)
                env = dict(os.environ, TEST_RUNNER_AERO_TALLY_PORT=str(port), TEST_RUNNER_AERO_TALLY_CODE_FILE=str(code_file))
                env.pop("LIBRARY_PATH", None)
                subprocess.run(["xcodebuild", "test", "-quiet", "-project", "App/Aero.xcodeproj", "-scheme", "Aero",
                                "-destination", f"platform=iOS Simulator,id={args.ui_test}", "-parallel-testing-enabled", "NO",
                                "-derivedDataPath", ".aero-results/Tally",
                                "-only-testing:AeroUITests/TallyUITests"], cwd=HERE.parents[1], env=env, check=True)
                expected = 2
            elif args.check:
                env = dict(os.environ, AERO_SHIP_URL=url, AERO_SHIP_CODE=code,
                           AERO_TALLY_PORT=str(port), AERO_TALLY_CODE=code)
                check_served_manifest(env)
                subprocess.run(["swift", "test", "--filter", "AeroKitLiveTests"],
                               cwd=HERE.parents[1], env=env, check=True)
                expected = 1
            else:
                print(f"Ship URL: {url}\nAccess code: {code}\nBrowser: {url}/apps/tally\nCtrl-C stops the ship and discards its data.", flush=True)
                sys.exit(vere.wait())
            status, _, data = request(port, "GET", "/~/scry/tally/count.json", headers=auth)
            if status != 200 or json.loads(data) != expected:
                sys.exit(f"Expected the test to leave the ship's count at {expected}.")
            print(f"Verified count on ~zod: {expected}.")
        finally:
            if vere.poll() is None:
                vere.terminate()
                try:
                    vere.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(vere.pid, signal.SIGKILL)
                    vere.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    runtime = parser.add_mutually_exclusive_group()
    runtime.add_argument("--download", action="store_true", help="download and verify Vere 4.6 in a temporary directory")
    runtime.add_argument("--urbit", default="urbit", metavar="PATH", help="use this Vere binary (default: urbit on PATH)")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="run the manifest and Swift round-trip checks, then exit")
    mode.add_argument("--ui-test", metavar="UDID", help="test native and web increments on a dedicated iPhone simulator")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        with tempfile.TemporaryDirectory(prefix="aero-tally-") as directory:
            run(Path(directory), parser.parse_args())
    except KeyboardInterrupt:
        pass
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
    except (OSError, http.client.HTTPException) as error:
        sys.exit(f"Tally setup failed: {error}")
