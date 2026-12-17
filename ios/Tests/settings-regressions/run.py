#!/usr/bin/env python3
"""Exercise the production settings load state without compiling SwiftUI."""

from pathlib import Path
import subprocess
import tempfile

directory = Path(__file__).resolve().parent
state = (directory.parents[1] / "../TrackerKit/Models/SettingsLoadState.swift").read_text()

with tempfile.TemporaryDirectory(prefix="tracker-settings-regressions-", dir="/tmp") as temporary:
    temporary = Path(temporary)
    source = temporary / "SettingsRegressions.swift"
    source.write_text(state + "\n" + (directory / "Probe.swift").read_text())
    binary = temporary / "settings-regressions"
    subprocess.run([
        "xcrun", "swiftc", "-swift-version", "6", "-parse-as-library",
        "-module-cache-path", str(temporary / "module-cache"),
        str(source), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True)
