#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-out/.config}"
if [[ ! -f "${CONFIG}" ]]; then
	echo "Kernel config not found: ${CONFIG}" >&2
	exit 1
fi
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

required=(
	CONFIG_ARM64=y
	CONFIG_BUILD_ARM64_KERNEL_COMPRESSION_GZIP=y
	CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE=y
	CONFIG_KSU=y
	CONFIG_KSU_MANUAL_HOOK=y
	CONFIG_KPROBES=y
	CONFIG_CNSS_GENL=y
	CONFIG_WIREGUARD=y
	CONFIG_ZRAM=y
	CONFIG_CRYPTO_ZSTD=y
	CONFIG_OVERLAY_FS=y
	CONFIG_TMPFS_XATTR=y
	CONFIG_TMPFS_POSIX_ACL=y
)

for option in "${required[@]}"; do
	if ! grep -Fxq "${option}" "${CONFIG}"; then
		echo "Required kernel config is missing: ${option}" >&2
		exit 1
	fi
done

if grep -Eq '^[[:space:]]*config KSU_SUSFS([[:space:]]|$)' \
	"${ROOT_DIR}/KernelSU-Next/kernel/Kconfig"; then
	if ! grep -Fxq 'CONFIG_KSU_SUSFS=y' "${CONFIG}"; then
		echo "KernelSU SUSFS integration exists but is disabled in the config." >&2
		exit 1
	fi
else
	echo "WARNING: this KernelSU pin has no SUSFS Kconfig integration; the build does not enable SUSFS." >&2
fi

echo "Kernel configuration checks passed."
