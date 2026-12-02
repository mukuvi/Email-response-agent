# StarVoniq Oracle deployment

Share link: **https://agents.starvoniq.com/**

Legacy page: **https://starvoniq.84.12.90.39.sslip.io/**

Vercel alias: **https://starvoniq-agent.vercel.app/**

n8n editor: **https://n8n.84.12.90.39.sslip.io/** (HTTPS basic auth)

| Item | Value |
|---|---|
| Instance | `starvoniq-agent` (`VM.Standard.E2.1.Micro`, Always Free) |
| OS | Ubuntu 24.04.5 LTS |
| Region | `af-johannesburg-1` |
| Public IP | `84.12.90.39` |
| Web root | `/var/www/email-agent` |
| Health | `https://agents.starvoniq.com/health` |
| SSH | `ssh -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key ubuntu@84.12.90.39` |

## Files

| File | Purpose |
|---|---|
| `index.html` | Landing page served by nginx |
| `nginx-email-agent.conf` | HTTPS vhost plus HTTP to HTTPS redirect |
| `health.html` | Styled `/health` page |
| `health.txt` | Plain-text `/health.txt` response |
| `vercel.json` | Vercel clean URLs, headers |
| `.vercelignore` | Keeps server config/scripts out of the Vercel deployment |
| `nginx-n8n.conf` | n8n HTTPS vhost (server copy) |
| `fail2ban-n8n.conf` | fail2ban jail for n8n 401 attempts |
| `fail2ban-n8n-filter.conf` | fail2ban filter for n8n 401 attempts |
| `setup-email-agent.sh` | Idempotent host provisioning |

TLS is issued by Let's Encrypt for `starvoniq.84.12.90.39.sslip.io`.
Certbot installed the renewal timer. The HTTP vhost redirects to HTTPS.

## n8n

| Item | Value |
|---|---|
| Image | `n8nio/n8n:1.123.103` |
| Container | `n8n` |
| Bind | `127.0.0.1:5678` |
| Volume | `n8n_data:/home/node/.n8n` |
| Restart | `unless-stopped` |
| Env file | `/home/ubuntu/n8n.env` (mode `600`) |

The editor credentials live on the server in `~/n8n-credentials.txt`.
They are not in this repository.

The first workflow is `StarVoniq / Inquiry intake v1`. Its source is in
[`../n8n/workflow-inquiry-intake-v1.json`](../n8n/workflow-inquiry-intake-v1.json).

Required server-side environment values:

```text
SUPABASE_URL=
SUPABASE_SERVICE_ROLE_KEY=
GROQ_API_KEY=
WHATSAPP_PHONE_NUMBER_ID=
WHATSAPP_TEAM_NUMBER=
```

Fill them in `/home/ubuntu/n8n.env`, then:

```bash
sudo docker restart n8n
```

### Runtime note

The AMD micro is CPU-throttled and often reports high steal time. n8n runs,
but the editor can be slow or briefly return 502/503 while SQLite catches up.
The container is configured with a read pool, a 60 second SQLite busy timeout,
and one production execution slot. If it becomes unusable, move the same
`n8n_data` volume and workflow to the Arm host when capacity is available.

## Security

- The page and n8n are served over HTTPS with HSTS.
- The n8n editor is behind HTTP basic auth, with a separate n8n owner login.
- fail2ban watches `/var/log/nginx/n8n.access.log` and bans an IP for one hour
  after five 401 responses in ten minutes.
- fail2ban also protects SSH.
- SSH is key-only: password authentication is disabled and root login is
  key-only.
- nginx hides its version with `server_tokens off`.
- The page sends a restrictive Content Security Policy and
  Permissions-Policy.
- No keys, passwords, or Supabase service keys are in the repo or the
  static page.

## Health

- `/health` is a styled HTML status page.
- `/health.txt` is the plain-text `ok` response for uptime monitors.

## Redeploy the page

From the repo root:

```bash
scp -r -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key \
  deploy ubuntu@84.12.90.39:~/
ssh -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key \
  ubuntu@84.12.90.39 "~/deploy/setup-email-agent.sh"
```

## Arm instance

The Arm `linux-server` retry loop is stopped. The account has 2 OCPU / 12 GB
of A1 allowance, but `af-johannesburg-1` kept returning `Out of host capacity`.
The AMD host is the current environment.

To retry later:

```bash
OCPUS=1 MEMORY_GB=6 ./instance/provision-instance.sh 300
```
