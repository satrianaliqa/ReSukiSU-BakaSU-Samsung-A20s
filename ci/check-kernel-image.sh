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
if (( image_size > 50331648 )); then
	echo "Kernel image exceeds 48 MiB safety limit for A20s 64 MiB boot partition: ${image_size} bytes." >&2
	exit 1
fi

magic="$(od -An -tx1 -N2 "${IMAGE}" | tr -d '[:space:]')"
if [[ "${magic}" != "1f8b" ]]; then
	echo "Kernel image does not have the expected gzip header: ${magic}." >&2
	exit 1
fi

python3 - "${IMAGE}" <<'PY'
import struct, sys

with open(sys.argv[1], "rb") as f:
    data = f.read()

start = 2
found = -1
while True:
    idx = data.find(b"\xd0\x0d\xfe\xed", start)
    if idx < 0:
        break
    if idx + 24 <= len(data):
        totalsize = struct.unpack(">I", data[idx + 4:idx + 8])[0]
        version = struct.unpack(">I", data[idx + 20:idx + 24])[0]
        if version == 17 and 40 <= totalsize <= len(data) - idx:
            found = idx
            break
    start = idx + 1

if found < 0:
    print("Kernel image is missing a valid appended FDT/DTB (magic d00dfeed, version 17).", file=sys.stderr)
    sys.exit(1)
print(f"Found valid appended DTB (version 17) at offset {found}.")
PY

echo "Kernel image checks passed (${image_size} bytes, gzip+DTB format)."
