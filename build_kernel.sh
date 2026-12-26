#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-${ROOT_DIR}/toolchain}"
OUT_DIR="${OUT_DIR:-${ROOT_DIR}/out}"
JOBS="${JOBS:-$(nproc)}"
PRODUCT_SHIPPING_API_LEVEL="${PRODUCT_SHIPPING_API_LEVEL:-28}"

if [[ ! "${PRODUCT_SHIPPING_API_LEVEL}" =~ ^[0-9]+$ ]]; then
	echo "PRODUCT_SHIPPING_API_LEVEL must be a numeric Android API level." >&2
	exit 1
fi

BUILD_CROSS_COMPILE="${TOOLCHAIN_DIR}/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-"
KERNEL_LLVM_BIN="${TOOLCHAIN_DIR}/llvm-arm-toolchain-ship/10.0/bin/clang"

for tool in "${BUILD_CROSS_COMPILE}gcc" "${BUILD_CROSS_COMPILE}elfedit" \
	"${KERNEL_LLVM_BIN}" "${ROOT_DIR}/tools/dtc"; do
	if [[ ! -x "${tool}" ]]; then
		echo "Required build tool is missing or not executable: ${tool}" >&2
		exit 1
	fi
done

mkdir -p "${OUT_DIR}"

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

# Embed neutral version + commit SHA into /proc/version (KBUILD_BUILD_HOST)
# without altering UTS_RELEASE / vermagic or leaking root keywords.
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-builder}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-a20s-${APP_VER}-g${SHORT_SHA}}"
KBUILD_BUILD_USER="$(printf '%s' "${KBUILD_BUILD_USER}" | tr -cd 'A-Za-z0-9._-')"
KBUILD_BUILD_HOST="$(printf '%s' "${KBUILD_BUILD_HOST}" | tr -cd 'A-Za-z0-9._-')"
export KBUILD_BUILD_USER KBUILD_BUILD_HOST

echo "Kernel build identity: ${KBUILD_BUILD_USER}@${KBUILD_BUILD_HOST}"

make -C "${ROOT_DIR}" -j"${JOBS}" \
	O="${OUT_DIR}" \
	DTC_EXT="${ROOT_DIR}/tools/dtc" \
	CONFIG_BUILD_ARM64_DT_OVERLAY=y \
	ARCH=arm64 \
	CROSS_COMPILE="${BUILD_CROSS_COMPILE}" \
	CC="${KERNEL_LLVM_BIN}" \
	CLANG_TRIPLE=aarch64-linux-gnu- \
	PRODUCT_SHIPPING_API_LEVEL="${PRODUCT_SHIPPING_API_LEVEL}" \
	a20s_eur_open_defconfig

KSU_BUILD_MODE="${KSU_BUILD_MODE:-auto}" \
	bash "${ROOT_DIR}/ci/check-kernel-config.sh" "${OUT_DIR}/.config"

make -C "${ROOT_DIR}" -j"${JOBS}" \
	O="${OUT_DIR}" \
	DTC_EXT="${ROOT_DIR}/tools/dtc" \
	CONFIG_BUILD_ARM64_DT_OVERLAY=y \
	ARCH=arm64 \
	CROSS_COMPILE="${BUILD_CROSS_COMPILE}" \
	CC="${KERNEL_LLVM_BIN}" \
	CLANG_TRIPLE=aarch64-linux-gnu- \
	PRODUCT_SHIPPING_API_LEVEL="${PRODUCT_SHIPPING_API_LEVEL}" \
	Image.gz-dtb

IMAGE="${OUT_DIR}/arch/arm64/boot/Image.gz-dtb"
if [[ ! -s "${IMAGE}" ]]; then
	echo "Kernel build did not produce ${IMAGE}" >&2
	exit 1
fi

EXPECTED_RELEASE="4.9.227-perf+"
ACTUAL_RELEASE="$(tr -d '[:space:]' < "${OUT_DIR}/include/config/kernel.release" || true)"
if [[ "${ACTUAL_RELEASE}" != "${EXPECTED_RELEASE}" ]]; then
	echo "vermagic/release mismatch: got '${ACTUAL_RELEASE}', expected '${EXPECTED_RELEASE}'" >&2
	exit 1
fi
echo "Verified kernel release string: ${ACTUAL_RELEASE}"

cp "${IMAGE}" "${OUT_DIR}/Image.gz-dtb"
