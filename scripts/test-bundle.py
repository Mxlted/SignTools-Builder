"""Exercise the shipped worker's GUI protocol and HTTP API with a local fixture job."""
import json
from pathlib import Path
import secrets
import select
import socket
import subprocess
import tempfile
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen


WORKER = Path(__file__).resolve().parents[1] / "SignTools Builder.app/Contents/Helpers/builder"


def check_worker(directory):
    signer = directory / "signer"
    signer.mkdir()
    script = signer / "sign.py"
    script.write_text('#!/bin/sh\ntest "$FIXTURE_VALUE" = received && echo bundle-smoke-passed\n')
    script.chmod(0o755)
    key = secrets.token_hex(32)

    with subprocess.Popen(
        [str(WORKER), "-app-session", "-host", "127.0.0.1", "-port", "0", "-files", str(signer)],
        cwd=directory, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    ) as worker:
        try:
            worker.stdin.write(key + "\n")
            worker.stdin.flush()
            assert select.select([worker.stdout], [], [], 10)[0], "Worker timed out during startup"
            ready = json.loads(worker.stdout.readline())
            assert ready["event"] == "ready", ready
            address = ready["detail"]

            def request(path, data=None, token=key):
                headers = {"Authorization": "Bearer " + token} if token else {}
                req = Request("http://" + address + path, data=data, headers=headers)
                with urlopen(req, timeout=10) as response:
                    return response.read().decode()

            for token in (None, "incorrect-key"):
                try:
                    request("/status", token=token)
                except HTTPError as error:
                    assert error.code in (400, 401, 403), error.code
                else:
                    raise AssertionError("Worker accepted a request without a valid key")
            assert "No jobs have run yet." in request("/status")
            request("/secrets", b"FIXTURE_VALUE=received")
            request("/trigger", b"")
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                status = request("/status")
                if "Succeeded after" in status and "bundle-smoke-passed" in status:
                    break
                time.sleep(0.05)
            else:
                raise AssertionError("Fixture job did not complete: " + status)

            worker.stdin.close()
            assert worker.wait(timeout=10) == 0
            assert not list(directory.glob("ios-signer*")), "Job directory survived shutdown"
            host, port = address.rsplit(":", 1)
            with socket.socket() as probe:
                assert probe.connect_ex((host, int(port))) != 0, "Worker port survived shutdown"
        finally:
            if worker.poll() is None:
                worker.kill()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        check_worker(Path(temp))
    print("Bundled worker passed authentication, job, and shutdown checks.")
