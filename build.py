#!/usr/bin/env python3
"""Build Glimmer (XcodeGen + xcodebuild) and sign it with the saved device profile."""
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import secrets
import shlex
import stat
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parent
PRIVATE = Path(os.environ.get("JM_PRIVATE_DIR", str(ROOT / "private"))).expanduser().resolve()
SIGNING_ROOT = PRIVATE / "ios-signing"
ACTIVE_SIGNING = SIGNING_ROOT / "active.json"
SIGNING = (SIGNING_ROOT / json.loads(ACTIVE_SIGNING.read_text())["directory"]
           if ACTIVE_SIGNING.exists() else SIGNING_ROOT / "default")
BUILD = ROOT / "build"
# Outside Documents: File Provider keeps adding FinderInfo to .app folders there.
DERIVED_DATA = Path(os.environ.get("GLIMMER_DERIVED_DATA",
                                   str(Path.home() / "Library/Caches/Glimmer/DerivedData"))).expanduser()
PRODUCT = "Glimmer"
CONFIGURATION = "Release"


def project_setting(key):
    """Read the version from project.yml so local builds match the release."""
    match = re.search(rf'^\s*{key}:\s*"?([^"\s]+)"?\s*$', (ROOT / "project.yml").read_text(), re.M)
    if not match:
        raise SystemExit(f"project.yml has no {key}")
    return match.group(1)


VERSION = project_setting("MARKETING_VERSION")
BUILD_NUMBER = project_setting("CURRENT_PROJECT_VERSION")
MIN_IOS = "26.0"


def run(args, *, input=None, log=None):
    result = subprocess.run([str(x) for x in args], input=input, capture_output=True)
    if log:
        Path(log).write_bytes(result.stdout + result.stderr)
    if result.returncode:
        # Security commands may contain passwords: never print their arguments.
        raise RuntimeError(f"{Path(str(args[0])).name} failed: "
                           + result.stderr.decode(errors="replace")[-4000:])
    return result.stdout


def certificate_args():
    args = ["openssl", "pkcs12", "-in", SIGNING / "signing.p12",
            "-passin", "file:" + str(SIGNING / "password.txt")]
    probe = subprocess.run([str(x) for x in args] + ["-clcerts", "-nokeys"], capture_output=True)
    return args if probe.returncode == 0 else args + ["-legacy"]


def read_profile():
    raw = run(["openssl", "cms", "-verify", "-inform", "DER", "-in",
               SIGNING / "profile.mobileprovision", "-CAfile", SIGNING / "apple-root.pem",
               "-purpose", "any"])
    profile = plistlib.loads(raw)
    if profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc) <= dt.datetime.now(dt.timezone.utc):
        raise RuntimeError("Provisioning profile has expired.")
    target_device = os.environ.get("JM_DEVICE_UDID")
    if target_device and target_device not in profile.get("ProvisionedDevices", []):
        raise RuntimeError("Provisioning profile does not include the target iPhone.")
    return profile


DEFAULT_BUNDLE_ID = "app.glimmer.reader"


def identity_from_profile(profile):
    ent = profile["Entitlements"]
    team = profile["TeamIdentifier"][0]
    prefix = team + "."
    if not ent["application-identifier"].startswith(prefix):
        raise RuntimeError("Profile App ID and team do not match.")
    bundle_id = ent["application-identifier"][len(prefix):]
    if "*" in bundle_id:
        bundle_id = DEFAULT_BUNDLE_ID
    return team, bundle_id


def build_failure(log):
    lines = [l for l in Path(log).read_text(errors="replace").splitlines() if " error: " in l or l.startswith("error:")]
    return "\n".join(dict.fromkeys(lines).keys()) or Path(log).read_text(errors="replace")[-4000:]


def signing_overrides(simulator):
    if simulator:
        # Let Xcode sign to run locally: it embeds the simulated entitlements
        # (application identifier, keychain access) the Keychain needs.
        return ["CODE_SIGN_IDENTITY=-", "CODE_SIGN_STYLE=Manual", "DEVELOPMENT_TEAM=", "CODE_SIGNING_REQUIRED=NO"]
    # Device builds are signed afterwards by sign_app with the saved profile.
    return ["CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY="]


def compile_app(team, bundle_id, simulator, staging):
    """Generate the Xcode project with XcodeGen and build it with xcodebuild, unsigned.
    Signing happens afterwards in sign_app, exactly as before."""
    output = BUILD / ("simulator" if simulator else "device")
    output.mkdir(parents=True, exist_ok=True)
    run(["xcodegen", "generate", "--spec", ROOT / "project.yml", "--project", ROOT, "--quiet"],
        log=output / "xcodegen.log")
    sdk_name = "iphonesimulator" if simulator else "iphoneos"
    destination = "generic/platform=iOS Simulator" if simulator else "generic/platform=iOS"
    log = output / "compile.log"
    try:
        run(["xcodebuild", "-project", ROOT / "Glimmer.xcodeproj", "-scheme", "Glimmer",
             "-configuration", CONFIGURATION, "-sdk", sdk_name, "-destination", destination,
             "-derivedDataPath", DERIVED_DATA, "build",
             f"PRODUCT_BUNDLE_IDENTIFIER={bundle_id}", f"MARKETING_VERSION={VERSION}",
             f"CURRENT_PROJECT_VERSION={BUILD_NUMBER}", f"IPHONEOS_DEPLOYMENT_TARGET={MIN_IOS}",
             "ARCHS=arm64", "ONLY_ACTIVE_ARCH=NO", *signing_overrides(simulator)],
            log=log)
    except RuntimeError:
        raise RuntimeError("xcodebuild failed:\n" + build_failure(log)) from None
    built = DERIVED_DATA / "Build/Products" / f"{CONFIGURATION}-{sdk_name}" / f"{PRODUCT}.app"
    app = staging / f"Payload/{PRODUCT}.app"
    if app.exists():
        shutil.rmtree(app)
    app.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(built, app, symlinks=True)
    shutil.copyfile(ROOT / "LICENSE", app / "JM-Boom-LICENSE.txt")
    if simulator:
        return app, None
    signing_entitlements = {
        "application-identifier": team + "." + bundle_id,
        "com.apple.developer.team-identifier": team,
        "keychain-access-groups": [team + "." + bundle_id],
        "get-task-allow": False,
    }
    entitlement_path = output / "entitlements.plist"
    entitlement_path.write_bytes(plistlib.dumps(signing_entitlements))
    shutil.copyfile(SIGNING / "profile.mobileprovision", app / "embedded.mobileprovision")
    return app, entitlement_path


def sign_app(app, entitlements, simulator):
    if simulator:
        run(["codesign", "--force", "--sign", "-", "--preserve-metadata=entitlements", app])
        return
    keychain = app.parent.parent / "signing-temp.keychain-db"
    password = secrets.token_urlsafe(32)
    if keychain.exists():
        raise RuntimeError("A previous temporary keychain remains; inspect it before retrying.")
    cert = run(certificate_args() + ["-clcerts", "-nokeys"])
    certificate_hash = hashlib.sha1(run(["openssl", "x509", "-outform", "DER"], input=cert)).hexdigest().upper()
    compatible_p12 = BUILD / "signing-compatible-temp.p12"
    original_search_list = shlex.split(run(["security", "list-keychains", "-d", "user"]).decode())
    search_list_changed = False
    try:
        # macOS Security rejects some PBES2/SHA-256 PKCS#12 files. Rewrap the
        # same identity with Apple-compatible algorithms and a random password.
        pem = run(certificate_args() + ["-noenc"])
        pem_path = BUILD / "signing-identity-temp.pem"
        try:
            pem_path.write_bytes(pem)
            run(["openssl", "pkcs12", "-export", "-in", pem_path,
                 "-keypbe", "PBE-SHA1-3DES", "-certpbe", "PBE-SHA1-3DES", "-macalg", "sha1",
                 "-passout", "stdin", "-out", compatible_p12], input=password.encode() + b"\n")
        finally:
            pem_path.unlink(missing_ok=True)
        run(["security", "create-keychain", "-p", password, keychain])
        run(["security", "unlock-keychain", "-p", password, keychain])
        run(["security", "set-keychain-settings", "-lut", "3600", keychain])
        run(["security", "import", compatible_p12, "-k", keychain,
             "-P", password, "-T", "/usr/bin/codesign"])
        run(["security", "import", SIGNING / "wwdr-g3.der", "-k", keychain])
        run(["security", "import", SIGNING / "apple-root.der", "-k", keychain])
        run(["security", "list-keychains", "-d", "user", "-s", keychain, *original_search_list])
        search_list_changed = True
        run(["security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:",
             "-s", "-k", password, keychain])
        run(["security", "find-identity", "-v", "-p", "codesigning", keychain], log=BUILD / "device/identity.log")
        run(["security", "verify-cert", "-c", SIGNING / "signing-leaf.pem",
             "-c", SIGNING / "wwdr-g3.pem", "-p", "codeSign"], log=BUILD / "device/chain.log")
        run(["codesign", "--force", "--sign", certificate_hash, "--keychain", keychain,
             "--timestamp=none", "--generate-entitlement-der", "--entitlements", entitlements, app],
            log=BUILD / "device/signing.log")
    finally:
        compatible_p12.unlink(missing_ok=True)
        if search_list_changed:
            run(["security", "list-keychains", "-d", "user", "-s", *original_search_list])
        if keychain.exists():
            run(["security", "delete-keychain", keychain])
    run(["codesign", "--verify", "--strict", "--verbose=2", app], log=BUILD / "device/verify.log")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--simulator", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    BUILD.mkdir(parents=True, exist_ok=True)
    if args.simulator:
        # Simulator builds are ad-hoc signed and need no signing material.
        team, bundle_id = None, DEFAULT_BUNDLE_ID
    else:
        profile = read_profile()
        run(["openssl", "x509", "-in", SIGNING / "signing-leaf.pem", "-checkend", "0", "-noout"])
        cert = run(certificate_args() + ["-clcerts", "-nokeys"])
        leaf = run(["openssl", "x509", "-outform", "DER"], input=cert)
        if leaf not in profile["DeveloperCertificates"]:
            raise RuntimeError("Signing certificate does not match the profile.")
        team, bundle_id = identity_from_profile(profile)
    # Documents is managed by File Provider, which continually adds FinderInfo
    # to .app folders. Compile and sign outside that managed directory.
    staging = Path(tempfile.mkdtemp(prefix="glimmer-", dir="/private/tmp"))
    try:
        app, entitlements = compile_app(team, bundle_id, args.simulator, staging)
        run(["xattr", "-cr", app])
        sign_app(app, entitlements, args.simulator)
        if args.simulator:
            (BUILD / "simulator-app-path.txt").write_text(str(app), encoding="utf-8")
            print("Simulator app:", app)
        else:
            ipa = BUILD / f"Glimmer-{VERSION}.ipa"
            with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as archive:
                for path in sorted(app.rglob("*")):
                    if path.is_file():
                        item = zipfile.ZipInfo.from_file(path, path.relative_to(app.parent.parent))
                        mode = 0o755 if path == app / PRODUCT else 0o644
                        item.external_attr = (stat.S_IFREG | mode) << 16
                        archive.writestr(item, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
            print("Signed IPA:", ipa)
    finally:
        if not args.simulator:
            shutil.rmtree(staging)


if __name__ == "__main__":
    main()
