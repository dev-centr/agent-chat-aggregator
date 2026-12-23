---
name: agent-chat-aggregator
description: >-
  Use when filing an agent work summary or changelog update into the master
  aggregate changelog, querying existing concreted topics before filing,
  ingesting recent Chat Atlas sessions, checking unviewed analytics/commits,
  syncing personal/org/cloud stores, or driving agent-chat-aggregator CLI.
---

# Agent Chat Aggregator CLI

Drive `agent-chat-aggregator` directly through its FreeCLI `--json` interface (no MCP server needed).

## Commands

```powershell
# 1. Inspect existing concreted and emerging topics before filing
agent-chat-aggregator topics --json

# 2. File a deduplicated update into <scope>/<project>/<topic...>
agent-chat-aggregator file `
  --topic "dev-centr/_workspace/junctions-and-worktrees" `
  --also-in "dlang-supplemental/dui" `
  --title "Remove stray junction" `
  --summary "Removed stray junction and rewired worktree path deps." `
  --body "- Verified absent`n- Verified dui intact" `
  --harness antigravity `
  --session-id "<id>" `
  --files 4 --add 12 --del 8 `
  --json

# 3. Check unviewed analytics and commit totals
agent-chat-aggregator analytics --days 14 --json

# 4. Ingest recent local sessions from Chat Atlas
agent-chat-aggregator ingest --since 14d --json

# 5. Sync subscribed personal/org/cloud stores
agent-chat-aggregator sync --json

# 6. Pin or alias a topic as concreted
agent-chat-aggregator topics concrete "dev-centr/rundock/ui" --pin --alias "dev-centr/rundock/desktop-ui" --json
```

## Schema Rules

- Always query `topics --json` first and reuse an existing concreted topic instead of minting synonyms.
- Primary canonical hierarchy is `<scope>/<project>/<topic...>` (lowercase kebab-case, max depth 6).
- For cross-cutting work spanning multiple repos/orgs, pick ONE canonical `primaryTopic` and list other affected projects via `--also-in`.
- Never place secret values in `stores.kdl`; reference env-var names (`--token-env`) or external token-file paths (`--token-file`).
