# OmaBrowse services on Coolify

This deploys two public sites from one Coolify resource:

| Site | Service | What it does |
|---|---|---|
| `https://services.omabrowse.com` | `nginx` | Extension downloads and updates, uBlock Origin filter lists, spell-check dictionaries, component updates, bangs |
| `https://crash.omabrowse.com` | `crash` | Receives crash reports and hosts the report viewer |

Coolify's proxy owns ports 80 and 443 and gets the certificates. Nothing in
this stack publishes a port, so no extra firewall rules are needed on the
server.

## Files

Copy these into the root of your fork of
[imputnet/helium-services](https://github.com/imputnet/helium-services).
They only add files; nothing upstream is overwritten.

```
compose.coolify.yml
svc/nginx/Dockerfile.coolify
svc/nginx/entrypoint.coolify.sh
svc/nginx/nginx.coolify.conf
svc/minidumpster/Dockerfile.coolify
svc/minidumpster/Dockerfile.symbolicator.coolify
svc/minidumpster/symbolicator.coolify.config.yml
```

## 1. DNS

Add `A` records (and `AAAA` if the server has IPv6) pointing at the Vultr
server:

- `services.omabrowse.com`
- `crash.omabrowse.com`

If the domain is on Cloudflare, leave both "DNS only" (grey cloud) until the
first deploy has its certificates. If you later turn the proxy on, set SSL
mode to Full (strict).

## 2. GitHub OAuth app (for the crash report viewer)

The viewer signs people in with GitHub and only lets in members of one
GitHub organisation.

1. Create an organisation for OmaBrowse if you don't have one. Only its
   members can read crash reports, so keep it to people you trust with
   them.
2. GitHub, Settings, Developer settings, OAuth Apps, New OAuth App:
   - Homepage URL: `https://crash.omabrowse.com`
   - Authorization callback URL: `https://crash.omabrowse.com/auth/callback`
3. Note the client ID and generate a client secret.

## 3. Create the resource in Coolify

1. New Resource, choose your fork, build pack **Docker Compose**, compose
   file `/compose.coolify.yml`.
2. Set the domains on the services (the `:8080` is the container port
   Coolify forwards to; the public sites are plain HTTPS on 443):
   - `nginx`: `https://services.omabrowse.com:8080`
   - `crash`: `https://crash.omabrowse.com:8080`
   - Leave every other service without a domain.
3. Environment variables:

   | Variable | Value |
   |---|---|
   | `HMAC_SECRET` | output of `openssl rand -hex 32` |
   | `PROXY_BASE_URL` | `https://services.omabrowse.com/ext/` |
   | `UBO_PROXY_BASE_URL` | `https://services.omabrowse.com/ubo/` |
   | `CRASH_PUBLIC_BASE_URL` | `https://crash.omabrowse.com` |
   | `GITHUB_CLIENT_ID` | from step 2 |
   | `GITHUB_CLIENT_SECRET` | from step 2 |
   | `GITHUB_ORG` | the organisation from step 2 |
   | `SESSION_SECRET` | output of `openssl rand -hex 32` |
   | `SYMBOL_UPLOAD_TOKEN` | output of `openssl rand -hex 32`; keep it for uploading symbols |

   Optional: `RETENTION_DAYS` (crash reports, default 30),
   `SYMBOLS_RETENTION_DAYS` (default 0, which keeps symbols forever so old
   releases stay readable), `MAX_DUMP_SIZE_MB` (default 20).

4. Deploy. The first build compiles the extension proxy (Rust) and takes
   several minutes.

## 4. Check it

```sh
curl -sI https://services.omabrowse.com/connectivitycheck   # 204
curl -s  https://services.omabrowse.com/ | head -1           # OmaBrowse services
curl -sI https://services.omabrowse.com/bangs.json           # 200 (may take a minute after first start)
curl -sI https://services.omabrowse.com/dict/                # 200
curl -s --compressed -H "Accept-Encoding: br" https://services.omabrowse.com/ubo/assets.json | head -c 200   # brotli only; plain curl gets 406
```

Open `https://crash.omabrowse.com/` and sign in with GitHub.

## 5. Point OmaBrowse at it

- **Services:** Settings, Privacy and security, OmaBrowse services, "Route
  through a self-hosted services instance": `https://services.omabrowse.com`.
- **Crash reports:** in the OmaBrowse build, set in `flags.linux.gn`:

  ```gn
  omabrowse_crash_upload_url="https://crash.omabrowse.com/crash"
  ```

  and do a full build. To test before that, launch an existing build with
  `--custom-crash-server-url=https://crash.omabrowse.com/crash`.

## 6. Upload symbols for each release

Reports are unreadable without symbols for the exact build. After each
release build, before publishing it:

```sh
zip -j symbols.zip out/Default/helium   # unstripped, about 1.5 GB
curl -sS -X POST \
  -H "Authorization: Bearer $SYMBOL_UPLOAD_TOKEN" \
  --data-binary @symbols.zip \
  "https://crash.omabrowse.com/api/symbols?product=OmaBrowse&version=<version>"
```

`<version>` is the version in `omabrowse://version` (for example `0.20.1.1`).
The zip is about 350 MB and the reply only comes once the server has sorted
the symbols, so expect it to take several minutes. A successful upload
answers `"ok":true` and reprocesses any reports that were missing symbols.

Coolify's proxy (Traefik) gives a request 60 seconds to arrive by default,
so on most home connections the upload fails with `Bad Gateway` after
exactly a minute. Raise the limit once: Servers, your server, Proxy, add
this to the Traefik `command:` list, save and restart the proxy:

```yaml
- '--entrypoints.https.transport.respondingTimeouts.readTimeout=15m'
```

## Notes

- **Backups:** crash reports, the report database and uploaded symbols live
  in the `crash-data` volume. Back it up if you care about them; the rest
  of the stack holds no state.
- **Privacy:** both sites see the IP address of every OmaBrowse user that
  uses them, and the services site sees which extensions they install.
  Crash reports can contain fragments of browser memory. Publish a short
  privacy notice with the release that says what is collected and how long
  it is kept.
- **Rate limiting:** the crash service rate-limits by the first
  `X-Forwarded-For` address, so the proxy in front must replace that header
  rather than pass on whatever the client sent. Traefik does this by default
  for clients it doesn't trust, but check your Coolify proxy config for
  `forwardedHeaders.insecure` or `trustedIPs`. If Cloudflare's proxy is in
  front, Traefik must trust Cloudflare's IP ranges, or every user will share
  a handful of Cloudflare addresses and hit the limit together.
- **Component updates** go through `/com` to Helium's component server, not
  Google's, once OmaBrowse is pointed at this instance.
- **Updating:** pull upstream into your fork and redeploy. If upstream
  changes `svc/minidumpster/Dockerfile`, mirror the change in
  `Dockerfile.coolify`.
