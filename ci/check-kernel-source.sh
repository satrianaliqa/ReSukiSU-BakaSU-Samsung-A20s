#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KSU_DIR="${ROOT_DIR}/KernelSU-Next"
KSU_COMMIT="e3292239f3b8384cc52bdc6f23995d643271a7ce"

if [[ "$(git -C "${KSU_DIR}" rev-parse HEAD)" != "${KSU_COMMIT}" ]]; then
	echo "KernelSU-Next is not pinned to the tested commit ${KSU_COMMIT}." >&2
	exit 1
fi

version_code=$((30000 + $(git -C "${KSU_DIR}" rev-list --count HEAD) + 289))
if [[ "${version_code}" != "33313" ]]; then
	echo "Unexpected KernelSU-Next versionCode: ${version_code}." >&2
	exit 1
fi

if ! grep -Fxq '#define KERNEL_SU_UAPI_VERSION 5' \
	"${KSU_DIR}/uapi/supercall.h"; then
	echo "KernelSU-Next UAPI v5 was not found." >&2
	exit 1
fi

if ! grep -Fxq '#include "compat/kernel_compat.h"' \
	"${KSU_DIR}/kernel/manager/apk_sign.c"; then
	echo "The Linux 4.9 kvmalloc compatibility include was not applied." >&2
	exit 1
fi

if ! grep -Fxq '#define SUSFS_VERSION "v1.5.5"' \
	"${ROOT_DIR}/include/linux/susfs.h"; then
	echo "Expected SUSFS v1.5.5 source was not found." >&2
	exit 1
fi

if [[ ! -L "${ROOT_DIR}/drivers/kernelsu" ]] ||
	[[ "$(readlink "${ROOT_DIR}/drivers/kernelsu")" != "../KernelSU-Next/kernel" ]]; then
	echo "drivers/kernelsu does not point to KernelSU-Next/kernel." >&2
	exit 1
fi

echo "KernelSU-Next pin, UAPI, SUSFS version, and driver link checks passed."
