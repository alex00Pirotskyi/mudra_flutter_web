#!/usr/bin/env python3
"""Configure the separate macOS bridge bundle."""
from pathlib import Path
import plistlib
import re
root = Path(__file__).resolve().parent.parent / "bridge" / "macos"
runner = root / "Runner"
info = runner / "Info.plist"
with info.open("rb") as handle:
    config = plistlib.load(handle)
config["NSBluetoothAlwaysUsageDescription"] = "Mudra Bridge uses Bluetooth to connect your nearby Mudra Band."
config["NSBluetoothPeripheralUsageDescription"] = "Mudra Bridge communicates with your Mudra Band over Bluetooth."
config["CFBundleDisplayName"] = "Mudra Bridge"
with info.open("wb") as handle:
    plistlib.dump(config, handle, sort_keys=False)
for file in ["DebugProfile.entitlements", "Release.entitlements"]:
    path = runner / file
    with path.open("rb") as handle:
        entitlements = plistlib.load(handle)
    entitlements.update({
        "com.apple.security.app-sandbox": True,
        "com.apple.security.device.bluetooth": True,
        "com.apple.security.network.client": True,
    })
    entitlements.pop("keychain-access-groups", None)
    entitlements.pop("com.apple.security.get-task-allow", None)
    with path.open("wb") as handle:
        plistlib.dump(entitlements, handle, sort_keys=False)
appinfo = runner / "Configs" / "AppInfo.xcconfig"
s = appinfo.read_text()
s = re.sub(r"(?m)^PRODUCT_NAME\s*=.*$", "PRODUCT_NAME = Mudra Bridge", s)
s = re.sub(r"(?m)^PRODUCT_BUNDLE_IDENTIFIER\s*=.*$", "PRODUCT_BUNDLE_IDENTIFIER = com.mudra.web.bridge", s)
appinfo.write_text(s)
