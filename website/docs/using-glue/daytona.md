# Daytona

Run Glue against a remote [Daytona](https://www.daytona.com/) sandbox. The
agent's shell, file tools, and background jobs all execute inside the
sandbox; your host stays untouched.

## Prerequisites

- A Daytona account and an API key (Daytona dashboard → Settings → API Keys).
- `DAYTONA_API_KEY` exported in the shell where you run `glue`.

`glue doctor` reports both.

## Enable

```yaml
# ~/.glue/config.yaml
runtime: daytona
daytona:
  api_key: env:DAYTONA_API_KEY
```

Or via env:

```bash
export GLUE_RUNTIME=daytona
export DAYTONA_API_KEY=sk-...
```

## Daytona v2 migration

Glue now defaults to the v2 API at `https://api.daytona.com`. Daytona
announced that v0 containers on Tier 1 organizations stop on January 7,
2027; existing v0 data can be exported until February 6. See the
[official migration guide](https://www.daytona.com/docs/migrate-from-v0)
for existing sandbox data and converted images. Glue does not migrate
or import old sandboxes automatically.

Remove old `DAYTONA_API_BASE_URL` or `daytona.api_base_url` values such as
`https://app.daytona.io/api` or `https://app-eu.daytona.io/api` to opt in
to v2 (or explicitly set the new URL). Glue preserves the v0 protocol for
explicit legacy URLs ending in `/api`, while v0 remains available. If a
custom endpoint has a different path, specify `api_version: 0` or
`api_version: 2` explicitly. There is no automatic cross-version retry.

## Regions and images

v2 uses one control plane; choose the region with `region_id` and the
image with `image` (name or ID):

```yaml
daytona:
  region_id: eu
  image: my-converted-image
  sandbox_timeout_seconds: 14400
```

Omit the region and image to use the provider's defaults. The toolbox
URL is returned by the sandbox API and used automatically. An explicit
`toolbox_base_url` is only needed for a custom proxy. For v2, an old
`snapshot` setting is accepted as an image-name fallback: migrate or
convert the snapshot first, since a v0 snapshot ID is not necessarily a
valid v2 image. `image` takes precedence.

## What happens on session start

1. `POST /sandboxes` creates a fresh, nonpersistent v2 sandbox, then Glue
   waits for it to report `running`.
2. Workspace bootstrap stages your working tree at `/workspace` —
   see [Bootstrap strategy](#bootstrap-strategy) below.
3. Tools and bash run against the sandbox via its toolbox URL. Glue
   reads paginated process logs and isolates background commands in
   separate sessions.
4. On session close, the agent's changes are captured to
   `~/.glue/sessions/<id>/runtime.mbox`
   (see [Session Patches](/docs/using-glue/session-patches)), then Glue
   deletes the sandbox and waits for deletion. The v2 lifetime defaults
   to four hours (14,400 seconds), instead of Daytona's five minutes,
   to bound resource use even if the client crashes. Increase it for
   longer sessions; expiry deletes the remote workspace.

## Bootstrap strategy

Daytona uses the **bundle path** by default:

1. Glue runs `git --git-dir=<temp> --work-tree=<your-cwd> init && add -A
&& commit -m "glue bootstrap"` on the **host** — your real `.git`
   is never touched.
2. The resulting bundle (≤200 MB Glue-side bundle cap; v2 provider limits may differ)
   is uploaded to the sandbox at `/tmp/glue-bootstrap.bundle`.
3. The sandbox clones from the bundle: `git clone /tmp/glue-bootstrap.bundle
/workspace`.

What you get for free:

- **Uncommitted edits** ship to the sandbox — agent sees what's on
  your disk, not what's on `origin/HEAD`.
- **Unpushed commits** ship (the sandbox doesn't need the SHA to be
  reachable from `origin`).
- **Untracked files** ship (subject to your host `.gitignore`).
- **No-remote repos** work — no `origin` required.
- **Private repos** work without giving Daytona credentials — the
  sandbox never fetches.

What it doesn't ship:

- **Submodule contents** (only the gitlink pointer). Warning printed
  at bootstrap when `.gitmodules` is present.
- **`.gitignore`'d files** like `.env`, `node_modules`, lockfiles.
  If the agent needs them, un-ignore them temporarily.
- **Stashes**.

If host `git` isn't available, glue falls back to **clone-from-remote**
inside the sandbox — that path requires a reachable `origin` and
sandbox-accessible auth.

## All Daytona options

| YAML key                   | Env var                    | Default                          |
| -------------------------- | -------------------------- | -------------------------------- |
| `daytona.api_key`          | `DAYTONA_API_KEY`          | required                         |
| `daytona.api_base_url`     | `DAYTONA_API_BASE_URL`     | `https://api.daytona.com` |
| `daytona.api_version` | `DAYTONA_API_VERSION` | 2 (explicit legacy `/api` URL: 0) |
| `daytona.toolbox_base_url` | `DAYTONA_TOOLBOX_BASE_URL` | per-sandbox; proxy override only |
| `daytona.snapshot` | `DAYTONA_SNAPSHOT` | legacy v0 snapshot / v2 image fallback |
| `daytona.image` | `DAYTONA_IMAGE` | provider default |
| `daytona.region_id` | `DAYTONA_REGION_ID` | provider default |
| `daytona.sandbox_timeout_seconds` | `DAYTONA_SANDBOX_TIMEOUT_SECONDS` | 14400 (v2) |

## See also

- [Runtimes overview](/runtimes)
- [Daytona API docs](https://www.daytona.com/docs/)
