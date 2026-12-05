# tok

A zero-dependency Bash CLI to **paste, live-verify, store, and inject** API tokens safely from anywhere (laptop, SSH session, or phone keyboard).

- **Secrets stay out of shell history and `ps`:** tokens are read from a hidden prompt (or `--stdin`), never from command-line arguments.
- **Native OS keyring storage:** stores secrets in **macOS Keychain** (`security`) or **Linux Secret Service** (`secret-tool` — GNOME Keyring, KDE Wallet, KeePassXC), with automatic fallback to a `0600` file on headless SSH servers.
- **Live API verification before saving:** catches copy-paste typos, expired keys, or wrong token types (like a Cloudflare Global API Key instead of a scoped token) immediately.
- **Phone-keyboard friendly:** strips trailing CR/LF, whitespace, and stray surrounding quotes automatically.
- **Use without `.env` files — or sync to them:** inject secrets directly into commands via `tok exec -- <cmd>` or `eval "$(tok env)"`, and optionally mirror specific keys to local `0600` `.env` files or remote machines over SSH (`ssh:host:~/.config/app/.env`).

## Install

```bash
git clone https://github.com/ernestoongaro/tok.git
cd tok
./install.sh
```

Or drop the single [`tok`](./tok) script anywhere in your `PATH` (`chmod +x tok`). Works on stock macOS Bash 3.2+ and Linux Bash 4/5+.

### Quickstart

```bash
tok init      # creates ~/.config/tok/registry.conf
tok doctor    # checks OS keyring backend and runs a write/read/delete self-test
tok openai    # prompts (hidden), checks prefix, verifies live against OpenAI, saves to keyring
tok ls        # lists registered keys and masked status
```

## Storage backends

`tok` auto-detects the best backend on each machine (override anytime with `TOK_BACKEND`):

| Platform | Backend | Tool used | Notes |
| --- | --- | --- | --- |
| macOS | `keychain` | `security` (built-in) | Writes via `security -i` stdin so tokens never appear in `ps`. |
| Linux (desktop) | `secret-tool` | `libsecret` (`secret-tool`) | Works with GNOME Keyring, KDE Wallet, and KeePassXC via freedesktop Secret Service. |
| Linux (headless / SSH) | `file` | `~/.local/share/tok/store.env` | Atomic `0600` file fallback when no D-Bus desktop session is running. |

On Arch / Omarchy / Debian / Fedora, ensure `libsecret` is installed for desktop keyring support:

```bash
# Arch
sudo pacman -S libsecret

# Debian / Ubuntu
sudo apt install libsecret-tools

# Fedora
sudo dnf install libsecret
```

## Registry configuration

Tokens are declared in `~/.config/tok/registry.conf` (pipe-delimited):

```text
# key | VAR_NAME | verifier | prefix | sync_target | description
openai     | OPENAI_API_KEY       | openai     | sk-     |                                     | OpenAI API key
gemini     | GEMINI_API_KEY       | gemini     |         |                                     | Google Gemini API key
cloudflare | CLOUDFLARE_API_TOKEN | cloudflare |         | ~/.config/cloudflare/.env           | Cloudflare scoped API token
openrouter | OPENROUTER_API_KEY   | openrouter | sk-or-  | ssh:devbox:~/.config/openrouter.env | OpenRouter key on devbox
```

- **`sync_target` is optional.** Leave it blank to keep the token strictly inside your OS keyring. Provide a local path, an `ssh:host:/path` target, or comma-separated targets to mirror it automatically on save (or later with `tok sync`).

### Built-in verifiers

`openai`, `anthropic`, `gemini`, `openrouter`, `github`, `cloudflare`, `resend`, `telegram`, `unsplash`, `wistia`, `instagram`, `meta`, `pangram`, `deft`, `stripe`, `linear`.

### Custom verifiers

Add functions named `verify_<name>()` to `~/.config/tok/verifiers.sh` (see [`examples/verifiers.sh`](./examples/verifiers.sh)) and reference `<name>` in the `verifier` column of `registry.conf`.

## Usage

```bash
tok                             # interactive menu
tok <key>                       # hidden prompt -> sanitize -> verify -> save (& sync)
tok <key> --stdin               # read token from stdin (for pipes/scripts)
tok <key> --no-verify           # skip live API check
tok ls                          # list keys, masked values, and sync targets
tok get <key>                   # print raw token to stdout
tok env [key ...]               # print shell-safe export lines (for `eval "$(tok env)"`)
tok exec -- <cmd> [args...]     # run a command with all stored tokens in its env
tok exec --only openai,github -- <cmd>
tok sync [key]                  # push stored token(s) to configured .env / ssh: targets
tok import [key]                # import existing .env / ssh: tokens into your OS keyring
tok check [key]                 # live-verify stored token(s) against their APIs
tok rm <key> [--keep-synced]    # delete from store (and sync targets unless --keep-synced)
tok doctor                      # show backend, paths, tools, and run round-trip test
```

## Migrating existing `.env` files into your keyring

1. Add your keys and their existing `.env` paths in `~/.config/tok/registry.conf`.
2. Run `tok import` to pull them into macOS Keychain or Linux Secret Service.
3. Once your tooling uses `tok exec -- ...` or `eval "$(tok env)"`, clear the `sync_target` column and delete the plaintext `.env` files.

## Testing

```bash
./tests/test_tok.sh
```

## License

MIT
