#!/usr/bin/env bash
# Packages the Cloud Run function into functions/dist/function_source.zip.
#
# Cloud Run needs one self-contained folder, but main.py imports ingestion/ from
# the repo root. This script puts both in one ZIP. Terraform uploads it.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="${ROOT}/functions/dist"
STAGING="${DIST}/staging"
ZIP="${DIST}/function_source.zip"

rm -rf "${DIST}"
mkdir -p "${STAGING}/ingestion"

cp "${ROOT}"/functions/{main.py,bq_writer.py,requirements.txt} "${STAGING}/"
# extract.py stays out: it is the local command-line tool.
cp "${ROOT}"/ingestion/{__init__.py,gbfs_client.py,schema.py,validation.py} "${STAGING}/ingestion/"

# Fixed dates and order: the same code always gives the same ZIP, so Terraform
# redeploys only when the code changes.
export TZ=UTC
find "${STAGING}" -exec touch -d '2020-01-01 00:00:00' {} +
(cd "${STAGING}" && find . -type f | LC_ALL=C sort | zip -q -X "${ZIP}" -@)

echo "Built ${ZIP#"${ROOT}/"}:"
unzip -Z1 "${ZIP}" | sed 's/^/  /'
