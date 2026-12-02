# StarVoniq Oracle deployment

Share link: **https://starvoniq.84.12.90.39.sslip.io/**

n8n editor: **http://n8n.84.12.90.39.nip.io/** (HTTP basic auth)

| Item | Value |
|---|---|
| Instance | `starvoniq-agent` (`VM.Standard.E2.1.Micro`, Always Free) |
| OS | Ubuntu 24.04.5 LTS |
| Region | `af-johannesburg-1` |
| Public IP | `84.12.90.39` |
| Web root | `/var/www/email-agent` |
| Health | `https://starvoniq.84.12.90.39.sslip.io/health` |
| SSH | `ssh -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key ubuntu@84.12.90.39` |

## Files

| File | Purpose |
|---|---|
| `index.html` | Landing page served by nginx |
| `nginx-email-agent.conf` | HTTPS vhost plus HTTP to HTTPS redirect |
| `health.txt` | Plain-text `/health` response |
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
