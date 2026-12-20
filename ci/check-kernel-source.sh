#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KSU_DIR="${ROOT_DIR}/KernelSU-Next"
KSU_COMMIT="477ae3f9dd6bc028ec8892e6367ae123d3b00604"

if [[ "$(git -C "${KSU_DIR}" rev-parse HEAD)" != "${KSU_COMMIT}" ]]; then
	echo "BakaSU is not pinned to the tested commit ${KSU_COMMIT}." >&2
	exit 1
fi

if ! grep -Fxq '#define SUSFS_VERSION "v2.3.0"' \
	"${ROOT_DIR}/include/linux/susfs.h"; then
	echo "Expected SUSFS v2.3.0 source was not found." >&2
	exit 1
fi

if [[ ! -L "${ROOT_DIR}/drivers/kernelsu" ]] ||
	[[ "$(readlink "${ROOT_DIR}/drivers/kernelsu")" != "../KernelSU-Next/kernel" ]]; then
	echo "drivers/kernelsu does not point to KernelSU-Next/kernel." >&2
	exit 1
fi

echo "BakaSU pin, SUSFS v2.3.0 version, and driver link checks passed."
