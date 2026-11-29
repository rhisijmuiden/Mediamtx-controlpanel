#!/bin/bash
# Installs the MediaMTX Panel on a Mac (for example a Mac mini that is used as a server), Apple Silicon
# or Intel, macOS 13 or newer. Installs everything it needs itself: the panel (built on the Mac with a
# temporary .NET 10 SDK, so no .NET has to be installed), MediaMTX if you want, and launchd services that
# start at boot without anyone logging in.
#
# Run in Terminal, straight from GitHub (asks for your password once):
#     sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)"
# or from a checkout of the repository:
#     sudo bash deploy/macos/install.sh
# Without a checkout next to it, the script downloads the newest GitHub release of the release channel
# (RELEASE_CHANNEL=stable or test; on update the channel chosen in the panel), or the sources of
# $REPO_BRANCH while that channel has no release yet.
#
# Every setting below can also be set with an environment variable or an option; with INTERACTIVE=no
# (or --yes) nothing is asked, e.g.
#     sudo bash deploy/macos/install.sh --panel-only --yes
#     sudo INTERACTIVE=no PUBLIC_HOST=stream.example.com bash deploy/macos/install.sh
#
# Update an existing installation (keeps configuration and database); "Update now" under Info in the
# panel does the same:
#     sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)" _ update
# Remove it again (keeps the data unless you add --purge):
#     sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)" _ uninstall
#
# Written for the bash 3.2 that comes with macOS.
set -euo pipefail

# ---------------------------------------------------------------- settings
INSTALL_MEDIAMTX="${INSTALL_MEDIAMTX:-yes}"        # "no" = only the control panel, no local MediaMTX
MEDIAMTX_VERSION="${MEDIAMTX_VERSION:-1.21.2}"
PANEL_PORT="${PANEL_PORT:-8080}"
ADMIN_EMAIL="${ADMIN_EMAIL:-admin@localhost}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"               # empty = random
PANEL_HOST="${PANEL_HOST:-}"                       # empty = the IP address of this Mac
PUBLIC_HOST="${PUBLIC_HOST:-}"                     # empty = PANEL_HOST
INTERACTIVE="${INTERACTIVE:-yes}"                  # "no" = never ask, use the settings above
KEEP_AWAKE="${KEEP_AWAKE:-yes}"                    # "yes" = never sleep, start again after a power failure
INSTALL_FFMPEG="${INSTALL_FFMPEG:-auto}"           # auto = with Homebrew when it is there (for Restream); yes | no
DOTNET_CHANNEL="${DOTNET_CHANNEL:-10.0}"           # .NET SDK used to build the panel (removed afterwards)

# Where the sources come from when the script does not run from a checkout
REPO="${REPO:-rhisijmuiden/Mediamtx-controlpanel}"
REPO_BRANCH_SET="${REPO_BRANCH:+yes}"              # set by hand: always build that branch
REPO_BRANCH="${REPO_BRANCH:-main}"                 # used while the release channel has no release yet
RELEASE_CHANNEL="${RELEASE_CHANNEL:-}"             # stable | test; empty = stable, on update: the panel's choice
FROM_GITHUB="${FROM_GITHUB:-no}"                   # "yes" = download even when run from a checkout (the panel's updater)
PANEL_VERSION=""
SOURCE_COMMIT=""

MODE=install
PURGE=no
MIN_MEMORY_MB=2048

# The same places as on Debian, so the panel's updater and backups work the same way.
APP_DIR=/opt/mediamtx-panel
DATA_DIR=/var/lib/mediamtx-panel
CONF_DIR=/etc/mediamtx-panel
CONF_FILE="$CONF_DIR/panel.env"
LIB_DIR=/usr/local/lib/mediamtx-panel
UPDATER=/usr/local/sbin/mediamtx-panel-update
UPDATER_STATE_DIR=/var/lib/mediamtx-panel-update
LOG_DIR=/var/log/mediamtx-panel
MTX_DIR=/opt/mediamtx
MTX_CONF_DIR=/etc/mediamtx
MTX_DATA_DIR=/var/lib/mediamtx
MTX_REC_DIR=/var/lib/mediamtx/recordings
MTX_LOG_DIR=/var/log/mediamtx
PANEL_USER=mediamtx-panel
MTX_USER=mediamtx
DAEMONS=/Library/LaunchDaemons
LABEL_PANEL=org.mediamtx-panel.panel
LABEL_MTX=org.mediamtx-panel.mediamtx
LABEL_UPDATE=org.mediamtx-panel.update
LABEL_LOGS=org.mediamtx-panel.logrotate
FIREWALL=/usr/libexec/ApplicationFirewall/socketfilterfw
WORK=/tmp/mediamtx-panel-install

# ---------------------------------------------------------------- helpers
c_info="\033[1;34m"; c_ok="\033[1;32m"; c_warn="\033[1;33m"; c_err="\033[1;31m"; c_off="\033[0m"
info() { printf "${c_info}[i]${c_off} %s\n" "$*"; }
ok()   { printf "${c_ok}[✓]${c_off} %s\n" "$*"; }
warn() { printf "${c_warn}[!]${c_off} %s\n" "$*"; }
die()  { printf "${c_err}[✗]${c_off} %s\n" "$*" >&2; exit 1; }

# Reads a fixed amount of random data first: when SIGPIPE is ignored (CI runners, some launchers), the
# BSD tr of macOS keeps reading an endless /dev/urandom after head has gone. 4 KB gives ~1000 characters.
# '|| true': the last head closing the pipe may make tr fail, which pipefail would turn into a failure.
random_secret() { head -c 4096 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' 2>/dev/null | head -c "${1:-24}" || true; }

usage() {
  cat <<USAGE
Usage: install.sh [install|update|uninstall] [options]

  install           install the panel (default)
  update            rebuild and restart an existing installation, keep its data
  uninstall         remove the services and programs, keep the data (add --purge to remove it too)

Options:
  --panel-only      only the control panel, no local MediaMTX (same as INSTALL_MEDIAMTX=no)
  --with-mediamtx   the panel and MediaMTX on this Mac (default)
  --no-keep-awake   leave the energy settings of this Mac alone (KEEP_AWAKE=no)
  --yes, -y         ask nothing, use the defaults and environment variables (INTERACTIVE=no)
  --purge           with uninstall: also remove the database, settings, recordings and logs
  --help, -h        show this help
USAGE
}

while (( $# )); do
  case "$1" in
    install|update|uninstall) MODE="$1" ;;
    --panel-only) INSTALL_MEDIAMTX=no ;;
    --with-mediamtx) INSTALL_MEDIAMTX=yes ;;
    --no-keep-awake) KEEP_AWAKE=no ;;
    --yes|-y) INTERACTIVE=no ;;
    --purge) PURGE=yes ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "Unknown argument '$1'." ;;
  esac
  shift
done

# Run from a file: the checkout around it. Run through 'bash -c "$(curl …)"': nothing yet.
SCRIPT_DIR=""
PROJECT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  PROJECT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
fi

# The physical path (macOS: /var and /etc are links to /private/…). launchd and tar want real paths.
physical() { (cd "$1" 2>/dev/null && pwd -P) || printf '%s\n' "$1"; }

macos_version() { sw_vers -productVersion 2>/dev/null || echo 0; }

preflight() {
  [[ "$(uname -s)" == "Darwin" ]] || die "This installer is made for macOS. On Debian use deploy/debian/install.sh, on Proxmox deploy/proxmox/create-lxc.sh."
  [[ $EUID -eq 0 ]] || die "Run this script with sudo (sudo bash …)."
  # launchd (the "Update now" job) starts us without HOME and TMPDIR; .NET cannot create its locks then.
  [[ -n "${HOME:-}" ]] || export HOME=/var/root
  [[ -n "${TMPDIR:-}" ]] || export TMPDIR=/tmp/
  local major
  major="$(macos_version | cut -d. -f1)"
  (( major >= 13 )) || die "macOS 13 (Ventura) or newer is needed; this Mac runs macOS $(macos_version)."
  return 0
}

# arm64 (Apple Silicon) or x64 (Intel). A Terminal running under Rosetta still reports the real chip.
mac_arch() {
  if [[ "$(uname -m)" == "arm64" || "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" == "1" ]]; then
    echo arm64
  else
    echo x64
  fi
}

chip_name() { [[ "$(mac_arch)" == arm64 ]] && echo "Apple Silicon" || echo "Intel"; }

# The IP address of the network connection that has the default route, or the first one that has an address.
machine_ip() {
  local iface ip=""
  iface="$(route -n get default 2>/dev/null | awk '/interface:/ {print $2; exit}')"
  [[ -n "$iface" ]] && ip="$(ipconfig getifaddr "$iface" 2>/dev/null || true)"
  if [[ -z "$ip" ]]; then
    for iface in en0 en1 en2 en3 en4 en5; do
      ip="$(ipconfig getifaddr "$iface" 2>/dev/null || true)"
      [[ -n "$ip" ]] && break
    done
  fi
  printf '%s\n' "$ip"
}

memory_mb() { echo $(( $(sysctl -n hw.memsize) / 1024 / 1024 )); }

# Ports that must be free on this Mac, as "<port>/<tcp|udp> <description>".
needed_ports() {
  echo "${PANEL_PORT}/tcp panel"
  [[ "$INSTALL_MEDIAMTX" == "yes" ]] || return 0
  printf '%s\n' "8554/tcp RTSP" "1935/tcp RTMP" "8890/udp SRT" "8888/tcp HLS" "8889/tcp WebRTC" "8189/udp WebRTC" "9997/tcp MediaMTX-API" "9996/tcp MediaMTX-playback"
}

# Local ports in use, one "<port>/<tcp|udp>" per line. netstat instead of lsof: lsof can hang for a long
# time on a Mac (it looks at every open file of every process).
ports_in_use() {
  netstat -an -p tcp 2>/dev/null | awk '$NF == "LISTEN" { n = split($4, a, "."); print a[n] "/tcp" }'
  netstat -an -p udp 2>/dev/null | awk '$1 ~ /^udp/ { n = split($4, a, "."); print a[n] "/udp" }'
}

check_ports() {
  local port what busy="" in_use
  info "Checking that the ports are free…"
  in_use="$(ports_in_use | sort -u)"
  while read -r port what; do
    grep -qx "$port" <<<"$in_use" && busy+=" $port ($what)"
  done < <(needed_ports)
  [[ -z "$busy" ]] || die "These ports are already in use on this Mac:${busy}.
    Stop the program that uses them, choose another panel port (PANEL_PORT=…), or install with --panel-only."
}

validate_settings() {
  [[ "$INSTALL_MEDIAMTX" == "yes" || "$INSTALL_MEDIAMTX" == "no" ]] || die "INSTALL_MEDIAMTX must be 'yes' or 'no'."
  { [[ "$PANEL_PORT" =~ ^[0-9]+$ ]] && (( PANEL_PORT > 0 && PANEL_PORT < 65536 )); } || die "Port must be a number between 1 and 65535."
  [[ "$MEDIAMTX_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "MediaMTX version must look like 1.21.2."
  [[ "$ADMIN_EMAIL" == *@* ]] || die "Administrator email address must contain an @."
  [[ -n "$PANEL_HOST" ]] || die "Could not determine the IP address of this Mac; set PANEL_HOST=…"
  check_ports
}

# Tag of the newest GitHub release of a release channel: stable = the newest release that is not a
# prerelease, test = the newest release of either kind. Prints nothing when there is none (or GitHub
# cannot be reached). The releases come newest first, and every release lists tag_name before
# draft and prerelease.
latest_release_tag() {
  curl -fsSL "https://api.github.com/repos/${REPO}/releases?per_page=30" 2>/dev/null | awk -v channel="$1" '
    /^ *"tag_name": / { tag = $2; gsub(/[",]/, "", tag) }
    /^ *"draft": / { draft = ($2 ~ /true/) }
    /^ *"prerelease": / {
      if (tag != "" && !draft && (channel == "test" || $2 ~ /false/)) { print tag; exit }
      tag = ""
    }' || true
}

# The release channel chosen in the panel (Settings > General), read from its panel-settings.json on stdin.
channel_from_settings() {
  grep -oE '"ReleaseChannel": *"[A-Za-z]+"' | grep -oiE 'stable|test' | tr '[:upper:]' '[:lower:]' | head -n1 || true
}

# git without the Xcode command line tools only opens an "install the tools" dialog.
have_git() { xcode-select -p >/dev/null 2>&1 && command -v git >/dev/null; }

# Downloads the sources from GitHub when there is no checkout next to the script.
# SOURCE_COMMIT ends up in the panel's Info screen and is used for its update check.
fetch_sources() {
  if [[ "$FROM_GITHUB" != "yes" && -n "$PROJECT_DIR" && -f "$PROJECT_DIR/src/MediaMtxPanel/MediaMtxPanel.csproj" ]]; then
    if have_git; then SOURCE_COMMIT="$(git -C "$PROJECT_DIR" rev-parse HEAD 2>/dev/null || true)"; fi
    return 0
  fi
  mkdir -p "$WORK/github"
  # A release of the chosen channel when there is one, otherwise the branch (or REPO_BRANCH when it was set).
  local channel="${RELEASE_CHANNEL:-stable}" what tag="" ref="${REPO_BRANCH:-main}"
  [[ -n "$REPO_BRANCH_SET" ]] || tag="$(latest_release_tag "$channel")"
  if [[ -n "$tag" ]]; then
    ref="$tag"
    PANEL_VERSION="${tag#[vV]}"
    what="release ${tag}, ${channel} channel"
  else
    what="branch ${ref}"
    [[ -n "$REPO_BRANCH_SET" ]] || what+=", no ${channel} release yet"
  fi
  info "Downloading the panel from github.com/${REPO} (${what})…"
  SOURCE_COMMIT="$(curl -fsSL -H 'Accept: application/vnd.github.sha' "https://api.github.com/repos/${REPO}/commits/${ref}" 2>/dev/null || true)"
  [[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] && ref="$SOURCE_COMMIT" || SOURCE_COMMIT=""
  curl -fsSL "https://codeload.github.com/${REPO}/tar.gz/${ref}" | tar -xz -C "$WORK/github" --strip-components=1 \
    || die "Could not download https://github.com/${REPO} (${what})."
  PROJECT_DIR="$WORK/github"
}

# ---------------------------------------------------------------- launchd
plist() { echo "$DAEMONS/$1.plist"; }

ld_loaded() { launchctl print "system/$1" >/dev/null 2>&1; }

# (Re)loads a daemon from its plist and starts it when it has RunAtLoad.
ld_load() {
  ld_loaded "$1" && launchctl bootout "system/$1" 2>/dev/null || true
  # bootout returns before the job is fully gone; bootstrap fails while it still is.
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do ld_loaded "$1" || break; sleep 1; done
  launchctl enable "system/$1" 2>/dev/null || true
  launchctl bootstrap system "$(plist "$1")"
}

ld_unload() {
  ld_loaded "$1" && launchctl bootout "system/$1" 2>/dev/null || true
  rm -f "$(plist "$1")"
}

# write_plist <label> < content: writes the file only when it changed. Returns 0 when it changed.
write_plist() {
  local file new
  file="$(plist "$1")"
  new="$(cat)"
  if [[ -f "$file" && "$(cat "$file")" == "$new" ]]; then
    return 1
  fi
  printf '%s\n' "$new" >"$file.tmp"
  chown root:wheel "$file.tmp"
  chmod 0644 "$file.tmp"
  mv -f "$file.tmp" "$file"
  return 0
}

# ---------------------------------------------------------------- service users
# A free id for a hidden system user and its group (macOS keeps 200-400 for this kind of account).
free_id() {
  local id used
  used="$( { dscl . -list /Users UniqueID; dscl . -list /Groups PrimaryGroupID; } 2>/dev/null | awk '{print $NF}')"
  for (( id = 300; id < 400; id++ )); do
    grep -qx "$id" <<<"$used" || { echo "$id"; return 0; }
  done
  die "No free user id between 300 and 399 for the service accounts."
}

# ensure_user <name> <home> <description>: a hidden account without a login that a service runs as.
ensure_user() {
  local name="$1" home="$2" description="$3" gid uid
  if ! dscl . -read "/Groups/$name" PrimaryGroupID >/dev/null 2>&1; then
    gid="$(free_id)"
    dscl . -create "/Groups/$name"
    dscl . -create "/Groups/$name" PrimaryGroupID "$gid"
    dscl . -create "/Groups/$name" RealName "$description"
    dscl . -create "/Groups/$name" Password '*'
  fi
  gid="$(dscl . -read "/Groups/$name" PrimaryGroupID | awk '{print $2}')"
  if ! dscl . -read "/Users/$name" UniqueID >/dev/null 2>&1; then
    uid="$(free_id)"
    dscl . -create "/Users/$name"
    dscl . -create "/Users/$name" UniqueID "$uid"
    dscl . -create "/Users/$name" PrimaryGroupID "$gid"
    dscl . -create "/Users/$name" UserShell /usr/bin/false
    dscl . -create "/Users/$name" NFSHomeDirectory "$home"
    dscl . -create "/Users/$name" RealName "$description"
    dscl . -create "/Users/$name" Password '*'
    dscl . -create "/Users/$name" IsHidden 1
  fi
  # Directory Services takes a moment before the new account can be used by chown.
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do id -u "$name" >/dev/null 2>&1 && return 0; sleep 1; done
  die "The account $name was created but cannot be used yet; run the installer again."
}

remove_user() {
  dscl . -delete "/Users/$1" 2>/dev/null || true
  dscl . -delete "/Groups/$1" 2>/dev/null || true
}

# ---------------------------------------------------------------- build
DOTNET=""

# A temporary .NET SDK in $WORK, unless one of the right version is already installed.
ensure_sdk() {
  local existing
  existing="$(command -v dotnet 2>/dev/null || true)"
  [[ -z "$existing" && -x /usr/local/share/dotnet/dotnet ]] && existing=/usr/local/share/dotnet/dotnet
  if [[ -n "$existing" ]] && "$existing" --list-sdks 2>/dev/null | grep -q "^${DOTNET_CHANNEL%%.*}\."; then
    DOTNET="$existing"
    info "Using the installed .NET SDK ($("$DOTNET" --version))."
    return 0
  fi
  info "Downloading a temporary .NET ${DOTNET_CHANNEL} SDK to build the panel (removed afterwards)…"
  curl -fsSL https://dot.net/v1/dotnet-install.sh -o "$WORK/dotnet-install.sh" || die "Could not download https://dot.net/v1/dotnet-install.sh."
  bash "$WORK/dotnet-install.sh" --channel "$DOTNET_CHANNEL" --install-dir "$WORK/dotnet" --no-path >"$WORK/dotnet-install.log" 2>&1 \
    || { tail -n 20 "$WORK/dotnet-install.log" >&2; die "Installing the .NET SDK failed."; }
  DOTNET="$WORK/dotnet/dotnet"
}

# A self-contained build for this Mac's chip: it brings its own .NET runtime, so nothing stays behind.
build_panel() {
  local rid args
  rid="osx-$(mac_arch)"
  info "Building the panel for $(chip_name) (${rid}, this takes a few minutes)…"
  export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_CLI_HOME="$WORK/dotnet-home" NUGET_PACKAGES="$WORK/nuget"
  # Without SourceRevisionId the project asks git, which may not be there (see have_git).
  args=(-p:SourceRevisionId="${SOURCE_COMMIT:-unknown}")
  [[ -n "$PANEL_VERSION" ]] && args+=(-p:Version="$PANEL_VERSION")
  "$DOTNET" publish "$PROJECT_DIR/src/MediaMtxPanel/MediaMtxPanel.csproj" -c Release -r "$rid" --self-contained true \
    -o "$WORK/publish" -v quiet -nologo "${args[@]}" || die "Building the panel failed."
  [[ -x "$WORK/publish/MediaMtxPanel" ]] || die "The build did not produce $WORK/publish/MediaMtxPanel."
  mkdir -p "$APP_DIR"
  # Replace the application files but keep nothing else in APP_DIR.
  find "$APP_DIR" -mindepth 1 -delete
  cp -R "$WORK/publish/." "$APP_DIR/"
  chown -R root:wheel "$APP_DIR"
  chmod -R go-w "$APP_DIR"
}

# ---------------------------------------------------------------- support files
# run-service.sh starts a service with its log file and (for the panel) the settings of panel.env;
# rotate-logs.sh keeps the logs small; the updater and this installer serve "Update now" under Info.
# New files are renamed into place, because the updater may be the one running this script.
install_support_files() {
  mkdir -p "$LIB_DIR" /usr/local/sbin
  cat >"$LIB_DIR/run-service.sh.new" <<'SCRIPT'
#!/bin/bash
# run-service.sh <log file> <settings file or -> <program> [arguments…]
# Started by launchd (see /Library/LaunchDaemons/org.mediamtx-panel.*.plist). Appends all output to the
# log file (rotate-logs.sh empties it when it gets big), loads the KEY=value lines of the settings file
# into the environment and then becomes the program. Lines are read one by one: values such as the
# connection string contain ';', so the file cannot be sourced.
set -u
log="$1" settings="$2"
shift 2
exec >>"$log" 2>&1
if [[ "$settings" != "-" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
    export "${BASH_REMATCH[1]}=${BASH_REMATCH[2]}"
  done <"$settings"
fi
exec "$@"
SCRIPT
  cat >"$LIB_DIR/rotate-logs.sh.new" <<'SCRIPT'
#!/bin/bash
# Started every hour by launchd (org.mediamtx-panel.logrotate). A log over 10 MB is copied to .1
# (older copies move to .2 and .3) and emptied; the services keep writing to it.
set -u
for log in /var/log/mediamtx-panel/panel.log /var/log/mediamtx-panel/update-launchd.log /var/log/mediamtx/mediamtx.log; do
  [[ -f "$log" ]] || continue
  size="$(stat -f %z "$log" 2>/dev/null || echo 0)"
  (( size > 10485760 )) || continue
  rm -f "$log.3"
  [[ -f "$log.2" ]] && mv -f "$log.2" "$log.3"
  [[ -f "$log.1" ]] && mv -f "$log.1" "$log.2"
  cp -p "$log" "$log.1"
  : >"$log"
done
SCRIPT
  local file
  for file in run-service.sh rotate-logs.sh; do
    chmod 0755 "$LIB_DIR/$file.new"
    mv -f "$LIB_DIR/$file.new" "$LIB_DIR/$file"
  done
  # Sources from before macOS support have no macOS installer; then the current copies stay.
  if [[ -f "$PROJECT_DIR/deploy/macos/install.sh" ]]; then
    install -m 0755 "$PROJECT_DIR/deploy/macos/install.sh" "$LIB_DIR/install.sh.new"
    mv -f "$LIB_DIR/install.sh.new" "$LIB_DIR/install.sh"
    install -m 0755 "$PROJECT_DIR/deploy/mediamtx-panel-update.sh" "$UPDATER.new"
    mv -f "$UPDATER.new" "$UPDATER"
  elif [[ -f "$LIB_DIR/install.sh" ]]; then
    warn "This version has no macOS installer; the installed updater is kept."
  else
    die "These sources have no deploy/macos/install.sh (a version from before macOS support)."
  fi
  chown -R root:wheel "$LIB_DIR" "$UPDATER"
  install -d -m 0750 -o root -g "$PANEL_USER" "$UPDATER_STATE_DIR"
}

# ---------------------------------------------------------------- MediaMTX
install_mediamtx() {
  local arch
  arch="$( [[ "$(mac_arch)" == arm64 ]] && echo arm64 || echo amd64 )"
  info "Installing MediaMTX v${MEDIAMTX_VERSION} (darwin ${arch})…"
  ensure_user "$MTX_USER" "$MTX_DATA_DIR" "MediaMTX"
  local url="https://github.com/bluenviron/mediamtx/releases/download/v${MEDIAMTX_VERSION}/mediamtx_v${MEDIAMTX_VERSION}_darwin_${arch}.tar.gz"
  mkdir -p "$MTX_DIR" "$MTX_CONF_DIR" "$MTX_REC_DIR" "$MTX_LOG_DIR"
  curl -fsSL "$url" | tar -xz -C "$MTX_DIR" mediamtx || die "Could not download MediaMTX from $url."
  chown root:wheel "$MTX_DIR/mediamtx"
  chmod 0755 "$MTX_DIR/mediamtx"
  chown -R "$MTX_USER:$MTX_USER" "$MTX_DATA_DIR" "$MTX_LOG_DIR"
  chmod 0750 "$MTX_LOG_DIR"

  # Start from the project's mediamtx.yml and point it at the local panel.
  sed -e "s#^authHTTPAddress:.*#authHTTPAddress: http://127.0.0.1:${PANEL_PORT}/api/mediamtx/auth?secret=${HOOK_SECRET}#" \
      -e "s#^webrtcAdditionalHosts:.*#webrtcAdditionalHosts: [${PUBLIC_HOST}]#" \
      -e "s#recordPath: .*#recordPath: ${MTX_REC_DIR}/%path/%Y-%m-%d_%H-%M-%S-%f#" \
      -e "s#^apiAddress:.*#apiAddress: 127.0.0.1:9997#" \
      -e "s#^playbackAddress:.*#playbackAddress: 127.0.0.1:9996#" \
      "$PROJECT_DIR/deploy/mediamtx.yml" >"$MTX_CONF_DIR/mediamtx.yml"
  chown "root:$MTX_USER" "$MTX_CONF_DIR/mediamtx.yml"
  chmod 0640 "$MTX_CONF_DIR/mediamtx.yml"

  write_plist "$LABEL_MTX" <<PLIST || true
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${LABEL_MTX}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${LIB_DIR}/run-service.sh</string>
    <string>${MTX_LOG_DIR}/mediamtx.log</string>
    <string>-</string>
    <string>${MTX_DIR}/mediamtx</string>
    <string>${MTX_CONF_DIR}/mediamtx.yml</string>
  </array>
  <key>UserName</key><string>${MTX_USER}</string>
  <key>GroupName</key><string>${MTX_USER}</string>
  <key>WorkingDirectory</key><string>${MTX_DATA_DIR}</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>SoftResourceLimits</key><dict><key>NumberOfFiles</key><integer>10240</integer></dict>
</dict>
</plist>
PLIST
}

# ---------------------------------------------------------------- panel
configure_panel() {
  ensure_user "$PANEL_USER" "$DATA_DIR" "MediaMTX Panel"
  mkdir -p "$DATA_DIR/keys" "$CONF_DIR" "$LOG_DIR"
  chown -R "$PANEL_USER:$PANEL_USER" "$DATA_DIR" "$LOG_DIR"
  chmod 0750 "$DATA_DIR" "$LOG_DIR"
  # The panel keeps its release channel in panel-settings.json; Stable is its default.
  if [[ "${RELEASE_CHANNEL:-stable}" == "test" && ! -f "$DATA_DIR/panel-settings.json" ]]; then
    echo '{ "ReleaseChannel": "Test" }' >"$DATA_DIR/panel-settings.json"
    chown "$PANEL_USER:$PANEL_USER" "$DATA_DIR/panel-settings.json"
  fi

  local api_password
  api_password="$(random_secret 32)"
  {
    echo "# MediaMTX Panel configuration. Restart after changes: sudo launchctl kickstart -k system/${LABEL_PANEL}"
    echo "ASPNETCORE_URLS=http://0.0.0.0:${PANEL_PORT}"
    echo "ConnectionStrings__DefaultConnection=DataSource=${DATA_DIR}/panel.db;Cache=Shared"
    echo "Panel__DataProtectionKeysPath=${DATA_DIR}/keys"
    echo "Panel__AdminEmail=${ADMIN_EMAIL}"
    echo "Panel__AdminPassword=${ADMIN_PASSWORD}"
    echo "# Address at which (remote) MediaMTX servers reach this panel; used in the config shown per server."
    echo "Panel__HookBaseUrl=http://${PANEL_HOST}:${PANEL_PORT}"
    if [[ "$INSTALL_MEDIAMTX" == "yes" ]]; then
      echo "# First server (the MediaMTX on this Mac). Only used when the panel has no servers yet."
      echo "MediaMtx__ServerName=Local"
      echo "MediaMtx__ApiUrl=http://127.0.0.1:9997"
      echo "MediaMtx__ApiUser=panel"
      echo "MediaMtx__ApiPassword=${api_password}"
      echo "MediaMtx__AuthHookSecret=${HOOK_SECRET}"
      echo "MediaMtx__PublicHost=${PUBLIC_HOST}"
    fi
  } >"$CONF_FILE"
  chown "root:$PANEL_USER" "$CONF_FILE"
  chmod 0640 "$CONF_FILE"
}

write_panel_plists() {
  local changed=no data_physical
  data_physical="$(physical "$DATA_DIR")"
  # PATH includes Homebrew, so the panel finds ffmpeg (Restream) once it is installed.
  write_plist "$LABEL_PANEL" <<PLIST && changed=yes
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${LABEL_PANEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${LIB_DIR}/run-service.sh</string>
    <string>${LOG_DIR}/panel.log</string>
    <string>${CONF_FILE}</string>
    <string>${APP_DIR}/MediaMtxPanel</string>
  </array>
  <key>UserName</key><string>${PANEL_USER}</string>
  <key>GroupName</key><string>${PANEL_USER}</string>
  <key>WorkingDirectory</key><string>${APP_DIR}</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>ASPNETCORE_ENVIRONMENT</key><string>Production</string>
    <key>DOTNET_CLI_TELEMETRY_OPTOUT</key><string>1</string>
    <key>HOME</key><string>${DATA_DIR}</string>
    <key>LANG</key><string>en_US.UTF-8</string>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>SoftResourceLimits</key><dict><key>NumberOfFiles</key><integer>10240</integer></dict>
</dict>
</plist>
PLIST

  # "Update now" under Info: the panel (without root rights) creates update-request, launchd starts the
  # updater as root. launchd also starts it when the file disappears; --request makes that run do nothing.
  write_plist "$LABEL_UPDATE" <<PLIST || true
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${LABEL_UPDATE}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${UPDATER}</string>
    <string>--request</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOME</key><string>/var/root</string>
    <key>TMPDIR</key><string>/tmp/</string>
    <key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin</string>
  </dict>
  <key>WatchPaths</key>
  <array>
    <string>${data_physical}/update-request</string>
  </array>
  <key>StandardOutPath</key><string>${LOG_DIR}/update-launchd.log</string>
  <key>StandardErrorPath</key><string>${LOG_DIR}/update-launchd.log</string>
</dict>
</plist>
PLIST

  write_plist "$LABEL_LOGS" <<PLIST || true
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${LABEL_LOGS}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${LIB_DIR}/rotate-logs.sh</string>
  </array>
  <key>StartInterval</key><integer>3600</integer>
</dict>
</plist>
PLIST
  [[ "$changed" == yes ]]
}

wait_for_panel() {
  local _
  for _ in $(seq 1 90); do
    curl -fs -o /dev/null "http://127.0.0.1:${1:-$PANEL_PORT}/healthz" && return 0
    sleep 2
  done
  tail -n 30 "$LOG_DIR/panel.log" >&2 2>/dev/null || true
  die "The panel did not start; see $LOG_DIR/panel.log"
}

# The port of ASPNETCORE_URLS in panel.env (stays open on 127.0.0.1 when another port was chosen in the panel).
configured_port() {
  local url
  url="$(grep -E '^ASPNETCORE_URLS=' "$CONF_FILE" 2>/dev/null | head -n1 || true)"
  [[ "$url" =~ :([0-9]+) ]] && echo "${BASH_REMATCH[1]}" || echo 8080
}

remove_line() {
  local file="$1" pattern="$2"
  grep -v "$pattern" "$file" >"$file.tmp" || true
  chown "$(stat -f %u:%g "$file")" "$file.tmp"
  chmod "$(stat -f %Lp "$file")" "$file.tmp"
  mv -f "$file.tmp" "$file"
}

# ---------------------------------------------------------------- the Mac as a server
# The macOS firewall (when it is on) asks for every program that accepts connections; allow ours.
# A rebuilt program is a new program for the firewall, so this runs after every update too.
allow_through_firewall() {
  [[ -x "$FIREWALL" ]] || return 0
  "$FIREWALL" --getglobalstate 2>/dev/null | grep -q 'State = [12]' || return 0
  local program
  for program in "$APP_DIR/MediaMtxPanel" "$MTX_DIR/mediamtx"; do
    [[ -x "$program" ]] || continue
    "$FIREWALL" --add "$program" >/dev/null 2>&1 || true
    "$FIREWALL" --unblockapp "$program" >/dev/null 2>&1 || true
  done
  info "Allowed the panel and MediaMTX through the macOS firewall."
}

# A server must not fall asleep, and should come back by itself after a power failure.
keep_awake() {
  [[ "$KEEP_AWAKE" == "yes" ]] || return 0
  pmset -a sleep 0 disksleep 0 >/dev/null 2>&1 || warn "Could not turn sleep off (pmset); do it under System Settings > Energy."
  pmset -a autorestart 1 >/dev/null 2>&1 || true
  pmset -a womp 1 >/dev/null 2>&1 || true
  ok "This Mac no longer sleeps and starts again by itself after a power failure (the display may still turn off)."
}

# ffmpeg is only needed for Restream. Homebrew refuses to run as root, so it runs as the user who used sudo.
install_ffmpeg() {
  [[ "$INSTALL_FFMPEG" != "no" ]] || return 0
  local p
  for p in /opt/homebrew/bin/ffmpeg /usr/local/bin/ffmpeg; do [[ -x "$p" ]] && return 0; done
  local brew=""
  for p in /opt/homebrew/bin/brew /usr/local/bin/brew; do [[ -x "$p" ]] && { brew="$p"; break; }; done
  if [[ -z "$brew" || -z "${SUDO_USER:-}" || "${SUDO_USER:-}" == "root" ]]; then
    [[ "$INSTALL_FFMPEG" == "yes" ]] && warn "ffmpeg could not be installed: Homebrew (https://brew.sh) is not installed for the user who ran sudo."
    return 0
  fi
  info "Installing ffmpeg with Homebrew for Restream (as ${SUDO_USER}, this can take a while)…"
  (cd /tmp && sudo -u "$SUDO_USER" -H "$brew" install ffmpeg) >"$LOG_DIR/ffmpeg-install.log" 2>&1 \
    || warn "Installing ffmpeg failed; Restream needs it (brew install ffmpeg). See $LOG_DIR/ffmpeg-install.log"
}

filevault_note() {
  fdesetup status 2>/dev/null | grep -q 'On' || return 0
  echo "
  FileVault is on: after a restart this Mac waits for someone to log in before the panel starts.
  For a server without a screen, turn FileVault off or use 'sudo fdesetup authrestart' for restarts."
}

# ---------------------------------------------------------------- questions
header() {
  clear 2>/dev/null || true
  cat <<'BANNER'
    __  ___         ___       __  ___________  __    ____                   __
   /  |/  /__  ____/ (_)___ _/  |/  /_  __/ |/ /   / __ \____ _____  ___  / /
  / /|_/ / _ \/ __  / / __ `/ /|_/ / / /  |   /   / /_/ / __ `/ __ \/ _ \/ /
 / /  / /  __/ /_/ / / /_/ / /  / / / /  /   |   / ____/ /_/ / / / /  __/ /
/_/  /_/\___/\__,_/_/\__,_/_/  /_/ /_/  /_/|_|  /_/    \__,_/_/ /_/\___/_/

                              Installer for macOS
BANNER
}

can_ask() { [[ "$INTERACTIVE" == "yes" && -t 0 && -t 1 ]]; }

cancelled() { echo; printf "${c_err}[✗]${c_off} %s\n" "Cancelled, nothing was installed."; exit 0; }

# ask_input <var> <question>: Enter keeps the value shown in brackets.
ask_input() {
  local var="$1" question="$2" current value
  current="${!var}"
  read -r -p "  ${question} [${current}]: " value || cancelled
  [[ -n "$value" ]] && printf -v "$var" '%s' "$value"
  return 0
}

# ask_choice <var> <question> <value> <description> ...: numbered options, Enter keeps the current one.
ask_choice() {
  local var="$1" question="$2" current n answer default=1
  shift 2
  current="${!var}"
  local values=() descriptions=()
  while (( $# )); do values+=("$1"); descriptions+=("$2"); shift 2; done
  echo "  ${question}"
  for (( n = 0; n < ${#values[@]}; n++ )); do
    [[ "${values[$n]}" == "$current" ]] && default=$((n + 1))
    printf '    %d) %s\n' $((n + 1)) "${descriptions[$n]}"
  done
  while :; do
    read -r -p "  Choice [${default}]: " answer || cancelled
    answer="${answer:-$default}"
    if [[ "$answer" =~ ^[0-9]+$ ]] && (( answer >= 1 && answer <= ${#values[@]} )); then
      printf -v "$var" '%s' "${values[$((answer - 1))]}"
      echo
      return 0
    fi
  done
}

ask_yes_no() {
  local answer
  read -r -p "  $1 [Y/n]: " answer || cancelled
  [[ -z "$answer" || "$answer" =~ ^[YyJj] ]]
}

summary_text() {
  cat <<TEXT
    Mac:            $(scutil --get ComputerName 2>/dev/null || hostname), macOS $(macos_version), $(chip_name), ${PANEL_HOST}
    Components:     $( [[ $INSTALL_MEDIAMTX == yes ]] && echo "panel + MediaMTX $MEDIAMTX_VERSION" || echo "panel only (no local MediaMTX)" )
    Panel:          http://${PANEL_HOST}:${PANEL_PORT}, admin ${ADMIN_EMAIL}
TEXT
  [[ $INSTALL_MEDIAMTX == yes ]] && echo "    Stream address: ${PUBLIC_HOST}"
  [[ $KEEP_AWAKE == yes ]] && echo "    Energy:         never sleep, start again after a power failure"
  return 0
}

ask_settings() {
  header
  echo "  This installs the MediaMTX Panel on this Mac as a server ($(chip_name), ${PANEL_HOST})."
  echo "  It runs as background services that start at boot, also without anyone logged in."
  echo
  local components
  components="$( [[ $INSTALL_MEDIAMTX == yes ]] && echo full || echo panel )"
  ask_choice components "What do you want to install on this Mac?" \
    full  "Panel + MediaMTX (streams are served from this Mac)" \
    panel "Panel only (connect MediaMTX servers that run elsewhere)"
  if [[ "$components" == "full" ]]; then INSTALL_MEDIAMTX=yes; else INSTALL_MEDIAMTX=no; fi

  local mode=default
  ask_choice mode "How do you want to install?" \
    default  "Default settings (port $PANEL_PORT, admin $ADMIN_EMAIL)" \
    advanced "Configure yourself (port, admin, addresses$( [[ $INSTALL_MEDIAMTX == yes ]] && echo ", MediaMTX version"))"
  if [[ "$mode" == "advanced" ]]; then
    ask_input PANEL_PORT "Panel port"
    ask_input ADMIN_EMAIL "Administrator email address (login)"
    ask_input PANEL_HOST "Address at which browsers and MediaMTX servers reach this panel"
    if [[ "$INSTALL_MEDIAMTX" == "yes" ]]; then
      ask_input PUBLIC_HOST "Public address of the stream server for broadcasters and viewers (IP or host name)"
      ask_input MEDIAMTX_VERSION "MediaMTX version (from github.com/bluenviron/mediamtx/releases)"
    fi
    echo
  fi
  if [[ "$KEEP_AWAKE" == "yes" ]]; then
    ask_yes_no "Keep this Mac awake (no sleep) and start it again after a power failure?" || KEEP_AWAKE=no
    echo
  fi
  validate_settings

  echo "  Install with these settings?"
  echo
  summary_text
  echo
  ask_yes_no "Continue?" || cancelled
  echo
}

# ---------------------------------------------------------------- modes
cleanup() { rm -rf "$WORK"; }

prepare_work() {
  rm -rf "$WORK"
  mkdir -p "$WORK"
  chmod 0700 "$WORK"
  trap cleanup EXIT
}

do_install() {
  [[ -f "$CONF_FILE" ]] && die "The panel is already installed on this Mac ($CONF_FILE exists).
    To update it, run this script with 'update'. To start over, run it with 'uninstall --purge' first."
  [[ -n "$PANEL_HOST" ]] || PANEL_HOST="$(machine_ip)"
  [[ -n "$PUBLIC_HOST" ]] || PUBLIC_HOST="$PANEL_HOST"
  if can_ask; then ask_settings; else validate_settings; fi
  if (( $(memory_mb) < MIN_MEMORY_MB )); then
    warn "This Mac has $(memory_mb) MB of memory; building the panel needs about ${MIN_MEMORY_MB} MB."
  fi

  prepare_work
  fetch_sources
  [[ -n "$ADMIN_PASSWORD" ]] || ADMIN_PASSWORD="$(random_secret 16)Aa1"
  HOOK_SECRET="$(random_secret 32)"

  ensure_sdk
  build_panel
  configure_panel
  install_support_files
  [[ "$INSTALL_MEDIAMTX" == "yes" ]] && install_mediamtx
  write_panel_plists || true
  allow_through_firewall
  info "Starting the panel…"
  ld_load "$LABEL_PANEL"
  ld_load "$LABEL_UPDATE"
  ld_load "$LABEL_LOGS"
  wait_for_panel
  # The administrator now exists; the one-time password does not need to stay on disk.
  remove_line "$CONF_FILE" '^Panel__AdminPassword='
  if [[ "$INSTALL_MEDIAMTX" == "yes" ]]; then
    info "Starting MediaMTX…"
    ld_load "$LABEL_MTX"
  fi
  keep_awake
  install_ffmpeg

  local services
  if [[ $INSTALL_MEDIAMTX == yes ]]; then
    services="
  MediaMTX on this Mac: RTSP 8554, RTMP 1935, SRT 8890/udp, HLS 8888, WebRTC 8889 + 8189/udp
  Public address in the stream URLs: ${PUBLIC_HOST} (change it under Servers in the panel)
  MediaMTX log: ${MTX_LOG_DIR}/mediamtx.log"
  else
    services="
  Only the panel is installed. Add your MediaMTX servers under Servers in the panel;
  the panel shows the mediamtx.yml settings each server needs."
  fi

  cat <<SUMMARY

$(ok "MediaMTX Panel is installed on $(scutil --get ComputerName 2>/dev/null || hostname) (macOS $(macos_version), $(chip_name))")

  ┌──────────────────────────────────────────────────────────────
  │  Address:      http://${PANEL_HOST}:${PANEL_PORT}
  │  Login:        ${ADMIN_EMAIL}
  │  Password:     ${ADMIN_PASSWORD}
  │
  │  This is a one-time password: after your first login
  │  the panel immediately asks you to choose your own password.
  └──────────────────────────────────────────────────────────────
${services}
$(filevault_note)
  Settings: ${CONF_FILE}
  Log:      ${LOG_DIR}/panel.log
  Restart:  sudo launchctl kickstart -k system/${LABEL_PANEL}
  Update:   Info > Update now in the panel, or
            sudo bash -c "\$(curl -fsSL https://raw.githubusercontent.com/${REPO}/${REPO_BRANCH}/deploy/macos/install.sh)" _ update

This password is not stored anywhere and will not be shown again.
SUMMARY
}

do_update() {
  [[ -f "$CONF_FILE" ]] || die "No installation found ($CONF_FILE is missing). Run the script without 'update' to install."
  if [[ -z "$RELEASE_CHANNEL" && -f "$DATA_DIR/panel-settings.json" ]]; then
    RELEASE_CHANNEL="$(channel_from_settings <"$DATA_DIR/panel-settings.json")"
  fi
  prepare_work
  fetch_sources
  ensure_sdk
  info "Updating the panel (this takes a few minutes)…"
  build_panel
  install_support_files
  write_panel_plists || true
  allow_through_firewall
  # Started from "Update now": the updater job itself must keep running, so it is not reloaded now
  # (a changed definition is used from the next start of the Mac).
  if [[ "${MEDIAMTX_PANEL_UPDATER:-no}" != "yes" ]]; then
    ld_load "$LABEL_UPDATE"
  fi
  ld_loaded "$LABEL_LOGS" || ld_load "$LABEL_LOGS"
  info "Restarting the panel…"
  ld_load "$LABEL_PANEL"
  wait_for_panel "$(configured_port)"
  ok "Panel updated."
}

do_uninstall() {
  info "Stopping and removing the services…"
  ld_unload "$LABEL_PANEL"
  ld_unload "$LABEL_MTX"
  ld_unload "$LABEL_UPDATE"
  ld_unload "$LABEL_LOGS"
  if [[ -x "$FIREWALL" ]]; then
    "$FIREWALL" --remove "$APP_DIR/MediaMtxPanel" >/dev/null 2>&1 || true
    "$FIREWALL" --remove "$MTX_DIR/mediamtx" >/dev/null 2>&1 || true
  fi
  rm -rf "$APP_DIR" "$MTX_DIR" "$LIB_DIR" "$UPDATER" "$UPDATER_STATE_DIR"
  if [[ "$PURGE" == "yes" ]]; then
    info "Removing the data, settings, recordings and logs…"
    rm -rf "$DATA_DIR" "$CONF_DIR" "$MTX_CONF_DIR" "$MTX_DATA_DIR" "$LOG_DIR" "$MTX_LOG_DIR" /var/backups/mediamtx-panel
    remove_user "$PANEL_USER"
    remove_user "$MTX_USER"
    ok "The MediaMTX Panel is removed from this Mac."
  else
    ok "The MediaMTX Panel is removed. Kept: ${DATA_DIR} (database), ${CONF_DIR}, ${MTX_CONF_DIR}, ${MTX_REC_DIR} and the logs."
    echo "    Remove those too with: uninstall --purge"
  fi
  echo "    The energy settings were left as they are (System Settings > Energy)."
}

preflight
case "$MODE" in
  install) do_install ;;
  update) do_update ;;
  uninstall) do_uninstall ;;
esac
