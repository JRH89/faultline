# Faultline: AI-Native Incident Investigation & Verified Runbook Platform

**Date:** 2026-12-01
**Status:** Implemented
**Owner:** Jared Hooker

---

## 1. Intent and Why

Engineering teams lose hours reconstructing outages from scattered logs, git history, and stale runbooks. Most AI "incident summarizers" just summarize pasted text without inspecting real code or verifying whether their claims are grounded in evidence.

**Faultline** is a full, shippable Ruby on Rails 8 product for incident investigation and verified runbook authoring, built with two-way Model Context Protocol (MCP) support:

1. **As a real product:** Teams sign up, connect GitHub repositories (and optional read-only MCP servers), submit incidents via UI or webhook, watch a bounded AI agent investigate using read-only MCP tools, verify every cited file/commit/log excerpt deterministically in code, review and approve the resulting runbook, export Markdown, and expose approved runbooks back to Claude Code, Cursor, or on-call agents over an authenticated MCP endpoint.
2. **As a public portfolio product:** Includes a polished landing page, a zero-friction interactive demo (`/demo`) backed by a bundled sample microservice repo and 3 seeded incidents (live rate-limited runs + automatic replay fallback), a public GitHub repository, and a runnable `bin/eval` suite proving real AI engineering rigor.

---

## 2. Goals, Non-Goals, and Anti-Goals

### Goals
- **Shippable Rails 8 product:** Real authentication, workspace isolation, persistent PostgreSQL storage, repository connections, scoped MCP API tokens, revisioned runbooks, Markdown export, webhook intake, and Docker deployment.
- **Bounded, observable agent loop:** Solid Queue background jobs run a multi-step tool-calling agent behind a thin LLM provider adapter (Anthropic Claude default) and stream every tool call, argument, result excerpt, latency, and token/cost metric live to the browser via Hotwire / Turbo Streams.
- **Two-way MCP (Streamable HTTP):**
  - **MCP Client (investigation):** Agent inspects repositories, git commits, log slices, and existing workspace runbooks exclusively through scoped read-only MCP tools.
  - **MCP Server (knowledge distribution):** Authenticated `/mcp` endpoint exposes *only* approved runbooks and resolved incidents to external MCP clients (Claude Code, Cursor, Claude Desktop, custom agents).
- **Deterministic citation verification:** Before human review, Ruby code verifies every cited file path, line range, commit SHA, log excerpt, and runbook reference against the recorded tool outputs and raw incident input, marking each citation `verified` or `unverified` with a concrete reason.
- **Explicit human approval boundary:** Agents only produce drafts. A human edits and approves a draft before it becomes an immutable `RunbookRevision` and enters the workspace MCP index.
- **Built-in eval suite (`bin/eval`):** Self-contained synthetic incident fixtures that score root-cause accuracy, citation verification rate, tool efficiency, latency, and cost in both `--mode=live` and `--mode=replay`.
- **Zero-friction public demo (`/demo`):** Visitors can trigger an investigation on realistic seeded incidents against a bundled sample repo without signing up, with rate-limited live runs and graceful recorded-replay fallback.

### Non-Goals (v1)
- Automated remediation, shell command execution, or any write access to production systems or repositories.
- Stripe billing, paid tiers, SAML/SSO, or granular RBAC beyond workspace ownership and basic membership.
- Vendor-specific OAuth integrations for PagerDuty, Datadog, or Slack (a generic bearer-authenticated `POST /api/v1/incidents` webhook endpoint covers external alert ingestion in v1).
- Separate React/Next.js frontend SPA (keep the entire web app idiomatic Rails 8 + Hotwire + Tailwind).

### Anti-Goals
- A demo-only toy without real authentication, workspace isolation, or persistence.
- A thin "paste text, get summary" LLM wrapper with no multi-step tool loop or deterministic verification.
- Unchecked AI citations presented as verified facts.
- MCP tools that can traverse outside a cloned repo, execute arbitrary shell commands, or leak credentials/tokens into model context or logs.

---

## 3. Approaches Considered

| Approach | Summary | Tradeoff |
|---|---|---|
| **A. Faultline: Incident-to-Runbook Agent Platform (Selected)** | Full Rails 8 SaaS + two-way MCP + deterministic citation verifier + eval suite + zero-friction `/demo`. | Slightly broader scope than a single-purpose proxy, but immediately legible to both recruiters and AI engineering hiring teams, and complements existing coding-agent repos without overlapping them. |
| **B. MCP Tool Gateway & Approval Firewall** | Rails 8 proxy sitting between agents and arbitrary MCP servers with live human approval queues. | Strong AI-infra focus, but overlaps more closely with developer/agent-harness tooling already prominent in the portfolio. |
| **C. Standalone MCP Agent Eval Studio** | Self-hosted Rails platform for benchmarking and diffing multi-step agent trajectories. | High signal for AI engineers, but crowded open-source category (Langfuse, Promptfoo) and less intuitive as a standalone user-facing product. |

**Stack Decision:** **Rails 8 + PostgreSQL + Hotwire (Turbo Streams + Stimulus) + Tailwind CSS + Solid Queue / Solid Cable / Solid Cache**. PostgreSQL was chosen over SQLite-only so JSONB tool traces, `tsvector` full-text search, and multi-tenant deployment match production Rails expectations while staying simple to self-host in Docker.

---

## 4. Architecture & Data Model

### 4.1 Core Stack
- **Runtime:** Ruby 3.3+, Rails 8.0+, Propshaft, Importmaps (or Bun/Tailwind CLI)
- **Database:** PostgreSQL 16 (JSONB for tool arguments/results and structured drafts; `tsvector` + GIN index for runbook/incident search)
- **Background Jobs & Realtime:** Solid Queue, Solid Cable, Solid Cache
- **Auth & Security:** Rails 8 built-in authentication (`has_secure_password`, `Session`), ActiveRecord Encryption for stored external tokens, SHA-256 hashed API/MCP bearer tokens
- **Deployment:** Production `Dockerfile` + `docker-compose.yml` (web, Solid Queue worker, PostgreSQL 16)

### 4.2 Domain Schema

1. **`User`**
   - `email_address` (unique), `name`, `password_digest`
   - `has_many :sessions`, `has_many :workspace_memberships`, `has_many :workspaces`

2. **`Workspace`**
   - `name`, `slug` (unique), `demo` (boolean, default `false`), `owner_id`
   - All product records (`RepositorySource`, `McpServerConfig`, `McpApiToken`, `Incident`, `Runbook`, `AuditEvent`) belong to a `Workspace` and are strictly scoped by `Current.workspace`.

3. **`WorkspaceMembership`**
   - `workspace_id`, `user_id`, `role` (`owner`, `member`)
   - *(Spec call)* In v1, signing up automatically creates one `Workspace` with the user as `owner`. `WorkspaceMembership` is included in the schema so multi-user invites and workspace switching can be added cleanly later, without building invitation or switcher UI in v1.

4. **`RepositorySource`**
   - `workspace_id`, `name`, `source_type` (`bundled_sample`, `github_public`, `github_private`), `repo_url`, `default_branch`, `access_token` (ActiveRecord Encrypted), `sync_status` (`pending`, `ready`, `failed`), `last_synced_at`, `sync_error`
   - Synced into an isolated local checkout directory per workspace/source (`storage/repos/<workspace_id>/<source_id>`) via shallow `git clone --depth 50` / `git fetch`.

5. **`McpServerConfig`** (optional external read-only MCP servers)
   - `workspace_id`, `name`, `endpoint_url`, `auth_header_name`, `auth_token` (ActiveRecord Encrypted), `allowed_tools` (jsonb string array), `enabled` (boolean)

6. **`McpApiToken`** (authenticates external MCP clients & webhook callers to Faultline)
   - `workspace_id`, `name`, `token_prefix` (e.g. `flt_live_ab12`), `token_digest` (SHA-256 hex, unique), `scopes` (jsonb: `["mcp:read", "incidents:write"]`), `last_used_at`, `revoked_at`
   - Raw token is displayed once on creation and never stored in plaintext.

7. **`Incident`**
   - `workspace_id`, `repository_source_id` (nullable), `created_by_id` (nullable for webhook/demo), `title`, `severity` (`sev1`, `sev2`, `sev3`, `sev4`), `status` (`open`, `investigating`, `draft_ready`, `resolved`), `raw_input` (text: pasted logs, alert payload, or rough notes), `metadata` (jsonb), `search_vector` (`tsvector`)

8. **`InvestigationRun`**
   - `incident_id`, `status` (`queued`, `running`, `verifying`, `completed`, `failed`, `cancelled`), `mode` (`live`, `replay`), `provider`, `model`, `max_steps` (default `10`), `step_count`, `prompt_tokens`, `completion_tokens`, `estimated_cost_cents`, `duration_ms`, `draft_payload` (jsonb), `verification_summary` (jsonb: `{ total, verified, unverified }`), `error_message`, `started_at`, `completed_at`

9. **`ToolCall`**
   - `investigation_run_id`, `step_number`, `mcp_server_name`, `tool_name`, `arguments` (jsonb), `result_payload` (jsonb), `result_excerpt` (text), `status` (`ok`, `error`, `denied`), `duration_ms`

10. **`Citation`**
    - `investigation_run_id`, `tool_call_id` (nullable, null when citing `incident_log` directly), `claim_type` (`timeline`, `hypothesis`, `runbook_step`, `verification_check`), `claim_index` (integer), `source_type` (`repo_file`, `git_commit`, `incident_log`, `runbook`, `external_mcp`), `locator` (e.g., `app/services/webhook_handler.rb:42-58`, commit SHA, `incident_log`, or `server_name:tool_name`), `quoted_text`, `verification_status` (`verified`, `unverified`), `verification_note`

11. **`Runbook`**
    - `workspace_id`, `source_incident_id` (nullable), `title`, `slug` (unique per workspace), `status` (`draft`, `approved`, `archived`), `tags` (jsonb array), `approved_revision_id` (nullable FK to `RunbookRevision`), `approved_by_id`, `approved_at`, `search_vector` (`tsvector`)

12. **`RunbookRevision`**
    - `runbook_id`, `investigation_run_id` (nullable), `version_number`, `status` (`draft`, `approved`), `summary`, `timeline` (jsonb), `root_cause_hypotheses` (jsonb), `steps` (jsonb), `verification_checks` (jsonb), `markdown_body` (text), `created_by_id`, `approved_by_id`, `approved_at`
    - *(Spec call)* Editing an already-approved runbook creates a new `draft` `RunbookRevision` (v2+) while `Runbook.approved_revision_id` continues serving v1 over `/mcp` until v2 is explicitly approved.

13. **`AuditEvent`**
    - `workspace_id`, `actor_type`, `actor_id`, `action` (e.g., `investigation.started`, `tool.denied`, `runbook.approved`, `mcp_token.created`, `mcp.tool_called`), `resource_type`, `resource_id`, `metadata` (jsonb), `previous_hash`, `entry_hash`, `created_at`
    - Hash-chained per workspace (`SHA256(previous_hash + canonical_payload)`) to provide a verifiable audit trail.

---

## 5. Agent Loop, Provider Adapter & Deterministic Verification

### 5.1 Provider Adapter (`Ai::Client`)
- Thin interface returning normalized assistant responses (`text`, `tool_calls`, `usage`, `stop_reason`).
- **`Ai::AnthropicClient`** (default): Calls Anthropic Messages API with tool definitions and structured final output. Model configurable via `FAULTLINE_LLM_MODEL` (default current Claude Sonnet).
- **`Ai::ReplayClient`**: Deterministic replay provider driven by recorded trace fixtures, used for CI tests, `--mode=replay` evals, and public `/demo` fallback when API budget/rate limits are hit.

### 5.2 Bounded Investigation Job (`Investigations::RunJob`)
1. Marks `InvestigationRun` `running` and broadcasts Turbo Stream status update.
2. Syncs/ensures the incident's `RepositorySource` checkout is ready (if attached).
3. Discovers available read-only tools from the bundled MCP investigation server + any enabled workspace `McpServerConfig` entries (strictly filtered by `allowed_tools`).
4. Runs a bounded loop (up to `max_steps`, default 10, with 90s total wall-clock cap):
   - Checks for user cancellation before each step.
   - Calls LLM with incident notes + conversation history + tool schemas.
   - For each requested tool call:
     - Validates tool is in the read-only allowlist (otherwise logs `ToolCall` with `status: :denied` and records an `AuditEvent`).
     - Executes via MCP client with a 10s per-call timeout and truncates oversized outputs (12KB cap).
     - Persists `ToolCall` and broadcasts a Turbo Stream append so the user sees the tool call live.
   - When the model finishes tool use (or reaches `max_steps - 1`), requests final structured JSON matching the draft schema:
     ```json
     {
       "title": "string",
       "summary": "string",
       "timeline": [{ "timestamp": "string", "event": "string", "citations": [...] }],
       "root_cause_hypotheses": [{ "hypothesis": "string", "confidence": "high|medium|low", "reasoning": "string", "citations": [...] }],
       "runbook_steps": [{ "title": "string", "instruction": "string", "citations": [...] }],
       "verification_checks": [{ "check": "string", "expected_outcome": "string", "citations": [...] }]
     }
     ```
     Each citation object has: `{ "source_type": "repo_file|git_commit|incident_log|runbook|external_mcp", "locator": "string", "quote": "string", "tool_call_id": "integer|null" }`.
5. Runs `Investigations::CitationVerifier` (`status: :verifying`).
6. Saves `draft_payload`, `Citation` rows, `verification_summary`, token/cost totals, marks run `completed`, updates incident to `draft_ready`, and broadcasts the final review UI via Turbo Streams.

### 5.3 Deterministic Citation Verifier (`Investigations::CitationVerifier`)
Verifies every citation in pure Ruby without calling an LLM:
- **`repo_file`:** Finds a `read_file` or `search_repo` `ToolCall` in the same run matching the cited file path. Checks that the cited line range (if given) was actually read and that `quote` (whitespace-normalized) appears verbatim inside the returned file content.
- **`git_commit`:** Finds a `recent_commits` `ToolCall` in the same run containing the cited commit SHA (prefix >= 7 chars) and verifies `quote` matches the commit message or diff excerpt.
- **`incident_log`:** Checks that `quote` (whitespace-normalized) appears verbatim in `incident.raw_input` or a `slice_logs` `ToolCall` output.
- **`runbook`:** Finds a `search_runbooks` `ToolCall` in the same run returning that runbook slug/title and verifies `quote` matches.
- **`external_mcp`:** *(Spec call)* Finds a `ToolCall` in the same run matching the external `mcp_server_name` and `tool_name` (from `locator` or `tool_call_id`) and verifies that `quote` (whitespace-normalized) appears verbatim in the recorded `ToolCall.result_payload`.
- Any citation failing verification is saved with `verification_status: :unverified` and a human-readable `verification_note` (e.g., `"Quoted text not found in recorded read_file output for app/jobs/sync_job.rb"`). Unverified citations are visibly flagged with warning badges in the review UI.

---

## 6. Two-Way MCP Specification

### 6.1 MCP Server (`POST /mcp`) — Knowledge Distribution
Exposes a workspace's approved operational knowledge via **MCP Streamable HTTP (JSON-RPC 2.0)**:
- **Auth:** `Authorization: Bearer flt_...` verified against `McpApiToken` (`scopes` includes `mcp:read`, not revoked). Returns `401` on invalid/missing token.
- **Tenant & Approval Isolation:** Strictly scoped to `token.workspace`. Queries **only** `Runbook.approved` (serving `approved_revision`) and `Incident.resolved`. Drafts, in-progress v2 revisions, and unapproved investigations are never exposed.
- **Supported JSON-RPC methods:** `initialize`, `notifications/initialized`, `ping`, `tools/list`, `tools/call`.
- **Tools exposed:**
  - `list_runbooks(tag?, limit?)` — returns approved runbook slugs, titles, tags, updated timestamps.
  - `search_runbooks(query, tag?)` — PostgreSQL full-text search across approved runbooks, returning ranked summaries and slugs.
  - `get_runbook(slug)` — returns full approved Markdown runbook, verification checks, and source incident metadata.
  - `search_incidents(query, severity?)` — searches resolved incidents and links to their approved runbooks.
- Every `tools/call` updates `mcp_api_token.last_used_at` and writes an `AuditEvent`.

### 6.2 MCP Client — Scoped Read-Only Investigation Tools
The agent invokes investigation tools through a unified MCP JSON-RPC 2.0 client abstraction (`Mcp::Client`) with two transports:
- **Bundled Internal MCP Tool Server (`Mcp::InProcessTransport`):** *(Spec call)* Dispatches MCP JSON-RPC 2.0 requests (`tools/list`, `tools/call`) in-process against the bundled read-only tool server inside the `worker` (and `bin/eval`) process. This keeps `storage/repos` owned cleanly by the worker without cross-container HTTP hops or SSRF exemptions while speaking the exact same MCP protocol envelope as external servers. Tools exposed:
  - `search_repo(query, glob?)` — ripgrep/Ruby-backed bounded search across the synced repository checkout (max 30 matches, skips `.git/` and binaries).
  - `read_file(path, start_line?, end_line?)` — reads up to 200 lines from a canonicalized path inside the repo root, returning line-numbered content.
  - `recent_commits(limit?, path?)` — runs `git log` (array-arg `Open3.capture3`, max 20 commits) returning SHA, author date, subject, and changed files/compact diff.
  - `slice_logs(pattern, context_lines?)` — searches `incident.raw_input` for regex/substring matches with surrounding context lines.
  - `search_runbooks(query)` — searches the workspace's existing `approved` runbooks.
- **External MCP Servers (`Mcp::HttpTransport` + `McpServerConfig`):** Optional workspace-configured read-only Streamable HTTP MCP endpoints. Outbound requests enforce SSRF protection (blocking private/link-local/metadata IP ranges unless explicitly allowed in development/test via env flag) and restrict invocation strictly to `allowed_tools`.

---

## 7. Product Surface & User Flows

### 7.1 Public Marketing Page (`/`)
- Clear headline and explanation of Faultline's loop: **Incident -> MCP Investigation -> Verified Citations -> Human Approval -> Live MCP Runbook**.
- Visual architecture/workflow breakdown, concrete MCP client snippet preview (Claude Code / Cursor), primary CTA to **Try Interactive Demo (`/demo`)**, secondary CTAs to **Sign Up** and **View GitHub Repo**.

### 7.2 Zero-Friction Interactive Demo (`/demo`)
- Backed by a dedicated seeded `demo: true` workspace and a bundled sample microservice repo (`demo/sample_service/`, a small realistic checkout/webhook service with real git commits and intentional bugs).
- Includes **3 seeded realistic incidents**:
  1. **Duplicate webhook charges under retry storm** (recent commit removed idempotency check).
  2. **PostgreSQL connection pool exhaustion after deploy** (pool size/timeout regression in config commit).
  3. **Redis cache stampede causing 503s** (matches a pre-seeded approved runbook so the agent demonstrates `search_runbooks` reuse).
- Visitors can click **"Run Investigation"** on any seeded incident (or paste custom notes against the sample repo) and watch Turbo Streams render tool calls, citation verification, and the review draft live.
- **Session isolation, cost guard & post-draft UX:** *(Spec call)*
  - Seeded demo `Incident` rows are immutable templates. Each visitor gets a signed `demo_session_id` cookie; running an investigation creates an ephemeral session-scoped `InvestigationRun` (and Turbo Stream channel) so concurrent visitors never collide or see each other's streams. A recurring Solid Queue cleanup job prunes ephemeral demo runs older than 24 hours.
  - Live demo runs are rate-limited per IP (via Solid Cache). When the rate limit is reached or `ANTHROPIC_API_KEY` is unset, seeded incidents automatically run in **Replay Mode** using pre-recorded traces (clearly labeled `Live Run` vs `Recorded Replay`), while custom-notes submission shows a clear notice directing the visitor to the 3 instant replayable incidents or sign-up.
  - Demo visitors can inspect citations, edit the draft in-browser, and download the Markdown export, plus copy a read-only demo `/mcp` `curl` example against the pre-seeded approved runbook; publishing new runbooks to a workspace MCP server prompts them to sign up.

### 7.3 Authenticated Product App
- **Dashboard (`/dashboard`):** Active incidents, recent investigation runs with verification rates, recently approved runbooks, quick-create incident CTA.
- **Incidents (`/incidents`, `/incidents/:id`):**
  - Intake form: title, severity, repository source selector, raw logs/notes textarea.
  - Webhook intake: `POST /api/v1/incidents` (authenticated via `McpApiToken` with `incidents:write` scope, optional `auto_investigate: true`).
  - Live Investigation view: two-pane desktop layout (stacks cleanly on mobile):
    - *Left/Trace pane:* live step progress, cost/token/latency header, expandable `ToolCall` cards with arguments and outputs, Cancel Run button.
    - *Right/Draft pane:* structured timeline, root-cause hypotheses, runbook steps, and verification checks, each showing clickable `Verified` (green) or `Unverified` (amber) citation chips that jump to the backing tool output or log snippet.
- **Review & Approval Editor (`/incidents/:id/review` or inline on `/runbooks/:id/edit`):**
  - Edit title, tags, summary, timeline, steps, and verification checks before approval.
  - Explicit **"Approve & Publish Runbook"** action creates an immutable `RunbookRevision`, marks `Runbook` `approved`, indexes it for the `/mcp` server, marks the incident `resolved`, and writes a hash-chained `AuditEvent`.
- **Runbooks (`/runbooks`, `/runbooks/:slug`):**
  - Full-text search, tag/status filters, revision history viewer, and one-click **Export Markdown (`.md`)** download.
- **Settings (`/settings`):**
  - **Repositories:** Add public/private GitHub repos (encrypted PAT) and trigger manual sync.
  - **External MCP Servers:** Register/toggle read-only MCP endpoints and tool allowlists.
  - **MCP Server & API Tokens:** Create/revoke `McpApiToken`s, view copy-pasteable JSON config for Claude Code, Cursor, and Claude Desktop, and view recent `AuditEvent` logs.

---

## 8. Built-In Eval Suite (`bin/eval`)

A standalone CLI runner in the repo (`bin/eval`) that proves agent quality and guards against prompt/model regressions:
- **Fixtures (`evals/fixtures/`):** 6 self-contained synthetic incidents (mini fixture git repos + incident logs + prior runbooks + expected rubric YAML/JSON specifying target root-cause concepts, key files that should be cited, and max step budget).
- **Modes:**
  - `bin/eval --mode=replay` (default in CI, zero API cost, verifies pipeline, tool execution, verifier logic, and scoring).
  - `bin/eval --mode=live` (runs against configured live LLM provider).
- **Metrics scored per fixture & overall:**
  - Root-cause match score (deterministic rubric on key root-cause concepts + expected files cited)
  - Citation verification rate (`verified_citations / total_citations`, target >= 95%)
  - Tool efficiency (`step_count <= max_steps`, zero denied/invalid tool calls)
  - Latency (ms) and estimated cost (cents)
- **Output:** Clean terminal summary table + `evals/results/latest.json` and `evals/results/latest.md`.

---

## 9. Security, Deployment & Verification Plan

### Security Constraints
- All repo file reads canonicalize paths (`File.realpath`) and reject any path escaping the workspace repo root.
- Git operations use `Open3.capture3` with explicit argument arrays (never shell string interpolation) and `--` option terminators.
- Repository tokens and external MCP tokens use ActiveRecord Encryption; `McpApiToken`s store only SHA-256 digests.
- Credentials and bearer tokens are never passed to the LLM or logged in `ToolCall` / `AuditEvent` payloads.
- External MCP client enforces SSRF checks against private/loopback/link-local/metadata IP ranges (configurable bypass for local dev/test only).

### Deployment & Repo Deliverables
- Production `Dockerfile` + `docker-compose.yml` (Rails web, Solid Queue worker, PostgreSQL 16) + `.env.example`.
- `db:seed` populates the demo workspace, bundled sample repo, 3 realistic incidents, 1 pre-approved runbook, and pre-recorded replay traces so the app works immediately on boot.
- Comprehensive `README.md` covering architecture diagram, local setup, Docker self-hosting, connecting Claude Code / Cursor to Faultline's `/mcp` server, and running `bin/eval`.

### Test Coverage Requirements
- Unit tests for `Investigations::CitationVerifier` (verified + unverified edge cases across all 4 source types).
- Unit tests for MCP repo tools (path traversal attempts, binary files, line clamping, git log safety).
- Protocol/request tests for `POST /mcp` (`initialize`, `tools/list`, `tools/call`, auth rejection, tenant isolation, draft exclusion).
- Job tests for `Investigations::RunJob` (live-mocked and replay modes, max-step cap, cancellation, tool denial logging).
- Integration/system test covering the full flow: create incident -> run investigation -> verify citations -> edit & approve runbook -> query approved runbook via `POST /mcp` -> export Markdown.
- `bin/eval --mode=replay` passing cleanly in CI (GitHub Actions workflow included).

---

## 10. Left to the Builder

- Visual design system details (aim for a crisp, high-contrast, restrained engineering aesthetic in Tailwind CSS — dark or light-with-toggle, no generic marketing fluff).
- Test framework choice (Minitest — Rails 8 default — or RSpec).
- Implementing MCP JSON-RPC 2.0 via the official Ruby `mcp` gem vs a clean custom Rails controller/router, provided it strictly conforms to MCP Streamable HTTP and passes protocol tests.
- Exact system prompt wording and JSON schema enforcement strategy for the Anthropic adapter.
- Exact implementation of the bundled `demo/sample_service` repository and the 6 `evals/fixtures/` incident scenarios.
