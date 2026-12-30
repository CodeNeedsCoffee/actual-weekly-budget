# Deploying Weekly Grind

The bridge runs as a container on the home server and a Cloudflare tunnel (`cloudflared`) connects it to the internet. The phone reaches it over **https** through Cloudflare, from anywhere. The bridge is published only on the server's own loopback address (`127.0.0.1:8787`), never on the LAN, so nothing reaches it except through the tunnel.

## 1. Cloudflare (once)
1. In the Cloudflare dashboard, go to Networking > Tunnels, create a tunnel and copy its token.
2. In the tunnel, open Routes and add a "Published application" with your address (for example `grind.<your domain>`). The service URL depends on where `cloudflared` runs: `http://localhost:8787` if it runs on the server itself (installed on the host, or a container with `network_mode: host`); `http://bridge:8787` if you use the bundled one (`docker compose --profile tunnel up -d`).
3. **Protect the hostname with Cloudflare Access** (strongly recommended, it is a second lock in front of the token): in Zero Trust > Access controls, make a **service token** under Service credentials and copy its Client ID and Secret. Then, under Applications, add a self-hosted application for that address with a policy whose action is **Service Auth** and that includes the token. The app sends both with every request ("I use Cloudflare Access" on the connect screen). The token expires on the date you choose.
4. Optionally add a WAF rate-limiting rule for the hostname (for example 100 requests per minute per IP).

## 2. The bridge on the server
1. On the server, get `compose.yaml` and `.env.example` from this repo (clone it, or copy the two files).
2. Create `bridge.env` next to `compose.yaml` from `.env.example` and fill it in. Keep the real values in your password manager, never in git. Use `chmod 600 bridge.env cloudflared.env`.
   - `BRIDGE_TOKEN`: at least 32 random characters, `openssl rand -hex 24`. The bridge refuses to start with a shorter one.
   - `ACTUAL_URL`: the Actual server's address **as the container sees it** (its LAN address, not `localhost`).
   - `ACTUAL_PASSWORD`, `ACTUAL_BUDGET_ID`: the Actual server password and the budget's sync id (Settings > Advanced).
   - `TZ`: your time zone, such as `America/New_York`. Without it the container runs on UTC and "today" changes in the evening.
   - `BANK_SYNC_HOURS` (default 12): how often the bridge asks your banks for new purchases. 6 or more, or 0 to turn it off.
   - `SPLIT_RULES_FILE=/config/split-rules.json`, `FORECAST_CONFIG_FILE=/config/forecast-config.json` (optional).
   - `STATEMENT_RULES_FILE=/config/statement-rules.json` (optional): emailed bills that split one payment, see `bridge/statement-rules.example.json`.
   - `MAIL_HOST`, `MAIL_PORT` (1143), `MAIL_USER`, `MAIL_PASSWORD`, `MAIL_FOLDER` (optional): an IMAP mailbox to read those emails from. STARTTLS is required. `MAIL_SELF_SIGNED=1` accepts a self-signed certificate; use it only for a mail bridge on the same private Docker network. `MAIL_FORWARDERS`: your own addresses that may send statements as attached emails.
   - For Proton Mail (paid plan), `mail-bridge/` builds Proton's own Bridge without a screen. Copy the folder next to the compose file, then `docker compose build proton-bridge`, sign in once with `docker compose run --rm proton-bridge login` (`login`, wait for the sync, `info`, `exit`) and start it with `docker compose --profile mail up -d proton-bridge`. Set `MAIL_HOST=proton-bridge`, `MAIL_PORT=8143`, `MAIL_FOLDER=All Mail`, `MAIL_SELF_SIGNED=1` and the user and password that `info` shows. It can open the whole mailbox, so it has no published ports and shares a network only with the bridge.
3. Only for the bundled tunnel: create `cloudflared.env` containing `TUNNEL_TOKEN=<the tunnel token>`.
4. Put `split-rules.json` and `forecast-config.json` in a `config/` folder next to the compose file (examples in `bridge/`). They hold personal estimates, so they stay on the server.
5. `docker compose up -d` (add `--profile tunnel` for the bundled tunnel). Check `docker compose ps` (the bridge should become `healthy`) and, from any machine, `curl https://<your hostname>/health`. With the Access policy on you will be turned away, which is correct; test through the app.

The image comes from `ghcr.io/codeneedscoffee/actual-weekly-budget-bridge`, built by GitHub Actions on every change to `bridge/`. It is public, so pulling it needs no login. To build on the server instead, run `docker compose build`.

### Version match
The Actual client inside the bridge must be the same version as the Actual server (`@actual-app/api` in `bridge/package.json`). The `actual-version` workflow looks for a new Actual release once a day (22:17 UTC, so an automatic image updater can pick it up overnight), tests the bridge with it (`bridge/tools/live-check.mjs` runs against a real throwaway server), commits the version and publishes the image. If a check fails nothing changes and GitHub emails about the failed run.

### A second person
Give each person their own token, so one can be replaced without the other and changes carry a name. In `bridge.env` set `BRIDGE_NAME`, `BRIDGE_TOKEN_2` (`openssl rand -hex 24`) and `BRIDGE_NAME_2` (up to `_5`), then `docker compose up -d`. On their phone, connect with the same address, their token, and their own Cloudflare Access service token if you use Access.

Both can use the app at once: changes are made one at a time, a purchase someone already sorted is never overwritten, a plan for closing the month is applied once, and "I moved it" shows on both phones.

### Automatic updates
An image updater such as Tugtainer or Watchtower can keep `weekly-grind-bridge` (and the tunnel) up to date.

## 2b. The app on the phone
Install it from F-Droid ([steps](https://weeklygrind.codeneedscoffee.com/android)) and connect as in step 3 below. To build it yourself instead:

1. `tools/build-android.sh` gives `build/app/outputs/flutter-apk/app-release.apk`. It is signed with the key in `app/android/key.properties` and `app/android/upload-keystore.jks` (not in git). **Back both up in your password manager**: the same key is needed to update the app later without uninstalling it.
2. Copy the APK to the phone (`adb install -r`, or any file transfer) and open it.
3. Open Weekly Grind and enter `https://<your hostname>`, the bridge token, and (under Cloudflare Access) the service token's ID and secret. Confirm with fingerprint or PIN.

The release app only accepts `https://` addresses: the connection carries the whole budget, so the app refuses plain http, does not follow redirects, and Android itself blocks cleartext traffic in release builds. (Debug builds allow http so the emulator can use a local test bridge.)

## 2c. Security notes
- **Layers:** Cloudflare (TLS, optional WAF) > Cloudflare Access service token > the bridge token (constant-time compared, 32+ characters) > a lockout for an address that sends 10 wrong tokens (15 minutes; a correct token still works from there, because a household shares one address) and a request-rate cap per person.
- **What an unauthenticated caller sees:** `/health` says only that it is up. Every other path, including ones that do not exist, answers `401`. Errors never include details. Every response carries `Cache-Control: no-store` and strict headers.
- **The container:** non-root, read-only filesystem (only the data volume and `/tmp` are writable), all Linux capabilities dropped, no-new-privileges, memory and process limits, and published on loopback only.
- **The phone:** the login and the offline copy are encrypted behind biometrics or the device PIN (see `docs/DEV.md`).
- **If the token leaks:** change `BRIDGE_TOKEN` in `bridge.env`, `docker compose up -d`, and enter the new token in the app (More > Settings > Connect to another server). Rotate the Access service token the same way in Cloudflare. Changes to budget amounts can be undone from More > Undo a past change, and a sorted purchase can be moved from its budget's page. Check both, because whoever had the token could change them.
- **Still your call:** Cloudflare can see traffic that passes through its tunnel (it terminates TLS). The bridge holds your Actual password (in `bridge.env`) and a working copy of the whole budget: amounts, purchases with shop names and notes, and account names and balances. It never has your bank login.

## 3. Starting from what you already did by hand
Extra income that was already spent by hand must be recorded once, or Close the month will offer to spend it again. For each month, send the amount in cents:
```
curl -X POST https://<your hostname>/balancing/record \
  -H "CF-Access-Client-Id: <id>" -H "CF-Access-Client-Secret: <secret>" \
  -H "Authorization: Bearer <token>" -H "Content-Type: application/json" \
  -d '{"month":"2026-06","amount":25000}'
```
Check the result in More > Close the month: it should not offer money you have already applied.

## 4. Backup and restore
- **Irreplaceable:** `bridge.env` (secrets: keep in the password manager), the `config/` folder, and these files in the bridge's data volume:
  - `balancing-log.json`: which extra income has been used, and what is needed to undo changes.
  - `household.json`: when the weekly budgets began, which budgets count by the month, and how to undo linked transfers.
  - `statements.json`: amounts read from emailed bills. `move-note.json`: the shared "I moved it".
- The working copy of the budget is kept in memory and downloaded again at every start.
- **Actual itself** is backed up the way you already back up the Actual server. The budget lives there; the bridge only has the working copy.
- **Backup the data volume:**
  `docker run --rm -v <project>_bridge-data:/data -v "$PWD":/b busybox tar czf /b/bridge-data.tgz -C /data .`
  (`<project>` is the compose folder name; `docker volume ls` shows it.)
- **Restore:**
  `docker compose stop bridge cloudflared`, then
  `docker run --rm -v <project>_bridge-data:/data -v "$PWD":/b busybox sh -c "cd /data && tar xzf /b/bridge-data.tgz && chown -R 1000:1000 /data"`,
  then `docker compose start bridge cloudflared`.
- If the log is lost, it can be rebuilt with the `/balancing/record` calls above, so nothing is stuck.

## 5. Moving the bridge to another machine
1. On the old host: `docker compose stop`, take the data backup above, and copy `compose.yaml`, `bridge.env`, `cloudflared.env` and `config/`.
2. On the new host: put the files in one folder, restore the data volume, and `docker compose up -d`. The image is for x86-64.
3. Update `ACTUAL_URL` in `bridge.env` if the Actual server's address changed. The phone does not need to change: the public hostname stays the same, because the tunnel connects out from whichever machine runs it. Stop the old tunnel first so only one runs.
4. Remove the old containers and add the new ones in your image updater, if you use one.
