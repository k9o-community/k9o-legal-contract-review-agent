#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"
CONTRACT_ID="<contract-id>"

curl -sS -X POST "$BASE/contracts/$CONTRACT_ID/review" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d '{"contract_text":"This Master Services Agreement is between Acme Ltd and the Customer. The Supplier shall indemnify the Customer without limit. Either party may terminate on 30 days notice. Renews each 1 January.","counterparty_name":"Acme Ltd"}'
