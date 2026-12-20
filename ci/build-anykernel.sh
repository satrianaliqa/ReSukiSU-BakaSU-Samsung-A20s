#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${1:-${ROOT_DIR}/out/Image.gz-dtb}"
CONFIG="${2:-${ROOT_DIR}/out/.config}"
OUT_DIR="${3:-${ROOT_DIR}/out}"
mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
AK3_COMMIT="41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1"

if [[ ! -s "${IMAGE}" ]]; then
	echo "Kernel image not found or empty: ${IMAGE}" >&2
	exit 1
fi
if [[ ! -f "${ROOT_DIR}/anykernel/anykernel.sh" ]] || [[ ! -f "${ROOT_DIR}/anykernel/tools/fixbootableimage" ]]; then
	echo "AnyKernel3 template or fixbootableimage binary is missing." >&2
	exit 1
fi

SUSFS_VER="$(grep -E '^#define SUSFS_VERSION ' "${ROOT_DIR}/include/linux/susfs.h" | cut -d'"' -f2 || true)"
SUSFS_VER="${SUSFS_VER:-unknown}"

if [[ -d "${ROOT_DIR}/KernelSU-Next" ]] &&
	git -C "${ROOT_DIR}/KernelSU-Next" remote get-url origin 2>/dev/null | grep -qi "Baka-SU/BakaSU"; then
	KSU_FLAVOR="BakaSU"
	KSU_LABEL="BakaSU"
else
	KSU_FLAVOR="KernelSU-Next-v3.4.0"
	KSU_LABEL="KernelSU-Next v3.4.0-legacy"
fi

DEBUG_SUFFIX=""
DEBUG_LABEL=""
if [[ -f "${CONFIG}" ]] && grep -Fxq "CONFIG_KSU_DEBUG=y" "${CONFIG}"; then
	DEBUG_SUFFIX="-debug"
	DEBUG_LABEL=" [DEBUG]"
fi

SHORT_SHA="$(git -C "${ROOT_DIR}" rev-parse --short=8 HEAD 2>/dev/null || echo "local")"
KERNEL_STRING="${KSU_LABEL} + SUSFS ${SUSFS_VER}${DEBUG_LABEL} (SM-A207F/M/0)"
ZIP_NAME="A20s-${KSU_FLAVOR}-SUSFS-${SUSFS_VER}${DEBUG_SUFFIX}-${SHORT_SHA}.zip"
ZIP_PATH="${OUT_DIR}/${ZIP_NAME}"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

git clone --filter=blob:none --no-checkout \
	https://github.com/osm0sis/AnyKernel3.git "${WORK_DIR}/ak3"
git -C "${WORK_DIR}/ak3" checkout --detach "${AK3_COMMIT}"

rm -rf "${WORK_DIR}/ak3/.git" "${WORK_DIR}/ak3/README.md" "${WORK_DIR}/ak3/LICENSE" \
	"${WORK_DIR}/ak3/modules" "${WORK_DIR}/ak3/patch" "${WORK_DIR}/ak3/ramdisk"

cp "${IMAGE}" "${WORK_DIR}/ak3/Image.gz-dtb"
sed "s|__KERNEL_STRING__|${KERNEL_STRING}|g" \
	"${ROOT_DIR}/anykernel/anykernel.sh" > "${WORK_DIR}/ak3/anykernel.sh"
chmod 755 "${WORK_DIR}/ak3/anykernel.sh"
cp "${ROOT_DIR}/anykernel/tools/fixbootableimage" "${WORK_DIR}/ak3/tools/fixbootableimage"
chmod 755 "${WORK_DIR}/ak3/tools/fixbootableimage"

mkdir -p "${OUT_DIR}"
rm -f "${ZIP_PATH}"
(cd "${WORK_DIR}/ak3" && zip -r9 "${ZIP_PATH}" . -x '*.git*')

unzip -t "${ZIP_PATH}" >/dev/null
for entry in anykernel.sh Image.gz-dtb tools/fixbootableimage META-INF/com/google/android/update-binary; do
	if ! unzip -l "${ZIP_PATH}" "${entry}" >/dev/null; then
		echo "Missing required entry in AnyKernel3 zip: ${entry}" >&2
		exit 1
	fi
done

echo "Built AnyKernel3 zip: ${ZIP_PATH} ($(stat -c '%s' "${ZIP_PATH}") bytes)"
echo "Kernel string: ${KERNEL_STRING}"
