#!/usr/bin/env python3
"""Ask the connected iPad about LumaHarbor. Read-only.

Usage:
  ipad-app.py device
      Prints the identifier of the only real iPad that can be reached.
  ipad-app.py state <identifier>
      Prints "open" or "closed", and the installed version. An app that iPadOS
      keeps in the background is open.
"""
import json
import subprocess
import sys
import tempfile

BUNDLE = "org.lumaharbor.LumaHarborPad"


def ask(*command):
    with tempfile.NamedTemporaryFile() as answer:
        subprocess.run(
            ["xcrun", "devicectl", *command, "--json-output", answer.name],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120,
        )
        return json.load(open(answer.name))["result"]


def device():
    found = [
        d["identifier"] for d in ask("list", "devices")["devices"]
        if d["hardwareProperties"].get("deviceType") == "iPad"
        and d["hardwareProperties"].get("reality") == "physical"
        and d["connectionProperties"].get("tunnelState") != "unavailable"
    ]
    if len(found) != 1:
        sys.exit(f"{len(found)} iPads can be reached, not one")
    return found[0]


def state(identifier):
    apps = ask("device", "info", "apps", "--device", identifier)["apps"]
    app = next((a for a in apps if a["bundleIdentifier"] == BUNDLE), None)
    if app is None:
        sys.exit("LumaHarbor is not installed on the iPad")
    folder = app["url"].rstrip("/").split("/")[-2]
    processes = ask("device", "info", "processes", "--device", identifier)["runningProcesses"]
    is_open = any(folder in p.get("executable", "") for p in processes)
    return f"{'open' if is_open else 'closed'} {app['version']} ({app['bundleVersion']})"


try:
    if sys.argv[1:] == ["device"]:
        print(device())
    elif len(sys.argv) == 3 and sys.argv[1] == "state":
        print(state(sys.argv[2]))
    else:
        sys.exit(__doc__)
except (subprocess.SubprocessError, KeyError, ValueError):
    # The message of the original error contains the identifier.
    sys.exit("the iPad did not answer")
