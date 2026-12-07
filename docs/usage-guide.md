# Legal Contract Review Agent: usage guide

This guide is for integrators and operators. Each task starts from an installed extension and ends in a result you can see. The placeholders (`<gateway-url>`, `<project-slug>`, `<contract-id>`, `<pending-change-id>`) are defined in the [README](README.md#8-placeholders). The snippets read an operator token from the `K9O_OPERATOR_TOKEN` environment variable, the shell snippets from `OPERATOR_TOKEN`.

Operators reach this extension only through the extension forwarder, signed in with a Console or CLI session. A personal access token is refused.

## Contents

0. [Create the collections](#create-the-collections)
1. [Send a contract and read the proposal](#1-send-a-contract-and-read-the-proposal)
2. [Approve the proposal and read the record back](#2-approve-the-proposal-and-read-the-record-back)
3. [Run a review and read the clauses](#3-run-a-review-and-read-the-clauses)
4. [List contracts](#4-list-contracts)
5. [Review a revised draft](#5-review-a-revised-draft)
6. [Erase a contract's records](#6-erase-a-contracts-records)

A concept used in every task: a write is a proposal. The extension never stores a record itself. It asks the gateway to queue the record, answers `proposal_status: "queued"`, and the record exists for reads only after an admin approves it in the platform approval queue.

## Create the collections

**Goal.** Have the collection the agent reads and writes in place before the first call.

An operator creates collections; the extension does not. This agent uses one collection:

- `review_records`: the review records. The manifest grants the agent `documents` propose, read and delete on it.

**Steps.** In the Console, open Data > Collections and create `review_records` in the project before the first use.

**When it goes wrong.** `409` `COLLECTION_MISSING`: the response names the collection in `collection`. Create it as above, then send the request again.

## 1. Send a contract and read the proposal

**Goal.** Register a contract and get its `contract_id`.

**Before you start.** The extension is installed. You have an operator token with PROJECT_EDITOR or higher.

**Steps.**

1. Call [`POST /contracts`](api-reference.md#post-contracts) with an operator token. Send `contract_text` (required, 1 to 200000 characters), and optionally `contract_type` and `counterparty_name`. The text is validated and discarded; this call makes no model call. A `contract_type` you name must be on the install setting `enabled_contract_types` (`MSA` only until you change it), or the call answers `412`.
2. Copy `contract_id` and `pending_change_id` from the response.

**Check.** `proposal_status` is `queued` and the stage is `contract_received`. If you left `contract_type` out it is `unknown`; the review route classifies the type.

**When it goes wrong.**

- `400` `K9O_VALIDATION_ERROR` with `contract_text must be a string of 1 to 200000 characters`: the text is empty, blank or too long.
- `400` with `contract_type must be one of NDA, MSA, SOW, employment, IP, vendor, lease, unknown`: use one of those values, case as written.
- `502` `LEGAL_CONTRACT_REVIEW_AGENT_WRITE_FAILED`: the proposal was not queued. Check Approvals for a pending change before you send again.

**Next.** [Approve the proposal](#2-approve-the-proposal-and-read-the-record-back).

## 2. Approve the proposal and read the record back

**Goal.** Turn the proposal into a record you can read.

**Before you start.** Task 1 done. An admin who can approve in the platform approval queue is available.

**Steps.**

1. Before approval, call [`GET /contracts/<contract-id>`](api-reference.md#get-contractscontract-id) with your `<contract-id>`. It answers 404.
2. An admin opens the platform approval queue in the Console, finds the change with your `<pending-change-id>` and approves it.
3. Call the same route again.

**Check.** `GET /contracts/<contract-id>` answers 200 with the record (`contract_id`, `contract_type`, `counterparty_name` when sent, `current_stage` `contract_received`, `created_at`), and the contract appears in `GET /contracts`.

**When it goes wrong.**

- `404` `LEGAL_CONTRACT_REVIEW_AGENT_NOT_FOUND` before approval, or with a wrong id. The id is exact; the message is the same in both cases.
- `400` `K9O_VALIDATION_ERROR` with `contract_id must be a string of 1 to 128 characters`: the id in the path is empty or longer than 128 characters.

**Next.** [Run a review](#3-run-a-review-and-read-the-clauses).

## 3. Run a review and read the clauses

**Goal.** Get the clauses, risks, obligations and summary for a contract, and store a record of the result.

**Before you start.** An operator token with PROJECT_EDITOR or higher. You have the contract text. A review needs no earlier submit: the id is yours, and `<contract-id>` can be one task 1 returned or a new one.

**Steps.**

1. Run `snippets/illustrative/review-a-contract.sh` (curl twin: `snippets/illustrative/review-a-contract.sh`). It sends the text again, because the extension kept none, plus an optional `counterparty_name`. It makes three model calls with `phi-3-mini`, then proposes the result.

   `snippets/illustrative/review-a-contract.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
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
   ```
2. Read the response. The clauses, obligations and summary are in this response only. The fields are listed in the [reference](api-reference.md#post-contractscontract-idreview).
3. An admin approves `<pending-change-id>` in the platform approval queue.
4. Read the stored clauses with `snippets/illustrative/read-a-contract.sh`. The clauses route returns the latest approved review.

   `snippets/illustrative/read-a-contract.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"
   CONTRACT_ID="<contract-id>"

   curl -sS "$BASE/contracts/$CONTRACT_ID" -H "authorization: Bearer $OPERATOR_TOKEN"
   curl -sS "$BASE/contracts/$CONTRACT_ID/clauses" -H "authorization: Bearer $OPERATOR_TOKEN"
   ```

**Check.** After approval `GET /contracts/<contract-id>` shows `current_stage` `review_summary_proposed` and the `overall_risk`.

**When it goes wrong.**

- `412` `LEGAL_CONTRACT_REVIEW_AGENT_CONTRACT_TYPE_NOT_CONFIGURED`: the model classified the contract as a type that is not on `enabled_contract_types`, or could not place it. Nothing was proposed. Add the type in the install settings (a change needs a fresh step-up), then send again.
- `503` `LEGAL_CONTRACT_REVIEW_AGENT_SETTINGS_UNAVAILABLE`, or `409` `LEGAL_CONTRACT_REVIEW_AGENT_SETTING_REFUSES_REVIEW`: an install setting could not be read, is not valid, or leaves no usable model or contract type. Nothing was sent to the model. Correct the setting and send again.
- `502` `LEGAL_CONTRACT_REVIEW_AGENT_INFERENCE_FAILED` with `The model call failed.`: nothing was proposed. Send the same request again.
- `404` `LEGAL_CONTRACT_REVIEW_AGENT_NOT_FOUND` from the clauses route with `No approved review has this contract id. The review may still be waiting for its checker.`: the review proposal is not approved, or only the intake is.
- `overall_risk` `red`, `clauses` empty and a message in `anomalies`: the model's answer could not be read as clauses. Send the text again.

**Next.** [List contracts](#4-list-contracts).

## 4. List contracts

**Goal.** See every contract that has an approved record, and page through them.

**Before you start.** At least one approved record. An operator token with PROJECT_VIEWER or higher.

**Steps.**

1. Run `snippets/illustrative/list-contracts.sh` (curl twin: `snippets/illustrative/list-contracts.sh`). It reads up to 50 contracts, newest first, and follows `next_cursor` until it is absent. Set `limit` (1 to 500) and `stage` to change what a page holds.

   `snippets/illustrative/list-contracts.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"

   # Optional query: limit (1 to 500, default 50), stage, cursor (the next_cursor of the previous page).
   curl -sS "$BASE/contracts?limit=50&stage=review_summary_proposed" -H "authorization: Bearer $OPERATOR_TOKEN"
   ```
2. Each item is one contract's summary, taken from its most advanced approved record.
3. To see which stage follows a stage, run `snippets/illustrative/next-stage.sh` (curl twin: `snippets/illustrative/next-stage.sh`). The stages advance in a fixed order, and `review_summary_proposed` is the last.

   `snippets/illustrative/next-stage.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"

   curl -sS "$BASE/stages/contract_received/transitions" -H "authorization: Bearer $OPERATOR_TOKEN"
   ```

**Check.** A contract you approved is in `items`. A contract whose proposal is pending is not.

**When it goes wrong.**

- `400` `K9O_VALIDATION_ERROR` with `limit must be an integer from 1 to 500`, `stage must be one of ...` or `cursor is not a cursor this route issued`: send a `limit` in range, a stage from the list in the message, and a cursor exactly as a previous page returned it.
- `scan_limited: true` in the response: the project holds more than 1000 approved records and the list can be incomplete. Erase records you no longer need.

**Next.** [Review a revised draft](#5-review-a-revised-draft).

## 5. Review a revised draft

**Goal.** Replace what the agent says about a contract after the contract text changes.

**Before you start.** A contract with an approved review (task 3) and the new text. The agent's instructions to the model are fixed; the contract text is the only thing you change.

**Steps.**

1. Run `snippets/illustrative/review-a-contract.sh` again with the same `<contract-id>` and the revised `contract_text`. A repeat run proposes a new record.

   `snippets/illustrative/review-a-contract.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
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
   ```
2. An admin approves the new `<pending-change-id>` in the platform approval queue.
3. Read `GET /contracts/<contract-id>/clauses`. It returns the clauses of the latest approved review, so it shows the revised draft's clauses. The older review record stays until you erase the contract.

**Check.** The clause ids and risks in the clauses response match the response of the new review.

**When it goes wrong.**

- The clauses are still the old ones: the new proposal is not approved yet. Approve it and read again.
- `GET /contracts/<contract-id>` shows the old `overall_risk`: the summary comes from the most advanced approved record, and from the later one on a tie. Approve the new review and read again.

**Next.** [Erase a contract's records](#6-erase-a-contracts-records).

## 6. Erase a contract's records

**Goal.** Remove every approved record of one contract.

**Before you start.** An operator token with PROJECT_ADMIN. A proposal still waiting for approval is not a record and is not removed; it lands if it is approved later, so decide it in Approvals first.

**Steps.**

1. Run `snippets/illustrative/erase-a-contract.sh` (curl twin: `snippets/illustrative/erase-a-contract.sh`) with `<contract-id>`.

   `snippets/illustrative/erase-a-contract.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"
   CONTRACT_ID="<contract-id>"

   # 200 with the count removed, 409 when a deletion was queued for approval (the erasure is not complete), 502 to run again.
   curl -sS -X DELETE "$BASE/contracts/$CONTRACT_ID/records" -H "authorization: Bearer $OPERATOR_TOKEN"
   ```
2. Read the count: `deleted` is the number of records removed.

**Check.** `GET /contracts/<contract-id>` answers `404` `LEGAL_CONTRACT_REVIEW_AGENT_NOT_FOUND`. Running the erase again answers 200 with `"deleted": 0`.

**When a person is erased on the platform.** The platform calls the agent's erasure hook (`POST /erasure`). The agent holds no email or platform user id, so it erases nothing and answers `deleted: 0` with `not_found` set to the count the platform reported (at least 1); the erasure receipt shows both. Erase the contract's records with this route.

**When it goes wrong.**

- `409` `LEGAL_CONTRACT_REVIEW_AGENT_ERASE_QUEUED`: a project approval policy queued a deletion. Nothing was removed by that call and the erasure is not complete; there is no `deleted` count.
Approve the queued change, or lift the policy, then run the snippet again. Records removed before the queued one stay removed.

- `502` `LEGAL_CONTRACT_REVIEW_AGENT_ERASE_FAILED`: the removal stopped part-way. Run the snippet again to continue.

**Next.** [Send a contract](#1-send-a-contract-and-read-the-proposal) again, or return to the [API reference](api-reference.md).
