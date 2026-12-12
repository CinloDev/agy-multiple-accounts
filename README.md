<h1><img src="docs/readme/repo-title.svg" width="100%" alt="agy-multiple-accounts" /></h1>

<img src="docs/readme/neko-wave.png" width="48" align="absmiddle" alt="" /> **`agy-run` opens the Antigravity CLI (`agy`) with a separate sign-in for each profile.** Use it to run different Google accounts in parallel without changing the account used by regular `agy`.

<p align="center">
  <a href="#quick-start"><img src="docs/readme/action-primary.svg" height="36" alt="01: Quick start" /></a>&nbsp;
  <a href="#managing-profiles"><img src="docs/readme/action-secondary.svg" height="36" alt="02: Manage profiles" /></a>
</p>

<img src="docs/readme/divider.svg" width="100%" alt="" />

## Quick start

Install `agy` and make sure it is on your `PATH`. The launcher also needs Bash, `dbus-run-session`, `dbus-daemon` (used by the GitHub path), `gdbus`, `gnome-keyring-daemon`, `flock`, and GNU coreutils and findutils. `gh` and `git` are optional, but they are used by default for GitHub access.

To run `agy-run` from any directory, link it onto your `PATH`. Run this from the repository directory, and make sure `~/.local/bin` is on your `PATH`:

```bash
ln -s "$PWD/agy-run" ~/.local/bin/agy-run
```

Then open a profile:

```bash
agy-run personal    # Sign in with the first Google account when prompted.
agy-run alternate   # Sign in with another account when prompted.
agy-run --list      # Show local profile names, not emails or login status.
agy-run --next      # Open the next profile in alphabetical order.
```

Sign in once per profile. To reopen a specific profile, run `agy-run personal` again. Without the symlink, run `./agy-run` from this directory or use the absolute path to `agy-run`. `--list` shows every directory whose name uses lowercase letters, digits, underscores, and hyphens. It does not check that a directory is a profile you meant to create (see [Known caveat](#known-caveat)).

If the profile's private Secret Service does not become ready, the launcher reports an error without starting `agy`.

<img src="docs/readme/divider.svg" width="100%" alt="" />

## <img src="docs/readme/neko-focused.png" width="40" align="absmiddle" alt="" /> How rotation works

`--next` cycles through profile directories and wraps back to the first. Every profile directory counts, even if you haven't finished signing in. The launcher chooses a profile only when a new session starts; it doesn't check quotas or switch an open session. Regular `agy` is not part of the rotation. To include that Google account, sign in with it separately in a named profile.

<img src="docs/readme/divider.svg" width="100%" alt="" />

## Managing profiles

Profiles live in `~/.local/share/agy-accounts/`, one directory per profile. Put `--no-gh` first in the commands below so they never call `gh`.

**See a profile's remaining quota:**

```bash
agy-run --no-gh personal usage
```

The output has lines such as `Gemini Models`, `Weekly Limit Remaining`, a percentage, and the reset time, and also a `Five Hour Limit Remaining` line. `--list` shows names only, not emails.

**Sign in or out of Google for one profile:**

```bash
agy-run --no-gh personal login
agy-run --no-gh personal logout
```

`login` signs in to your account, and `logout` signs out and clears the saved credentials for that profile only.

**Use one profile per Google account.** If you sign the same account into two profiles, they share one quota, and `--next` spends it twice.

**Rename a profile.** Move its directory, then fix the absolute path stored in its NSS database config:

```bash
mv ~/.local/share/agy-accounts/old ~/.local/share/agy-accounts/new
sed -i 's#/agy-accounts/old/data/#/agy-accounts/new/data/#' ~/.local/share/agy-accounts/new/data/pki/nssdb/pkcs11.txt
```

After that, the Google sign-in and quota still work without signing in again. If the rotation state file `.rr` holds the old name, rotation simply continues alphabetically.

**Remove a profile from rotation.** Move its directory out of `~/.local/share/agy-accounts/`. You can also delete it, but that deletes its saved Google sign-in.

### <img src="docs/readme/neko-question.png" width="40" align="absmiddle" alt="" /> Known caveat

The launcher accepts any name matching `[a-z0-9_-]+`, including names that start with `-`. An unknown option such as `agy-run --help` therefore creates a profile named `--help` instead of showing help, and `--list` shows it like any other profile. Remove it with:

```bash
rm -rf -- ~/.local/share/agy-accounts/--help
```

<img src="docs/readme/divider.svg" width="100%" alt="" />

## <img src="docs/readme/neko-idea.png" width="40" align="absmiddle" alt="" /> GitHub access (on by default)

This works automatically if `gh` is signed in. Use `--no-gh` to turn it off.

Every profile has its own home directory, so it would not see your Git settings. `agy-run` therefore shares your main GitHub login with each launch. If `gh` is installed and signed in to `github.com` in your normal terminal, `agy-run <profile>` and `agy-run --next` start Antigravity with:

- `gh` access, through `GH_TOKEN` for that session.
- `git` access to `github.com` over HTTPS, using `gh auth git-credential` as the credential helper.
- Your `user.name` and `user.email` from your global Git config, if set.
- `git@github.com:` remotes rewritten to HTTPS, so SSH-style remotes work without SSH keys.

Git settings are passed through `GIT_CONFIG_*` environment variables, so nothing is written to the profile. The Google sign-in stays separate for each profile. Only `git` and `gh` are covered, not npm, Docker, or SSH.

```bash
agy-run personal            # GitHub access on.
agy-run --next              # Rotate to the next profile, GitHub access on.
agy-run --no-gh personal    # Never call gh; start without GitHub access.
agy-run --with-gh personal  # Require GitHub access; fail if it is unavailable.
```

Put `--no-gh` or `--with-gh` first. If `gh` is missing or not signed in, the default launch still opens the profile and prints one warning on stderr, for example `no GitHub CLI login for github.com; starting without GitHub access`. To sign in, run `gh auth login --hostname github.com` in your normal terminal, or use `--no-gh` to skip the check. With `--with-gh`, a missing `gh` or login fails without creating a profile or advancing rotation. `--list` never calls `gh`.

Antigravity and its subprocesses can use the permissions of that credential, so use `--no-gh` for sessions you don't trust. The launcher does not save a copy in the profile, share your home directory, enable SSH, or change the Google sign-in. This separation is not a security sandbox against other processes running as your Linux user.

<img src="docs/readme/divider.svg" width="100%" alt="" />

## Local account data

Profiles and rotation state live in `~/.local/share/agy-accounts/` by default. Each profile uses its own home directory, D-Bus session, and keyring. The launcher restricts profile directories to your Linux user, but the keyrings use an empty password and are not encrypted at rest. If you override the storage path with `AGY_ACCOUNTS_DIR`, keep it outside the repository. Never commit profile data or credentials.

<img src="docs/readme/divider.svg" width="100%" alt="" />

## Local checks

Run `bash tests/agy-run.sh` to check listing, launch behavior, and rotation without opening Antigravity or accessing real profiles. The `keyring_real` check uses D-Bus and GNOME Keyring with a temporary profile and a fake `agy`; run it alone with `bash tests/agy-run.sh keyring_real`. The GitHub checks use a fake `gh` and your system `git`, and never read your real GitHub login.

The [Windows Antigravity Switcher](https://github.com/poachersbz/antigravity-switcher) was the starting reference. This project targets the Linux CLI, not the desktop app.

<img src="docs/readme/footer.svg" width="100%" alt="One profile per Google account. — CinloDev · Parallel Antigravity sessions with shared GitHub access" />
