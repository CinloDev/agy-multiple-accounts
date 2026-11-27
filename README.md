# Antigravity CLI account switcher for Linux

`agy-run` opens the Antigravity CLI (`agy`) with a separate sign-in for each profile. Use it to run different Google accounts in parallel without changing the account used by regular `agy`.

## Quick start

Install `agy` and make sure it is on your `PATH`. The launcher also needs Bash, `dbus-run-session`, `gdbus`, `gnome-keyring-daemon`, `flock`, and GNU coreutils and findutils.

From this directory:

```bash
./agy-run personal    # Sign in with the first Google account when prompted.
./agy-run alternate   # Sign in with another account when prompted.
./agy-run --list      # Show local profile names, not emails or login status.
./agy-run --next      # Open the next profile in alphabetical order.
```

Sign in once per profile. To reopen a specific profile, run `./agy-run personal` again. To launch from another directory, use the absolute path to `agy-run`. `--list` shows only directories with valid profile names (lowercase letters, digits, underscores, and hyphens).

If the profile's private Secret Service does not become ready, the launcher reports an error without starting `agy`.

## How rotation works

`--next` cycles through profile directories and wraps back to the first. Every profile directory counts, even if you haven't finished signing in. The launcher chooses a profile only when a new session starts; it doesn't check quotas or switch an open session. Regular `agy` is not part of the rotation. To include that Google account, sign in with it separately in a named profile.

## Local account data

Profiles and rotation state live in `~/.local/share/agy-accounts/` by default. Each profile uses its own home directory, D-Bus session, and keyring. The launcher restricts profile directories to your Linux user, but the keyrings use an empty password and are not encrypted at rest. If you override the storage path with `AGY_ACCOUNTS_DIR`, keep it outside the repository. Never commit profile data or credentials.

## Local checks

Run `bash tests/agy-run.sh` to check listing, launch behavior, and rotation without opening Antigravity or accessing real profiles. The `keyring_real` check uses D-Bus and GNOME Keyring with a temporary profile and a fake `agy`; run it alone with `bash tests/agy-run.sh keyring_real`.

The [Windows Antigravity Switcher](https://github.com/poachersbz/antigravity-switcher) was the starting reference. This project targets the Linux CLI, not the desktop app.
