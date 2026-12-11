#!/usr/bin/env python3
"""App Store Connect helpers for the TestFlight workflow (installed by Dev_deploy_setup).

  asc.py next-build --bundle-id ID --version 1.2.0
      Print the next build number for that version. App Store Connect, not this repo, knows
      every build number it has accepted (including ones uploaded by hand from Xcode), so ask it.
      Prints 1 when the app or the version doesn't exist yet.

  asc.py ensure-app --bundle-id ID --name "My App"
      Register the bundle ID with the Apple Developer portal if it isn't registered yet, then
      report whether App Store Connect has an app record for it. Exit 0 when the app exists,
      3 when it doesn't (the API can't create app records; the workflow does that with fastlane
      when it has an Apple ID session, or asks you to make it by hand).

  asc.py ensure-identifiers --settings build-settings.json --plan portal-plan.json
      Set up the identifiers of every app and extension target the scheme builds, from the
      output of `xcodebuild -showBuildSettings -json`: register each missing bundle ID, then
      enable on it every capability its entitlements file uses that the API can enable (App
      Groups, Push, iCloud, Associated Domains, ...). Nothing is ever disabled or deleted, so
      it's safe to run on every build. The API has no endpoints for App Group or iCloud
      container identifiers, so the groups and containers each bundle ID needs are written to
      --plan for portal_identifiers.rb, which does that part with an Apple ID session.

Authenticates with the API key in ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the .p8 file).
Stdlib only: `openssl` signs the token and `urllib` makes the calls.
"""

import argparse
import base64
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"
APP_MISSING = 3


def b64u(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_jose(der: bytes, size: int = 32) -> bytes:
    """ECDSA signature from DER (what openssl emits) to the raw r||s form JWS wants."""
    if not der or der[0] != 0x30:
        raise ValueError("signature is not a DER sequence")
    i = 2 + (der[1] & 0x7F) if der[1] & 0x80 else 2
    out = b""
    for _ in range(2):
        if der[i] != 0x02:
            raise ValueError("expected a DER integer in the signature")
        length = der[i + 1]
        value = der[i + 2 : i + 2 + length].lstrip(b"\x00")
        out += value.rjust(size, b"\x00")
        i += 2 + length
    return out


def make_token() -> str:
    header = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    now = int(time.time())
    payload = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}
    signing_input = "{}.{}".format(
        b64u(json.dumps(header, separators=(",", ":")).encode()),
        b64u(json.dumps(payload, separators=(",", ":")).encode()),
    )
    result = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", os.environ["ASC_KEY_PATH"]],
        input=signing_input.encode(), capture_output=True,
    )
    if result.returncode != 0:
        sys.exit("openssl could not sign the token: " + result.stderr.decode().strip())
    return "{}.{}".format(signing_input, b64u(der_to_jose(result.stdout)))


def call(method: str, path: str, token: str, body=None, ok_codes=()) -> dict:
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(
        API + path, data=data, method=method,
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")[:400]
        if error.code in ok_codes:
            return {"error": error.code, "detail": detail}
        sys.exit("App Store Connect returned {} for {} {}\n{}".format(error.code, method, path, detail))


def find_app(bundle_id: str, token: str):
    apps = call("GET", "/apps?filter[bundleId]={}&limit=1".format(urllib.parse.quote(bundle_id)), token)
    return apps["data"][0] if apps.get("data") else None


def next_build(args) -> int:
    token = make_token()
    app = find_app(args.bundle_id, token)
    if not app:
        print("No app for {} yet: starting at 1".format(args.bundle_id), file=sys.stderr)
        print(1)
        return 0
    builds = call("GET", "/builds?filter[app]={}&filter[preReleaseVersion.version]={}&limit=200".format(
        app["id"], urllib.parse.quote(args.version)), token)
    # Build numbers are strings; skip ones that aren't whole numbers rather than guess.
    seen = [int(v) for v in ((b.get("attributes") or {}).get("version") or "" for b in builds.get("data", []))
            if v.isdigit()]
    highest = max(seen) if seen else 0
    print("Version {}: highest existing build is {}".format(args.version, highest or "none"), file=sys.stderr)
    print(highest + 1)
    return 0


def ensure_app(args) -> int:
    token = make_token()
    found = call("GET", "/bundleIds?filter[identifier]={}&limit=200".format(urllib.parse.quote(args.bundle_id)), token)
    # The filter is a prefix match, so check for the exact identifier.
    if any((b.get("attributes") or {}).get("identifier") == args.bundle_id for b in found.get("data", [])):
        print("Bundle ID {} is registered".format(args.bundle_id), file=sys.stderr)
    else:
        name = re.sub(r"[^A-Za-z0-9 ]", " ", args.name).strip() or "App"
        call("POST", "/bundleIds", token, {"data": {"type": "bundleIds", "attributes": {
            "identifier": args.bundle_id, "name": name, "platform": "IOS"}}})
        print("Registered bundle ID {}".format(args.bundle_id), file=sys.stderr)
    if find_app(args.bundle_id, token):
        print("App Store Connect has an app for {}".format(args.bundle_id), file=sys.stderr)
        return 0
    print("App Store Connect has no app for {}".format(args.bundle_id), file=sys.stderr)
    return APP_MISSING


# Entitlement keys → the App ID capability the App Store Connect API enables for them
# (CapabilityType in Apple's OpenAPI spec). Keys not listed here either need nothing on the App
# ID (keychain-access-groups, for one) or can't be set with the API; those are reported.
CAPABILITIES = {
    "com.apple.security.application-groups": "APP_GROUPS",
    "aps-environment": "PUSH_NOTIFICATIONS",
    "com.apple.developer.aps-environment": "PUSH_NOTIFICATIONS",
    "com.apple.developer.icloud-container-identifiers": "ICLOUD",
    "com.apple.developer.icloud-services": "ICLOUD",
    "com.apple.developer.ubiquity-kvstore-identifier": "ICLOUD",
    "com.apple.developer.ubiquity-container-identifiers": "ICLOUD",
    "com.apple.developer.associated-domains": "ASSOCIATED_DOMAINS",
    "com.apple.developer.healthkit": "HEALTHKIT",
    "com.apple.developer.homekit": "HOMEKIT",
    "com.apple.developer.networking.networkextension": "NETWORK_EXTENSIONS",
    "com.apple.developer.networking.vpn.api": "PERSONAL_VPN",
    "com.apple.developer.networking.multipath": "MULTIPATH",
    "com.apple.developer.networking.HotspotConfiguration": "HOT_SPOT",
    "com.apple.developer.networking.wifi-info": "ACCESS_WIFI_INFORMATION",
    "com.apple.developer.networking.custom-protocol": "NETWORK_CUSTOM_PROTOCOL",
    "com.apple.developer.siri": "SIRIKIT",
    "com.apple.developer.nfc.readersession.formats": "NFC_TAG_READING",
    "com.apple.developer.ClassKit-environment": "CLASSKIT",
    "com.apple.developer.authentication-services.autofill-credential-provider": "AUTOFILL_CREDENTIAL_PROVIDER",
    "com.apple.developer.applesignin": "APPLE_ID_AUTH",
    "com.apple.developer.default-data-protection": "DATA_PROTECTION",
    "com.apple.developer.in-app-payments": "APPLE_PAY",
    "com.apple.developer.pass-type-identifiers": "WALLET",
    "com.apple.external-accessory.wireless-configuration": "WIRELESS_ACCESSORY_CONFIGURATION",
    "inter-app-audio": "INTER_APP_AUDIO",
    "com.apple.developer.game-center": "GAME_CENTER",
    "com.apple.developer.coremedia.hls.low-latency": "COREMEDIA_HLS_LOW_LATENCY",
    "com.apple.developer.user-management": "USER_MANAGEMENT",
    "com.apple.developer.system-extension.install": "SYSTEM_EXTENSION_INSTALL",
}
# Entitlements that need nothing on the App ID, so they're not reported as skipped.
NO_CAPABILITY = {
    "keychain-access-groups", "get-task-allow", "application-identifier",
    "com.apple.developer.team-identifier", "beta-reports-active",
    "com.apple.security.app-sandbox", "com.apple.security.network.client",
    "com.apple.security.network.server", "com.apple.security.files.user-selected.read-only",
    "com.apple.security.files.user-selected.read-write", "com.apple.developer.kernel.increased-memory-limit",
}
DATA_PROTECTION_LEVELS = {
    "NSFileProtectionComplete": "COMPLETE_PROTECTION",
    "NSFileProtectionCompleteUnlessOpen": "PROTECTED_UNLESS_OPEN",
    "NSFileProtectionCompleteUntilFirstUserAuthentication": "PROTECTED_UNTIL_FIRST_USER_AUTH",
}
SIGNED_BUNDLES = {"app", "appex"}


def expand(value: str, settings: dict) -> str:
    """Expand $(NAME), ${NAME} and $(NAME:modifier) from a target's build settings."""
    def sub(match):
        name, _, modifier = (match.group(1) or match.group(2)).partition(":")
        if name not in settings:
            return match.group(0)
        out = str(settings[name])
        if modifier == "rfc1034identifier":
            out = re.sub(r"[^A-Za-z0-9.-]", "-", out)
        elif modifier == "lower":
            out = out.lower()
        return out
    for _ in range(5):  # settings can refer to other settings
        new = re.sub(r"\$\(([^)]+)\)|\$\{([^}]+)\}", sub, value)
        if new == value:
            break
        value = new
    return value


def capability_settings(capability: str, value):
    """The settings a few capabilities need when they're enabled (same as fastlane produce)."""
    option = None
    if capability == "ICLOUD":
        key, option = "ICLOUD_VERSION", "XCODE_6"
    elif capability == "APPLE_ID_AUTH":
        key, option = "APPLE_ID_AUTH_APP_CONSENT", "PRIMARY_APP_CONSENT"
    elif capability == "DATA_PROTECTION":
        key, option = "DATA_PROTECTION_PERMISSION_LEVEL", DATA_PROTECTION_LEVELS.get(str(value), "COMPLETE_PROTECTION")
    return [{"key": key, "options": [{"key": option}]}] if option else None


def read_targets(settings_path: str):
    """The signed app and extension targets in `xcodebuild -showBuildSettings -json` output."""
    import plistlib
    targets, seen = [], set()
    for entry in json.load(open(settings_path)):
        bs = entry.get("buildSettings") or {}
        bundle = bs.get("PRODUCT_BUNDLE_IDENTIFIER", "")
        if bs.get("WRAPPER_EXTENSION") not in SIGNED_BUNDLES or not bundle or bundle in seen:
            continue
        if "$" in bundle or "*" in bundle:
            print("::warning::Skipping target {}: bundle ID {} isn't a plain identifier".format(entry.get("target"), bundle))
            continue
        seen.add(bundle)
        entitlements, path = {}, bs.get("CODE_SIGN_ENTITLEMENTS", "")
        if path:
            path = expand(path, bs)
            if not os.path.isabs(path):
                path = os.path.join(bs.get("SRCROOT", "."), path)
            try:
                with open(path, "rb") as handle:
                    entitlements = plistlib.load(handle)
            except (OSError, plistlib.InvalidFileException) as error:
                print("::warning::Couldn't read entitlements {} for {}: {}".format(path, bundle, error))
        platform = "MAC_OS" if bs.get("PLATFORM_NAME", bs.get("SDKROOT", "")).startswith("macosx") else "IOS"
        targets.append({
            "target": entry.get("target", bundle), "bundle_id": bundle, "platform": platform,
            "name": bs.get("PRODUCT_NAME") or entry.get("target") or bundle,
            "entitlements": entitlements, "settings": bs,
        })
    return targets


def list_identifiers(entitlements: dict, key: str, settings: dict):
    values = entitlements.get(key) or []
    if isinstance(values, str):
        values = [values]
    out = []
    for value in values:
        value = expand(str(value), settings)
        if "$" in value:
            print("::warning::Can't resolve {} in {}; set it up by hand".format(value, key))
        else:
            out.append(value)
    return out


def find_bundle_id(identifier: str, token: str):
    found = call("GET", "/bundleIds?filter[identifier]={}&limit=200".format(urllib.parse.quote(identifier)), token)
    # The filter is a prefix match, so check for the exact identifier.
    return next((b for b in found.get("data", []) if (b.get("attributes") or {}).get("identifier") == identifier), None)


def ensure_identifiers(args) -> int:
    targets = read_targets(args.settings)
    if not targets:
        print("No signed app or extension targets in the build settings", file=sys.stderr)
    token = make_token()
    plan, report = [], []
    for t in targets:
        bundle_id = t["bundle_id"]
        resource = find_bundle_id(bundle_id, token)
        if resource:
            line = "{}: registered".format(bundle_id)
        else:
            name = re.sub(r"[^A-Za-z0-9 ]", " ", "{} {}".format(args.app_name or "", t["name"])).strip() or "App"
            name = re.sub(r" +", " ", name)[:64]
            resource = call("POST", "/bundleIds", token, {"data": {"type": "bundleIds", "attributes": {
                "identifier": bundle_id, "name": name, "platform": t["platform"]}}})["data"]
            line = "{}: **registered now**".format(bundle_id)
        # No limit parameter: App Store Connect answers 400 PARAMETER_ERROR.ILLEGAL to one here.
        have = call("GET", "/bundleIds/{}/bundleIdCapabilities".format(resource["id"]), token)
        enabled = {(c.get("attributes") or {}).get("capabilityType") for c in have.get("data", [])}
        wanted, skipped = {}, []
        for key, value in t["entitlements"].items():
            if value in (False, None, "", [], {}):
                continue  # an empty or switched-off entitlement needs nothing
            capability = CAPABILITIES.get(key)
            if capability:
                wanted.setdefault(capability, value)
            elif key not in NO_CAPABILITY:
                skipped.append(key)
        added = []
        for capability in sorted(wanted):
            if capability in enabled:
                continue
            attributes = {"capabilityType": capability}
            settings = capability_settings(capability, wanted[capability])
            if settings:
                attributes["settings"] = settings
            result = call("POST", "/bundleIdCapabilities", token, {"data": {
                "type": "bundleIdCapabilities", "attributes": attributes,
                "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": resource["id"]}}}}},
                ok_codes=(400, 403, 404, 409, 422))
            if result.get("error"):
                print("::warning::Couldn't enable {} on {}: App Store Connect returned {}: {}".format(
                    capability, bundle_id, result["error"], result["detail"][:200]))
            else:
                added.append(capability)
        if added:
            line += "; enabled " + ", ".join(added)
        on = sorted(enabled | set(added))
        if on:
            line += " (capabilities on: {})".format(", ".join(c for c in on if c))
        if skipped:
            line += "; not set by the API: " + ", ".join(sorted(skipped))
        report.append(line)
        print(line.replace("**", ""), file=sys.stderr)
        groups = list_identifiers(t["entitlements"], "com.apple.security.application-groups", t["settings"])
        containers = list_identifiers(t["entitlements"], "com.apple.developer.icloud-container-identifiers", t["settings"])
        if groups or containers:
            plan.append({"bundle_id": bundle_id, "groups": groups, "icloud_containers": containers})
    if args.plan:
        with open(args.plan, "w") as handle:
            json.dump(plan, handle, indent=2)
    if args.summary:
        with open(args.summary, "a") as handle:
            handle.write("### Identifiers\n\n" + "".join("- {}\n".format(line) for line in report) + "\n")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("next-build")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--version", required=True)
    p.set_defaults(func=next_build)
    p = sub.add_parser("ensure-app")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--name", required=True)
    p.set_defaults(func=ensure_app)
    p = sub.add_parser("ensure-identifiers")
    p.add_argument("--settings", required=True, help="xcodebuild -showBuildSettings -json output")
    p.add_argument("--plan", help="write the App Groups / iCloud containers each bundle ID needs here")
    p.add_argument("--summary", help="append a Markdown report here (the step summary)")
    p.add_argument("--app-name", default="", help="prefix for the names of new bundle IDs")
    p.set_defaults(func=ensure_identifiers)
    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
