#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${1:-${ROOT_DIR}/out/Image.gz-dtb}"
CONFIG="${2:-${ROOT_DIR}/out/.config}"
OUT_DIR="${3:-${ROOT_DIR}/out}"
mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
AK3_COMMIT="41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1"

bash "${ROOT_DIR}/ci/check-kernel-image.sh" "${IMAGE}"

if [[ ! -f "${ROOT_DIR}/anykernel/anykernel.sh" ]]; then
	echo "AnyKernel3 template is missing: anykernel/anykernel.sh" >&2
	exit 1
fi

SUSFS_VER="$(grep -E '^#define SUSFS_VERSION ' "${ROOT_DIR}/include/linux/susfs.h" | cut -d'"' -f2 || true)"
SUSFS_VER="${SUSFS_VER:-unknown}"

if [[ -n "${KSU_FLAVOR:-}" ]]; then
	KSU_LABEL="${KSU_LABEL:-${KSU_FLAVOR}}"
elif grep -qs 'REPO_NAME := BakaSU' "${ROOT_DIR}/drivers/kernelsu/Kbuild" "${ROOT_DIR}/KernelSU-Next/kernel/Kbuild"; then
	KSU_FLAVOR="BakaSU"
	KSU_LABEL="BakaSU"
else
	KSU_FLAVOR="BakaSU"
	KSU_LABEL="BakaSU"
fi

DEBUG_SUFFIX=""
DEBUG_LABEL=""
if [[ -f "${CONFIG}" ]] && grep -Fxq "CONFIG_KSU_DEBUG=y" "${CONFIG}"; then
	DEBUG_SUFFIX="-debug"
	DEBUG_LABEL=" [DEBUG]"
fi

SHORT_SHA="$(git -C "${ROOT_DIR}" rev-parse --short=8 HEAD 2>/dev/null || echo "local")"
if [[ -n "${RELEASE_VERSION:-}" ]]; then
	APP_VER="${RELEASE_VERSION#v}"
else
	LATEST_TAG="$(git -C "${ROOT_DIR}" tag -l 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -n 1 || true)"
	APP_VER="${LATEST_TAG#v}"
	APP_VER="${APP_VER:-1.0.000}"
fi
if [[ "${APP_VER}" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
	APP_VER="$(printf '%d.%d.%03d' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$((10#${BASH_REMATCH[3]}))")"
fi
KERNEL_STRING="${KSU_LABEL} + SUSFS ${SUSFS_VER}${DEBUG_LABEL} (SM-A207F/M/0)"
ZIP_NAME="Samsung-A20s-${KSU_FLAVOR}-${APP_VER}${DEBUG_SUFFIX}-${SHORT_SHA}-flash.zip"
ZIP_PATH="${OUT_DIR}/${ZIP_NAME}"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

git clone --filter=blob:none --no-checkout \
	https://github.com/osm0sis/AnyKernel3.git "${WORK_DIR}/ak3"
git -C "${WORK_DIR}/ak3" checkout --detach "${AK3_COMMIT}"

rm -rf "${WORK_DIR}/ak3/.git" "${WORK_DIR}/ak3/README.md" "${WORK_DIR}/ak3/LICENSE" \
	"${WORK_DIR}/ak3/modules" "${WORK_DIR}/ak3/patch" "${WORK_DIR}/ak3/ramdisk"

cp "${IMAGE}" "${WORK_DIR}/ak3/Image.gz-dtb"
python3 - "${ROOT_DIR}/anykernel/anykernel.sh" "${WORK_DIR}/ak3/anykernel.sh" "${KERNEL_STRING}" <<'PY'
import sys
src, dst, kstr = sys.argv[1], sys.argv[2], sys.argv[3]
with open(src, "r", encoding="utf-8") as f:
    text = f.read()
with open(dst, "w", encoding="utf-8") as f:
    f.write(text.replace("__KERNEL_STRING__", kstr))
PY
chmod 755 "${WORK_DIR}/ak3/anykernel.sh"

mkdir -p "${OUT_DIR}"
rm -f "${ZIP_PATH}"
(cd "${WORK_DIR}/ak3" && zip -r9 "${ZIP_PATH}" . -x '*.git*')

unzip -t "${ZIP_PATH}" >/dev/null
for entry in anykernel.sh Image.gz-dtb tools/ak3-core.sh tools/busybox tools/magiskboot META-INF/com/google/android/update-binary; do
	if ! unzip -l "${ZIP_PATH}" "${entry}" >/dev/null; then
		echo "Missing required entry in AnyKernel3 zip: ${entry}" >&2
		exit 1
	fi
done

if unzip -p "${ZIP_PATH}" anykernel.sh | grep -q '__KERNEL_STRING__'; then
	echo "Unsubstituted __KERNEL_STRING__ placeholder in packaged anykernel.sh" >&2
	exit 1
fi

echo "Built AnyKernel3 zip: ${ZIP_PATH} ($(stat -c '%s' "${ZIP_PATH}") bytes)"
echo "Kernel string: ${KERNEL_STRING}"
