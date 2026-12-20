#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-out/.config}"
if [[ ! -f "${CONFIG}" ]]; then
	echo "Kernel config not found: ${CONFIG}" >&2
	exit 1
fi

required=(
	CONFIG_ARM64=y
	CONFIG_BUILD_ARM64_KERNEL_COMPRESSION_GZIP=y
	CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE=y
	CONFIG_BUILD_ARM64_DT_OVERLAY=y
	CONFIG_MODVERSIONS=y
	CONFIG_LOG_BUF_SHIFT=19
	CONFIG_KSU=y
	CONFIG_KSU_DEBUG=y
	CONFIG_KSU_SUSFS=y
	CONFIG_KSU_SUSFS_SUS_PATH=y
	CONFIG_KSU_SUSFS_SUS_MOUNT=y
	CONFIG_KSU_SUSFS_SUS_KSTAT=y
	CONFIG_KSU_SUSFS_SPOOF_UNAME=y
	CONFIG_KSU_SUSFS_ENABLE_LOG=y
	CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y
	CONFIG_KSU_SUSFS_OPEN_REDIRECT=y
	CONFIG_KSU_SUSFS_SUS_MAP=y
	CONFIG_KPROBES=y
	CONFIG_CNSS_GENL=y
	CONFIG_WIREGUARD=y
	CONFIG_TCP_CONG_BBR=y
	CONFIG_DEFAULT_BBR=y
	CONFIG_DEFAULT_NOOP=y
	CONFIG_NET_SCH_FQ=y
	CONFIG_ZRAM=y
	CONFIG_CRYPTO_ZSTD=y
	CONFIG_OVERLAY_FS=y
	CONFIG_TMPFS_XATTR=y
	CONFIG_TMPFS_POSIX_ACL=y
)

forbidden=(
	CONFIG_KSU_MANUAL_HOOK=y
	CONFIG_KSU_TRACEPOINT_HOOK=y
	CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y
	CONFIG_FUNCTION_TRACER=y
	CONFIG_FTRACE_MCOUNT_RECORD=y
	CONFIG_FUNCTION_GRAPH_TRACER=y
)

for option in "${required[@]}"; do
	if ! grep -Fxq "${option}" "${CONFIG}"; then
		echo "Required kernel config is missing: ${option}" >&2
		exit 1
	fi
done

for option in "${forbidden[@]}"; do
	if grep -Fxq "${option}" "${CONFIG}"; then
		echo "Forbidden kernel config is enabled: ${option}" >&2
		exit 1
	fi
done

echo "Kernel configuration checks passed."
