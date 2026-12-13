#!/usr/bin/env bash
# Build both release artifacts:
#   DefenseClawMac-<ver>.zip — app plus its administrator lifecycle helper
#     (no runtime replacement payload; also the self-update asset), and
#   DefenseClawMac-<ver>.dmg — the unified installer whose app embeds the
#     latest DefenseClaw runtime release as an install payload
#     (Contents/Resources/RuntimePayload).
# Both signed + notarized + stapled (three notary submissions).
#
# See docs/UNIFIED_INSTALLER_PLAN.md. Publishes nothing — artifacts land in
# build/unified/out/.
#
# Env overrides:
#   RUNTIME_TAG=1.0.0    pin the runtime release (default: latest)
#   SKIP_NOTARIZE=1      skip notarization/stapling/spctl (iteration builds)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_ROOT/scripts/lib/gateway_signing.sh"
source "$REPO_ROOT/scripts/lib/gateway_admin_signing.sh"
RUNTIME_REPO="cisco-ai-defense/defenseclaw"
IDENTITY="Developer ID Application: Keith OBrien (9R236BB67S)"
TEAM_ID="9R236BB67S"
NOTARY_PROFILE="${NOTARY_PROFILE:-notarytool}"
ARCH="arm64"
APP_NAME="DefenseClawMac"

WORK="$REPO_ROOT/build/unified"
RUNTIME_DIR="$WORK/runtime"
# Un-notarized iteration builds must never share the publishable directory —
# the artifacts are byte-identically named, and one mixed-up upload would ship
# a Gatekeeper-rejected app to every new install.
if [[ "${SKIP_NOTARIZE:-0}" == "1" ]]; then
    OUT="$WORK/out-unnotarized"
else
    OUT="$WORK/out"
fi

step() { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# macOS may attach com.apple.provenance while exported binaries are still being
# assembled. If that cached metadata predates the final Developer ID signature,
# an otherwise byte-valid app can fail verification after a ZIP round trip.
# Remove only that cache; notarization tickets and other extended attributes
# remain intact.
strip_stale_provenance() {
    xattr -rd com.apple.provenance "$1" 2>/dev/null || true
}

# Existing app versions require the self-update ZIP to contain exactly one
# top-level app bundle. Keep this check beside packaging so a release cannot
# publish an archive the installed updater will reject.
validate_self_update_zip() {
    local archive="$1" expected_root="$2"
    python3 - "$archive" "$expected_root" <<'PYEOF'
from pathlib import PurePosixPath
import stat
import sys
import zipfile

archive, expected_root = sys.argv[1:]
with zipfile.ZipFile(archive) as bundle:
    entries = bundle.infolist()

if not entries:
    raise SystemExit("self-update archive is empty")

roots = set()
for entry in entries:
    name = entry.filename
    path = PurePosixPath(name)
    if not name or name.startswith(("/", "~")) or ".." in path.parts:
        raise SystemExit(f"unsafe self-update archive path: {name!r}")
    roots.add(path.parts[0])

    file_type = stat.S_IFMT(entry.external_attr >> 16)
    if file_type not in (0, stat.S_IFREG, stat.S_IFDIR):
        raise SystemExit(f"unsupported self-update archive entry: {name}")

if roots != {expected_root}:
    rendered = ", ".join(sorted(roots))
    raise SystemExit(
        f"self-update archive must contain only {expected_root}; found: {rendered}"
    )
PYEOF
}

# notarytool's exit code on an Invalid verdict is not reliable across
# versions — require an explicit "status: Accepted" in the output.
notarize() {
    local artifact="$1" out
    out="$(xcrun notarytool submit "$artifact" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || {
        printf '%s\n' "$out" >&2
        die "notarytool submit failed for $artifact"
    }
    printf '%s\n' "$out"
    grep -q "status: Accepted" <<< "$out" || die "notarization NOT accepted for $artifact (see log above; run 'xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE')"
}

command -v gh >/dev/null || die "gh CLI is required"
command -v cosign >/dev/null || die "cosign is required (brew install cosign) — checksums.txt provenance is verified fail-closed"
command -v git >/dev/null || die "git is required to verify the signed runtime source tree"
command -v python3 >/dev/null || die "python3 is required"
command -v uv >/dev/null || die "uv is required to produce the hash-locked runtime dependency set"
command -v xattr >/dev/null || die "xattr is required to clear stale macOS provenance metadata"

rm -rf "$WORK"
mkdir -p "$RUNTIME_DIR" "$OUT"

# ── 1. Resolve + download the runtime release ────────────────────────────────
RUNTIME_TAG="${RUNTIME_TAG:-$(gh release view --repo "$RUNTIME_REPO" --json tagName -q .tagName)}"
[[ -n "$RUNTIME_TAG" ]] || die "could not resolve latest $RUNTIME_REPO release tag"
RUNTIME_VERSION="${RUNTIME_TAG#v}"
# 0.8.11 adds an ACP binary to the installation transaction. Do not produce a
# signed app that silently omits a required part of a newer runtime payload.
python3 - "$RUNTIME_VERSION" <<'ACP_PROTOCOL_CHECK'
import re
import sys

version = sys.argv[1]
if re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", version) is None:
    raise SystemExit("Unsupported runtime release version; a canonical major.minor.patch version is required.")
if (0, 8, 11) <= tuple(map(int, version.split("."))) < (1, 0, 0) or int(version.split(".")[0]) > 1:
    raise SystemExit("Unsupported ACP runtime payload: DefenseClaw 0.8.11 or newer requires ACP installer support before packaging.")
ACP_PROTOCOL_CHECK
step "Runtime release: $RUNTIME_TAG"

FLAT_RUNTIME=0
if [[ "$RUNTIME_VERSION" == 1.* ]]; then
    FLAT_RUNTIME=1
    step "Preparing signed flat runtime (gateway, ACP, wheel and published dependency lock)"
    python3 "$REPO_ROOT/scripts/prepare_flat_runtime.py" "$RUNTIME_VERSION" "$RUNTIME_DIR"
    GATEWAY="$RUNTIME_DIR/prepared-payload/defenseclaw-gateway"
    GATEWAY_SIGNED_SHA="$(shasum -a 256 "$GATEWAY" | awk '{print $1}')"
else

# DefenseClaw 0.8.4+ deliberately publishes refusal bytes under the legacy
# wheel/gateway names. Only the protocol-2 artifacts selected by the signed
# upgrade policy contain installable runtime bytes.
PROTECTED_GATEWAY="$RUNTIME_DIR/defenseclaw_${RUNTIME_VERSION}_protocol2_darwin_${ARCH}.dcgateway"
WHEEL="$RUNTIME_DIR/defenseclaw-${RUNTIME_VERSION}-2-py3-none-any.dcwheel"
UPGRADE_MANIFEST="$RUNTIME_DIR/upgrade-manifest.json"
RELEASE_PROVENANCE="$RUNTIME_DIR/release-provenance.json"
RELEASE_SOURCE_MAP="$RUNTIME_DIR/release-source-map.json"
RUNTIME_ATTESTATION="$RUNTIME_DIR/runtime-candidate-checksums.txt"
gh release download "$RUNTIME_TAG" --repo "$RUNTIME_REPO" --dir "$RUNTIME_DIR" \
    --pattern "$(basename "$PROTECTED_GATEWAY")" \
    --pattern "$(basename "$WHEEL")" \
    --pattern "upgrade-manifest.json" \
    --pattern "release-provenance.json" \
    --pattern "release-source-map.json" \
    --pattern "checksums.txt" \
    --pattern "checksums.txt.sig" \
    --pattern "checksums.txt.pem"

[[ -f "$PROTECTED_GATEWAY" && -f "$WHEEL" && -f "$UPGRADE_MANIFEST" \
   && -f "$RELEASE_PROVENANCE" && -f "$RELEASE_SOURCE_MAP" ]] \
    || die "release $RUNTIME_TAG did not provide its protected runtime, policy, and source provenance"
for f in checksums.txt checksums.txt.sig checksums.txt.pem; do
    [[ -f "$RUNTIME_DIR/$f" ]] || die "release is missing $f — refusing to trust unsigned/unverifiable checksums"
done

# ── 2. Verify provenance (fail closed) ───────────────────────────────────────
# Mirrors the runtime's own cmd_upgrade.py::_verify_checksums_sigstore, but
# strict: this is a build pipeline, not an end-user install.
step "Verifying checksums.txt Sigstore signature (cosign)"
cosign verify-blob \
    --certificate "$RUNTIME_DIR/checksums.txt.pem" \
    --signature "$RUNTIME_DIR/checksums.txt.sig" \
    --certificate-identity "https://github.com/${RUNTIME_REPO}/.github/workflows/release.yaml@refs/heads/main" \
    --certificate-oidc-issuer "https://token.actions.githubusercontent.com" \
    "$RUNTIME_DIR/checksums.txt" \
    || die "Sigstore verification of checksums.txt FAILED"

verify_sha256() {
    local file="$1" name expected actual
    name="$(basename "$file")"
    # checksums.txt lines: "<hash>  <name>" (optionally "*<name>" binary marker)
    expected="$(awk -v f="$name" '{ n=$NF; sub(/^\*/, "", n); if (n==f) print $1 }' "$RUNTIME_DIR/checksums.txt")"
    [[ -n "$expected" ]] || die "no checksum entry for $name in checksums.txt"
    [[ "$(printf '%s' "$expected" | wc -l)" -eq 0 ]] || die "multiple checksum entries for $name"
    actual="$(shasum -a 256 "$file" | awk '{print $1}')"
    [[ "$expected" == "$actual" ]] || die "sha256 mismatch for $name: expected $expected got $actual"
    printf '    ok  %s  %s\n' "$actual" "$name"
}
step "Verifying artifact checksums"
verify_sha256 "$PROTECTED_GATEWAY"
verify_sha256 "$WHEEL"
verify_sha256 "$UPGRADE_MANIFEST"
verify_sha256 "$RELEASE_PROVENANCE"
verify_sha256 "$RELEASE_SOURCE_MAP"
WHEEL_SHA="$(shasum -a 256 "$WHEEL" | awk '{print $1}')"

# Bind every source-derived input to the immutable commit authenticated by the
# signed release provenance. Tags are convenient selectors, but mutable Git
# refs are not a sufficient trust boundary for a release build.
SOURCE_BINDING="$(python3 - "$RELEASE_PROVENANCE" "$RELEASE_SOURCE_MAP" "$RUNTIME_VERSION" <<'PYEOF'
import hashlib
import json
from pathlib import Path
import re
import sys

provenance_path, source_map_path = map(Path, sys.argv[1:3])
version = sys.argv[3]
provenance = json.loads(provenance_path.read_text(encoding="utf-8"))
source_map_bytes = source_map_path.read_bytes()
source_map = json.loads(source_map_bytes)

if provenance.get("schema_version") != 1 or source_map.get("schema_version") != 1:
    raise SystemExit("unsupported release provenance schema")
if provenance.get("release_version") != version or source_map.get("release_version") != version:
    raise SystemExit("release provenance version does not match the selected runtime")

source_commit = provenance.get("source_commit")
if not isinstance(source_commit, str) or re.fullmatch(r"[0-9a-f]{40}", source_commit) is None:
    raise SystemExit("release provenance has no valid immutable source commit")
source_tree = provenance.get("source_tree")
if not isinstance(source_tree, str) or re.fullmatch(r"[0-9a-f]{40}", source_tree) is None:
    raise SystemExit("release provenance has no valid source tree")
for key in ("source_commit", "source_tree", "policy_commit", "policy_tree"):
    if source_map.get(key) != provenance.get(key):
        raise SystemExit(f"release source map disagrees with provenance for {key}")

expected_map_sha = provenance.get("release_source_map_sha256")
actual_map_sha = hashlib.sha256(source_map_bytes).hexdigest()
if expected_map_sha != actual_map_sha:
    raise SystemExit("release source map hash does not match signed provenance")

for document in (provenance, source_map):
    identity = document.get("source_install_identity")
    if not isinstance(identity, dict) or identity.get("source_release") != version:
        raise SystemExit("release source identity does not match the selected runtime")
    if identity.get("runtime_config_version") != 8:
        raise SystemExit("unsupported DefenseClaw runtime config version")

print(source_commit, source_tree)
PYEOF
)"
read -r SOURCE_COMMIT SOURCE_TREE <<< "$SOURCE_BINDING"
[[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ && "$SOURCE_TREE" =~ ^[0-9a-f]{40}$ ]] \
    || die "release provenance did not yield a valid source commit and tree"
printf '    source commit  %s\n' "$SOURCE_COMMIT"
printf '    source tree    %s\n' "$SOURCE_TREE"

# The public, release-workflow-signed checksum manifest is the candidate
# attestation available to downstream packagers. Preserve the authenticated
# bytes under the name expected by the runtime installer.
cp "$RUNTIME_DIR/checksums.txt" "$RUNTIME_ATTESTATION"

# Validate the complete schema-2 policy before decoding either protected
# artifact, then extract only the regular gateway binary from the authenticated
# archive. The protected wheel remains protected in RuntimePayload.
step "Validating schema-2 runtime policy and protected artifacts"
GATEWAY="$RUNTIME_DIR/defenseclaw-gateway"
DECODED_WHEEL="$RUNTIME_DIR/defenseclaw-${RUNTIME_VERSION}-py3-none-any.whl"
python3 - "$UPGRADE_MANIFEST" "$RUNTIME_ATTESTATION" "$PROTECTED_GATEWAY" "$WHEEL" "$RUNTIME_VERSION" "$ARCH" "$GATEWAY" "$DECODED_WHEEL" <<'PYEOF'
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import sys
import tarfile
import zipfile

manifest_path, checksums_path, gateway_path, wheel_path = map(Path, sys.argv[1:5])
version, arch = sys.argv[5:7]
output_path = Path(sys.argv[7])
decoded_wheel_path = Path(sys.argv[8])
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
expected_gateways = {
    os_name: {
        candidate_arch: f"defenseclaw_{version}_protocol2_{os_name}_{candidate_arch}.dcgateway"
        for candidate_arch in ("amd64", "arm64")
    }
    for os_name in ("darwin", "linux", "windows")
}
expected_wheel = f"defenseclaw-{version}-2-py3-none-any.dcwheel"
expected_artifacts = {"wheel": expected_wheel, "gateways": expected_gateways}
expected_gateway = expected_gateways["darwin"].get(arch)
if (
    manifest.get("schema_version") != 2
    or manifest.get("release_version") != version
    or manifest.get("release_artifacts") != expected_artifacts
    or gateway_path.name != expected_gateway
    or wheel_path.name != expected_wheel
):
    raise SystemExit("signed upgrade manifest does not select the expected protocol-2 macOS runtime")

checksums = {}
for line_number, raw in enumerate(checksums_path.read_text(encoding="utf-8").splitlines(), 1):
    parts = raw.split()
    if len(parts) != 2 or re.fullmatch(r"[0-9A-Fa-f]{64}", parts[0]) is None:
        raise SystemExit(f"invalid signed checksum line {line_number}")
    name = parts[1].removeprefix("./").removeprefix("*")
    if not name or Path(name).name != name:
        raise SystemExit(f"invalid signed checksum filename on line {line_number}")
    if name in checksums:
        raise SystemExit(f"duplicate signed checksum entry: {name}")
    checksums[name] = parts[0].lower()
for path in (manifest_path, gateway_path, wheel_path):
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    if checksums.get(path.name) != actual:
        raise SystemExit(f"signed checksums do not authenticate {path.name}")

magic = b"DEFENSECLAW-PROTECTED-ARTIFACT-V1\n"
max_envelope_size = 512 * 1024 * 1024

def decode(path):
    size = path.stat().st_size
    if size <= len(magic) or size > max_envelope_size:
        raise SystemExit(f"invalid protected artifact size: {path.name}")
    outer = path.read_bytes()
    if not outer.startswith(magic):
        raise SystemExit(f"invalid protected artifact envelope: {path.name}")
    return bytes(value ^ 0xA5 for value in outer[len(magic):])

wheel = decode(wheel_path)
if zipfile.is_zipfile(wheel_path) or not zipfile.is_zipfile(io.BytesIO(wheel)):
    raise SystemExit("protected runtime wheel payload is invalid")
decoded_wheel_path.write_bytes(wheel)
decoded_wheel_path.chmod(0o600)

gateway_archive = decode(gateway_path)
with tarfile.open(fileobj=io.BytesIO(gateway_archive), mode="r:gz") as archive:
    candidates = []
    for member in archive.getmembers():
        name = PurePosixPath(member.name)
        if member.isfile() and name.name in {"defenseclaw", "defenseclaw-gateway"}:
            candidates.append(member)
    if len(candidates) != 1:
        raise SystemExit("protected gateway archive must contain exactly one gateway binary")
    member = candidates[0]
    if member.size <= 0 or member.size > 256 * 1024 * 1024:
        raise SystemExit("protected gateway binary size is invalid")
    source = archive.extractfile(member)
    if source is None:
        raise SystemExit("protected gateway binary is unreadable")
    payload = source.read()
    if len(payload) != member.size:
        raise SystemExit("protected gateway binary is truncated")
    output_path.write_bytes(payload)
    output_path.chmod(0o755)
PYEOF

# ── 3. Re-sign the decoded gateway ───────────────────────────────────────────
# The upstream binary is ad-hoc signed; notarization requires Developer ID
# with hardened runtime on every Mach-O inside the bundle.
file "$GATEWAY" | grep -q "Mach-O 64-bit executable arm64" \
    || die "unexpected gateway binary type: $(file "$GATEWAY")"

step "Re-signing gateway: Developer ID + hardened runtime"
sign_gateway_for_release "$GATEWAY" "$IDENTITY" \
    || die "could not sign the gateway with the release signing contract"
verify_gateway_signature "$GATEWAY" "$TEAM_ID" \
    || die "re-signed gateway does not satisfy the release signing contract"
GATEWAY_SIGNED_SHA="$(shasum -a 256 "$GATEWAY" | awk '{print $1}')"

# ── 3b. Dependency overrides from the upstream pyproject ─────────────────────
# The wheel alone does not resolve to upstream's tested dependency set: their
# pyproject's [tool.uv] override-dependencies carries CVE-driven floors
# (cryptography, litellm, aiohttp, ...) AND the textual>=8.2.7 override that
# the wheel's skill-scanner pin (textual<8) would otherwise defeat — without
# it a fresh install's TUI crashes (Tabs.get_tab AttributeError). Ship the
# authenticated source tree's override list in the payload; the installer applies it via
# `uv pip install --overrides`, reproducing upstream's own resolution.
step "Extracting dependency overrides from authenticated source commit ($SOURCE_COMMIT)"
PYPROJECT="$RUNTIME_DIR/pyproject.toml"
SOURCE_REPO="$RUNTIME_DIR/source.git"
git init --bare --quiet "$SOURCE_REPO"
git -C "$SOURCE_REPO" fetch --quiet --no-tags --depth=1 \
    "https://github.com/${RUNTIME_REPO}.git" "$SOURCE_COMMIT" \
    || die "could not fetch authenticated source commit $SOURCE_COMMIT"
FETCHED_COMMIT="$(git -C "$SOURCE_REPO" rev-parse 'FETCH_HEAD^{commit}')"
FETCHED_TREE="$(git -C "$SOURCE_REPO" rev-parse 'FETCH_HEAD^{tree}')"
[[ "$FETCHED_COMMIT" == "$SOURCE_COMMIT" ]] \
    || die "fetched source commit does not match signed release provenance"
[[ "$FETCHED_TREE" == "$SOURCE_TREE" ]] \
    || die "fetched source tree does not match signed release provenance"
git -C "$SOURCE_REPO" show "${SOURCE_COMMIT}:pyproject.toml" > "$PYPROJECT" \
    || die "authenticated source tree does not contain pyproject.toml"
OVERRIDES="$RUNTIME_DIR/overrides.txt"
python3 - "$PYPROJECT" > "$OVERRIDES" <<'PYEOF'
import re, sys
text = open(sys.argv[1]).read()
block = re.search(r'override-dependencies\s*=\s*\[(.*?)\n\]', text, re.S)
if not block:
    sys.exit("no override-dependencies block in pyproject.toml")
for line in block.group(1).splitlines():
    line = line.strip()
    if line.startswith('#') or not line:
        continue
    m = re.match(r'"([^"]+)"', line)
    if m:
        print(m.group(1))
PYEOF
grep -q '^textual' "$OVERRIDES" \
    || die "override extraction produced no textual pin — check pyproject format: $(head -3 "$OVERRIDES")"
printf '    %s overrides (incl. %s)\n' "$(wc -l < "$OVERRIDES" | tr -d ' ')" "$(grep '^textual' "$OVERRIDES")"

# Resolve dependencies once in the authenticated release build. The protected
# root wheel remains separately authenticated and is installed with --no-deps;
# every downloaded dependency must match a hash sealed into the app bundle.
step "Generating hash-locked macOS arm64 dependency set"
DEPENDENCY_LOCK="$RUNTIME_DIR/runtime-requirements.lock"
RUNTIME_REQUIREMENTS_IN="$RUNTIME_DIR/runtime-requirements.in"
printf 'defenseclaw @ file://%s\n' "$DECODED_WHEEL" > "$RUNTIME_REQUIREMENTS_IN"
uv pip compile "$RUNTIME_REQUIREMENTS_IN" \
    --overrides "$OVERRIDES" \
    --no-emit-package defenseclaw \
    --python-version 3.12 \
    --generate-hashes \
    --no-header \
    --no-annotate \
    --output-file "$DEPENDENCY_LOCK"
grep -q -- '--hash=sha256:' "$DEPENDENCY_LOCK" \
    || die "dependency lock contains no authenticated distribution hashes"
grep -q '^defenseclaw==' "$DEPENDENCY_LOCK" \
    && die "dependency lock unexpectedly contains the separately authenticated root wheel"
python3 "$REPO_ROOT/scripts/validate_dependency_lock.py" "$PYPROJECT" "$DEPENDENCY_LOCK" \
    || die "dependency lock failed authenticated-reference validation"
printf '    %s locked dependency lines\n' "$(grep -c '==' "$DEPENDENCY_LOCK")"

fi # legacy protocol-2 runtime preparation

# ── 4. Archive + export the app ──────────────────────────────────────────────
APP_VERSION="$(sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);.*/\1/p' "$REPO_ROOT/$APP_NAME.xcodeproj/project.pbxproj" | head -1)"
[[ -n "$APP_VERSION" ]] || die "could not read MARKETING_VERSION"
step "Building $APP_NAME $APP_VERSION (archive + developer-id export)"

ARCHIVE="$WORK/$APP_NAME.xcarchive"
xcodebuild archive \
    -project "$REPO_ROOT/$APP_NAME.xcodeproj" \
    -scheme "$APP_NAME" \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE" \
    -derivedDataPath "$WORK/DerivedData" \
    ARCHS="$ARCH" \
    -quiet

EXPORT_OPTS="$WORK/ExportOptions.plist"
cat > "$EXPORT_OPTS" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>teamID</key><string>9R236BB67S</string>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$WORK/export" \
    -exportOptionsPlist "$EXPORT_OPTS" \
    -quiet
APP_PLAIN="$WORK/export/$APP_NAME.app"
[[ -d "$APP_PLAIN" ]] || die "export did not produce $APP_PLAIN"
strip_stale_provenance "$APP_PLAIN"
codesign --verify --strict --deep --verbose=2 "$APP_PLAIN"
verify_gateway_admin_bundle "$APP_PLAIN" "$TEAM_ID"

# ── 5. Traditional app-only artifact (self-update track) ─────────────────────
if [[ "${SKIP_NOTARIZE:-0}" != "1" ]]; then
    step "Notarizing app-only build"
    PLAIN_ZIP="$WORK/$APP_NAME-plain-notarize.zip"
    ditto -c -k --sequesterRsrc --keepParent "$APP_PLAIN" "$PLAIN_ZIP"
    notarize "$PLAIN_ZIP"
    xcrun stapler staple "$APP_PLAIN"
    strip_stale_provenance "$APP_PLAIN"
    codesign --verify --strict --deep --verbose=2 "$APP_PLAIN"
    spctl -a -t install -vv "$APP_PLAIN"
fi
step "Creating release zip (app-only)"
RELEASE_ZIP="$OUT/$APP_NAME-$APP_VERSION.zip"
strip_stale_provenance "$APP_PLAIN"
codesign --verify --strict --deep --verbose=2 "$APP_PLAIN"
# This is consumed by already-installed UpdateChecker versions, which reject
# the __MACOSX companion root emitted by --sequesterRsrc. The app-only ZIP is
# extracted with ditto, so omit resource-fork metadata and keep one app root.
ditto -c -k --norsrc --keepParent "$APP_PLAIN" "$RELEASE_ZIP"
validate_self_update_zip "$RELEASE_ZIP" "$APP_NAME.app"
ZIP_CHECK="$WORK/app-only-zip-check"
mkdir -p "$ZIP_CHECK"
ditto -x -k "$RELEASE_ZIP" "$ZIP_CHECK"
codesign --verify --strict --deep --verbose=2 "$ZIP_CHECK/$APP_NAME.app"
verify_gateway_admin_bundle "$ZIP_CHECK/$APP_NAME.app" "$TEAM_ID"
# An iteration build has no ticket to validate and Gatekeeper would reject it.
if [[ "${SKIP_NOTARIZE:-0}" != "1" ]]; then
    xcrun stapler validate "$ZIP_CHECK/$APP_NAME.app"
    spctl -a -t install -vv "$ZIP_CHECK/$APP_NAME.app"
fi
PORTABLE_ZIP_CHECK="$WORK/app-only-unzip-check"
mkdir -p "$PORTABLE_ZIP_CHECK"
/usr/bin/unzip -q "$RELEASE_ZIP" -d "$PORTABLE_ZIP_CHECK"
codesign --verify --strict --deep --verbose=2 "$PORTABLE_ZIP_CHECK/$APP_NAME.app"
verify_gateway_admin_bundle "$PORTABLE_ZIP_CHECK/$APP_NAME.app" "$TEAM_ID"
if [[ "${SKIP_NOTARIZE:-0}" != "1" ]]; then
    xcrun stapler validate "$PORTABLE_ZIP_CHECK/$APP_NAME.app"
    spctl -a -t install -vv "$PORTABLE_ZIP_CHECK/$APP_NAME.app"
fi

# ── 6. Unified variant: copy, inject RuntimePayload, re-sign ─────────────────
step "Injecting RuntimePayload (runtime $RUNTIME_VERSION)"
APP="$WORK/unified-app/$APP_NAME.app"
mkdir -p "$WORK/unified-app"
ditto "$APP_PLAIN" "$APP"
# The payload variant is re-signed and re-notarized below; drop the app-only
# staple so the unified bundle carries its own ticket, not a stale one.
rm -rf "$APP/Contents/CodeResources" 2>/dev/null || true
PAYLOAD="$APP/Contents/Resources/RuntimePayload"
mkdir -p "$PAYLOAD"
if [[ "$FLAT_RUNTIME" == "1" ]]; then
    ditto "$RUNTIME_DIR/prepared-payload" "$PAYLOAD"
else
cp "$GATEWAY" "$PAYLOAD/defenseclaw-gateway"
cp "$WHEEL" "$PAYLOAD/$(basename "$WHEEL")"
verify_gateway_signature "$PAYLOAD/defenseclaw-gateway" "$TEAM_ID" \
    || die "embedded gateway does not satisfy the release signing contract"
verify_gateway_sha256 "$PAYLOAD/defenseclaw-gateway" "$GATEWAY_SIGNED_SHA" \
    || die "embedded gateway differs from the verified release gateway"
cp "$OVERRIDES" "$PAYLOAD/overrides.txt"
cp "$DEPENDENCY_LOCK" "$PAYLOAD/runtime-requirements.lock"
cp "$UPGRADE_MANIFEST" "$PAYLOAD/upgrade-manifest.json"
cp "$RUNTIME_ATTESTATION" "$PAYLOAD/runtime-candidate-checksums.txt"
OVERRIDES_SHA="$(shasum -a 256 "$PAYLOAD/overrides.txt" | awk '{print $1}')"
DEPENDENCY_LOCK_SHA="$(shasum -a 256 "$PAYLOAD/runtime-requirements.lock" | awk '{print $1}')"
UPGRADE_MANIFEST_SHA="$(shasum -a 256 "$PAYLOAD/upgrade-manifest.json" | awk '{print $1}')"
RUNTIME_ATTESTATION_SHA="$(shasum -a 256 "$PAYLOAD/runtime-candidate-checksums.txt" | awk '{print $1}')"
python3 - "$PAYLOAD/payload-manifest.json" "$RUNTIME_VERSION" "$RUNTIME_TAG" "$ARCH" \
    "$GATEWAY_SIGNED_SHA" "$(basename "$WHEEL")" "$WHEEL_SHA" "$OVERRIDES_SHA" "$DEPENDENCY_LOCK_SHA" \
    "$UPGRADE_MANIFEST_SHA" "$RUNTIME_ATTESTATION_SHA" "$SOURCE_COMMIT" "$SOURCE_TREE" \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" <<'PYEOF'
import json
from pathlib import Path
import sys

(
    path, version, tag, arch, gateway_sha, wheel_name, wheel_sha,
    overrides_sha, dependency_lock_sha, policy_sha, attestation_sha, source_commit, source_tree, built_at,
) = sys.argv[1:]
payload = {
    "runtime_version": version,
    "runtime_tag": tag,
    "runtime_source": {
        "commit": source_commit,
        "tree": source_tree,
    },
    "arch": arch,
    "gateway": {
        "file": "defenseclaw-gateway",
        "sha256": gateway_sha,
    },
    "wheel": {"file": wheel_name, "sha256": wheel_sha},
    "overrides": {"file": "overrides.txt", "sha256": overrides_sha},
    "dependency_lock": {
        "file": "runtime-requirements.lock",
        "sha256": dependency_lock_sha,
    },
    "upgrade_manifest": {"file": "upgrade-manifest.json", "sha256": policy_sha},
    "runtime_attestation": {
        "file": "runtime-candidate-checksums.txt",
        "sha256": attestation_sha,
    },
    "built_at": built_at,
}
Path(path).write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
PYEOF

fi # payload manifest format

step "Re-signing app bundle over the injected payload"
# Preserve entitlements if the export produced any (currently none).
ENTITLEMENTS="$WORK/app-entitlements.plist"
if codesign -d --entitlements - --xml "$APP" > "$ENTITLEMENTS" 2>/dev/null \
    && python3 - "$ENTITLEMENTS" <<'PYEOF'
import plistlib
import sys

with open(sys.argv[1], "rb") as handle:
    entitlements = plistlib.load(handle)
raise SystemExit(0 if isinstance(entitlements, dict) and entitlements else 1)
PYEOF
then
    codesign -f -o runtime --timestamp --entitlements "$ENTITLEMENTS" -s "$IDENTITY" "$APP"
else
    codesign -f -o runtime --timestamp -s "$IDENTITY" "$APP"
fi
strip_stale_provenance "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"
verify_gateway_signature "$PAYLOAD/defenseclaw-gateway" "$TEAM_ID" \
    || die "gateway identifier changed while signing the unified app"
verify_gateway_sha256 "$PAYLOAD/defenseclaw-gateway" "$GATEWAY_SIGNED_SHA" \
    || die "gateway bytes changed while signing the unified app"
verify_gateway_admin_bundle "$APP" "$TEAM_ID"

# ── 7. Notarize + staple the unified app ─────────────────────────────────────
if [[ "${SKIP_NOTARIZE:-0}" != "1" ]]; then
    step "Notarizing unified app"
    APP_ZIP="$WORK/$APP_NAME-unified-notarize.zip"
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$APP_ZIP"
    notarize "$APP_ZIP"
    xcrun stapler staple "$APP"
    strip_stale_provenance "$APP"
    codesign --verify --strict --deep --verbose=2 "$APP"
    spctl -a -t install -vv "$APP"
fi

# ── 8. DMG: stage, create, sign, notarize, staple ────────────────────────────
step "Creating DMG"
STAGE="$WORK/dmg-stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
strip_stale_provenance "$STAGE/$APP_NAME.app"
codesign --verify --strict --deep --verbose=2 "$STAGE/$APP_NAME.app"
verify_gateway_admin_bundle "$STAGE/$APP_NAME.app" "$TEAM_ID"
STAGED_GATEWAY="$STAGE/$APP_NAME.app/Contents/Resources/RuntimePayload/defenseclaw-gateway"
verify_gateway_signature "$STAGED_GATEWAY" "$TEAM_ID" \
    || die "staged gateway does not satisfy the release signing contract"
verify_gateway_sha256 "$STAGED_GATEWAY" "$GATEWAY_SIGNED_SHA" \
    || die "staged gateway differs from the verified release gateway"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/$APP_NAME-$APP_VERSION.dmg"
# hdiutil's automatic sizing can undercount code-signing metadata and extended
# attributes. Give the temporary image 25% plus 64 MiB of headroom; UDZO still
# emits a compact release artifact.
STAGE_KB="$(du -sk "$STAGE" | awk '{print $1}')"
DMG_SIZE_KB=$((STAGE_KB + STAGE_KB / 4 + 65536))
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -size "${DMG_SIZE_KB}k" -ov -format UDZO "$DMG"
codesign --timestamp -s "$IDENTITY" "$DMG"

if [[ "${SKIP_NOTARIZE:-0}" != "1" ]]; then
    step "Notarizing DMG"
    notarize "$DMG"
    xcrun stapler staple "$DMG"
    spctl -a -t open --context context:primary-signature -vv "$DMG"
fi

# A valid DMG signature does not prove the staged app remained intact. Verify
# both copies after image creation so release builds fail before publication if
# staging or signing changed a sealed resource.
codesign --verify --strict --deep --verbose=2 "$APP"
codesign --verify --strict --deep --verbose=2 "$STAGE/$APP_NAME.app"
"$REPO_ROOT/scripts/verify_unified_release_artifact.sh" "$DMG"

step "Done"
printf 'App version   : %s\n' "$APP_VERSION"
printf 'Runtime       : %s\n' "$RUNTIME_TAG"
printf 'DMG           : %s (%s)\n' "$DMG" "$(du -h "$DMG" | cut -f1)"
printf 'Release zip   : %s (%s)\n' "$RELEASE_ZIP" "$(du -h "$RELEASE_ZIP" | cut -f1)"
if [[ "${SKIP_NOTARIZE:-0}" == "1" ]]; then
    printf '\nWARNING: SKIP_NOTARIZE=1 — artifacts in %s are NOT notarized/stapled. DO NOT PUBLISH.\n' "$OUT"
else
    shasum -a 256 "$DMG" "$RELEASE_ZIP"
fi
