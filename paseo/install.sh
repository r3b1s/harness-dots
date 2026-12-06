#!/usr/bin/env bash
# Copy tracked Paseo config and provider wrappers (bin/*) into Paseo's live
# directory ($PASEO_HOME, default ~/.paseo).
#
#   ./install.sh [--home DIR] [--replace] [--reload] [--dry-run]
#                [--tailscale-serve | --tailscale-serve-off]
#
# Live files are copies, never links: Paseo writes UI changes and the daemon
# password (daemon.auth) into config.json, and those must not land in this repo.
#
# Default: deep-merge tracked config.json over the live one ($PASEO_HOME,
# $COI_HOME and $HOME placeholders in config.json are expanded to target paths).
# $PASEO_TAILNET_HOST (e.g. machine.tailnet-name.ts.net) and
# $PASEO_TAILNET_SHORTNAME (its first label) are expanded from the environment
# or from paseo.env next to this script (see paseo.env.example); a variable
# already set in the environment wins over the file. If PASEO_TAILNET_HOST is
# unset, every key whose value still references it (daemon.hostnames,
# daemon.cors) is left out, so the live values stay as they are.
# Objects merge key by key; arrays of objects that all carry an "id"
# (daemon.agentProfiles, daemon.terminalProfiles) merge by id; anything else
# takes the tracked value. Whatever exists only in the live file (password,
# UI-made profiles, providers you added in the app) is kept, so a provider
# deleted from the tracked file stays live until removed in the app or with
# --replace. Wrapper scripts in bin/* are copied to $PASEO_HOME/bin/*.
#
# --replace  write the tracked config.json as is, keeping only live daemon.auth.
# --reload   run `paseo reload` afterwards (otherwise run it yourself).
# --dry-run  show diffs, write nothing (tailscale is only queried, not changed).
#
# --tailscale-serve
#   After installing (and reloading), serve the daemon over HTTPS on the
#   tailnet: tailscale serve --bg --https=PORT http://127.0.0.1:PORT, where
#   PORT is the port of the main daemon.listen address (6767), so clients use
#   https://$PASEO_TAILNET_HOST:PORT and wss://$PASEO_TAILNET_HOST:PORT. The
#   mapping persists in tailscaled across reboots; nothing is done if it is
#   already in place. Needs PASEO_TAILNET_HOST to be this node's MagicDNS name
#   and HTTPS certificates enabled for the tailnet. Refuses, before writing
#   anything, if the main listener is not loopback, if daemon.listen also binds
#   a non-loopback address on PORT (what the Paseo app's Tailscale toggle adds;
#   it would collide with the serve listener), or if tailscale serve already
#   has a different config on PORT.
# --tailscale-serve-off
#   Remove that mapping (tailscale serve --https=PORT off); refuses to touch a
#   serve config on PORT that this script did not set up.
#
# The previous live config.json is kept as config.json.bak. Refuses to run if
# tracked config.json carries daemon.auth.
set -euo pipefail

die() { echo "paseo: $*" >&2; exit 1; }

here="$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd -P)"
src="$here/config.json"
env_file="$here/paseo.env"

if [[ -f $env_file ]]; then
  preset_tailnet_host=${PASEO_TAILNET_HOST-}
  # shellcheck disable=SC1090
  set -a; source "$env_file"; set +a
  [[ -n $preset_tailnet_host ]] && PASEO_TAILNET_HOST=$preset_tailnet_host
fi
tailnet_host=${PASEO_TAILNET_HOST:-}
tailnet_short=${tailnet_host%%.*}
home="${PASEO_HOME:-$HOME/.paseo}"
coi_home="${COI_HOME:-$HOME/.coi}"
replace=0 reload=0 dry=0 changed=0 serve=""

set_serve() {
  [[ -z $serve || $serve == "$1" ]] || { echo "--tailscale-serve and --tailscale-serve-off are exclusive" >&2; exit 2; }
  serve=$1
}

while (($#)); do
  case "$1" in
    --home)    home="$2"; shift ;;
    --replace) replace=1 ;;
    --reload)  reload=1 ;;
    --dry-run) dry=1 ;;
    --tailscale-serve)     set_serve on ;;
    --tailscale-serve-off) set_serve off ;;
    -h|--help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

command -v jq >/dev/null || { echo "paseo: jq is required" >&2; exit 127; }
expand_tilde() {
  case "$1" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s\n' "$HOME/${1#"~/"}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}
home="$(expand_tilde "$home")"
[[ $home != / ]] && home="${home%/}"
coi_home="$(expand_tilde "$coi_home")"
[[ $coi_home != / ]] && coi_home="${coi_home%/}"
dest="$home/config.json"

jq -e 'type == "object"' "$src" >/dev/null || { echo "paseo: $src is not a JSON object" >&2; exit 1; }
if jq -e '.daemon.auth? != null' "$src" >/dev/null; then
  echo "paseo: $src contains daemon.auth; keep the password out of the repo" >&2
  exit 1
fi

if [[ -e $dest ]]; then
  live="$(cat -- "$dest")"
else
  live='{}'
fi

if [[ -z $tailnet_host ]] && grep -q '\$PASEO_TAILNET_' "$src"; then
  echo "paseo: PASEO_TAILNET_HOST unset (see $here/paseo.env.example); keeping live daemon.hostnames and daemon.cors" >&2
fi

# shellcheck disable=SC2016  # jq program, not shell expansion
merge='
  def render($paseo_home; $coi_home; $user_home):
    walk(if type == "string"
         then split("$PASEO_HOME") | join($paseo_home)
              | split("$COI_HOME") | join($coi_home)
              | split("$HOME") | join($user_home)
         else . end);
  def unresolved: [.. | strings | select(contains("$PASEO_TAILNET_"))] | length > 0;
  def tailnet($host; $short):
    if $host == "" then
      walk(if type == "object" then with_entries(select(.value | unresolved | not)) else . end)
    else
      walk(if type == "string"
           then split("$PASEO_TAILNET_HOST") | join($host)
                | split("$PASEO_TAILNET_SHORTNAME") | join($short)
           else . end)
    end;
  def ided: type == "array" and length > 0 and all(.[]; type == "object" and has("id"));
  def merge($a; $b):
    if ($a | type) == "object" and ($b | type) == "object" then
      reduce ($b | keys_unsorted[]) as $k ($a; .[$k] = merge($a[$k]; $b[$k]))
    elif ($a | ided) and ($b | ided) then
      reduce $b[] as $e ($a;
        if any(.[]; .id == $e.id) then map(if .id == $e.id then merge(.; $e) else . end)
        else . + [$e] end)
    else $b end;
  ($s[0] | render($paseo_home; $coi_home; $user_home) | tailnet($tailnet_host; $tailnet_short)) as $src |
  if $replace then
    $src + (if $live.daemon.auth? != null
            then {daemon: (($src.daemon // {}) + {auth: $live.daemon.auth})} else {} end)
  else merge($live; $src) end'

replace_json=false; ((replace)) && replace_json=true
next="$(jq -n \
  --argjson live "$live" \
  --slurpfile s "$src" \
  --argjson replace "$replace_json" \
  --arg paseo_home "$home" \
  --arg coi_home "$coi_home" \
  --arg user_home "$HOME" \
  --arg tailnet_host "$tailnet_host" \
  --arg tailnet_short "$tailnet_short" \
  "$merge")"

# Prints daemon.listen ("host:port[,host:port...]", a bare port meaning
# 127.0.0.1) as "host port" lines, main listener first; prints nothing for a
# socket or pipe. Paseo's default listen is 127.0.0.1:6767.
listen_targets() {
  local listen=${1:-127.0.0.1:6767} entry host entries
  case $listen in unix://*|pipe://*|/*|"~"*|\\*) return 0 ;; esac
  IFS=, read -ra entries <<<"$listen"
  for entry in "${entries[@]}"; do
    entry=${entry//[[:space:]]/}
    [[ -n $entry ]] || continue
    if [[ $entry =~ ^[0-9]+$ ]]; then
      printf '127.0.0.1 %s\n' "$entry"
      continue
    fi
    host=${entry%:*} host=${host#[} host=${host%]}
    printf '%s %s\n' "${host:-127.0.0.1}" "${entry##*:}"
  done
}
is_loopback() { [[ $1 == 127.* || $1 == localhost || $1 == ::1 ]]; }

# Non-loopback entries of a daemon.listen value on port $2 (they would collide
# with a tailscale serve listener on that port).
listen_collisions() {
  local h p
  while read -r h p; do
    [[ $p == "$2" ]] && ! is_loopback "$h" && printf '%s:%s\n' "$h" "$p"
  done < <(listen_targets "$1" | tail -n +2)
  return 0
}

# Where tailscale serve stands on $serve_port: absent, ours (HTTPS proxy of /
# to $serve_target only, no funnel) or other.
serve_state() {
  local status
  status="$(tailscale serve status --json)" || die "tailscale serve status failed"
  jq -r --arg port "$serve_port" --arg key "$serve_key" --arg want "$serve_target" '
    if .TCP[$port] == null then "absent"
    elif .TCP[$port] == {HTTPS: true}
         and (.Web[$key].Handlers // {}) == {"/": {Proxy: $want}}
         and ((.AllowFunnel[$key] // false) | not)
    then "ours"
    else "other" end' <<<"$status"
}
serve_dump() {
  tailscale serve status --json | jq --arg port "$serve_port" --arg key "$serve_key" \
    '{TCP: {($port): .TCP[$port]}, Web: {($key): .Web[$key]}, AllowFunnel: {($key): .AllowFunnel[$key]}}' >&2
}

serve_port="" serve_target="" serve_key="" serve_action=""
if [[ -n $serve ]]; then
  flag="--tailscale-serve"; [[ $serve == off ]] && flag+="-off"
  command -v tailscale >/dev/null || die "$flag needs the tailscale CLI"
  [[ -n $tailnet_host ]] || die "$flag needs PASEO_TAILNET_HOST (see $here/paseo.env.example)"

  listen="$(jq -r '.daemon.listen // ""' <<<"$next")"
  main_host=""
  read -r main_host serve_port < <(listen_targets "$listen") || true
  [[ -n $serve_port ]] || die "daemon.listen (${listen:-default}) is not a TCP listener; tailscale serve needs one"
  [[ $serve_port =~ ^[0-9]+$ ]] || die "cannot read a port from daemon.listen ($listen)"
  case $main_host in
    localhost) serve_target="http://127.0.0.1:$serve_port" ;;
    *:*)       serve_target="http://[$main_host]:$serve_port" ;;
    *)         serve_target="http://$main_host:$serve_port" ;;
  esac

  ts_status="$(tailscale status --json)" || die "tailscale status failed"
  backend="$(jq -r '.BackendState // ""' <<<"$ts_status")"
  [[ $backend == Running ]] || die "tailscale is not running (state: ${backend:-unknown})"
  self_dns="$(jq -r '.Self.DNSName // "" | rtrimstr(".") | ascii_downcase' <<<"$ts_status")"
  [[ ${tailnet_host,,} == "$self_dns" ]] ||
    die "PASEO_TAILNET_HOST ($tailnet_host) is not this node's MagicDNS name (${self_dns:-none})"
  serve_key="$self_dns:$serve_port"

  state="$(serve_state)"
  if [[ $serve == on ]]; then
    is_loopback "$main_host" ||
      die "the main daemon.listen address ($main_host:$serve_port) is not loopback; tailscale serve on port $serve_port needs the daemon on loopback only"
    collisions="$(listen_collisions "$listen" "$serve_port")"
    [[ -z $collisions ]] ||
      die "daemon.listen also binds $(paste -sd, <<<"$collisions"), which collides with tailscale serve on port $serve_port; drop it from daemon.listen (or turn off Tailscale in the Paseo app)"
    jq -e --arg h "$self_dns" '(.CertDomains // []) | map(ascii_downcase) | index($h) != null' <<<"$ts_status" >/dev/null ||
      die "tailscale has no HTTPS certificate domain for $self_dns; enable MagicDNS and HTTPS certificates in the tailnet admin console"
    case $state in
      absent) serve_action=add ;;
      ours)   serve_action=ok ;;
      *)
        echo "paseo: tailscale serve already has a different config on port $serve_port:" >&2
        serve_dump
        die "remove it first (tailscale serve --https=$serve_port off), then rerun"
        ;;
    esac
  else
    case $state in
      absent) serve_action=none ;;
      ours)   serve_action=remove ;;
      *)
        echo "paseo: tailscale serve config on port $serve_port is not the one $flag removes:" >&2
        serve_dump
        die "leaving it alone; remove it by hand if it should go (tailscale serve --https=$serve_port off)"
        ;;
    esac
  fi
fi

if [[ "$(jq -S . <<<"$live")" == "$(jq -S . <<<"$next")" ]]; then
  echo "ok       $dest is up to date"
else
  diff -u --label "$dest" --label "$dest (new)" <(jq . <<<"$live") <(printf '%s\n' "$next") || true
  if ((dry)); then
    echo "would: write $dest"
  else
    mkdir -p -- "$home"
    [[ -e $dest ]] && { cp -p -- "$dest" "$dest.bak"; echo "backup   $dest.bak"; }
    tmp="$(mktemp -- "$home/.config.json.XXXXXX")"
    printf '%s\n' "$next" > "$tmp"
    chmod 600 -- "$tmp"
    mv -f -- "$tmp" "$dest"
    changed=1
    echo "wrote    $dest"
  fi
fi

install_copied_file() {
  local src_file=$1 dest_file=$2 mode=$3

  local mode_ok=1
  if [[ $mode == 755 && ! -x $dest_file ]]; then
    mode_ok=0
  fi

  if [[ ! -L $dest_file && -f $dest_file ]] && ((mode_ok)) && cmp -s -- "$src_file" "$dest_file"; then
    echo "ok       $dest_file"
    return 0
  fi

  if [[ -e $dest_file ]]; then
    if cmp -s -- "$src_file" "$dest_file"; then
      echo "chmod    $dest_file ($mode)"
    else
      diff -u --label "$dest_file" --label "$dest_file (new)" "$dest_file" "$src_file" || true
    fi
  else
    diff -u --label /dev/null --label "$dest_file (new)" /dev/null "$src_file" || true
  fi

  if ((dry)); then
    echo "would: write $dest_file"
    return 0
  fi

  mkdir -p -- "$(dirname -- "$dest_file")"
  local tmp
  tmp="$(mktemp -- "$(dirname -- "$dest_file")/.paseo-install.XXXXXX")"
  cp -- "$src_file" "$tmp"
  chmod "$mode" -- "$tmp"
  mv -f -- "$tmp" "$dest_file"
  changed=1
  echo "wrote    $dest_file"
}

if [[ -d $here/bin ]]; then
  for src_bin in "$here"/bin/*; do
    [[ -f $src_bin ]] || continue
    name="$(basename -- "$src_bin")"
    [[ $name != _* ]] || continue
    install_copied_file "$src_bin" "$home/bin/$name" 755
  done
fi

if ((changed && ! dry && ! reload)); then
  echo "next:    paseo reload   # apply config changes without restarting the daemon"
fi

if ((reload)); then
  if ((dry)); then echo "would: paseo reload"; else paseo reload; fi
fi

serve_run() {
  local want=$1; shift
  if ((dry)); then
    echo "would: tailscale $*"
    return 0
  fi
  tailscale "$@"
  [[ "$(serve_state)" == "$want" ]] || { serve_dump; die "tailscale $* did not leave port $serve_port as expected ($want)"; }
}

case $serve_action in
  ok)
    echo "ok       tailscale serve https://$serve_key -> $serve_target"
    ;;
  add)
    serve_run ours serve --bg --https="$serve_port" "$serve_target"
    ((dry)) || echo "serving  https://$serve_key -> $serve_target"
    ;;
  remove)
    serve_run absent serve --https="$serve_port" off
    ((dry)) || echo "removed  tailscale serve https://$serve_key"
    ;;
  none)
    echo "ok       tailscale serve has nothing on port $serve_port"
    ;;
esac

if [[ $serve == on ]] && ! ((reload)); then
  live_collisions="$(listen_collisions "$(jq -r '.daemon.listen // ""' <<<"$live")" "$serve_port")"
  if [[ -n $live_collisions ]]; then
    echo "note:    the running daemon may still listen on $(paste -sd, <<<"$live_collisions"); run paseo reload to drop it"
  fi
fi
