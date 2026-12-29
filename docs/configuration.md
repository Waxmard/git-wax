# Manual configuration

`git-wax setup` writes all of this for you. Edit it by hand to script your config, or for the cases the wizard leaves alone: service accounts and hand-named Vertex profiles.

## API keys

For `gemini-api`, `anthropic-api`, and `openai-api`, git-wax resolves each key in this order until one succeeds:

1. The environment variable — `GEMINI_API_KEY`, `ANTHROPIC_API_KEY`, or `OPENAI_API_KEY`.
2. System keychain, under the service name `<provider>-api-key` (e.g. `gemini-api-key`, `anthropic-api-key`, `openai-api-key`):
   - **macOS:** `security add-generic-password -s gemini-api-key -a "$USER" -w YOUR_KEY`
   - **GNOME / libsecret:** `secret-tool store --label="Gemini API Key" service gemini-api-key`
   - **pass:** `pass insert gemini-api-key`
   - **KDE Wallet:** `kwallet-query kdewallet -w gemini-api-key`

## Choose the providers and models offered

By default the picker offers every provider and model git-wax can find. To limit it, create `~/.config/git-wax/options.conf` (or `$XDG_CONFIG_HOME/git-wax/options.conf`):

```ini
[claude-code]
claude-haiku-4-5-20251001
claude-sonnet-4-6

[codex]
gpt-5.4-mini

# Empty sections hide these providers entirely
[vertex-gemini]

[vertex-anthropic]
```

- `[provider]` headers must be one of: `vertex-gemini`, `vertex-anthropic`, `gemini-api`, `antigravity`, `claude-code`, `anthropic-api`, `codex`, `openai-api`. Unknown headers are silently dropped.
- Model IDs under a header are passed through to the provider verbatim, so you can list future model IDs (e.g. a newly released `claude-sonnet-5-0`) without waiting for a git-wax release.
- `[openai-api]` accepts `base_url = <url>` to target any OpenAI-compatible API (e.g. `https://api.deepseek.com`); the model list is then fetched from that host unfiltered, and the first model pinned under `[openai-api]` becomes the default.
- Delete the file to offer every discovered model again.
- See [`examples/options.conf`](../examples/options.conf) for a starter.

## Block a provider in some directories

Any `[provider]` section accepts `deny_dirs = <dir>, <dir>`. Inside those directories and their subdirectories the provider disappears from the picker, and running it fails. `~` expands to `$HOME`, and directories that don't exist are ignored. A `deny_dirs` in a base section such as `[vertex-gemini]` also applies to its `@profile` sections. `git-wax setup` → "Block a provider in directories" edits the list for you.

```ini
[codex]
gpt-5.4-mini
deny_dirs = ~/work, ~/clients/acme
```

## Pin a GCP account or project (Vertex AI)

`git-wax setup` writes one `[vertex-<family>@<project>]` section per project, plus `region` and `account` in a shared `[vertex]` block. The `project =` line in the base section below is for hand-edited configs only: the wizard refuses to edit a config that uses it, and its **Reset** action converts it.

A `[vertex-*]` section accepts optional `key = value` lines alongside its model IDs to pin which account and project that provider uses (these keys are not models and never appear in the picker):

```ini
[vertex-anthropic]
project     = acme-prod        # overrides $GOOGLE_CLOUD_PROJECT / $GOOGLE_VERTEX_PROJECT
region      = us-east5         # overrides $VERTEX_LOCATION (default us-central1)
account     = me@acme.com      # token via `gcloud auth print-access-token --account=…`
credentials = ~/keys/sa.json   # or: point ADC at a service-account JSON (~ expands to $HOME)
claude-sonnet-4-6
```

- `account=` selects a human Google login (authenticate each once with `gcloud auth login`); `credentials=` selects a service-account JSON. Set one or the other. With neither, git-wax uses Google application default credentials (ADC): run `gcloud auth application-default login`, or point `GOOGLE_APPLICATION_CREDENTIALS` at a service-account JSON.
- Config values override the corresponding environment variables.
- Before each call, git-wax prints the account/project it used to stderr (e.g. `git-wax: Vertex account me@acme.com · project acme-prod [options.conf] (us-east5)`).

To choose between **multiple projects/accounts from the picker**, give each a profile suffix — `[vertex-anthropic@<profile>]`. Every profile becomes its own picker entry (labelled `Vertex AI [<profile>]`), so the same account across two projects is fully supported:

```ini
[vertex-anthropic@acme]
project = acme-prod
account = me@acme.com
claude-sonnet-4-6

[vertex-anthropic@sandbox]
project = acme-sandbox
account = me@acme.com
claude-sonnet-4-6
```

Pass one explicitly with `git-wax commit vertex-anthropic@sandbox` or `git-wax pr vertex-anthropic@acme:claude-sonnet-4-6`.
