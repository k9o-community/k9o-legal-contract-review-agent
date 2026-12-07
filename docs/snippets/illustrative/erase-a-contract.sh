#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"
CONTRACT_ID="<contract-id>"

# 200 with the count removed, 409 when a deletion was queued for approval (the erasure is not complete), 502 to run again.
curl -sS -X DELETE "$BASE/contracts/$CONTRACT_ID/records" -H "authorization: Bearer $OPERATOR_TOKEN"
