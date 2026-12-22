"""Exercise the shipped worker's GUI protocol and HTTP API with a local fixture job."""
import json
from pathlib import Path
import secrets
import select
import socket
import subprocess
import tempfile
import time
import zipfile
from urllib.error import HTTPError
from urllib.request import Request, urlopen


WORKER = Path(__file__).resolve().parents[1] / "SignTools Builder.app/Contents/Helpers/builder"


def check_worker(directory):
    signer = directory / "signer"
    signer.mkdir()
    script = signer / "sign.py"
    script.write_text("""#!/bin/sh
set -eu
test "$FIXTURE_VALUE" = received
touch ../started
if [ -f ../wait ]; then
    trap 'touch ../interrupted; exit 1' INT
    cp ../app.ipa unsigned.ipa
    while :; do sleep 0.05; done
fi
while [ ! -f ../release ]; do sleep 0.05; done
if [ -f ../fail ]; then
    printf 'Traceback (most recent call last):\\n  File "sign.py"\\nException: Rejected %s\\n' "$FIXTURE_VALUE"
    exit 1
fi
echo bundle-smoke-passed
""")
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
            # Hold the first job while two more enter the queue. The app should
            # see both changes and a final zero when the last job starts.
            deadline = time.monotonic() + 10
            while not (directory / "started").exists():
                assert time.monotonic() < deadline, "Fixture job did not start"
                time.sleep(0.05)
            request("/trigger", b"")
            request("/trigger", b"")
            (directory / "release").touch()
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                status = request("/status")
                if ("Pending jobs: 0\nActive jobs: 0" in status
                        and "Succeeded after" in status and "bundle-smoke-passed" in status):
                    break
                time.sleep(0.05)
            else:
                raise AssertionError("Fixture job did not complete: " + status)

            (directory / "fail").touch()
            request("/trigger", b"")
            deadline = time.monotonic() + 10
            while "Failed: " not in (status := request("/status")):
                assert time.monotonic() < deadline, "Fixture job did not fail: " + status
                time.sleep(0.05)

            # Cancel one job by name. The builder keeps running.
            with zipfile.ZipFile(directory / "app.ipa", "w") as archive:
                archive.writestr("Payload/Fixture App.app/Info.plist", "")
            (directory / "wait").touch()
            request("/trigger", b"")
            events = []
            while not events or events[-1]["event"] != "jobApp":
                assert select.select([worker.stdout], [], [], 10)[0] or events, "Job did not name its app"
                events.append(json.loads(worker.stdout.readline()))
            job = [event["detail"] for event in events if event["event"] == "jobStarted"][-1]
            worker.stdin.write("cancel another-job\ncancel " + job + "\n")
            worker.stdin.flush()
            while events[-1]["event"] != "jobCancelled":
                events.append(json.loads(worker.stdout.readline()))
            assert (directory / "interrupted").exists(), "Signer was not given time to clean up"
            assert "Active jobs: 0" in request("/status")

            worker.stdin.close()
            assert worker.wait(timeout=10) == 0
            events += [json.loads(line) for line in worker.stdout]
            kinds = [event["event"] for event in events]
            assert [e["detail"] for e in events if e["event"] == "contact"] == ["127.0.0.1"], events
            assert kinds[0] == "contact", events  # Requests without the key do not count.
            assert [kind for kind in kinds if kind not in ("queue", "contact")] == \
                ["jobStarted", "jobSucceeded"] * 3 + ["jobStarted", "jobFailed"] + \
                ["jobStarted", "jobApp", "jobCancelled"], events
            assert events[kinds.index("jobApp")]["detail"] == "Fixture App", events
            failure = next(event for event in events if event["event"] == "jobFailed")
            assert failure["detail"] == "Rejected [hidden]", failure
            assert "Traceback" in failure["log"] and "received" not in failure["log"], failure
            jobs = events[kinds.index("jobStarted"):]
            assert [e["detail"] for e in jobs if e["event"] == "queue"] [:4] == ["1", "2", "1", "0"], events
            assert not list(directory.glob("ios-signer*")), "Job directory survived shutdown"
            host, port = address.rsplit(":", 1)
            with socket.socket() as probe:
                assert probe.connect_ex((host, int(port))) != 0, "Worker port survived shutdown"
        finally:
            (directory / "release").touch()
            if worker.poll() is None:
                worker.stdin.close()
                try:
                    worker.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    worker.kill()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        check_worker(Path(temp))
    print("Bundled worker passed authentication, queue, job, and shutdown checks.")
