#!/usr/bin/env python3
"""Writes assets/firebase/firebase.json, the app's Firebase settings, from
the two files Firebase gives you (docs/push.md):

    android/app/google-services.json
    ios/Runner/GoogleService-Info.plist

None of these three files is committed (they're in .gitignore). Without
firebase.json the app builds and runs, just without push notifications.

Run from the repository's top folder: python3 tool/firebase_config.py
"""
import json
import os
import plistlib
import sys

ANDROID = "android/app/google-services.json"
IOS = "ios/Runner/GoogleService-Info.plist"
OUT = "assets/firebase/firebase.json"
ANDROID_PACKAGE = "com.ircage.app"

out = {}
if os.path.exists(ANDROID):
    g = json.load(open(ANDROID))
    client = next(
        (c for c in g["client"]
         if c["client_info"]["android_client_info"]["package_name"] == ANDROID_PACKAGE),
        None,
    )
    if client is None:
        sys.exit(f"{ANDROID} has no app for {ANDROID_PACKAGE}")
    out["android"] = {
        "apiKey": client["api_key"][0]["current_key"],
        "appId": client["client_info"]["mobilesdk_app_id"],
        "messagingSenderId": g["project_info"]["project_number"],
        "projectId": g["project_info"]["project_id"],
    }
if os.path.exists(IOS):
    p = plistlib.load(open(IOS, "rb"))
    out["ios"] = {
        "apiKey": p["API_KEY"],
        "appId": p["GOOGLE_APP_ID"],
        "messagingSenderId": p["GCM_SENDER_ID"],
        "projectId": p["PROJECT_ID"],
        "iosBundleId": p["BUNDLE_ID"],
    }
if not out:
    sys.exit(f"Neither {ANDROID} nor {IOS} is there")
with open(OUT, "w") as f:
    json.dump(out, f, indent=2)
    f.write("\n")
print(f"Wrote {OUT} ({', '.join(out)})")
