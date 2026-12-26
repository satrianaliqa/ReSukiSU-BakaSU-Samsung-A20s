#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${1:-out}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOD_SRC="${REPO_ROOT}/updater-module"
ZIP_NAME="A20s-Smart-Kernel-Updater-module.zip"
OUT_ZIP="${OUT_DIR}/${ZIP_NAME}"
OUT_META="${OUT_DIR}/updater-module.meta"

test -d "$MOD_SRC"
test -f "${MOD_SRC}/module.prop"
test -f "${MOD_SRC}/webroot/index.html"

for s in customize.sh service.sh action.sh uninstall.sh kernel-updater.sh; do
  test -f "${MOD_SRC}/${s}"
  sh -n "${MOD_SRC}/${s}"
done

MOD_VER="$(grep -m1 '^version=' "${MOD_SRC}/module.prop" | cut -d= -f2- | tr -d '\r\n')"
MOD_CODE="$(grep -m1 '^versionCode=' "${MOD_SRC}/module.prop" | cut -d= -f2- | tr -d '\r\n')"
test -n "$MOD_VER"
[[ "$MOD_CODE" =~ ^[0-9]+$ ]]

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
OUT_ZIP="${OUT_DIR}/${ZIP_NAME}"
OUT_META="${OUT_DIR}/updater-module.meta"
rm -f "$OUT_ZIP" "$OUT_META"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -a "${MOD_SRC}/." "$STAGE/"
chmod 0755 "${STAGE}/customize.sh" "${STAGE}/service.sh" "${STAGE}/action.sh" \
  "${STAGE}/uninstall.sh" "${STAGE}/kernel-updater.sh"
chmod 0644 "${STAGE}/module.prop" "${STAGE}/README.md" "${STAGE}/webroot/index.html"

(
  cd "$STAGE"
  zip -r9X "$OUT_ZIP" \
    module.prop \
    customize.sh \
    service.sh \
    action.sh \
    uninstall.sh \
    kernel-updater.sh \
    webroot \
    README.md
)

unzip -tq "$OUT_ZIP"
MOD_SHA="$(sha256sum "$OUT_ZIP" | awk '{print $1}')"

cat <<EOF > "$OUT_META"
UPDATER_MOD_NAME=${ZIP_NAME}
UPDATER_MOD_VER=${MOD_VER}
UPDATER_MOD_CODE=${MOD_CODE}
UPDATER_MOD_SHA=${MOD_SHA}
EOF

echo "Built ${OUT_ZIP} (${MOD_VER}, code ${MOD_CODE}, sha256=${MOD_SHA})"
