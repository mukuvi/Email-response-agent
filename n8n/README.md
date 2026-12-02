# n8n workflow

`workflow-inquiry-intake-v1.json` is the first StarVoniq inquiry workflow.

| Item | Value |
|---|---|
| Name | `StarVoniq / Inquiry intake v1` |
| Imported id | `K9J5DbRM1ifnnsVd` |
| Status | Inactive until credentials and environment values are set |

## Flow

```text
Gmail Trigger
  -> Normalize email (Code)
  -> Upsert inquiry (Supabase RPC)
  -> Groq chat (HTTP Request)
  -> Parse AI response (Code)
  -> Save result (Supabase RPC)
  -> Gmail reply
  -> Needs attention (IF)
       true  -> WhatsApp alert
       false -> No alert
```

The Code node drops auto-replies and no-reply senders. The Supabase RPC is
idempotent on the Gmail message id, so retries do not duplicate rows.

## What to connect

| Node | Credential or setting |
|---|---|
| `Gmail Trigger` | Gmail OAuth2 credential |
| `Gmail reply` | The same Gmail OAuth2 credential |
| `WhatsApp alert` | WhatsApp Business Cloud credential |
| `Upsert inquiry` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` |
| `Save result` | The same Supabase values |
| `Groq chat` | `GROQ_API_KEY` |

The Supabase and Groq keys are read from the container environment, so they
are not stored in the workflow JSON. Use the service role key only on the
server.

The default model is `llama-3.3-70b-versatile`. Change it in the `Groq chat`
node if the account has access to a different Groq model.

## Import

With a running n8n container:

```bash
docker cp workflow-inquiry-intake-v1.json n8n:/tmp/workflow.json
docker exec n8n n8n import:workflow --input=/tmp/workflow.json
```

If the SQLite database is busy, stop the container first and run the import
with a one-off container that uses the same `n8n_data` volume.

## Activate

Open the editor, select `StarVoniq / Inquiry intake v1`, attach the
credentials, then toggle the workflow active. Run it once with a test email
before pointing it at the real inbox.

## Schema

The workflow expects the functions and tables in
[`../supabase/migrations/20261202000000_starvoniq_init.sql`](../supabase/migrations/20261202000000_starvoniq_init.sql).
