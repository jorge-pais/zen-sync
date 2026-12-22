#!/usr/bin/env bash
# zen-sync — copy your Zen Browser profile to another machine.
#
#   zen-sync.sh send airdrop                 pack, then open AirDrop (macOS)
#   zen-sync.sh send ssh user@host [opts]    pack, stream over ssh, install there
#   zen-sync.sh pack [FILE|-]                write an archive (default ./zen-profile.tar.gz)
#   zen-sync.sh unpack [FILE|-]              install an archive into this machine's Zen
#
# Flags (anywhere on the line):
#   --lean         skip site data (storage/: IndexedDB, localStorage...) — much smaller
#   --no-secrets   skip saved passwords and cookies
#   --force        don't refuse when Zen is running (can copy half-written databases)
#
# Env overrides:
#   ZEN_DIR        Zen root folder (the one containing profiles.ini)
#   ZEN_PROFILE    profile folder, absolute or relative to ZEN_DIR
#
# The target machine needs Zen installed and launched once (so a profile exists),
# then quit. Its current profile is moved aside to <profile>.bak-<timestamp>, not deleted.
# Keep the target's Zen version the same as or newer than the source's.
set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
OS="$(uname -s)"
LEAN=0 NO_SECRETS=0 FORCE=0

die() { printf 'zen-sync: %s\n' "$*" >&2; exit 1; }
log() { printf '==> %s\n' "$*" >&2; }
usage() { sed -n '2,24s/^# \{0,1\}//p' "$SELF" >&2; exit 2; }

# ---------------------------------------------------------------- locating Zen

zen_root() {
  if [[ -n "${ZEN_DIR:-}" ]]; then printf '%s\n' "$ZEN_DIR"; return; fi
  case "$OS" in
    Darwin) set -- "$HOME/Library/Application Support/zen" ;;
    Linux)  set -- "${XDG_CONFIG_HOME:-$HOME/.config}/zen" \
                   "$HOME/.zen" \
                   "$HOME/.var/app/app.zen_browser.zen/.zen" \
                   "$HOME/.var/app/app.zen_browser.zen/config/zen" ;;
    *) die "unsupported OS: $OS" ;;
  esac
  local d
  for d in "$@"; do
    [[ -f "$d/profiles.ini" ]] && { printf '%s\n' "$d"; return; }
  done
  die "no Zen profile found. Launch Zen once, quit it, and retry — or set ZEN_DIR."
}

# The profile Zen actually opens. installs.ini wins over profiles.ini's
# Default=1, which often points at an empty stub profile.
active_profile() {
  local root rel=""
  root="$(zen_root)"
  if [[ -n "${ZEN_PROFILE:-}" ]]; then
    rel="$ZEN_PROFILE"
  else
    [[ -f "$root/installs.ini" ]] &&
      rel="$(awk '/^Default=/ { print substr($0, 9); exit }' "$root/installs.ini")"
    [[ -n "$rel" ]] ||
      rel="$(awk '/^\[/ { inst = /^\[Install/ } inst && /^Default=/ { print substr($0, 9); exit }' "$root/profiles.ini")"
    [[ -n "$rel" ]] ||
      rel="$(awk '/^\[/ { p = ""; d = 0 } /^Path=/ { p = substr($0, 6) } $0 == "Default=1" { d = 1 }
                  d && p != "" { print p; exit }' "$root/profiles.ini")"
  fi
  [[ -n "$rel" ]] || die "can't tell which profile is active in $root; set ZEN_PROFILE"
  case "$rel" in /*) ;; *) rel="$root/$rel" ;; esac
  [[ -d "$rel" ]] || die "profile folder missing: $rel"
  printf '%s\n' "$rel"
}

zen_running() {
  case "$OS" in
    Darwin) pgrep -f 'Zen( Browser)?\.app/Contents/MacOS/' >/dev/null ;;
    *)      pgrep -x 'zen|zen-bin' >/dev/null ;;
  esac
}

require_closed() {
  [[ $FORCE == 1 ]] && return 0
  if zen_running; then die "Zen is running on $1 — quit it first (or pass --force)."; fi
}

# ---------------------------------------------------------------- pack / unpack

# Top-level profile entries that are machine-specific, regenerated, or junk.
skip_entry() {
  case "$1" in
    lock|.parentlock|parent.lock|compatibility.ini|.DS_Store) return 0 ;;
    cache2|startupCache|shader-cache|crashes|minidumps) return 0 ;;
    datareporting|saved-telemetry-pings|safebrowsing) return 0 ;;
  esac
  if [[ $LEAN == 1 ]]; then
    case "$1" in storage) return 0 ;; esac
  fi
  if [[ $NO_SECRETS == 1 ]]; then
    case "$1" in logins.json|logins-backup.json|key4.db|cookies.sqlite*) return 0 ;; esac
  fi
  return 1
}

cmd_pack() {
  local out="${1:-zen-profile.tar.gz}" profile e
  local -a entries=() flags=(-cz)
  require_closed "this machine"
  profile="$(active_profile)"
  log "packing $profile"
  while IFS= read -r -d '' e; do
    e="${e#./}"
    skip_entry "$e" || entries+=("$e")
  done < <(cd "$profile" && find . -mindepth 1 -maxdepth 1 -print0)
  (( ${#entries[@]} )) || die "profile is empty: $profile"
  # macOS tar: no AppleDouble ._ files, no xattrs (GNU tar warns about them).
  [[ $OS == Darwin ]] && flags+=(--no-xattrs)
  if [[ "$out" == "-" ]]; then
    COPYFILE_DISABLE=1 tar "${flags[@]}" -f - -C "$profile" "${entries[@]}"
  else
    (umask 077; COPYFILE_DISABLE=1 tar "${flags[@]}" -f "$out" -C "$profile" "${entries[@]}")
    log "wrote $out ($(du -h "$out" | cut -f1))"
  fi
}

cmd_unpack() {
  local src="${1:-$(dirname "$SELF")/profile.tar.gz}" profile backup
  local -a flags=(-xz)
  [[ "$src" == "-" || -f "$src" ]] || die "archive not found: $src"
  require_closed "$(hostname -s 2>/dev/null || hostname)"
  profile="$(active_profile)"
  backup="$profile.bak-$(date +%Y%m%d-%H%M%S)"
  local n=1 base="$backup"
  while [[ -e "$backup" ]]; do backup="$base-$((n++))"; done
  tar --version 2>/dev/null | grep -q GNU && flags+=(--warning=no-unknown-keyword)

  log "installing into $profile"
  mv "$profile" "$backup"
  mkdir -m 700 "$profile"
  if ! tar "${flags[@]}" -f "$src" -C "$profile"; then
    rm -rf "$profile"
    mv "$backup" "$profile"
    die "extract failed — previous profile restored"
  fi
  log "done. old profile kept at: $backup"
}

# ---------------------------------------------------------------- transports
# A transport = pack on this machine, move the bytes, run `unpack` on the other.
# Add one by writing a cmd_send_<name> function; it's picked up automatically.

cmd_send_airdrop() {
  [[ $OS == Darwin ]] || die "AirDrop needs macOS — try: send ssh user@host"
  require_closed "this machine"
  # Under $TMPDIR, not ~/Desktop: Desktop may sync to iCloud, and this
  # archive holds your cookies and saved passwords.
  local tmp dir
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/zen-sync.XXXXXX")"
  dir="$tmp/zen-sync"
  mkdir -m 700 "$dir"
  cmd_pack "$dir/profile.tar.gz"
  cp "$SELF" "$dir/zen-sync.sh"

  open -R "$dir"
  open /System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app 2>/dev/null || true
  cat >&2 <<EOF

Finder is showing a folder called 'zen-sync'. AirDrop it to the other Mac:
drag it into the AirDrop window, or right-click > Share > AirDrop.

On the other Mac (Zen installed, launched once, then quit):
    bash ~/Downloads/zen-sync/zen-sync.sh unpack

Afterwards, delete both copies. The archive contains your cookies and passwords:
    rm -rf '$tmp'            # on this Mac
    rm -rf ~/Downloads/zen-sync    # on the other Mac
EOF
}

cmd_send_ssh() {
  local host="${1:-}"
  [[ -n "$host" ]] || die "usage: send ssh user@host [extra ssh options]"
  shift
  require_closed "this machine"

  # One connection for both steps, so you're asked for a password only once.
  local cm rdir
  cm="$(mktemp -d)"
  trap 'ssh -o ControlPath="$cm/s" -O exit "$host" 2>/dev/null; rm -rf "$cm"' EXIT
  local -a ssh=(ssh -o ControlMaster=auto -o ControlPath="$cm/s" -o ControlPersist=60 "$@" "$host")

  log "copying zen-sync to $host"
  rdir="$("${ssh[@]}" 'd=$(mktemp -d) && cat > "$d/zen-sync.sh" && echo "$d"' < "$SELF")"
  [[ -n "$rdir" ]] || die "couldn't create a temp folder on $host"

  log "streaming profile to $host"
  cmd_pack - | "${ssh[@]}" "bash '$rdir/zen-sync.sh' unpack -; rc=\$?; rm -rf '$rdir'; exit \$rc"
}

# ---------------------------------------------------------------- main

args=()
for a in "$@"; do
  case "$a" in
    --lean) LEAN=1 ;;
    --no-secrets) NO_SECRETS=1 ;;
    --force) FORCE=1 ;;
    -h|--help) usage ;;
    *) args+=("$a") ;;
  esac
done
set -- ${args[@]+"${args[@]}"}

case "${1:-}" in
  pack)   shift; cmd_pack "$@" ;;
  unpack) shift; cmd_unpack "$@" ;;
  send)
    shift
    t="${1:-}"
    [[ -n "$t" ]] && declare -F "cmd_send_$t" >/dev/null || usage
    shift
    "cmd_send_$t" "$@"
    ;;
  *) usage ;;
esac
