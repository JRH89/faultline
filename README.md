# Faultline

**AI-Native Incident Investigation & Verified Runbook Platform** built with **Ruby on Rails 8**, **PostgreSQL 16**, **Hotwire (Turbo Streams + Stimulus)**, **Tailwind CSS**, and **two-way Model Context Protocol (MCP)** support.

Faultline runs a bounded, read-only AI agent over your repositories, git commits, incident logs, and existing approved runbooks, **deterministically verifies every citation in pure Ruby** before human review, and publishes human-approved runbooks to Claude Code, Cursor, or on-call agents over an authenticated Streamable HTTP `/mcp` endpoint.

---

## Architecture

```mermaid
flowchart LR
  A["Incident Intake\n(UI or POST /api/v1/incidents)"] --> B["Solid Queue Job\nInvestigations::RunJob"]
  B --> C["MCP Client\n(Read-Only Tools)"]
  C --> C1["Bundled Repo & Log Tools\n(search_repo, read_file, recent_commits,\nslice_logs, search_runbooks)"]
  C --> C2["Optional External\nRead-Only MCP Servers\n(SSRF Guard + Allowlist)"]
  B --> D["Deterministic Citation Verifier\n(Pure Ruby — Zero LLM)"]
  D --> E["Human Review & Approval\n(Immutable RunbookRevision +\nHash-Chained AuditEvent)"]
  E --> F["Authenticated MCP Server\nPOST /mcp (JSON-RPC 2.0)\nApproved Runbooks & Resolved Incidents"]
  F --> G["Claude Code / Cursor /\nClaude Desktop / On-Call Agents"]
```

### Key Capabilities
- **Two-Way MCP (Streamable HTTP JSON-RPC 2.0):**
  - **MCP Client (investigation):** Agent inspects repositories, git commits, logs, and prior approved runbooks strictly through read-only MCP tools with path canonicalization (`File.realpath`), array-argument `Open3.capture3`, 10s timeouts, 12KB output caps, and SSRF protection.
  - **MCP Server (`POST /mcp`):** Serves *only* `approved` runbooks and `resolved` incidents scoped to the bearer token's workspace (`list_runbooks`, `search_runbooks`, `get_runbook`, `search_incidents`). Drafts never leak.
- **Deterministic Citation Verification (`Investigations::CitationVerifier`):** Verifies every `repo_file` (path + line range + quote), `git_commit` (SHA >= 7 chars + message/diff), `incident_log` (raw input / log slice), and `runbook` citation verbatim in Ruby, flagging unverified claims with concrete reasons.
- **Explicit Human Approval Boundary & Structured Editor:** Agents only produce drafts. Engineers edit structured steps/hypotheses/timeline/checks (with drag/reorder controls), compare revision diffs, archive/restore runbooks, export single or bulk Markdown playbooks, and approve immutable `RunbookRevision`s indexed in PostgreSQL `tsvector` + GIN.
- **Resilient LLM Providers & Governance:** Primary Anthropic Claude adapter with automatic OpenRouter fallback (`anthropic/claude-sonnet-5.5` default) on credit exhaustion, per-workspace monthly LLM budget caps, daily retention pruning, and SHA-256 hash-chained audit logs with one-click JSON compliance export.
- **Team & Production Operations:** Password reset, 7-day workspace invite links, multi-workspace switcher, active session management (`/account`), optional GitHub OAuth sign-in, auto-normalized alert webhooks (PagerDuty, Sentry, Datadog, Grafana, generic), GitHub push webhook auto-sync (HMAC-SHA256), SSRF-protected Slack/Discord/generic outbound notifications, and an AI cost/verification analytics dashboard (`/analytics`).
- **Zero-Friction Interactive Demo (`/demo`):** Backed by a bundled `demo/sample_service` microservice with real git regressions, 3 seeded incidents, and 1 pre-approved runbook, with IP rate-limited live runs and automatic Replay Mode fallback.
- **Built-In Eval Suite (`bin/eval`):** 6 self-contained synthetic incident fixtures scoring root-cause accuracy, citation verification rate (target >= 95%), tool efficiency, latency, and cost.

A product of [Codefront Labs](https://codefrontlabs.com). Live demo: [faultline.codefrontlabs.com](https://faultline.codefrontlabs.com).

---

## Local Setup

### Prerequisites
- Ruby 3.3+ (tested on Ruby 4.0.9)
- PostgreSQL 16 (or Docker to run Postgres via `docker compose up -d db`)
- Git

### Quick Start

```bash
# 1. Copy environment template
cp .env.example .env

# 2. Start PostgreSQL 16 (if using Docker for local DB)
docker compose up -d db

# 3. Install dependencies
bundle install

# 4. Create, migrate, and seed the demo workspace + sample_service repo
bin/rails db:prepare
bin/rails db:seed

# 5. Start the web server and Tailwind watcher
bin/dev
```

Visit:
- **Landing page:** `http://localhost:3000`
- **Zero-friction interactive demo:** `http://localhost:3000/demo`
- **Sign up / Workspace app:** `http://localhost:3000/registration/new`

> **Note:** If `ANTHROPIC_API_KEY` is unset, Faultline automatically executes investigations in **Replay Mode** using real MCP tool execution and deterministic citation verification against realistic traces. Set `ANTHROPIC_API_KEY` in `.env` to run live Claude investigations.

---

## Docker Self-Hosting

`docker-compose.yml` runs the production Rails web server (`web`), Solid Queue background worker (`worker`), and PostgreSQL 16 (`db`):

```bash
cp .env.example .env
# Edit .env and set SECRET_KEY_BASE, ACTIVE_RECORD_ENCRYPTION_* keys, and optional ANTHROPIC_API_KEY

docker compose up --build -d
docker compose exec web bin/rails db:prepare db:seed
```

Faultline will be available at `http://localhost:3000`.

---

## Connecting Claude Code / Cursor / Claude Desktop to `/mcp`

1. Sign in to your Faultline workspace and open **Settings** (`/settings`).
2. Under **Faultline MCP Server & API Tokens**, generate a new token with the `mcp:read` scope.
3. Add the following to your Claude Code `.mcp.json`, Cursor MCP settings, or `claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "faultline": {
      "type": "http",
      "url": "http://localhost:3000/mcp",
      "headers": {
        "Authorization": "Bearer flt_live_your_token_here"
      }
    }
  }
}
```

### Exposed MCP Tools
| Tool | Description |
|---|---|
| `list_runbooks(tag?, limit?)` | Lists approved runbooks in your workspace. |
| `search_runbooks(query, tag?)` | PostgreSQL full-text search across approved runbooks. |
| `get_runbook(slug)` | Returns full approved Markdown, verification checks, and source incident metadata. |
| `search_incidents(query, severity?)` | Searches resolved incidents and links to their approved runbooks. |

---

## External Webhook Incident Intake

Create a token with the `incidents:write` scope in `/settings`, then POST alerts directly to Faultline:

```bash
curl -X POST http://localhost:3000/api/v1/incidents \
  -H "Authorization: Bearer flt_live_your_token_here" \
  -H "Content-Type: application/json" \
  -d '{
    "title": "High 500 rate on /checkout",
    "severity": "sev1",
    "raw_input": "ERROR ActiveRecord::ConnectionTimeoutError pool size=3",
    "auto_investigate": true
  }'
```

---

## Running Tests & Built-In Eval Suite

```bash
# Run full Minitest suite (unit, MCP protocol, job, and end-to-end integration tests)
bin/rails test

# Run built-in eval suite in zero-cost replay mode (default in CI)
bin/eval --mode=replay

# Run built-in eval suite against live Anthropic API
ANTHROPIC_API_KEY=sk-ant-... bin/eval --mode=live
```

Eval reports are written to `evals/results/latest.json` and `evals/results/latest.md`.
