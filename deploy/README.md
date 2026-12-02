# StarVoniq Oracle deployment

Live page: **http://84.12.90.39/**

n8n editor: **http://n8n.84.12.90.39.nip.io/** (HTTP basic auth)

| Item | Value |
|---|---|
| Instance | `email-agent-amd` (`VM.Standard.E2.1.Micro`, Always Free) |
| OS | Ubuntu 24.04.5 LTS |
| Region | `af-johannesburg-1` |
| Public IP | `84.12.90.39` |
| Web root | `/var/www/email-agent` |
| Health | `http://84.12.90.39/health` |
| SSH | `ssh -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key ubuntu@84.12.90.39` |

## Files

| File | Purpose |
|---|---|
| `index.html` | Landing page served by nginx |
| `nginx-email-agent.conf` | `default_server` vhost on port 80 |
| `health.txt` | Plain-text `/health` response |
| `setup-email-agent.sh` | Idempotent host provisioning |

## n8n runtime

n8n runs as a Docker container behind nginx:

| Item | Value |
|---|---|
| Image | `n8nio/n8n:1.123.103` |
| Container | `n8n` |
| Bind | `127.0.0.1:5678` |
| Volume | `n8n_data:/home/node/.n8n` |
| Restart | `unless-stopped` |

The editor credentials live on the server in `~/n8n-credentials.txt`
(mode `600`). They are not in this repository.

n8n 3.x was tried first and was too heavy for a 1 GB instance: high CPU,
503 responses, and database timeouts. The deployment is pinned to the 1.x
line instead.

To reset the editor password:

```bash
sudo htpasswd -c /etc/nginx/.htpasswd starvoniq
sudo systemctl reload nginx
```

## Redeploy the page

From the repo root:

```bash
scp -r -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key \
  deploy ubuntu@84.12.90.39:~/
ssh -i instance/instance-keys/flex-24-gb/ssh-key-2026-07-31.key \
  ubuntu@84.12.90.39 "~/deploy/setup-email-agent.sh"
```

`setup-email-agent.sh` installs nginx, Node.js 22, 2 GB swap, firewall rules,
and reloads the site. It is safe to re-run.

## Domain / HTTPS

No domain is attached yet. To use one:

1. Add a Cloudflare `A` record (e.g. `agent.mukuvi.tech`) pointing at
   `84.12.90.39`.
2. Put the hostname in `nginx-email-agent.conf` (`server_name`) and redeploy.
3. Run `sudo certbot --nginx -d <hostname> --redirect`.

## Arm instance

The Arm `linux-server` retry loop is stopped. The account has 2 OCPU / 12 GB
of A1 allowance, but `af-johannesburg-1` kept returning `Out of host capacity`.
The AMD host is the current environment.

To retry later:

```bash
OCPUS=1 MEMORY_GB=6 ./instance/provision-instance.sh 300
```
