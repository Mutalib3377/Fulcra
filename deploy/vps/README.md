# Fulcra on one server (Oracle Cloud free)

Runs Fulcra on one server instead of Render. You get the same app container (web app, worker and migrations, `deploy/free/Dockerfile`) and a **Cloudflare Tunnel** that carries traffic to it. No ports are opened on the server and there are no certificates to manage. Supabase, R2, Resend and Cloudflare DNS stay as described in `docs/DEPLOY.md`. Only the hosting changes.

Files:

- `setup.sh` prepares a fresh Ubuntu server once (Docker, git, swap, automatic security updates) and downloads Fulcra to `~/fulcra`.
- `env.template` lists the settings. `setup.sh` copies it to `~/fulcra/.env`.
- `compose.yml` defines the app container and the tunnel container.
- `update.sh` starts Fulcra the first time and updates it after that: it gets the latest code, builds, restarts and checks health.

Never paste keys into chat, commits or issues. Type them yourself into `.env` on the server.

## 1. Oracle Cloud server

1. Sign up at oracle.com/cloud/free as an **Individual**. Choose **Germany Central (Frankfurt)** as the home region: it can't be changed later.
2. Recommended: **Billing → Upgrade to Pay As You Go**. You pay nothing while you stay within the Always Free amounts. Free servers that look idle are taken back on the free-only plan, but not on Pay As You Go, which also gets fewer "out of capacity" errors. Then add a budget alert: **Billing → Budgets → Create budget**, amount 1 (your currency), alert at 1%.
3. **Compute → Instances → Create instance**:
   - Name: `fulcra`.
   - Image: **Canonical Ubuntu 24.04** (any build). With an ARM shape it picks the aarch64 image.
   - Shape: **Ampere → VM.Standard.A1.Flex**, using the largest CPU and memory the page marks "Always Free-eligible" (for example 2 OCPUs and 12 GB). Fulcra needs about 2 GB, so less also works.
   - Networking: create a new virtual cloud network with a **public subnet**, and assign a **public IPv4 address** (used only for SSH).
   - SSH keys: **Generate a key pair for me → Save private key**. Keep the file safe: it's the only way into the server.
   - Boot volume: the default (about 47 GB) is fine.
   - If it says **"Out of capacity"**, try another availability domain, or try again later (early morning in Europe often works).
4. When the instance shows **Running**, copy its **Public IP address**.

**If every domain is "Out of capacity"**, let Oracle retry by itself. Open **Cloud Shell** (the `>_` icon at the top of the Oracle console) and run:

```bash
curl -fsSL https://raw.githubusercontent.com/Mutalib3377/Fulcra/main/deploy/vps/oracle-create.sh -o oracle-create.sh && bash oracle-create.sh
```

`oracle-create.sh` creates the network once (public subnet, internet gateway), makes an SSH key in Cloud Shell (`~/.ssh/fulcra`), and tries 2 OCPUs / 12 GB, then 1 OCPU / 6 GB, in every availability domain every minute until one works. Then it prints the public IP. It creates nothing if an Ampere server already exists. Cloud Shell closes after about 20 minutes without typing: press Enter now and then, or reopen it and run the same command again. Connect from Cloud Shell with `ssh -i ~/.ssh/fulcra ubuntu@<PUBLIC_IP>`. To use your Mac instead, download `~/.ssh/fulcra` from Cloud Shell's menu (**Download**).

## 2. Connect and set up (Mac Terminal)

```bash
chmod 400 ~/Downloads/ssh-key-*.key
ssh -i ~/Downloads/ssh-key-*.key ubuntu@<PUBLIC_IP>
```

On the server:

```bash
curl -fsSL https://raw.githubusercontent.com/Mutalib3377/Fulcra/main/deploy/vps/setup.sh | bash
```

Log out (`exit`) and connect again, so Docker works without `sudo`.

## 3. Cloudflare Tunnel

1. Cloudflare dashboard → **Zero Trust** (first time: choose the **Free** plan; it may ask for a card and doesn't charge it) → **Networks → Tunnels → Create a tunnel → Cloudflared**. Name it `fulcra`.
2. On the "Install connector" page, the command contains a long **token** after `--token`. Don't run the command. You'll put the token in `.env` in the next step. Click **Next**.
3. Add a **public hostname**: subdomain `app`, domain `fulcra.online`, service **HTTP** `app:3000`. If Cloudflare says a DNS record already exists, that's expected while Render still has it: save the hostname anyway, or come back after step 5.
4. In the tunnel → **Public Hostname**, add two more with the same service, `HTTP` `app:3000`:
   - domain `fulcra.online` with no subdomain (the landing page);
   - subdomain `*`, domain `fulcra.online` (every seller's store, and `www`).
5. Copy the tunnel's **ID** from the tunnel list. You need it for the DNS switch in step 6.

## 4. Settings on the server

```bash
nano ~/fulcra/.env
```

Fill in every value you have in Render (Render → fulcra → **Environment**), typing or pasting them yourself, plus `CLOUDFLARE_TUNNEL_TOKEN` from step 3. Save with Ctrl+O, Enter, then Ctrl+X.

- `ENCRYPTION_KEY` **must be copied exactly from Render.** A new key makes saved WhatsApp, Instagram and shop connections unreadable.
- Copy `META_WEBHOOK_VERIFY_TOKEN` from Render too, so the Meta webhook keeps working.
- Leave a value empty for any feature you don't use yet.

## 5. Start

```bash
~/fulcra/deploy/vps/update.sh
```

The first build takes about 5–10 minutes, and it ends with "Fulcra is running." Check it:

```bash
curl -s "http://127.0.0.1:3000/api/health?deep=1"
```

## 6. Switch the domain from Render

Cloudflare → `fulcra.online` → **DNS → Records**. Edit these three CNAME records:

| Name | Target | Proxy |
| --- | --- | --- |
| `@` | `<TUNNEL_ID>.cfargotunnel.com` | **Proxied** (orange cloud) |
| `*` | `<TUNNEL_ID>.cfargotunnel.com` | **Proxied** |
| `www` | `<TUNNEL_ID>.cfargotunnel.com` | **Proxied** |

If step 3 created an `app` record, leave it. If it didn't, add `app` the same way.

Then delete the Render records `_acme-challenge` and `_cf-custom-hostname`. Don't touch `media` (R2), the Resend records (`resend._domainkey`, `send`, `rsend`, `_dmarc`) or the Google TXT record.

Within a few minutes, `https://app.fulcra.online/api/health?deep=1` answers from the new server. Then:

- Render: remove the custom domains and suspend (or delete) the `fulcra` service, so the two servers don't both run jobs.
- UptimeRobot: keep the monitor on `https://app.fulcra.online/api/health?deep=1`.
- Paystack and Meta webhooks keep their addresses (`https://app.fulcra.online/api/webhooks/...`), so nothing changes there.

## Everyday use

| Task | Command (on the server) |
| --- | --- |
| Update to the latest code | `~/fulcra/deploy/vps/update.sh` |
| See the logs | `docker compose --env-file ~/fulcra/.env -f ~/fulcra/deploy/vps/compose.yml logs -f --tail=100 app` |
| Restart | `docker compose --env-file ~/fulcra/.env -f ~/fulcra/deploy/vps/compose.yml restart app` |
| Change a setting | edit `~/fulcra/.env`, then run `update.sh` |
| Run a backup now | `docker compose --env-file ~/fulcra/.env -f ~/fulcra/deploy/vps/compose.yml exec app sh -c 'cd apps/worker && node --import tsx src/backup-now.ts'` |

The containers restart on their own after a crash or a server reboot. Ubuntu installs security updates automatically.

Going back to Render: point the three DNS records back at `fulcra-45wb.onrender.com` (DNS only), re-add the custom domains in Render, and resume the service.
