# Secure Hermes Sandbox

Run [NousResearch Hermes Agent](https://github.com/NousResearch/hermes-agent) inside a [Docker Sandbox](https://docs.docker.com/ai/sandboxes/) (`sbx`) microVM, with web access forced through a local sanitizer that strips PII with [Microsoft Presidio](https://microsoft.github.io/presidio/) before forwarding to [self-hosted Firecrawl](https://github.com/firecrawl/firecrawl/blob/main/SELF_HOST.md).

```
Hermes (sbx microVM, placeholder key only)
  ├─ LLM: http://host.docker.internal:5050/openai/v1
  │     ▼
  │   sanitizer-proxy  (drops client auth, injects host-held OPENROUTER_API_KEY)
  │     ▼
  │   PasteGuard :3000 (PII/secret masking) ──▶ OpenRouter
  │
  └─ Web: FIRECRAWL_API_URL = http://host.docker.internal:5050
        ▼
      sanitizer-proxy  (Presidio analyze + anonymize) ──▶ Firecrawl
```

LLM credentials stay on the host: the privacy route's key is held by the sanitizer-proxy and PasteGuard on the host (from `.env`) and the VM never sees it; the direct route uses the sbx `openrouter` secret.

## Prerequisites

- macOS with Docker Desktop running
- Docker Sandboxes CLI:
  ```sh
  brew install docker/tap/sbx
  sbx login
  ```
- ~6 GB free disk for the Firecrawl stack

## Quick Start

```sh
cp .env.example .env      # then set OPENROUTER_API_KEY in .env (the one secret location)
./setup.sh stack          # start PasteGuard/Presidio/Firecrawl/sanitizer/Hindsight
./setup.sh secrets        # only needed for --direct: loads the key from .env into sbx
./setup.sh                # = create --sync --privacy
```

The workspace defaults to `~/secure-hermes-workspace/` (override with `--workspace` or `HERMES_WORKSPACE`), seeded once from `workspace-template/` (never overwrites). Inside the sandbox type `hermes`.

## Scenarios

`./setup.sh create [flags]` — each run creates a **new, uniquely named** sandbox (`--name`, default `secure-hermes-<timestamp>`). If the name exists it refuses (`sbx rm <name>` first, or `sbx run --name <name>` to re-attach); kit config is baked at creation.

| Flags | Kits | LLM route | Hindsight banks | Shared skills/memories |
| --- | --- | --- | --- | --- |
| `--sync --privacy` (default) | hermes + route-privacy + sync | sanitizer `:5050/openai` → PasteGuard → OpenRouter (web via sanitizer `:5050`) | `hermes`, `hermes-{profile}` | yes |
| `--sync --direct` | hermes + route-direct + sync | `openrouter.ai` directly | shared, as above | yes |
| `--no-sync --privacy` | hermes + route-privacy | PasteGuard | `hermes-<ts>`, `hermes-<ts>-{profile}` | no |
| `--no-sync --direct` | hermes + route-direct | direct | isolated, as above | no |

Other flags: `--shared-dir DIR` (default `~/.local/share/secure-hermes/shared`), `--publish HOSTPORT`, `--api-port` (sandbox-side Hermes API port, default 8642), `--sync-interval S`, `--skip-secret-check`, `--mount PATH` / `--mount-ro PATH` (repeatable extra host directories, read-write / read-only, mounted at the same path; `/` and `$HOME` are refused read-write), `--dry-run` (print the `sbx run` command only). Privacy mode checks the host stack (ports 4000/5050/9077) and offers `./setup.sh stack` to start it.

Kits live in `sandbox/kits/<kit>/<kit>.yaml` as Docker Sandboxes **kit spec v3 mixins** (`# syntax=docker/sandbox-kit:3`, `kind: mixin`, capabilities such as `network-policy@1`/`credential@1`/`port@1`/`lifecycle@1`, plus a companion `<kit>.dockerfile` overlay for files and image `ENV`). They are built on demand by `sbx` through Docker Buildx, so a working `docker buildx` is required (set `SBX_KIT_BUILDER=sandbox` or `BUILDX_BUILDER=<docker-container builder>` if your default builder cannot export OCI). Validate with `sbx kit inspect sandbox/kits/hermes` (`sbx kit validate` does not accept v3 source kits). Kits: `hermes` (install, static files, tools, API port), `route-privacy`, `route-direct` (base URLs, network allow-list, credential), `sync` (daemon). Privacy mode only allows `host.docker.internal` ports 4000/5050/9077 (plus install domains from `hermes`); Hermes itself only uses 5050 (LLM + web) and 9077 (Hindsight).

## Secrets

Single location: `OPENROUTER_API_KEY` in the repo-root `.env` (gitignored). **Do not mount this repo directory into a sandbox.**

- **Privacy route:** the key is read by compose and held by the sanitizer-proxy (injected on `/openai/*`), PasteGuard (fallback) and Hindsight, all on the host; the VM never sees it. Hermes only has a placeholder `OPENROUTER_API_KEY`, which the sanitizer-proxy drops. This is needed because PasteGuard prefers a client-supplied `Authorization` header over its configured `api_key`, and sbx cannot inject into plain HTTP. Hindsight calls PasteGuard (`:4000`, internal) directly with the real key.
- **Direct route:** the built-in sbx `openrouter` secret, loaded from `.env` by `./setup.sh secrets` (runs `sbx secret set openrouter --command scripts/print-env-key.sh OPENROUTER_API_KEY`). Direct mode has no sanitizer and Hermes talks to Firecrawl on `:4002` directly (intentional).
- `HINDSIGHT_API_EMBEDDINGS_OPENAI_API_KEY` in `.env` is optional; empty means Hindsight uses its local embedding model.

```sh
./setup.sh secrets                        # from .env (global)
./setup.sh secrets --sandbox NAME         # scoped to one sandbox
./setup.sh secrets --ref 'op://…' | --command 'cmd'   # override the source
```

`create --direct` fails if no `openrouter` secret is listed by `sbx secret ls`; `create --privacy` only warns if `.env` lacks the key. Kits declaring `credential@1` need a one-time interactive binding approval (none of the shipped kits do). OAuth alternative: `hermes setup` → Nous Portal.

## Shared skills & memories (`--sync`)

The shared host dir is mounted rw into each sandbox (same absolute path) and `hermes-sync` (python3 stdlib, no symlinks) copies files between it and `~/.hermes` every 5 s (log: `~/.hermes/logs/hermes-sync.log`; manual: `hermes-sync once|status|daemon`).

- **Syncs:** `skills/**`, `memories/*.md`, `SOUL.md`, and `profiles/*/{skills/**, memories/*.md, SOUL.md}`.
- **Never syncs:** `*.db`/`-wal`/`-shm`/`*.sqlite*`, `sessions/`, `logs/`, `cron/`, `.env`, `auth*.json`, `*.lock`, caches, and all `config.yaml` (per-sandbox banks/URLs).
- **Merge:** 3-way per file against `~/.hermes/.sync-state.json` (last-synced sha256). One side changed → copy over (atomic, under a flock in the shared dir). Both changed → newer mtime wins; the loser is kept in `~/.hermes/sync-conflicts/`. Deletes propagate only for previously-synced files via `shared/.tombstones.json`; if the shared copy vanishes without a tombstone the local one is restored. First run is a union merge, nothing is deleted.
- Test: `python3 tests/test_hermes_sync.py`.

## Hindsight banks

Host Hindsight listens on `localhost:9077` (compose, data in volume `hindsight-data`). At sandbox start `hermes-bank-config` rewrites only `bank_id` / `bank_id_template` in `~/.hermes/hindsight/config.json` from `HINDSIGHT_BANK_PREFIX`: shared mode → `hermes` / `hermes-{profile}`; isolated → `hermes-<ts>` / `hermes-<ts>-{profile}`.

## Host Hermes GUI

`--publish 18642` maps `127.0.0.1:18642` → sandbox `8642` (Hermes API server, `API_SERVER_*` env preset). Start `hermes gateway` inside the sandbox, then point the GUI at `http://127.0.0.1:18642`. Add later with `sbx ports <name> --publish 18642:8642`.

## Web Search Sanitization

Hermes talks to Firecrawl through `FIRECRAWL_API_URL=http://host.docker.internal:5050`. The proxy intercepts `/v1/*` and `/v2/*`, runs the user-controlled fields through Presidio, and forwards the scrubbed request:

| Route      | Fields scrubbed  |
| ---------- | ---------------- |
| `/search`  | `query`          |
| `/scrape`  | `url`, `prompt`  |
| `/extract` | `urls`, `prompt` |
| `/crawl`   | `url`, `prompt`  |

Default entities: credit cards, API keys, emails, phone numbers, IP addresses, SSNs, IBANs, people, locations.

Hermes is also locked down at the config layer: `web.backend: firecrawl` pins the search backend and `agent.disabled_toolsets: [browser]` removes the in-VM browser tools, so the agent cannot bypass the proxy via an alternative web provider or direct Chromium call.

Every redaction is logged with the original and scrubbed values so you can audit what would have left the VM:

```sh
docker compose logs -f sanitizer-proxy
```

## Network Policy

Web search has its own dedicated path through the sanitizer proxy (above). Everything else — package managers, code hosts, AI provider APIs, OAuth — leaves the sandbox via sbx's HTTP/HTTPS policy proxy, with three allowlist layers composed together:

1. **Host baseline** — chosen on first `sbx` run. The default _Balanced_ baseline pre-allows package managers (npm, PyPI, crates.io, …), code hosts (GitHub, GitLab, …), and major AI APIs so common workflows just work. _Open_ allows everything; _Locked Down_ denies everything not explicitly allowed. Reset with `sbx policy reset`.
2. **Kit additions** — the `com.docker.sandbox/network-policy@1` capability (`install.allow` / `runtime.allow`) in `sandbox/kits/<kit>/<kit>.yaml`, applied at sandbox creation (install mirrors in `hermes`, host ports in `route-*`).
3. **Host overrides** — `sbx policy allow/deny network`, layered at runtime, machine- or sandbox-scoped.

Deny always beats allow. Inspect the effective policy with `sbx policy ls`; tail allowed/blocked requests with `sbx policy log`.

To allow a new host **permanently**, add it to the kit and recreate the sandbox:

```yaml
# sandbox/kits/hermes/hermes.yaml
capabilities:
  - type: com.docker.sandbox/network-policy@1
    config:
      runtime:            # and/or `install:` for hosts reached by install hooks
        allow:
          - 'example.com:443'
          - '*.example.com:443' # *.foo does NOT match apex foo — list both if you need both
```

```sh
sbx rm <name> && ./setup.sh create --name <name>
```

To allow a new host **ad-hoc** (no recreation, scoped to this sandbox):

```sh
sbx policy allow network <name> example.com:443
sbx policy deny  network <name> telemetry.example.com
```

sbx maps `host.docker.internal` to `localhost`, so every host port needs both `host.docker.internal:PORT` and `localhost:PORT` allow entries (the kits include `127.0.0.1` too). sbx only rewrites headers on traffic it MITMs (HTTPS); plain HTTP to host services is never rewritten, which is why the key is held on the host.

Only HTTP/HTTPS go through the policy proxy. Raw TCP (e.g. SSH) can be allowed by IP:port (`sbx policy allow network -g 1.2.3.4:22`); UDP and ICMP are blocked at the kernel and cannot be unblocked.

## Endpoints

- Sanitizer health: <http://localhost:5050/health>
- Firecrawl API: <http://localhost:4002>
- PasteGuard: <http://localhost:4000>, Hindsight: <http://localhost:9077>

Port 5050 is used on the host because macOS AirPlay binds 5000.

## Teardown

```sh
docker compose down        # stop backend
sbx rm <name>              # destroy sandbox
docker compose down -v     # also drop backend volumes
```

## Troubleshooting

- **`agent "hermes" not found`** — Hermes is not an sbx built-in. Use `./setup.sh create`.
- **Search returns 404** — rebuild the proxy: `docker compose up -d --build sanitizer-proxy`.
- **Provider call returns 401** — privacy: check `OPENROUTER_API_KEY` in `.env` and restart the stack (`docker compose up -d --build sanitizer-proxy`); a 503 `openrouter_key_missing` from `:5050/openai` means the proxy has no key. Direct: run `./setup.sh secrets` and recreate the sandbox.
- **PasteGuard points at an old gateway** — remove a stale `OPENAI_PROVIDER_URL` from `.env`.
- **Weak/no search results** — set `SEARXNG_ENDPOINT` in `.env`; otherwise Firecrawl falls back to rate-limited Google scraping.
