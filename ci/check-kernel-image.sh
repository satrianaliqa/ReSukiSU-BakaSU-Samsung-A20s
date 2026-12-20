#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:-out/Image.gz-dtb}"
if [[ ! -s "${IMAGE}" ]]; then
	echo "Kernel image is missing or empty: ${IMAGE}" >&2
	exit 1
fi

image_size="$(stat -c '%s' "${IMAGE}")"
if (( image_size < 1048576 )); then
	echo "Kernel image is unexpectedly small: ${image_size} bytes." >&2
	exit 1
fi

magic="$(od -An -tx1 -N2 "${IMAGE}" | tr -d '[:space:]')"
if [[ "${magic}" != "1f8b" ]]; then
	echo "Kernel image does not have the expected gzip header: ${magic}." >&2
	exit 1
fi

echo "Kernel image checks passed (${image_size} bytes, gzip format)."
