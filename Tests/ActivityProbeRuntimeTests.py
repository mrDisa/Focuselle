"""Runs only the standalone probe, never Focuselle or its database."""
import json
import pathlib
import selectors
import signal
import subprocess
import time

root = pathlib.Path(__file__).resolve().parents[1]
binary = root / ".build/activity-probe/monitor"
refused = subprocess.run([binary, "--seconds", "1"], capture_output=True, timeout=5)
assert refused.returncode == 2 and not refused.stdout, "Collection requires explicit consent"
process = subprocess.Popen([binary, "--consent", "--seconds", "30"],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
try:
    # Wait for the consent banner so signals cannot arrive before handlers exist.
    selector = selectors.DefaultSelector()
    selector.register(process.stderr, selectors.EVENT_READ)
    deadline = time.monotonic() + 10
    while True:
        assert time.monotonic() < deadline, "Probe startup timed out"
        if selector.select(timeout=0.2):
            line = process.stderr.readline()
            assert line, "Probe exited during startup"
            if "Consented local activity probe" in line:
                break
    selector.close()
    time.sleep(0.3)
    process.send_signal(signal.SIGUSR1)
    time.sleep(0.3)
    process.send_signal(signal.SIGUSR2)
    time.sleep(0.3)
    process.terminate()
    output, diagnostics = process.communicate(timeout=5)
    assert process.returncode == 0, diagnostics
    rows = [json.loads(line) for line in output.splitlines()]
    states = [row["state"]["status"] for row in rows]
    assert len(states) == 3 and states[1] == "paused" and states[0] == states[2], states
    assert rows[1]["state"].get("bundleID") is None
    assert all(row["durationSeconds"] >= 0 for row in rows)
    assert "idle_reads=0" in diagnostics, diagnostics
    print("Passed: runtime consent refusal, pause, resume, SIGTERM cleanup; states=" + str(states))
finally:
    if process.poll() is None:
        process.kill()
        process.wait()
