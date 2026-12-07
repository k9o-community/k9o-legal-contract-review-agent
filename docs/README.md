# Legal Contract Review Agent

Legal Contract Review Agent reads the text of a contract you send it, classifies the contract type, sorts each clause into a category with a playbook finding and a red, yellow or green risk, lists the obligations and dates it finds, and proposes the result as a record that an admin approves in the platform approval queue. It runs on a platform-hosted model, calls no outside system, and is for operators and developers who build contract intake on a Kilimanjaro project.

This page is for evaluators and integrators. The [usage guide](usage-guide.md) walks the daily tasks and the [API reference](api-reference.md) lists every route, setting and error.

## Contents

1. [Quick start](#1-quick-start)
2. [What it does and does not do](#2-what-it-does-and-does-not-do)
3. [Requirements](#3-requirements)
4. [Install and configure](#4-install-and-configure)
5. [Troubleshooting](#5-troubleshooting)
6. [What it stores and where it sends data](#6-what-it-stores-and-where-it-sends-data)
7. [Limits](#7-limits)
8. [Placeholders](#8-placeholders)
9. [Where to go next](#9-where-to-go-next)

## 1. Quick start

Check these before you call a route. The first call is [`POST /contracts`](api-reference.md#post-contracts), which needs `contract_text` (1 to 200000 characters, required) and takes `contract_type` and `counterparty_name` as options.

- The extension is installed and enabled in the project.
- You hold an operator token with PROJECT_EDITOR or higher in that project. Reads need PROJECT_VIEWER, and erasing needs PROJECT_ADMIN.
- An admin can approve changes in the platform approval queue. Every submit and every review answers `queued`, and a read answers 404 until an admin approves the change.
- The collection `review_records`, which the extension proposes records into and reads them from, exists in the project.
- You have filled the placeholders in section 8: `<gateway-url>`, `<project-slug>` and your operator token. The snippets in `snippets/illustrative/` read the token from `K9O_OPERATOR_TOKEN`, the shell snippets from `OPERATOR_TOKEN`.

After the first call, read the record with [`GET /contracts/<contract-id>`](api-reference.md#get-contractscontract-id) once an admin has approved it. To run a review, call [`POST /contracts/<contract-id>/review`](api-reference.md#post-contractscontract-idreview). The [usage guide](usage-guide.md) walks these steps.

Set `K9O_GATEWAY_URL`, `K9O_PROJECT_SLUG` and `K9O_OPERATOR_TOKEN` ([Placeholders](#8-placeholders)), then make the first call:

Illustrative: shows the shape of the call. Replace the placeholders for your project.

```sh
#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/legal-contract-review-agent/api"

curl -sS -X POST "$BASE/contracts" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d '{"contract_text":"This Master Services Agreement is between Acme Ltd and the Customer. The Supplier shall indemnify the Customer without limit. Either party may terminate on 30 days notice. Renews each 1 January.","contract_type":"MSA","counterparty_name":"Acme Ltd"}'
```

Next: the [usage guide](usage-guide.md) and the [snippets](snippets/).

## 2. What it does and does not do

It does:

- Accept a contract in a request body and propose an intake record for it (`POST /contracts`). This call makes no model call.
- Run a review on contract text in a request body (`POST /contracts/<contract-id>/review`): three model calls that classify the contract type (`NDA`, `MSA`, `SOW`, `employment`, `IP`, `vendor`, `lease` or `unknown`), segment the text into clauses with a category, a playbook finding (`standard`, `acceptable-variation` or `requires-counsel-review`) and a risk (`red`, `yellow` or `green`), extract obligations (`deliverable`, `deadline`, `payment-milestone`, `renewal-date`), and write a summary with next steps.
- Compute one overall risk for the contract: `red` when any clause is red or the model's answer could not be read as clauses, `yellow` when more than a quarter of the clauses are yellow, otherwise `green`.
- Queue every result as a proposal. Nothing is stored until an admin approves it in the platform approval queue.
- Read approved records back: one contract, a list of contracts, the clauses of the latest approved review, and the next stage from a review stage.
- Erase every approved record of one contract (`DELETE /contracts/<contract-id>/records`, PROJECT_ADMIN).
- Check deadlines once a day, when you turn it on (`POST /schedules/deadline-check`, called by the platform scheduler, setting `scheduled_deadline_check_enabled`, off by default). It checks up to 1,000 stored records a day (5 pages of 200, within 20 seconds) and proposes at most 50 alert records a day, one per contract: for an obligation due date that is at least `deadline_grace_days` past (and less than that plus 30 days past, so the first run does not flood the queue), or a matter with no new record for `stale_matter_days` before its review summary. `deadline_grace_days` is whole days from 0 to 365 and defaults to 0 (an obligation is flagged from the day after its due date), so the window is grace to grace plus 30 days past due and each obligation is flagged once; `stale_matter_days` is whole days from 1 to 365 and defaults to 30. A value outside its range stops the check. Each proposal is built from a fresh read of that contract. It reads and proposes only: it sends no message, calls no model and approves nothing. It tries to emit one audit event per run with counts only; no event is written until the platform accepts extension audit events.
- Answer the platform's subject-erasure call (`POST /erasure`), stating what it could not match.
- Show a read-only Console page at `/extensions/legal-contract-review-agent/*`. It lists contract matters (`GET /contracts`, newest first, with a stage filter and Show more) and looks up one matter by contract ID, showing its summary and the clauses of its latest approved review (`GET /contracts/<contract-id>` and `GET /contracts/<contract-id>/clauses`). It reads as the signed-in operator, so it needs the project viewer role. Buttons open Approvals and the Audit log in the Console.

It does not:

- Read a file. It takes the contract as plain text in the request body. It does not read PDF or DOCX, run OCR, or listen for an upload event.
- Read a playbook from your project. The model sorts clauses into the three playbook findings from its own instructions; no firm playbook text, jurisdiction or practice-area setting is passed to it.
- Store contract text, clause text, redline text or obligation wording. The text is used for the model calls and discarded. The review response carries clause categories, risks and findings but no clause text and no redline.
- Send a redline or anything else to a counterparty, or sign or bind a party.
- Approve its own proposals. Every submit and every review answers `queued`; an admin approves it in the platform approval queue.
- Keep attorney notes, deviations, extractions or redline records.
- Search past contracts for precedent, track an obligation after the review, or send a reminder for a renewal date. The daily check proposes an alert record for a passed date; it sends nothing. The agent keeps no closed or resolved state for a matter, so an alert is raised once per date or stage and stays on the record.
- Take the model from the request. Every model call uses the model the `default_inference_model` install setting names (`phi-3-mini` unless you change it).
- Write events of its own. The one daily check tries to emit an audit event, and no event is written until the platform accepts them.
- Act on its two feature flags: no route reads them (section 4).
- Let the Console page submit a contract, run a review, or accept or modify anything. The page only reads. It shows no clause text, no redline and no obligation, because the routes it reads return none. Submits and reviews stay API calls, and their proposals are decided in Approvals.

## 3. Requirements

| Need | Detail |
|---|---|
| Project | A Kilimanjaro project with the extension installed. |
| Operator token | An operator token for the project. `GET` routes need PROJECT_VIEWER, `POST` routes PROJECT_EDITOR, the erase route PROJECT_ADMIN. |
| Approver | An admin who can approve changes in the platform approval queue. |
| Model | `phi-3-mini`, which the platform hosts, unless the `default_inference_model` install setting names `mistral-7b`, the second compatible model. No request selects one. |
| Vault, external account | None. The extension holds no credential and calls no external system. |
| To run the snippets | `curl`. |

## 4. Install and configure

Install the extension from the catalogue into the project. It declares eight install settings, all protected (a change needs a fresh step-up): `scheduled_deadline_check_enabled` (off by default), `deadline_grace_days` (whole days, 0 to 365, default 0), `stale_matter_days` (whole days, 1 to 365, default 30), `monitoring_cadence` (`daily` or `weekly`, default `daily`), `enabled_contract_types` (default `MSA` only), `inference_models_allowlist` (default `phi-3-mini`), `default_inference_model` (default `phi-3-mini`) and `audit_inference_execution_enabled` (off by default). The daily check runs only when you turn its setting on. **A review is refused with `412` for a contract the model classifies as a type that is not in `enabled_contract_types`, so add the types you review (NDA, SOW, employment, IP, vendor, lease) after install.** The agent reads the settings on every request, and while it cannot read them, or one is not valid, a review is refused and nothing is sent to the model.

Every model call uses the model the `default_inference_model` install setting names, which must be on `inference_models_allowlist`. It is not read from the request body.

## 5. Troubleshooting

| You see | Cause | Fix |
|---|---|---|
| `404` `LEGAL_CONTRACT_REVIEW_AGENT_NOT_FOUND` right after a submit or a review | The proposal is not approved yet | An admin approves `<pending-change-id>` in the platform approval queue, then read again. |
| `400` `K9O_VALIDATION_ERROR` | A field is missing, empty or over its limit. The message names the field | Fix the field named in `error` and send again. |
| `412` `LEGAL_CONTRACT_REVIEW_AGENT_CONTRACT_TYPE_NOT_CONFIGURED` | The model classified the contract as a type that is not in `enabled_contract_types` (or could not place it), or a submit named such a type. Nothing was proposed | Add the type to `enabled_contract_types` in the install settings, then send again. |
| `503` `LEGAL_CONTRACT_REVIEW_AGENT_SETTINGS_UNAVAILABLE` | The install settings could not be read, or one is not valid. Nothing was sent to the model | Correct the setting, or send again if the read failed. |
| `409` `LEGAL_CONTRACT_REVIEW_AGENT_SETTING_REFUSES_REVIEW` | The default model is not on the allowed models, or no contract type is enabled | Fix `default_inference_model`, `inference_models_allowlist` or `enabled_contract_types`. |
| `502` `LEGAL_CONTRACT_REVIEW_AGENT_INFERENCE_FAILED` | The model call failed. Nothing was proposed | Send the same review again. |
| `502` `LEGAL_CONTRACT_REVIEW_AGENT_WRITE_FAILED` | The proposal was not queued, or the gateway answered it as anything but `pending` | Send again. Check Approvals first to avoid a repeat proposal. |
| `409` `LEGAL_CONTRACT_REVIEW_AGENT_ERASE_QUEUED` | An approval policy queued a deletion. The erasure is not complete | Approve the queued change or lift the policy, then call the erase route again. |
| `409` `COLLECTION_MISSING` | The collection `review_records` does not exist in the project | An operator creates it in the Console (Data > Collections), then send again. See the [usage guide](usage-guide.md#create-the-collections). |
| A review answers `overall_risk` `red` with an empty `clauses` list | The model's answer could not be read as clauses; `anomalies` says so | Send the text again. If it repeats, send a shorter or cleaner text. |
| A list is shorter than expected | Unapproved proposals are not listed, or `scan_limited` is `true` | Approve the pending changes. When `scan_limited` is `true`, erase records you no longer need. |

The full error list with reasons is in the [API reference](api-reference.md#5-errors).

## 6. What it stores and where it sends data

**Stored.** One collection, `review_records`, holds approved records only. A record holds:

| Field | Held |
|---|---|
| `contract_id`, `record_kind` (`intake`, `review` or `alert`), `contract_type`, `current_stage`, `created_at`, `updated_at`, `model` | Always. |
| `counterparty_name` | Only when you sent one. It can be personal or confidential data. The records are keyed by your contract id, and no field holds an email or a platform user id, so the manifest declares the collection with subject kind `external`. The platform's erasure call (`POST /erasure`) cannot match a person to a record: it answers `deleted: 0` and `not_found: <count>`. Erase a contract's records with `DELETE /contracts/<contract-id>/records`. |
| `overall_risk`, `clauses` (id, category, playbook finding, risk), `obligations` (type, due date), `review_summary`, `anomalies` | On a review record. The summary is the model's text and can be confidential. |
| `anomalies` (`deadline_passed:<date>` or `stale_matter:<stage>`) | On an `alert` record the daily check proposes. An alert holds only the contract id, the type, the stage, these flags and the timestamps. |

No contract text, clause text, redline text or obligation wording is stored. There is no retention period: a record stays until you erase it with `DELETE /contracts/<contract-id>/records`.

The extension creates no SQL table.

**Sent.** The extension calls no outside host. Each review makes three model calls through the gateway to the platform-hosted model the install setting `default_inference_model` names (`phi-3-mini` unless changed), and sends the contract text (up to 200000 characters) in them. The contract type call sends the first 2000 characters.

## 7. Limits

| Limit | Value |
|---|---|
| `contract_text` | 1 to 200000 characters |
| `counterparty_name` | 1 to 200 characters |
| `contract_id` in a path | 1 to 128 characters |
| List page size | 1 to 500, default 50 |
| Records scanned by one list or read | 1000, read in pages of 200. Past that the list answers `scan_limited: true` |
| Review summary | 2000 characters |
| Next steps | 10 items of up to 500 characters |
| Obligation `summary` | 500 characters |
| Erase | Up to 5000 records per call, deleted in pages of 100. Call again to continue |
| Daily check | 200 records per page, 5 pages, 20 seconds, 50 alerts and 100 re-reads per run |
| Rate limit | The extension sets none |

## 8. Placeholders

Placeholders used in this folder:

| Placeholder | Meaning |
|---|---|
| `<gateway-url>` | The base address of your Kilimanjaro gateway. |
| `<project-slug>` | The slug of your project. |
| `<operator-token>` | An operator token for the project, sent as `Authorization: Bearer <operator-token>`. The snippets read it from the `K9O_OPERATOR_TOKEN` environment variable and the shell snippets from `OPERATOR_TOKEN`. It is the access token from a Console sign-in or from CLI device login. A personal access token is refused. |
| `<contract-id>` | The `contract_id` the submit response returns, or an id you choose for a review. 1 to 128 characters. |
| `<pending-change-id>` | The `pending_change_id` a proposal returns; you find it in Approvals. |

All routes are under `<gateway-url>/@<project-slug>/extensions/legal-contract-review-agent/api`.

The snippets read these environment variables:

| Variable | Value |
|---|---|
| `K9O_GATEWAY_URL` | The value of `<gateway-url>`. |
| `K9O_PROJECT_SLUG` | The value of `<project-slug>`. |
| `K9O_OPERATOR_TOKEN` | An operator token for the project. |

## 9. Where to go next

- [Usage guide](usage-guide.md): submit, approve, review, read, correct and erase, task by task.
- [API reference](api-reference.md): every route, table, setting and error.
