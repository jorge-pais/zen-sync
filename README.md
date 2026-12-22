# zen-sync

Copy your [Zen Browser](https://zen-browser.app) profile to another machine. You can send it by AirDrop (Mac to Mac) or over SSH (to a Mac or Linux machine). It copies bookmarks, settings, extensions, workspaces, open tabs, logins and cookies.

It's a single bash script with nothing else to install. It uses only `tar`, `ssh` and standard macOS and Linux tools.

## Before you start

- **Quit Zen on both machines.** The script refuses to run while Zen is open, because copying open databases can corrupt them.
- **On the target machine, install Zen and launch it once, then quit.** This creates an empty profile there for the script to replace.
- **The target's Zen version must be the same as or newer than the source's.** Opening a profile in an older version can break it.

## Usage

### AirDrop (Mac to Mac)

```sh
./zen-sync.sh send airdrop
```

Finder opens on a folder named `zen-sync`, next to the AirDrop window. Drag the folder onto the other Mac, or right-click it and choose Share > AirDrop. The folder holds the profile archive and a copy of the script, so the other Mac doesn't need zen-sync installed.

On the other Mac, run:

```sh
bash ~/Downloads/zen-sync/zen-sync.sh unpack
```

### SSH (to a Mac or Linux machine)

```sh
./zen-sync.sh send ssh user@host
./zen-sync.sh send ssh user@host -p 2222 -i ~/.ssh/id_ed25519   # extra ssh options go after the host
```

This copies the script to the remote machine, streams the profile to it and installs it there. Nothing is written to disk in between. Both steps share one SSH connection, so you only enter a password once.

### Manual

Use these to move the archive yourself, for example on a USB stick or through a cloud drive:

```sh
./zen-sync.sh pack                       # writes ./zen-profile.tar.gz
./zen-sync.sh pack ~/zen.tar.gz          # or a path of your choice
./zen-sync.sh unpack ~/zen.tar.gz        # on the target

# Read from stdin or write to stdout with "-":
./zen-sync.sh pack - | ssh host 'bash zen-sync.sh unpack -'
```

## Options

You can put flags anywhere on the command line.

| Flag | Effect |
|---|---|
| `--lean` | Skips site data (`storage/`: IndexedDB, localStorage, service workers). This is usually most of the size. Websites will be logged out of anything they stored locally, but cookies still come along. |
| `--no-secrets` | Skips saved passwords (`logins.json`, `key4.db`) and cookies. |
| `--force` | Runs even when Zen is open. This can copy inconsistent databases, so avoid it. |

Use these environment variables when auto-detection picks the wrong profile:

| Variable | Meaning |
|---|---|
| `ZEN_DIR` | Zen's root folder, the one that contains `profiles.ini` |
| `ZEN_PROFILE` | The profile folder, as an absolute path or relative to `ZEN_DIR` |

## How it works

**Finding the profile.** zen-sync uses the profile Zen actually opens, which is listed in `installs.ini`. If there's no `installs.ini`, it falls back to `profiles.ini`. It doesn't use the profile marked `Default=1`, because that is often an empty placeholder. It looks in these folders:

| OS | Location |
|---|---|
| macOS | `~/Library/Application Support/zen` |
| Linux | `~/.config/zen`, `~/.zen` |
| Linux (Flatpak) | `~/.var/app/app.zen_browser.zen/.zen`, `~/.var/app/app.zen_browser.zen/config/zen` |

**What it leaves out.** Lock files, caches (`cache2`, `startupCache`, `shader-cache`), crash reports, telemetry, the Safe Browsing lists and `compatibility.ini`. Zen recreates all of these. Without `compatibility.ini`, the target rebuilds its startup cache, which is what makes a profile work after moving from macOS to Linux.

**Installing.** The target's current profile is renamed to `<profile>.bak-<timestamp>`, and the archive is extracted into a fresh folder in its place. If extraction fails, the backup is put back. Once you've checked the new profile works, delete the backup yourself.

## Security

The archive contains your session cookies and saved passwords. Anyone who has it can sign in to your accounts.

- AirDrop and SSH both encrypt the transfer.
- `send airdrop` puts the archive in `$TMPDIR`, not on the Desktop, because the Desktop may sync to iCloud. Once the transfer is done, delete the temporary folder (the script prints the command) and `~/Downloads/zen-sync` on the receiving Mac.
- Archives are created readable only by you (`umask 077`).
- If you're unsure about the transport, use `--no-secrets`.
- If you set a primary password in Zen, your saved passwords stay encrypted with it and still work on the target.

## Adding a transport

A transport packs the profile on this machine, moves the bytes and then runs `unpack` on the other machine. To add one, write a function named `cmd_send_<name>`. The script picks it up as `send <name>` without any other change. For example:

```bash
cmd_send_usb() {
  local vol="${1:?usage: send usb /Volumes/NAME}"
  cmd_pack "$vol/profile.tar.gz"
  cp "$SELF" "$vol/zen-sync.sh"
  log "on the target: bash $vol/zen-sync.sh unpack"
}
```

## Troubleshooting

- **"Zen is running"**: quit Zen fully. On macOS use ⌘Q, because closing the window leaves the app running. If Zen is already closed, check for leftover processes with `pgrep -fl Zen.app` (macOS) or `pgrep -l zen` (Linux).
- **"no Zen profile found"**: launch Zen once on that machine and quit it, or set `ZEN_DIR`.
- **The wrong profile was picked**: set `ZEN_PROFILE`. If you have more than one Zen install, such as release and Twilight, the first one in `installs.ini` is used.
- **Zen opens with a fresh profile after unpacking**: the archive probably went into a different profile from the one Zen opens, for example when the target has more than one install. Open `about:profiles` in Zen to see which folder is in use, then run `unpack` again with `ZEN_PROFILE` set to it.
- **Things are broken after unpacking**: the target's Zen may be older than the source's. Update it. Your previous profile is still in the `.bak-*` folder if you want to go back.
