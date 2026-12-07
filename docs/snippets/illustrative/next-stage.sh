#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"

curl -sS "$BASE/stages/contract_received/transitions" -H "authorization: Bearer $OPERATOR_TOKEN"
