#!/usr/bin/env bash
# Download the 511 SF Bay Regional GTFS feed (all operators) to ./gtfs-data/gtfs.zip.
#
# Needs a free API token from https://511.org/open-data/token in the
# environment variable API_511_KEY. The token is only passed to curl via stdin,
# it is never written to a file and never shows up in the process list.
set -euo pipefail

for tool in curl unzip; do
  command -v "${tool}" > /dev/null || { echo "This script needs ${tool}. Please install it." >&2; exit 1; }
done

: "${API_511_KEY:?Set API_511_KEY to your 511.org API token (https://511.org/open-data/token)}"

out="$(cd "$(dirname "$0")/.." && pwd)/gtfs-data/gtfs.zip"
tmp="${out}.part"
trap 'rm -f "${tmp}"' EXIT

# operator_id=RG is the regional feed that combines all Bay Area operators.
printf 'url = "https://api.511.org/transit/datafeeds?api_key=%s&operator_id=RG"\n' "${API_511_KEY}" \
  | curl --fail --silent --show-error --location --config - --output "${tmp}"

# On errors (bad key, rate limit) 511 answers with a small text/XML body instead of a zip.
if ! unzip -tq "${tmp}" > /dev/null 2>&1; then
  echo "Download is not a valid zip file. First bytes of the response:" >&2
  head -c 300 "${tmp}" >&2; echo >&2
  exit 1
fi

mv "${tmp}" "${out}"
trap - EXIT
echo "Saved $(du -h "${out}" | cut -f1) to ${out}"
