# StarVoniq Client Inquiry Agent

Architecture, current state, and build plan.

Last updated: 2 December 2026

Repository: `Email-response-agent`
Live page: https://agents.starvoniq.com/
Legacy page: https://starvoniq.84.12.90.39.sslip.io/
Vercel alias: https://starvoniq-agent.vercel.app/
n8n editor: https://n8n.84.12.90.39.sslip.io/

> Read this first if you are an AI agent picking up the project.
>
> 1. Do not use the `mukuvi` or `Teclaws` GitHub, Vercel, or cloud accounts.
>    The project is moving to the StarVoniq accounts.
> 2. Do not commit keys, OCIDs, passwords, `.env` files, or anything from
>    `instance/`.
> 3. The landing page is public. The n8n editor is not public knowledge:
>    it is behind HTTPS basic auth, and its password is stored on the server
>    at `/home/ubuntu/n8n-credentials.txt`.
> 4. `agents.starvoniq.com` is live on Vercel. The singular
>    `agent.starvoniq.com` is a different host; do not change it without the
>    StarVoniq account owner.

---

## 1. What this is

StarVoniq receives client inquiries by email. The agent reads each inquiry,
keeps the conversation thread, asks for missing project details, extracts a
structured brief, and alerts the team when a human is needed or a consultation
is requested.

It is not a generic auto-responder. The important output is the structured
record: client, conversation, messages, requirements, budget range, timeline,
missing fields, and confidence.

### Primary flow

```text
Client
  |
  v
Gmail inbox
  |
  v
n8n workflow
  |
  +--> Supabase: client, conversation, message
  |
  +--> Groq: classify, draft reply, extract requirements
  |
  +--> Supabase: requirements, conversation state, agent run
  |
  +--> Gmail: reply in the same thread
  |
  +--> WhatsApp: notify the team when human attention is needed
```

---

## 2. Current architecture

### Hosting

| Layer | Current implementation |
|---|---|
| Cloud | Oracle Cloud, `af-johannesburg-1` |
| Instance | `starvoniq-agent` (`VM.Standard.E2.1.Micro`, Always Free) |
| OS | Ubuntu 24.04.5 LTS |
| Public IP | `84.12.90.39` |
| Web server | nginx 1.24 |
| TLS | Let's Encrypt for `starvoniq.84.12.90.39.sslip.io` |
| Workflow engine | n8n 1.123.103 in Docker |
| n8n storage | SQLite in the `n8n_data` Docker volume |
| Runtime | Node.js 22, Docker |
| Swap | 2 GB |

The AMD micro is a temporary host. It has 1 GB RAM and is often heavily
CPU-throttled. The intended long-term host is the Arm `A1.Flex` instance, but
Johannesburg currently returns `Out of host capacity`.

### Application services

| Service | Role | State |
|---|---|---|
| Gmail | Inbound inquiry and threaded replies | Credentials not connected |
| n8n | Workflow orchestration | Running, workflow imported, inactive |
| Supabase | Clients, conversations, messages, requirements, audit | Schema written, not applied |
| Groq | Classification, reply drafting, extraction | API key not set |
| WhatsApp Cloud API | Internal team alerts | Credentials not set |
| nginx | TLS and reverse proxy | Running |
| Docker | n8n runtime | Running |

---

## 3. Repository layout

```text
.
├── README.md                     Product overview and original spec
├── documentation.md              This file
├── deploy/
│   ├── index.html                Public landing page
│   ├── nginx-email-agent.conf    HTTPS vhost and HTTP redirect
│   ├── health.txt                /health response
│   ├── setup-email-agent.sh      Idempotent host provisioning
│   └── README.md                 Deployment notes
├── n8n/
│   ├── workflow-inquiry-intake-v1.json
│   └── README.md                 Workflow credentials and import notes
├── supabase/
│   ├── migrations/20261202000000_starvoniq_init.sql
│   └── README.md                 Schema and RPC documentation
└── instance/                     PRIVATE, gitignored
    ├── Details.txt               OCI account notes
    ├── oracle-keys/              OCI API key
    ├── instance-keys/            SSH keys
    └── provision-instance.sh     Arm provisioning script
```

`instance/` is intentionally excluded by `.gitignore`. It contains private
keys and OCIDs. Never add it to git.

---

## 4. Data model

Migration: `supabase/migrations/20261202000000_starvoniq_init.sql`

### Project

| Item | Value |
|---|---|
| Project ref | `voexfsmxaobeecidowhf` |
| URL | https://voexfsmxaobeecidowhf.supabase.co |
| Publishable key | Stored in Vercel as `SUPABASE_PUBLISHABLE_KEY` |
| Secret key | Stored in `/home/ubuntu/n8n.env` as `SUPABASE_SERVICE_ROLE_KEY` |
| Schema | **Not applied.** The secret key cannot run DDL. Need a Supabase personal access token or the database password. |

The project exists and n8n is pointed at it. The tables and RPCs still need the
migration applied.

### Tables

| Table | Key fields | Notes |
|---|---|---|
| `clients` | `id`, `email` unique, `name`, `company`, `status` | One row per client email |
| `conversations` | `id`, `client_id`, `gmail_thread_id` unique, `status`, `summary` | One row per Gmail thread |
| `messages` | `id`, `conversation_id`, `gmail_message_id` unique, `direction`, `body_text` | Inbound and outbound |
| `project_requirements` | `id`, `conversation_id` unique, budget range, timeline, missing fields, confidence | Latest brief per conversation |
| `agent_runs` | `id`, `conversation_id`, `workflow`, `status`, tokens, metadata | Audit and debugging |

### Conversation states

```text
open -> qualifying -> awaiting_client
                    -> consultation_requested
                    -> needs_human
                    -> closed
```

### RPCs

`upsert_inquiry(...)`

- Creates or finds the client.
- Creates or finds the conversation by `gmail_thread_id`.
- Inserts the inbound message, deduplicated by `gmail_message_id`.
- Returns `client_id`, `conversation_id`, `message_id`.
- Safe to retry.

`save_agent_result(...)`

- Upserts `project_requirements` for the conversation.
- Updates conversation status and summary.
- Writes an `agent_runs` row with model, token counts, and metadata.
- Returns the requirement id.

### Security

RLS is enabled on every table. The n8n workflow uses the Supabase service role
key on the server; the service role bypasses RLS. Anonymous clients have no
policies. Never expose the service role key in a browser or a commit.

---

## 5. n8n workflow

Source: `n8n/workflow-inquiry-intake-v1.json`

Name: `StarVoniq / Inquiry intake v1`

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

### Behavior

- The Gmail Trigger polls every minute.
- The Normalize node lowercases addresses and drops auto-replies and
  no-reply senders.
- The Supabase upsert is idempotent, so n8n retries do not duplicate messages.
- Groq receives the current email and returns strict JSON with `intent`,
  `status`, `reply`, `summary`, and `requirements`.
- The workflow saves the result, replies to the thread, and only alerts the team
  when `status` is `needs_human` or `consultation_requested` is true.

### Required credentials and environment

| Node | Requirement |
|---|---|
| Gmail Trigger | Gmail OAuth2 credential |
| Gmail reply | Same Gmail OAuth2 credential |
| WhatsApp alert | WhatsApp Business Cloud credential |
| Upsert inquiry | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` |
| Save result | Same Supabase values |
| Groq chat | `GROQ_API_KEY` |
| WhatsApp alert | `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_TEAM_NUMBER` |

The environment file on the server is `/home/ubuntu/n8n.env` (mode `600`).
It currently contains empty placeholders for these values.

The default model is `llama-3.3-70b-versatile`. Change it in the Groq node if
the account uses a different Groq model.

The workflow is imported into n8n but **inactive**. Activate it only after the
credentials are connected and a test email has passed.

---

## 6. Landing page

Source: `deploy/index.html`

The page is a black and red operations-style layout. It shows:

- The product name and purpose.
- The four-step pipeline: Intake, Identify, Qualify, Handoff.
- The stack: n8n, Supabase, Groq, Gmail, WhatsApp.
- A runtime check terminal.
- A link to the n8n console.
- A link to `https://github.com/starvoniq`.

Public URL: https://agents.starvoniq.com/

Health check: https://agents.starvoniq.com/health

`/health` is a styled HTML page. `/health.txt` is the plain-text `ok` response
for uptime monitors.

Legacy URL: https://starvoniq.84.12.90.39.sslip.io/

HTTP requests to the raw IP redirect to the HTTPS host.

### Vercel deployment

- Project: `starvoniq-agent`
- Scope: `elevone-projects`
- Production URL: https://agents.starvoniq.com/
- Source: `deploy/` with `vercel.json` and `.vercelignore`
- Environment: `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` (public values only)

The Vercel page is static. n8n cannot run on Vercel and remains on the Oracle
host. The Supabase secret key is not present in Vercel.

### Custom domain

`agents.starvoniq.com` is attached to the `starvoniq-agent` Vercel project and
has a valid Vercel certificate. The singular `agent.starvoniq.com` is a
different host; leave it alone unless the StarVoniq account owner asks for it.

---

## 7. Access and security

### Who can access what

| Surface | Access |
|---|---|
| Landing page | Public internet, HTTPS |
| `/health` | Public internet, HTTPS |
| n8n editor | Public internet, HTTPS basic auth |
| Brute force | SSH protected by fail2ban; n8n login is not IP-banned |
| SSH | Key only, `ubuntu@84.12.90.39` |
| Supabase | Server-side service role key only |
| GitHub | StarVoniq account, not mukuvi |

The n8n password was shared in a chat. Treat it as exposed. Rotate it before
sharing the editor link widely:

```bash
sudo htpasswd -c /etc/nginx/.htpasswd starvoniq
sudo systemctl reload nginx
```

The n8n editor is served over HTTPS. The basic-auth password was shared in a
chat, so rotate it before sharing the editor link widely. The page is public;
the editor is not.

### Rules

- Never commit `.env`, `instance/`, keys, OCIDs, service role keys, or the n8n
  password.
- Use the Supabase service role key only inside n8n on the server.
- Keep RLS enabled.
- Do not activate the workflow until credentials are connected.
- Rotate the n8n basic auth password and the Supabase service role key if either
  is exposed.
- Do not use the mukuvi or Teclaws accounts for this project.

---

## 8. Current progress

| Item | State |
|---|---|
| Product spec | Done |
| Landing page | Done at `agents.starvoniq.com` |
| Custom design | Done |
| Oracle AMD instance | Running as `starvoniq-agent` |
| nginx + TLS | Done for the page and the n8n editor |
| n8n 1.123.103 | Running in Docker over HTTPS |
| n8n workflow JSON | Done |
| Workflow imported | Done, inactive |
| Supabase schema | Applied and tested |
| Supabase project | Created; schema applied; existing client copied; old tables preserved in `legacy` |
| Supabase env in n8n | URL and secret key set |
| Vercel deployment | Done at `agents.starvoniq.com` |
| Health page | Styled HTML at `/health`, plain `/health.txt` |
| Security headers | HSTS, CSP, Permissions-Policy, `server_tokens off` |
| Brute-force protection | fail2ban on SSH; n8n lockout disabled |
| Gmail credential | Not connected |
| Groq key | Not set |
| WhatsApp credential | Not set |
| Arm instance | Blocked by host capacity |
| `agents.starvoniq.com` | Live with Vercel certificate |
| `agent.starvoniq.com` | Not changed |
| winger cleanup | Terminated; boot volume and backup preserved |
| GitHub PR | Pending under the StarVoniq account |
| Documentation | This file |

---

## 9. Known issues

### AMD CPU steal

The AMD micro often reports 50-85% CPU steal. n8n can be slow or briefly return
502/503 while SQLite catches up. The container is configured with:

- `DB_SQLITE_POOL_SIZE=2`
- `DB_SQLITE_BUSY_TIMEOUT=60000`
- `N8N_CONCURRENCY_PRODUCTION_LIMIT=1`
- 2 GB swap

The Oracle Cloud Agent and snapd were disabled to free CPU. Re-enable them if
OCI console monitoring is needed.

### Arm capacity

The tenancy reports 2 OCPU / 12 GB of A1 allowance. Both 1/6 and 2/12 launches
returned `Out of host capacity` in `af-johannesburg-1`. The retry loop is
stopped.

### Legacy Supabase tables

The old `public` tables were moved to the `legacy` schema. The existing client
record was copied into `public.clients`. The new schema and both RPCs
were tested, including idempotent retries. The `legacy` schema can be dropped
after the client confirms it is no longer needed.

### Missing credentials

Gmail, Groq, and WhatsApp are not connected. The workflow is a skeleton until
they are.

### Vercel AI Gateway

The Vercel AI Gateway key was configured locally with:

```bash
npx vercel@latest ai-gateway setup --key <key>
```

It updated Claude Code, OpenClaw, and `~/.zshrc`, with `.bak` backups. The
key lists 521 models, but chat completions return HTTP 403:

```text
customer_verification_required
To use free AI Gateway credit, add a credit card in the Vercel dashboard
at https://vercel.com/elevone-projects/~/ai-gateway?modal=add-credit-card
```

Until that card is added, the gateway cannot run inference. The n8n workflow
still uses Groq and does not depend on the AI Gateway. The key is not in this
repository.

### winger

`winger` was renamed `winger-retired` and terminated on 2 December 2026. Its
boot volume is preserved and a 47 GB backup named
`winger-prod-restored-2026-12-02` is available. If `server.mukuvi.tech` used it
as its origin, that site is down until DNS or a replacement origin is set.

---

## 10. What to build next

Do these in order.

### 1. Apply the Supabase schema (done)

- Supabase project created under the StarVoniq account.
- Migration applied with the project management token.
- Old tables moved to `legacy`; the existing client record was copied into `public.clients`.
- Both RPCs tested, including idempotent retries.
- `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` added to
  `/home/ubuntu/n8n.env`.
- n8n restarted and healthy.

Acceptance met: direct table reads work, `upsert_inquiry` returns the same ids
on retry, and `save_agent_result` upserts one requirement row.

### 2. Connect Gmail and Groq

- Create a Google Cloud OAuth client for Gmail.
- Add the Gmail OAuth2 credential in n8n.
- Create a Groq API key and add `GROQ_API_KEY` to the n8n environment.
- Restart n8n.

Acceptance: the Gmail Trigger fetches one test message and Groq returns valid
JSON for it.

### 3. Connect WhatsApp

- Add the WhatsApp Business Cloud credential in n8n.
- Set `WHATSAPP_PHONE_NUMBER_ID` and `WHATSAPP_TEAM_NUMBER`.
- Send a test alert to the team number.

Acceptance: a `needs_human` result produces one WhatsApp message.

### 4. Activate and test the workflow

- Send a test inquiry to the Gmail inbox.
- Confirm one client, one conversation, one inbound message, one requirement
  row, and one outbound message.
- Confirm a second run with the same message does not duplicate rows.
- Confirm the reply stays in the same Gmail thread.

Acceptance: one inquiry produces exactly one reply and one structured record.

### 5. Add conversation history

The current Groq call only sees the latest email. Add the last 10-20 messages
for the conversation to the prompt, ordered oldest to newest, so the agent can
ask follow-ups without repeating itself.

Acceptance: a three-message thread gets a reply that references earlier details.

### 6. Harden extraction

- Validate the model JSON with a schema.
- Reject or repair invalid JSON.
- Never invent budget or timeline: use `null` and put the field in
  `missing_fields`.
- Add a confidence threshold. Low confidence sets `needs_human`.

Acceptance: malformed model output creates an `agent_runs` failure, not a blank
requirement row.

### 7. Add human approval

Before sending replies automatically, consider a draft-only mode:

- Generate the reply.
- Store it as a draft or an internal record.
- Send only after approval.

This is the safest default for the first real clients.

### 8. Add evaluation and injection tests

- Build a set of 20-30 inquiry emails with expected extraction.
- Add prompt-injection emails that try to change the agent's instructions.
- Test that the agent treats email content as data, not policy.
- Test duplicate delivery and retries.

### 9. Observability

- Add an n8n error workflow that alerts on failed executions.
- Monitor `agent_runs` for failures and token usage.
- Add an uptime check on `/health`.
- Back up the Supabase database.
- Back up the n8n volume.

### 10. Move to Arm when capacity appears

- Run `OCPUS=1 MEMORY_GB=6 ./instance/provision-instance.sh 300`.
- Install nginx, Docker, and n8n on the new host.
- Move the `n8n_data` volume and the page.
- Point the domain at the new IP.
- Keep the AMD host as a fallback until the Arm host is stable.

---

## 11. Runbook

### SSH

```bash
ssh -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key \
  ubuntu@84.12.90.39
```

### Check the site

```bash
curl -I https://starvoniq.84.12.90.39.sslip.io/
curl https://starvoniq.84.12.90.39.sslip.io/health
```

### Check n8n

```bash
sudo docker ps --filter name=n8n
curl -H 'Host: n8n.84.12.90.39.nip.io' http://127.0.0.1:5678/healthz
sudo docker logs n8n --tail 50
```

### Restart n8n

```bash
sudo docker restart n8n
```

### Update environment

```bash
sudo nano /home/ubuntu/n8n.env
sudo docker restart n8n
```

### Check brute-force protection

```bash
sudo fail2ban-client status
sudo fail2ban-client status sshd
```

### Reload nginx

```bash
sudo nginx -t
sudo systemctl reload nginx
```

### Apply the Supabase migration

Open the Supabase SQL editor and run the migration file, or use the Supabase CLI:

```bash
supabase db push
```

### Import the workflow

```bash
docker cp n8n/workflow-inquiry-intake-v1.json n8n:/tmp/workflow.json
docker exec n8n n8n import:workflow --input=/tmp/workflow.json
```

If SQLite is busy, stop the container and import with a one-off container using
the same `n8n_data` volume.

### Renew TLS

```bash
sudo certbot renew --dry-run
```

---

## 12. Decisions

| Decision | Why |
|---|---|
| n8n 1.x, not 3.x | 3.x saturated the 1 GB AMD micro with CPU and database timeouts |
| Docker, not global npm | npm install thrashed the micro for 55+ minutes and did not finish |
| SQLite for now | Single instance, low volume; move to Postgres on Arm |
| Service role key only on server | RLS is enabled; no client-side database access |
| Page is public, n8n is gated | The page is marketing/status; n8n is an internal tool |
| sslip.io link for now | Shareable HTTPS without DNS access to `starvoniq.com` |
| Keep winger backup | Destructive cleanup with a recovery path |
| No mukuvi/Teclaws accounts | Project ownership belongs to StarVoniq |

---

## 13. Open questions

- Who owns the Gmail inbox and the Google Cloud project?
- Who owns the WhatsApp Business account and the team number?
- Which Supabase project and region should be used?
- Which Groq model and budget?
- Should replies send automatically or require approval?
- What are the consultation rules and the team's escalation hours?
- What data retention period should apply to client emails?
- Who controls DNS for `starvoniq.com`, and can `agent` be pointed at
  `84.12.90.39`?
