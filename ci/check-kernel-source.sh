#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KSU_DIR="${ROOT_DIR}/KernelSU-Next"
KSU_COMMIT="477ae3f9dd6bc028ec8892e6367ae123d3b00604"

if [[ ! -d "${KSU_DIR}" ]]; then
	echo "BakaSU source directory is missing: ${KSU_DIR}" >&2
	exit 1
fi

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

removed_symbols=(
	susfs_parse_sus_path_app_strings
	CMD_SUSFS_SET_SUS_PATH_UID_FILTER
	susfs_add_sus_avd_allowed_by_type
	susfs_add_sus_type
)
for sym in "${removed_symbols[@]}"; do
	if grep -rn "${sym}" "${KSU_DIR}/kernel/" >/dev/null 2>&1; then
		echo "BakaSU compat patch missing: found forbidden symbol ${sym}" >&2
		exit 1
	fi
done

if ! grep -q 'alloc_anon_inode' "${KSU_DIR}/kernel/infra/file_wrapper.c"; then
	echo "BakaSU compat patch missing: file_wrapper.c does not use alloc_anon_inode" >&2
	exit 1
fi

echo "BakaSU pin, compat patch, SUSFS v2.3.0 version, and driver link checks passed."
