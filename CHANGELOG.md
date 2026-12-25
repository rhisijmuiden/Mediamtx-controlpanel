# Changelog

All notable changes to the MediaMTX Control Panel are listed here. The panel shows this file under
**Info → Changelog**, and the release workflow uses the section of a version as its release notes.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow
[Semantic Versioning](https://semver.org/). Write new entries under **Unreleased** in the sections
Added, Changed, Deprecated, Removed, Fixed or Security, and rename Unreleased to the new version
(with today's date) when you raise `<Version>` in `src/MediaMtxPanel/MediaMtxPanel.csproj`.

## [Unreleased]

### Changed

- MediaMTX 1.23.0 in the installers, Docker Compose and the SSH setup.
- MailKit 5.2.0, Bootstrap 5.3.9 and Bootstrap Icons 1.13.2.
- hls.js 1.7.5 is now served by the panel itself instead of jsDelivr, so the players no longer load scripts from a CDN.
- Faster MediaMTX authentication hook, which runs for every publish, viewer and HLS request: database contexts are pooled and the hook's queries are compiled once (about 40% less time and 60% less memory per request in a local measurement).
- Fewer allocations per request in the Cloudflare client-address check and the anonymous viewer key.
- Removed unused code: an unused order lookup, unused backup-target properties, unused `using` directives, a stale `Data/app.db` project item and 15 translations of texts that are no longer shown.

### Security

- ASP.NET Core and EF Core 10.0.16, with fixes for GHSA-47j5-f64q-w7xc, GHSA-fq9x-gv3c-8fxr and GHSA-jhxf-6qff-p2jg.
- The media proxy ("through the panel") no longer passes the panel's sign-in cookie on to the MediaMTX server.
- Restore only accepts plain archive names and chunk hashes from a backup's manifest.
- SSH.NET 2026.0.1 (SCP path traversal fix, CVE-2026-48798).
- The build workflow runs with read-only repository access by default.

## [1.5.0] - 2026-12-01

### Added

- **macOS (Mac mini) as a server**: `deploy/macos/install.sh` installs the panel and MediaMTX on a Mac with Apple Silicon or Intel (macOS 13 or newer) as launchd services that start at boot, with the same questions, one-time password and paths as the Debian installer. It builds a self-contained panel for the Mac's chip, keeps the Mac awake and lets it restart after a power failure, allows the services through the macOS firewall and installs ffmpeg with Homebrew for Restream. *Update now* under Info, the release channels and backups work the same as on Debian. (#32)
- Host statistics (CPU, memory, load, network, uptime) of a MediaMTX server on the same Mac as the panel, without node_exporter. (#32)
- Step-by-step installation guide for macOS (Mac mini): [docs/install-macos.md](docs/install-macos.md).
- The macOS installer could hang while making the passwords when it was started without a terminal (for example from a script). (#34)
- *Update now* on macOS failed while building, because launchd starts the updater without HOME and TMPDIR. (#34)
- The macOS installer always builds with its own .NET 10 SDK, in /private/tmp: building a downloaded version through the /tmp link failed (*Update now*). (#34)
- The macOS installer checks free ports with netstat instead of lsof, which could hang for a long time on a Mac. (#34)
- **Proxmox CT template**: every release now has a ready-made Proxmox container template (`mediamtx-panel-<version>-debian-13-amd64.tar.zst`) with the panel, .NET 10, ffmpeg and MediaMTX installed. Add it in Proxmox under *storage* → **CT Templates** → **Download from URL** and create containers from it with **Create CT**. At its first start the container makes its own secrets and one-time administrator password, and its console shows only the panel address, login and password (the password disappears once you have chosen your own). Built by the new *Proxmox CT template* workflow, which the Release workflow runs for every release. (#31)

### Changed

- The Debian 13 installer works on any bare Debian 13 system with systemd: bare metal, a VM or a container. In a container without systemd (such as Docker) it explains what to use instead. (#31)
- The installers ask less: one choice between the default settings and *Advanced* (components, port, admin, addresses). After the installation they show only the panel address, the administrator login and the one-time password; everything else is set up in the web interface. (#31)
- Containers made by `create-lxc.sh` no longer get a random root password that was printed at the end; set one under *Advanced* or use `pct enter <CTID>`. (#31)

### Fixed

- The release workflow read the version from a comment in the project file as well, so publishing a release failed.

## [1.4.0] - 2026-10-20

### Added

- **Update now** in the Info window: administrators install an available update from the web interface. A backup to the backup location (optional), a local copy of the installation and an automatic roll-back when the new version does not start; steps and log are shown while it runs. Works on installations made with the Proxmox and Debian installers (they set up the updater with their next update), not in Docker.
- **Reverse proxy support**: Settings → Web server → *The panel is behind a reverse proxy* with the public https address. Web players, watch pages, embeds and stream links then load HLS and WebRTC through the panel (`/media/<server>/hls` and `/webrtc`) instead of the MediaMTX ports 8888/8889, so they work on https without extra ports. Per server the route can also be *Direct* or *Custom public URLs*. Trusted proxies can be set in the panel, and the page shows ready-made Caddy, nginx and Nginx Proxy Manager settings.
- The web player switches from WebRTC to HLS by itself when WebRTC cannot connect (for example when UDP 8189 is blocked).
- **Cloudflare support**: the panel reads the viewer's address from `CF-Connecting-IP` (only from Cloudflare addresses), tells Cloudflare and other proxies not to cache or buffer video (`Cache-Control: private, no-store`), and the server page warns when its public host points to Cloudflare's proxy, which does not carry RTSP, RTMP, SRT or WebRTC video. README section on setting up Cloudflare.
- After WebRTC failed once, the web player starts with HLS for 30 minutes instead of waiting for WebRTC again.
- The SSH setup of a server sets `hlsTrustedProxies` and `webrtcTrustedProxies` to the panel's address, so MediaMTX sees viewers' own addresses through the panel.

### Fixed

- The web player now switches to HLS when WebRTC cannot connect from outside the local network. MediaMTX answers the late ICE candidates of a failed connection with "not found", which the player took for a stream that is not live, so it kept retrying WebRTC without a picture. It now asks HLS whether the stream is live before it decides.
- The embedded player now plays HLS on iPhone and iPad like the preview does: it uses hls.js first and the browser's own HLS player only when hls.js cannot run. The native player also reports live and error states now, so the embed no longer stays on its loading screen.

## [1.3.0] - 2026-10-20

### Added

- **Changelog under Info**: every version with its changes as a timeline, and a preview of what is new when an update is available.
- **Microsoft Entra ID single sign-on**: switch it on under Settings → Single sign-on (tenant, client ID, encrypted secret and a test button). Accounts are linked by e-mail address, can be created at first sign-in and can take their role from Entra app roles. No restart needed. (#13)
- **Monitoring and alerts**: a mail and/or webhook (JSON, Slack, Discord, Teams, optional HMAC signature) when a server cannot be reached or a live stream stops, and again when it is back. Current outages and recent alerts under Settings → Alerts. (#14)
- **Viewer and bandwidth statistics** per stream, collected every minute: charts over 1 hour to 90 days, totals per stream and a CSV download, in the panel and the customer portal. (#15)
- **Stream recordings**: play, download and delete recordings in the panel and the customer portal, with a retention period per stream. (#16)
- **Restreaming** to YouTube, Twitch, Facebook and custom RTMP(S) servers with live status, automatic start/stop and retries. Stream keys are stored encrypted. (#17)
- **Backup and restore** over SFTP, SCP, FTPS and FTP: full and incremental backups, optional AES-256-GCM encryption, a daily schedule with retention and restore from the remote location. (#18)

### Changed

- The Docker image and the LXC/Debian installers now include ffmpeg for restreaming. (#17)
- The MediaMTX playback server is switched on in the bundled configuration, the LXC installer and the SSH setup. (#16)
- The external login page no longer offers self-registration. (#13)

## [1.2.0] - 2026-10-18

### Added

- **Stable and Test release channels**, chosen under Settings → General or in the Info window. Stable follows finished releases, Test also prereleases. The installers' update mode installs the newest release of the chosen channel. (#12)
- A Release workflow that publishes test prereleases and stable releases on GitHub. (#12)
- **Build My TV Station contract** version 1: `/healthz`, a service token for `/api/v1`, a streams API, a configurable base path, trusted proxies and the `mediamtx-panel-station` helper. Every hook is off until it is configured. (#11)
- An automated test project that runs in CI. (#11)

### Changed

- The update check compares versions the Semantic Versioning way, so a test version counts as older than the finished version with the same number. (#12)

## [1.1.0] - 2026-10-17

### Added

- **Set up MediaMTX over SSH** when adding a server: the panel installs or finds MediaMTX, connects it to the panel's auth hook, enables the Control API and restarts it safely. SSH secrets are never stored. (#10)
- Step-by-step manual setup instructions on the server page. (#10)
- **Settings**: application name, default language, web server port and mail (SMTP with STARTTLS/TLS). (#9)
- **Languages**: English, Dutch, German and French. (#9)
- **Info button** with the current version, build and a check for updates. (#9)

### Changed

- A completely new, modern design with a grouped menu on the left, cards, tabs and icons for every page, including the login and account pages. (#9)

## [1.0.0] - 2026-10-17

### Added

- **First version** of the control panel (Blazor, .NET 10): streams on one or more MediaMTX servers, publish and play credentials, live status and user management.
- **Customer portal** with a live preview, server statistics and a share link per stream. (#2)
- **Paywall**: sell access to a stream through Mollie (iDEAL) or PayPal with tickets on a public watch page. (#2)
- **Proxmox LXC deploy** on Debian 13 with a single command, Standard and Advanced settings like the community scripts and a one-time administrator password. (#1, #3)
- **Standalone installer** for a Debian 13 VM or physical server, with or without a local MediaMTX. (#8)
- A step-by-step Proxmox guide in the README. (#7)

### Changed

- The whole project is now in English: panel, customer portal, watch pages, scripts and README. (#6)

### Fixed

- The Proxmox script picks the Debian template that matches the host's processor, so the container starts on x86 hosts. (#4)
- The installer runs in a clean environment inside the container with an English locale, so the .NET build no longer stops. (#5)

[Unreleased]: https://github.com/rhisijmuiden/Mediamtx-controlpanel/compare/v1.5.0...HEAD
[1.5.0]: https://github.com/rhisijmuiden/Mediamtx-controlpanel/releases/tag/v1.5.0
[1.4.0]: https://github.com/rhisijmuiden/Mediamtx-controlpanel/releases/tag/v1.4.0
[1.3.0]: https://github.com/rhisijmuiden/Mediamtx-controlpanel/commits/main
[1.2.0]: https://github.com/rhisijmuiden/Mediamtx-controlpanel/pull/12
[1.1.0]: https://github.com/rhisijmuiden/Mediamtx-controlpanel/pull/10
[1.0.0]: https://github.com/rhisijmuiden/Mediamtx-controlpanel/pull/8
