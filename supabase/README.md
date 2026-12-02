# Supabase schema

The migration creates the storage for the StarVoniq client inquiry agent.

| Table | Purpose |
|---|---|
| `clients` | One row per client email address. |
| `conversations` | One row per Gmail thread, linked to a client. |
| `messages` | Inbound and outbound messages, deduplicated by Gmail message id. |
| `project_requirements` | The latest structured brief for a conversation. |
| `agent_runs` | Audit trail for each model run, including tokens and errors. |

## Apply

In the Supabase dashboard, open **SQL Editor** and run:

```text
supabase/migrations/20261202000000_starvoniq_init.sql
```

Or, with the Supabase CLI linked to a project:

```bash
supabase db push
```

## n8n environment

The workflow calls Supabase over PostgREST, so n8n needs two server-side
values. Add them to the n8n container environment and restart it:

```bash
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_SERVICE_ROLE_KEY=<service-role-key>
```

Use the **service role** key only on the server. Never put it in the page,
a browser client, a commit, or an n8n export.

## RPCs used by the workflow

### `upsert_inquiry`

Takes the normalized email fields and returns `client_id`, `conversation_id`,
and `message_id`. It is idempotent on `gmail_message_id`, so n8n retries do not
create duplicate messages.

### `save_agent_result`

Takes the conversation ids and the model's JSON result, upserts
`project_requirements`, updates the conversation status and summary, and writes
an `agent_runs` row.

## Notes

- RLS is enabled on every table. The service role bypasses it; anonymous
  clients have no policies.
- `clients.email` is unique. The workflow lowercases and trims the address.
- `project_requirements.features` is `jsonb`; `goals`, `tech_constraints`, and
  `missing_fields` are `text[]`.
- Keep `agent_runs` for debugging and cost tracking. It is the first place to
  look when a reply is wrong.
