# Installing the MediaMTX Panel on a Mac (Mac mini)

This guide walks you through installing the MediaMTX Panel and MediaMTX on a Mac that works as a
streaming server, for example a Mac mini in a cupboard or a server rack. You need no programming
knowledge: you copy one command into Terminal and answer a few questions.

The short version is in the README under [macOS (Mac mini)](../README.md#macos-mac-mini).

## Contents

1. [What you need](#1-what-you-need)
2. [Prepare the Mac](#2-prepare-the-mac)
3. [Install](#3-install)
4. [Log in for the first time](#4-log-in-for-the-first-time)
5. [Make the streams reachable from the internet](#5-make-the-streams-reachable-from-the-internet)
6. [Daily use](#6-daily-use)
7. [Updating](#7-updating)
8. [Backups](#8-backups)
9. [Troubleshooting](#9-troubleshooting)
10. [Removing](#10-removing)

## 1. What you need

| | |
|---|---|
| Mac | Any Mac with Apple Silicon (M1 or newer) or an Intel processor |
| macOS | 13 Ventura or newer (check under  → About This Mac) |
| Account | An administrator account on the Mac (you need its password) |
| Disk space | About 2 GB free during the installation, plus room for recordings |
| Network | Preferably a network cable; internet access to `github.com`, `dot.net` and `api.nuget.org` |
| Optional | [Homebrew](https://brew.sh), so the installer can add ffmpeg for Restream |

The installer adds no other software permanently. It downloads a temporary .NET SDK to build the
panel for your Mac's processor and removes it again afterwards.

## 2. Prepare the Mac

Do these once, before you install:

1. **Update macOS** under System Settings → General → Software Update.
2. **Give the Mac a fixed address in your network.** In your router, reserve the Mac's current IP
   address (often called *DHCP reservation* or *static lease*). Find the address under System
   Settings → Network → (your connection) → Details. Viewers, broadcasters and your port forwards use
   this address, so it must not change.
3. **Turn on Remote Login (optional).** Under System Settings → General → Sharing → Remote Login you
   can allow SSH, so you can manage the Mac from another computer later (`ssh name@ip-address`).
4. **FileVault.** When FileVault is on (System Settings → Privacy & Security → FileVault), a Mac that
   restarts waits at the login screen until someone types the password, and the panel only starts
   after that. For a Mac mini without a screen, turn FileVault off, or always restart it with
   `sudo fdesetup authrestart`.
5. **Homebrew (optional).** For Restream (sending a stream on to YouTube, Facebook, Twitch…) the panel
   needs ffmpeg. When [Homebrew](https://brew.sh) is installed, the installer installs ffmpeg for you.
   You can also do that later with `brew install ffmpeg`.

The installer takes care of the energy settings itself (see step 3).

## 3. Install

1. Open **Terminal** (Applications → Utilities → Terminal, or press ⌘ Space and type *Terminal*).
2. Copy this command, paste it into Terminal and press Return:

   ```bash
   sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)"
   ```

3. Type your Mac password and press Return. Nothing appears while you type; that is normal.
4. Answer the questions. Press Return to accept the suggestion between brackets.

   | Question | What to choose |
   |---|---|
   | What do you want to install on this Mac? | **1 – Panel + MediaMTX** when this Mac serves the streams (most common). **2 – Panel only** when MediaMTX runs on other servers. |
   | How do you want to install? | **1 – Default settings** (port 8080, admin `admin@localhost`). **2 – Configure yourself** to choose the port, the admin email address, the address of the Mac and the public stream address (for example `stream.example.com`). |
   | Keep this Mac awake and start it again after a power failure? | **Y** for a server. The Mac then never sleeps (the display may still turn off) and starts by itself when the power comes back. |
   | Continue? | Check the summary and answer **Y**. |

5. Wait a few minutes while the panel is built for your Mac's processor. At the end you see:

   ```
   [✓] MediaMTX Panel is installed on Mac-mini (macOS 15.1, Apple Silicon)

     ┌──────────────────────────────────────────────────────────────
     │  Address:      http://192.168.1.20:8080
     │  Login:        admin@localhost
     │  Password:     Xk3…Aa1
   ```

   **Write the password down now.** It is shown only once and is not stored anywhere.

When the macOS firewall is on, the installer allows the panel and MediaMTX through it, so you get no
pop-ups. If macOS still asks whether *MediaMtxPanel* or *mediamtx* may accept incoming connections,
click **Allow**.

### Installing without questions

For scripts or a second Mac, every answer can be given up front:

```bash
sudo PUBLIC_HOST=stream.example.com ADMIN_EMAIL=me@example.com \
  bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)" _ --yes
```

| Option / variable | Default | Meaning |
|---|---|---|
| `--panel-only` / `INSTALL_MEDIAMTX=no` | with MediaMTX | Only the control panel |
| `--yes` / `INTERACTIVE=no` | ask | Ask nothing |
| `--no-keep-awake` / `KEEP_AWAKE=no` | keep awake | Leave the energy settings alone |
| `PANEL_PORT` | `8080` | Panel port |
| `ADMIN_EMAIL` / `ADMIN_PASSWORD` | `admin@localhost` / random | First administrator (one-time password) |
| `PANEL_HOST` | IP address of the Mac | Address at which browsers and MediaMTX servers reach the panel |
| `PUBLIC_HOST` | `PANEL_HOST` | Address in the stream URLs |
| `MEDIAMTX_VERSION` | `1.21.2` | MediaMTX version |
| `INSTALL_FFMPEG` | `auto` | `auto` = with Homebrew when it is there, `no` = never |
| `RELEASE_CHANNEL` | `stable` | `stable` or `test` |

## 4. Log in for the first time

1. On any computer in the same network, open the address from the summary, for example
   `http://192.168.1.20:8080`.
2. Log in with the login and the one-time password.
3. The panel immediately asks you to choose your own password.
4. Under **Servers** you find the MediaMTX on the Mac as the server *Local*. Under **Streams** you
   create your first stream; the panel shows the addresses for OBS, ffmpeg and viewers.
5. Under **Settings** you set up the mail server (SMTP) and the backup location.

## 5. Make the streams reachable from the internet

Inside your own network everything works straight away. For broadcasters and viewers outside it,
forward these ports in your router to the fixed address of the Mac:

| Port | Protocol | For |
|---|---|---|
| 8080 | TCP | The panel (or put it behind a reverse proxy with https, see the README) |
| 1935 | TCP | RTMP (OBS) |
| 8554 | TCP | RTSP |
| 8890 | UDP | SRT |
| 8888 | TCP | HLS players (not needed when the panel is behind a reverse proxy) |
| 8889 | TCP | WebRTC players (idem) |
| 8189 | UDP | WebRTC video |

Then set the public address (IP address or host name) of the server under **Servers → Local** in the
panel, so the stream URLs use it. For https, Cloudflare and WebRTC behind a router, see the README
sections [Behind a reverse proxy](../README.md#behind-a-reverse-proxy-https),
[Cloudflare](../README.md#cloudflare) and [WebRTC and port 8189](../README.md#webrtc-and-port-8189-udp).

## 6. Daily use

The panel and MediaMTX run as background services (launchd). They start when the Mac starts, also
when nobody is logged in, and start again by themselves after a crash. You do not need to keep
Terminal open.

| What | Where |
|---|---|
| Program | `/opt/mediamtx-panel` |
| Settings | `/etc/mediamtx-panel/panel.env` |
| Database and the panel's settings | `/var/lib/mediamtx-panel` |
| MediaMTX | `/opt/mediamtx`, configuration `/etc/mediamtx/mediamtx.yml` |
| Recordings | `/var/lib/mediamtx/recordings` |
| Logs | `/var/log/mediamtx-panel/panel.log`, `/var/log/mediamtx/mediamtx.log` (rotated at 10 MB) |
| Services | `/Library/LaunchDaemons/org.mediamtx-panel.*.plist` |

Useful Terminal commands:

```bash
sudo launchctl kickstart -k system/org.mediamtx-panel.panel      # restart the panel
sudo launchctl kickstart -k system/org.mediamtx-panel.mediamtx   # restart MediaMTX
sudo launchctl print system/org.mediamtx-panel.panel | grep state  # is it running?
tail -f /var/log/mediamtx-panel/panel.log                          # follow the panel log
tail -f /var/log/mediamtx/mediamtx.log                             # follow the MediaMTX log
```

After changing `/etc/mediamtx-panel/panel.env` (for example with `sudo nano`), restart the panel.

## 7. Updating

The easiest way: in the panel, click **Info** (bottom left) → **Update now**. The panel makes a backup
if you want, keeps a local copy of the installation, installs the newest version and puts the old
version back automatically when the new one does not start. Under **Info** you also choose the
**Stable** (production) or **Test** release channel.

From Terminal:

```bash
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)" _ update
```

The database and settings are kept.

## 8. Backups

Under **Settings → Backup & restore** you set a backup location (FTP, FTPS, SFTP/SCP or a local
folder), make full and incremental backups and restore them. The paths on the Mac are the same as on
Debian and Proxmox, so you can restore a backup from a Debian server on the Mac and the other way
around, for example to move to the Mac mini.

## 9. Troubleshooting

| Problem | Solution |
|---|---|
| `This installer is made for macOS` | You ran the Mac script on Linux; use the Debian or Proxmox installer. |
| `Run this script with sudo` | Start the command with `sudo`. |
| `These ports are already in use` | Another program uses a port. Stop it, choose another panel port (`PANEL_PORT=8090`), or install with `--panel-only`. |
| `The panel is already installed` | Use `update`, or remove it first with `uninstall --purge`. |
| The panel does not open in the browser | Check that it runs (`sudo launchctl print system/org.mediamtx-panel.panel \| grep state`) and read `/var/log/mediamtx-panel/panel.log`. Check the firewall under System Settings → Network → Firewall. |
| The panel is gone after a restart | FileVault is on and nobody logged in; see [step 2](#2-prepare-the-mac). |
| Streams stop when the Mac is idle | The Mac went to sleep; run `sudo pmset -a sleep 0 disksleep 0` or reinstall with keep awake. |
| Restream says ffmpeg is missing | Install [Homebrew](https://brew.sh), then `brew install ffmpeg`, and restart the panel. |
| Lost the administrator password | Use *Forgot password* on the login page (needs the mail server under Settings), or ask another administrator to set a new one under Users. |

## 10. Removing

```bash
# Removes the services and programs, keeps the database, settings and recordings
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)" _ uninstall

# Removes everything, including the database and recordings
sudo bash -c "$(curl -fsSL https://raw.githubusercontent.com/rhisijmuiden/Mediamtx-controlpanel/main/deploy/macos/install.sh)" _ uninstall --purge
```

The energy settings are left as they are; change them under System Settings → Energy.
