# Legal Contract Review Agent: API reference

This page is for operators and integrators. It lists every function, route, table, setting and error the extension exposes. The extension has one schedule (`deadline-check`) and eight install settings. It writes no events of its own: the daily check tries to emit one audit event, and no event is written until the platform accepts them.

All routes are under `<gateway-url>/@<project-slug>/extensions/legal-contract-review-agent/api` and need an operator token (`Authorization: Bearer <operator-token>`). Placeholders are defined in the [README](README.md#8-placeholders). Errors come back as `{ "ok": false, "error": string, "code": string }`.

A failure also carries `message` (the same text as `error`) and `context` (the other fields of the failure).

## Contents

1. [Functions](#1-functions)
2. [Routes](#2-routes)
3. [Tables and collections](#3-tables-and-collections)
4. [Settings](#4-settings)
5. [Errors](#5-errors)

## 1. Functions

### `bff`

The one function that serves every route in section 2. It runs as a sandboxed function on the `bun` runtime, builds its gateway client from the token of each request, and keeps no state between requests.

| | |
|---|---|
| Called by | The gateway, when an operator calls a route in section 2 |
| Needs | The role of the route called |
| Idempotent | Per route, see section 2 |
| Limits | None set by the extension |

Any method other than `GET` or `POST` on `/contracts` answers `405` `K9O_VALIDATION_ERROR`.

## 2. Routes

Types in the tables are wire types. `ISO 8601 timestamp` is a UTC string such as `2026-01-01T00:00:00Z`. The enums used below:

| Name | Values |
|---|---|
| `ContractType` | `NDA`, `MSA`, `SOW`, `employment`, `IP`, `vendor`, `lease`, `unknown` |
| `ReviewStage` | `contract_received`, `text_extracted`, `contract_type_classified`, `clauses_segmented`, `clauses_classified_against_playbook`, `risk_scored_per_clause`, `redline_suggestions_drafted`, `obligations_extracted`, `review_summary_proposed` |
| `RiskScore` | `red`, `yellow`, `green` |
| `PlaybookFinding` | `standard`, `acceptable-variation`, `requires-counsel-review` |
| Clause `kind` | `parties`, `obligations`, `indemnification`, `termination`, `IP`, `non-compete`, `arbitration`, `governing-law`, `other` |
| Obligation `type` | `deliverable`, `deadline`, `payment-milestone`, `renewal-date` |

### `POST /contracts`

Accepts a contract and proposes its intake record. Makes no model call.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: every call assigns a new `contract_id` and proposes a new record |
| Limits | `contract_text` 200000 characters |

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `contract_text` | string | yes | | 1 to 200000 characters, not blank. Validated and discarded; never stored. |
| `contract_type` | string | no | `unknown` | One of `ContractType`. Stored as given. |
| `counterparty_name` | string | no | none | 1 to 200 characters. Stored on the record; can be personal data. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `contract_id` | string | Assigned by the extension. |
| `contract_type` | string | `ContractType`. |
| `counterparty_name` | string | Present only when you sent one. |
| `current_stage` | string | Always `contract_received`. |
| `created_at` | ISO 8601 timestamp | |
| `proposal_status` | string | Always `queued`. |
| `pending_change_id` | string | The change an admin approves in the platform approval queue. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `body must be an object`; `contract_text must be a string of 1 to 200000 characters`; `counterparty_name must be a string of 1 to 200 characters`; `contract_type must be one of NDA, MSA, SOW, employment, IP, vendor, lease, unknown` | Fix the field the message names. |
| `LEGAL_CONTRACT_REVIEW_AGENT_WRITE_FAILED` | 502 | The proposal was not queued, or the gateway answered it as anything but `pending` | Check Approvals, then send again. |

**Example**: `snippets/illustrative/submit-a-contract.sh`, `snippets/illustrative/submit-a-contract.sh`

### `POST /contracts/<contract-id>/review`

Runs three model calls on the text in the body and proposes the result as a review record at stage `review_summary_proposed`.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: a repeat run proposes a new record. The `contract_id` is yours, and an earlier submit is not needed |
| Limits | `contract_text` 200000 characters; one model for all three calls, the one `default_inference_model` names (`phi-3-mini` unless changed) |

**Input** (JSON body; `contract-id` is 1 to 128 characters in the path)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `contract_text` | string | yes | | 1 to 200000 characters, not blank. Sent to the model, never stored. |
| `counterparty_name` | string | no | none | 1 to 200 characters. Stored on the review record. |

The body takes no `contract_type` and no model; the model classifies the type. The settings `enabled_contract_types`, `inference_models_allowlist`, `default_inference_model` and `audit_inference_execution_enabled` are read fresh on every review. A review is refused with `503` while they cannot be read or one is not valid, and with `409` when the default model is not on the allowed models or no contract type is enabled; in both cases nothing is sent to the model. When the classification (the first model call) names a type that is not enabled, or `unknown`, the review stops with `412` and nothing is proposed. With `audit_inference_execution_enabled` on, each model call tries to emit one audit event holding the model, the outcome and the token count, never contract content; no event is written until the platform accepts them, and the response then carries `audit: "failed"`.

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `contract_id` | string | The id from the path. |
| `contract_type` | string | `ContractType`, as the model classified it. |
| `current_stage` | string | Always `review_summary_proposed`. |
| `overall_risk` | string | `RiskScore`. `red` when any clause is red or `anomalies` is not empty; `yellow` when more than a quarter of the clauses are yellow; otherwise `green`. |
| `clauses` | array of object | In the order found. Each has `clause_id` (`<contract-id>:clause-<n>`), `kind` (clause kind), `risk` (`RiskScore`), `playbook_finding` (`PlaybookFinding`). No clause text and no redline. |
| `obligations` | array of object | Each has `obligation_id` (`<contract-id>:obligation-<n>`), `summary` (up to 500 characters, the model's wording), `type` (obligation type) and `due_date` (string, only when the model gave one). Returned in this response only. |
| `summary` | string | The model's risk summary, up to 2000 characters. |
| `recommended_next_steps` | array of string | Up to 10 items of up to 500 characters. |
| `anomalies` | array of string | Empty, or says the model's answer could not be read as clauses. |
| `pending_change_id` | string | The change an admin approves in the platform approval queue. |
| `proposal_status` | string | Always `queued`. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `contract_id must be a string of 1 to 128 characters`; `body must be an object`; `contract_text must be a string of 1 to 200000 characters`; `counterparty_name must be a string of 1 to 200 characters` | Fix the field the message names. |
| `LEGAL_CONTRACT_REVIEW_AGENT_CONTRACT_TYPE_NOT_CONFIGURED` | 412 | The contract type is not enabled (install setting `enabled_contract_types`) | Enable the type, then send again. |
| `LEGAL_CONTRACT_REVIEW_AGENT_SETTINGS_UNAVAILABLE` | 503 | The install settings could not be read, or one is not valid | Correct the setting, or send again. |
| `LEGAL_CONTRACT_REVIEW_AGENT_SETTING_REFUSES_REVIEW` | 409 | The default model is not on the allowed models, or no contract type is enabled | Fix the settings. |
| `LEGAL_CONTRACT_REVIEW_AGENT_INFERENCE_FAILED` | 502 | A model call failed. Nothing was proposed | Send the same request again. |
| `LEGAL_CONTRACT_REVIEW_AGENT_WRITE_FAILED` | 502 | The proposal was not queued, or the gateway answered it as anything but `pending` | Check Approvals, then send again. |

**Example**: `snippets/illustrative/review-a-contract.sh`, `snippets/illustrative/review-a-contract.sh`

### `GET /contracts`

Lists the contracts that have an approved record, one summary each, newest first.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | A call scans at most 1000 approved records, in pages of 200 |

A contract's summary is taken from its most advanced approved record (the later one on a tie). Pending proposals are not listed.

**Input** (query)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `limit` | integer | no | 50 | 1 to 500. |
| `stage` | string | no | all | One of `ReviewStage`. Keeps contracts whose summary is at that stage. |
| `cursor` | string | no | first page | The `next_cursor` of a previous page. Opaque. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `items` | array of object | Each has `contract_id` (string), `contract_type` (string), `counterparty_name` (string, only when held), `current_stage` (`ReviewStage`), `overall_risk` (`RiskScore`, only when held), `created_at` (ISO 8601 timestamp, the earliest of the contract's records). |
| `next_cursor` | string | Present when another page exists. |
| `scan_limited` | boolean | `true` when more than 1000 approved records exist and the list can be incomplete. Absent otherwise. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `limit must be an integer from 1 to 500`; `stage must be one of <the ReviewStage values>`; `cursor is not a cursor this route issued` | Send a limit in range, a listed stage, and a cursor as returned. |
| `LEGAL_CONTRACT_REVIEW_AGENT_READ_FAILED` | 502 | The records could not be read | Send again. |

**Example**: `snippets/illustrative/list-contracts.sh`, `snippets/illustrative/list-contracts.sh`

### `GET /contracts/<contract-id>`

Returns one contract's summary from its approved records.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | `contract-id` 1 to 128 characters; scans at most 1000 approved records |

**Output** (200): the same fields as one item of the list above. `counterparty_name` is the latest one given on any record of the contract; `created_at` is the earliest record's.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `contract_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `LEGAL_CONTRACT_REVIEW_AGENT_NOT_FOUND` | 404 | `No approved record has this contract id. It may still be waiting for its checker.` | Check the id; approve the pending change. |
| `LEGAL_CONTRACT_REVIEW_AGENT_READ_FAILED` | 502 | The contract could not be read | Send again. |

**Example**: `snippets/illustrative/read-a-contract.sh`, `snippets/illustrative/read-a-contract.sh`

### `GET /contracts/<contract-id>/clauses`

Returns the clauses of the latest approved review of the contract.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | `contract-id` 1 to 128 characters; scans at most 1000 approved records |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `contract_id` | string | |
| `clauses` | array of object | Each has `clause_id`, `kind`, `risk`, `playbook_finding`, as in the review response. No clause text. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `contract_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `LEGAL_CONTRACT_REVIEW_AGENT_NOT_FOUND` | 404 | `No approved review has this contract id. The review may still be waiting for its checker.` | Approve the review proposal, or run a review. |
| `LEGAL_CONTRACT_REVIEW_AGENT_READ_FAILED` | 502 | The clauses could not be read | Send again. |

**Example**: `snippets/illustrative/read-a-contract.sh`, `snippets/illustrative/read-a-contract.sh`

### `GET /stages/<stage>/transitions`

Returns the stage that follows a review stage. Stages advance in the order of `ReviewStage`; none goes back.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes. It reads no data |
| Limits | None |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `from` | string | The stage from the path. |
| `next_stages` | array of string | One `ReviewStage`, or an empty array from `review_summary_proposed`. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `stage must be one of <the ReviewStage values>` | Send a stage from the list. |

**Example**: `snippets/illustrative/next-stage.sh`, `snippets/illustrative/next-stage.sh`

### `DELETE /contracts/<contract-id>/records`

Removes every approved record of one contract (intake and reviews). A proposal still waiting for approval is not a record and is not removed.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_ADMIN, in the project of the URL |
| Idempotent | yes: a repeat call removes what is left and answers `deleted: 0` when nothing is |
| Limits | Up to 5000 records per call, in pages of 100 |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `contract_id` | string | |
| `deleted` | integer | Records removed by this call. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `contract_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `LEGAL_CONTRACT_REVIEW_AGENT_ERASE_QUEUED` | 409 | An approval policy queued a deletion; it was not applied and no `deleted` count is returned | Approve the queued change or lift the policy, then call again. |
| `LEGAL_CONTRACT_REVIEW_AGENT_ERASE_FAILED` | 502 | The removal stopped, or more than 5000 records matched | Call again to continue. |

**Example**: `snippets/illustrative/erase-a-contract.sh`, `snippets/illustrative/erase-a-contract.sh`

### `POST /schedules/deadline-check`

The scheduled deadline and stale-matter check. The platform scheduler calls it once a day for the schedule `deadline-check` (`@daily`, UTC); an operator cannot call it, and it has no operator role. The body is never read, and the scheduler sends none. A caller that is not the scheduler for `deadline-check` is refused with 403 before anything is read.

| | |
|---|---|
| Called by | the platform scheduler, for the schedule `deadline-check` |
| Needs | no operator role |
| Enabled by | the install setting `scheduled_deadline_check_enabled`, off by default ([section 4](#4-settings)) |
| Idempotent | yes once approved. A contract whose flag is already on an approved record is skipped. |
| Limits | 200 records per page, 5 pages, 20 seconds, 50 alerts and 100 re-reads per call |

**What it does.** The first thing every call does is read `scheduled_deadline_check_enabled`. While it is off the call answers `{ "skipped": "disabled" }`, and while it cannot be read or is not a boolean, `{ "skipped": "settings_unavailable" }`. `deadline_grace_days` and `stale_matter_days` come back in the same config read: a missing value is its default (0 for `deadline_grace_days`, 30 for `stale_matter_days`), and a value that is present but is not an integer in its range (0 to 365 for grace, 1 to 365 for stale) also answers `{ "skipped": "settings_unavailable" }`, never a guessed value. Neither skip reads a record or proposes anything, and an unreadable setting is never treated as on. When it is on, the call reads approved records in pages and uses only the contract id, record kind, stage, update time, obligation due dates and anomaly flags; it does not use the counterparty name, clauses or summary. It flags two things per contract:

- `deadline_passed:<date>`: an obligation due date in the latest approved review that is at least `deadline_grace_days` past (a date is over when its UTC day is over) and less than `deadline_grace_days` + 30 days past (with the default 0, from the day after the due date for 30 days). Each obligation is flagged once. The upper bound keeps the first call from flooding the queue with old dates.
- `stale_matter:<stage>`: the contract has not reached `review_summary_proposed` and has had no new record for `stale_matter_days`.

For each contract with a flag not yet on an approved record, oldest matter first, the call reads that contract's records again by id, decides again on what it finds, and proposes one `alert` record into `review_records` through Maker-Checker: the contract id, the contract type and stage from the contract's current latest record, and the new flags in `anomalies`. A contract that shows nothing new on the re-read is skipped. If a re-read fails, the call stops with `stopped: "reread_failed"` and proposes nothing from the earlier copy. An admin approves each proposal in the platform approval queue; nothing is stored until then, and a proposal still waiting is not visible to the check, so the next call can propose the same flag again until an admin decides it. The call writes no record and approves nothing, calls no model, sends no message and opens no outbound connection. The agent keeps no closed or resolved state, so it cannot skip a matter because it is closed.

Each call tries to emit one audit event with counts only (no contract id, no content). The platform does not accept extension audit events yet, so no event is written until it does.

**Output** (HTTP 200)

| Field | Type | Notes |
|---|---|---|
| `skipped` | string | `disabled` or `settings_unavailable`. Present instead of the fields below. |
| `ran` | boolean | `true` when the check ran. |
| `records_read` | integer | Records read this call, including re-reads. |
| `proposals` | integer | Alert records proposed this call. |
| `alerts` | integer | Equal to `proposals`: an alert is a proposed record, never a message. |
| `stopped` | string or null | `page_cap`, `time_budget`, `proposal_cap`, `reread_cap` or `reread_failed` when the call ended early; the next daily call continues. `null` when it finished. |
| `audit` | string | `failed`, present when the audit event could not be recorded. Until the platform accepts extension audit events, every call carries it. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `LEGAL_CONTRACT_REVIEW_AGENT_SCHEDULE_CALLER_REQUIRED` | 403 | The caller is not the scheduler for `deadline-check`. Nothing was read. | Nothing; only the platform scheduler calls this route. |
| `COLLECTION_MISSING` | 409 | `review_records` does not exist in the project. | An operator creates it; the next scheduled call continues. |
| `LEGAL_CONTRACT_REVIEW_AGENT_READ_FAILED` | 502 | The page read failed. | The next scheduled call continues. |
| `LEGAL_CONTRACT_REVIEW_AGENT_WRITE_FAILED` | 502 | A proposal failed. | The next scheduled call continues. |

### `POST /erasure`

The platform's subject-erasure call, declared as the manifest's `erasure_hook`. Only the platform calls it; it takes no operator role and answers an operator 404.

**Input**

| Field | Type | Notes |
|---|---|---|
| `deliveryId`, `erasureId`, `subjectId` | string | 1 to 128 characters each. Opaque ids; the call carries no email, phone or name. |
| `matches` | array | Optional. Each item has `name` (a declared collection) and `count` (rows the platform matched). |

**Output** (200): `{ "status": "done", "outcome": { ... } }`. The outcome holds integer counts only:

| Key | Meaning |
|---|---|
| `deleted` | Records the agent erased for the subject: always 0, because a review record holds a contract id and a free-text counterparty name, never an email or a platform user id. |
| `not_found` | The count the platform reported as matched but not matched by the agent, and at least 1 so the receipt never shows a silent zero. |

A subject's records are erased with [`DELETE /contracts/<contract-id>/records`](#delete-contractscontract-idrecords).

**Errors**: `K9O_VALIDATION_ERROR` (400) when an id is missing or `matches` is malformed.

## 3. Tables and collections

### `review_records`

The collection the routes write (by approved proposal), read and erase from. A document has these fields; none has an index declared by the extension.

| Field | Type | Nullable | Default | Meaning |
|---|---|---|---|---|
| `contract_id` | string | no | | The contract id. |
| `record_kind` | string | no | | `intake`, `review` or `alert`. |
| `contract_type` | string | no | | `ContractType`. |
| `counterparty_name` | string | yes | absent | Only when the caller gave one. |
| `current_stage` | string | no | | `ReviewStage`. |
| `overall_risk` | string | yes | absent | `RiskScore`. Review records only. |
| `clauses` | array of object | yes | absent | `clause_id`, `category`, `playbook_finding`, `risk`. Review records only. |
| `obligations` | array of object | yes | absent | `type`, `due_date` (when given). No wording. |
| `review_summary` | object | yes | absent | `risk_summary` (string), `recommended_next_steps` (array of string). |
| `anomalies` | array of string | yes | absent | Review records, and the flags `deadline_passed:<date>` and `stale_matter:<stage>` on `alert` records. |
| `model` | string | yes | absent | The model the review used (`phi-3-mini` or `mistral-7b`), on review records. |
| `created_at`, `updated_at` | ISO 8601 timestamp | no | | |

| | |
|---|---|
| Who can write | The extension, by a proposal that an admin approves in the platform approval queue; its erase route deletes. |
| Who can read | The routes, for approved records only. |
| Retention | None. A record stays until the erase route removes it. |
| Largest read | One list or read scans 1000 records, in pages of 200. |

## 4. Settings

Eight install settings, all protected, and no feature flag. Each is read fresh on every request or run; a request body cannot set one.

| Key | Type | Default | Protected | Meaning |
|---|---|---|---|---|
| `scheduled_deadline_check_enabled` | boolean | `false` | yes | Switches the daily deadline check on. A change needs a fresh step-up. While it is off, or while it cannot be read, `POST /schedules/deadline-check` does nothing. The agent reads it with its own token and never writes it; a request body cannot set it. |
| `deadline_grace_days` | integer, 0 to 365 | `0` | yes | Days past an obligation date before it is flagged. 0 flags an obligation from the day after its due date. The check flags an obligation once it is at least this many days past its due date, and only while it is less than this many days plus 30 days past (the window is grace to grace plus 30 days), once per obligation. A value that is not a whole number from 0 to 365 stops the check (`settings_unavailable`). |
| `stale_matter_days` | integer, 1 to 365 | `30` | yes | Days without a new record before a matter is flagged. A matter that has not reached `review_summary_proposed` is stale after this many days with no new record. A value that is not a whole number from 1 to 365 stops the check (`settings_unavailable`). |

| `monitoring_cadence` | enum, `daily` or `weekly` | `daily` | yes | Applies only while the daily check is on. `weekly` does the check's work on Mondays (UTC) and answers `{ "skipped": "not_due_today" }` on the other days, so a flag can come up to six days later. A value that is not `daily` or `weekly` stops the check (`settings_unavailable`). |
| `enabled_contract_types` | list of `NDA`, `MSA`, `SOW`, `employment`, `IP`, `vendor`, `lease` | `["MSA"]` | yes | The contract types a review may be proposed for. A review whose classified type is not on the list (or is `unknown`) is refused with 412 after the classification call and nothing is proposed. `POST /contracts` with a `contract_type` not on the list is refused with 412; a submit that names no type is not checked. An empty list refuses every review (409) before any model call. |
| `inference_models_allowlist` | list of `phi-3-mini`, `mistral-7b` | `["phi-3-mini"]` | yes | The models a review may call. The default model must be on it, else a review is refused (409). |
| `default_inference_model` | enum, `phi-3-mini` or `mistral-7b` | `phi-3-mini` | yes | The one model all three calls of a review use. Never taken from a request. |
| `audit_inference_execution_enabled` | boolean | `false` | yes | When on, each model call tries to emit one audit event (model, outcome, token count; no contract content). Best effort: no event is written until the platform accepts extension audit events, and the review response then carries `audit: "failed"`. |

An unreadable settings read, or a value that is not of its declared shape, refuses a review with 503 (`LEGAL_CONTRACT_REVIEW_AGENT_SETTINGS_UNAVAILABLE`) and nothing is sent to the model; it is never read as a default.

## 5. Errors

Every error body is `{ "ok": false, "error": string, "code": string }`; `COLLECTION_MISSING` also carries `collection`. A retry can succeed for the `502` codes. A `400` or `404` repeats until the request or the approval state changes.

| Code | Status | Reasons (the `error` text) | Retry can succeed |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `body must be an object`; `contract_text must be a string of 1 to 200000 characters`; `counterparty_name must be a string of 1 to 200 characters`; `contract_type must be one of NDA, MSA, SOW, employment, IP, vendor, lease, unknown`; `contract_id must be a string of 1 to 128 characters`; `limit must be an integer from 1 to 500`; `stage must be one of <the ReviewStage values>`; `cursor is not a cursor this route issued` | No, fix the request |
| `K9O_VALIDATION_ERROR` | 405 | `<method> is not served on this path.` for a method other than `GET` or `POST` on `/contracts` | No |
| `LEGAL_CONTRACT_REVIEW_AGENT_NOT_FOUND` | 404 | `No approved record has this contract id. It may still be waiting for its checker.` (get); `No approved review has this contract id. The review may still be waiting for its checker.` (clauses) | After approval |
| `LEGAL_CONTRACT_REVIEW_AGENT_INFERENCE_FAILED` | 502 | `The model call failed.` | Yes |
| `LEGAL_CONTRACT_REVIEW_AGENT_WRITE_FAILED` | 502 | `The contract could not be proposed.` (submit); `The review could not be proposed.` (review) | Yes |
| `LEGAL_CONTRACT_REVIEW_AGENT_READ_FAILED` | 502 | `The contracts could not be read.` (list); `The contract could not be read.` (get); `The clauses could not be read.` (clauses) | Yes |
| `LEGAL_CONTRACT_REVIEW_AGENT_ERASE_FAILED` | 502 | `The records could not be removed; call again to continue.` | Yes |
| `LEGAL_CONTRACT_REVIEW_AGENT_ERASE_QUEUED` | 409 | `A record deletion was queued for approval and has not been applied; the erasure is NOT complete. Approve the queued change or lift the approval policy, then call again: it is safe to run again.` | After approval or after lifting the policy |
| `LEGAL_CONTRACT_REVIEW_AGENT_SCHEDULE_CALLER_REQUIRED` | 403 | `This route is called only by the platform scheduler for its declared schedule.` | No |
| `COLLECTION_MISSING` | 409 | `The collection "review_records" does not exist in this project. An operator creates it in the Console (Data > Collections) before this route can be used.` Any route that reads, proposes or deletes records can answer it; the body also carries `collection` | After an operator creates the collection |
