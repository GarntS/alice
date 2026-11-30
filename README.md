# alice

<p>
    <img alt="GitHub Release" src="https://img.shields.io/github/v/release/garnts/alice">
    <img alt="GitHub Actions Workflow Status" src="https://img.shields.io/github/actions/workflow/status/garnts/alice/release.yml?logo=github&link=https%3A%2F%2Fgithub.com%2Fgarnts%2Falice%2Freleases">
    <img alt="GitHub License" src="https://img.shields.io/github/license/garnts/alice">
</p>

`alice` is a Wayland desktop shell for `wlroots` compositors, consisting of a bar, a collection of widgets and expanding sub-panels, and a Freedesktop notification server. Native Linux integration for data-collection and system interaction with the filesystem, devices, and D-Bus is all implemented in Rust for safety and portability. `alice` is configurable for theming and data sources, but its design is deliberately opinionated according to my tastes and is not highly configurable in a similar manner to other wayland bar projects.

![overview/media](assets/img/overview.png)
<table>
    <tr>
        <td width=25%><img src="assets/img/calendar.png"></td>
        <td width=25%><img src="assets/img/weather.png"></td>
        <td width=25%><img src="assets/img/notification.png"></td>
        <td width=25%><img src="assets/img/bt.png"></td>
    </tr>
</table>

## Features
- Workspace tracking, with support for all `wlroots` compositors
  - *(tested with `sway`)*
- Freedesktop Notification server, with support for notification display, history, actions, and playing notification sounds
- Calendar widget + notifications, supporting `.ics`/iCal and Google Calendar data providers
  - *(tested against Google Calendar and Outlook `.ics` endpoints)*
- Clock widget with multiple time zone support
- System tray icon support, via the `StatusNotifierItem` API
- Resource tracking + display for CPU, RAM, and Battery
- Bluetooth device manager, via `BlueZ` D-Bus client implementation
- Network widget + panel, showing status for wired, wireless, and WireGuard VPN connections
- CalDAV task list display and management, with server sync
  - *(tested against self-hosted [Vikunja](https://vikunja.io/))*
- Weather widget, using [Pirate Weather](https://pirateweather.net/) as a backend
- Media display and controls, with album art support, via MPRIS.
- Theming support, with light/dark/system mode, configurable accent colors, bar transparency, etc

### Design
- The bar is logically organized into **Bar Widgets**, items rendered directly on the bar, and **Panels**, which are any pop-out windows that are spawned upon clicking a widget.
- The front-end is written in Flutter. This is located in `lib/`.
- The data back-end is written in Rust. This is located in `native/alice_platform`.
- A small binary that actually runs the application is written in C++. The only things this binary handles are the command line parsing and startup, and the linkage for the creation and management of render surfaces.
- There is an additional Rust library that handles the interactions with `wlr-layer-shell` for capability detection and to help manage surface geometry. It exposes some functions over C FFI, which the `runner` binary links against. It's a rather small library, but the goal was to move as much logic out of the C++ binary as was possible. This is located in `native/alice_layer_shell`.
- The entire data state for the bar is stored in a snapshot object, `BarSnapshot`, which is updated by messages sent from the Rust-based native code to the Flutter code. These messages are either sent periodically, for data that doesn't have clear events, like memory usage or the system time, or when relevant messages come in for event-based data like D-Bus messages. This design  allows all the Flutter widgets to be a pure function of the data snapshot, which significantly reduces the level of complexity in the widgets themselves.

### A Quick Note on LLMs
The extreme majority of this project was built with the assistance of coding agents, as a project to build something useful for myself while learning about how to use the tools effectively.

I don't like LLMs. As a class, I think they represent more of a potential threat to society than they do a benefit. However, as a tool, they exist, and provide a clear advantage in the speed at which developers can build out projects, assuming the developer understands how to use them as a tool. That means I have to learn to use them to remain competitive. And, as it turns out, they're quite good at writing code, if they're given sufficient guidance. I hate it here.

With that said, I think that anyone who vomits LLM-generated code on the internet has a responsibility to own that code themselves, so `alice` and its codebase has been carefully designed by me, and is frequently refactored/adjusted from the initial LLM-authored drafts to keep it in a state that I would have actually liked had I built it myself. I've read and re-read every file in this codebase.

## Acquiring + Running `alice`
Install `alice` using one of the methods below (the package will be called `alicebar`), then run the `alicebar` binary.

### Pre-build Packages
Pre-built packages are provided in [Github Releases](https://github.com/GarntS/alice/releases/latest) for:
- Debian 13 (trixie)
- Debian Unstable (sid)
- Ubuntu 24.04 LTS
- Ubuntu 26.04 LTS
- Ubuntu 25.10
- Fedora 43
- Fedora 44
- Fedora Rawhide
- Arch Linux

At present, `alice` isn't in any package managers.

### Nix Flake
If you're on NixOS, this repo is also set up as a Nix flake. It can be installed by adding this repo as an input to your system's `flake.nix`, then passing it to your configuration via `specialArgs`:
```nix
inputs = {
  nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  alice-git.url = "github:garnts/alice";
};

outputs = inputs@{ self, nixpkgs, alice-git, ... }: {
  nixosConfigurations.your-system = nixpkgs.lib.nixosSystem {
    system = "your-system-string";
    specialArgs = {
     	alice-git = alice-git;
      };
      modules = [
        ./configuration.nix
      ];
    };
  };
}
```

Then, add the package to your `configuration.nix`:
```nix
{ config, lib, pkgs, alice-git, ... }:
{
  environment.systemPackages = [
    # replace "x86_64-linux" with your system string if not on x86_64
    alice-git.packages.x86_64-linux.default
  ];
}
```

## Building `alice`

### Build Dependencies

| Dependency | Notes |
|---|---|
| Flutter SDK ≥ 3.x | Includes Dart SDK |
| Rust toolchain | `cargo`, `rustc` (Rust 1.88+ for ICU timezone mappings) |
| `flutter_rust_bridge_codegen` 2.11.1 | `cargo install flutter_rust_bridge_codegen@2.11.1` |
| Clang / clang++ | C++ compiler for the GTK runner |
| CMake ≥ 3.13 | |
| Ninja | |
| pkg-config | |
| wayland-scanner | |
| GTK 3 dev headers | `libgtk-3-dev` / `gtk3-devel` |
| gtk-layer-shell dev headers | `libgtk-layer-shell-dev` / `gtk-layer-shell-devel` |
| ALSA dev headers and libraries | `libasound2-dev` (Debian/Ubuntu) / `alsa-lib-devel` (Fedora); `alsa-lib` on Arch/Nix. Required by rodio/CPAL for Linux audio output. |
| Standard Wayland and X11 dev libs | libwayland, libxkbcommon, libX11, libepoxy, etc. |

### Building without Nix

Install the dependencies above for your distribution, then:

```bash
# Get Dart/Flutter packages
flutter pub get

# Build the release binary
# CMake will automatically run flutter_rust_bridge_codegen and cargo
flutter build linux --release
```

The built bundle is at `build/linux/x64/release/bundle/alice`.

If CMake has cached a stale compiler path from a previous build, clear the build directory first:

```bash
flutter clean
flutter build linux --release
```

### Building with Nix

The repo provides a Nix flake with a devShell that includes the full toolchain — Flutter, Dart, Rust, Clang, CMake, Ninja, pkg-config, wayland-scanner, `flutter_rust_bridge_codegen`, and all required libraries.

Enter the dev shell:

```bash
nix develop
```

Then build as normal:

```bash
flutter build linux --release
```

Other useful commands inside the shell:

```bash
flutter analyze
flutter clean
cargo test --manifest-path native/Cargo.toml
```

You can also run individual commands without entering the shell interactively:

```bash
nix develop --command flutter build linux --release
```

The Nix package uses `nix/pubspec.lock.json` as its dependency metadata. After changing Flutter dependencies or regenerating `pubspec.lock`, update the JSON copy too (including development dependencies):

```bash
nix run nixpkgs#yq-go -- -o=json pubspec.lock > nix/pubspec.lock.json
```

To build a Nix package directly:

```bash
nix build .#alicebar
./result/bin/alicebar
```

## Configuration
Many settings are configurable by a `config.yaml` file, located at `$XDG_CONFIG_HOME/alice/config.yaml`. On first run, if the file doesn't exist, a default with comments explaining all the fields will be placed there. `config.yaml` allows for things like theming, time zones, and configuring data providers.

**An abbreviated version of the default `config.yaml`:**
```yaml
theme:
  # One of: system, light, dark
  mode: system

  # Accent color used throughout the bar and panels.
  # Format: #RRGGBB
  accent: "#4C956C"

  # Whether the outer top bar shell should omit its background and border.
  transparent_top_bar: false

  # Render Alice-owned icons in the Phosphor duotone style. Default: true
  use_duotone_icons: true

  # Use the accent color for duotone icon secondary layers. Default: true
  use_accent_on_icons: true

  # Gap in pixels between the bottom of the bar and the top of panel windows.
  # Default: 8
  panel_top_gap_px: 8

battery:
  # Enabled by default. Set false to hide the battery metric.
  enable: true
  # Optional sysfs device name (for example BAT0). Omit to auto-detect the
  # first /sys/class/power_supply entry whose type is Battery.
  # device_name: BAT0

tray:
  # Once this many tray items are visible, the remainder are collapsed into an
  # overflow panel. The bar shows N-1 items and an overflow toggle.
  max_visible_items: 5

clock:
  # Optional label for the local time zone shown in the bar and clock panel.
  # local_time_zone_label: EST

  # Additional time zones shown in the clock panel.
  additional_time_zones:
    # Pick exactly one: offset_hours, tz_name, or tz_abbrev_name.
    # label overrides the default abbreviation shown in the UI.
    - tz_name: UTC
    - tz_name: Australia/Sydney
    # Example using a timezone abbreviation.
    # - tz_abbrev_name: AEST

power:
  # Commands are delegated to the shell and may be customized by the user.
  lock: "loginctl lock-session"
  lock_and_suspend: "loginctl lock-session && systemctl suspend"
  restart: "systemctl reboot"
  poweroff: "systemctl poweroff"
```

### Notification sounds

New external notifications and internal calendar reminders play a short embedded chime by default, independently of whether floating popups are enabled. Add this optional section to `config.yaml`:
```yaml
notifications:
  sound:
    enable: true
    volume: 50
    # Optional absolute local audio path; omit for the bundled chime.
    # file: /home/alice/sounds/notification.wav
```

Volume is an integer from **0 through 100**, applied as playback gain (`volume / 100`) without changing the system mixer. Supported containers/codecs for notification sounds include: FLAC, MP3, MP4, Vorbis, and WAV. Custom notification sound `file:` paths must be nonempty, absolute paths. 

A few implementation notes:
- If any sound settings are invalid, audio output will be disabled.
- Replacements of retained notifications are silent.
- A boolean `suppress-sound: true` sender hint silences receipt.
- Sender-selected sound files/names are ignored.
- Snapshot refreshes, read changes, dismissals, opening the panel, and popup visibility changes never play sounds.

### Calendar

The clock panel can display your Calendar events for any selected day, from both official Google Calendar and `.ics` file sources. This is opt-in and requires a Google Cloud OAuth 2.0 credential.

**1. Create a Google Cloud credential**

- Go to the [Google Cloud Console](https://console.cloud.google.com/) and create a project (or select an existing one).
- Enable the **Google Calendar API** for the project: *APIs & Services → Enable APIs & Services → search "Google Calendar API" → Enable*.
- Create an OAuth 2.0 credential: *APIs & Services → Credentials → Create Credentials → OAuth client ID*.
  - Application type: **TVs and Limited Input Devices** — this is the correct type for the device authorization grant (RFC 8628) that Alice uses. "Desktop app" and "Web application" types use a different OAuth flow and will produce an `invalid_client: Invalid client type` error.
  - Copy the **Client ID** and **Client Secret**.

**2. Add the credential to `config.yaml`**

Add the following section to `$XDG_CONFIG_HOME/alice/config.yaml`:
```yaml
calendar:
  calendars:
    - id: work
      type: google
      google_client_id: "YOUR_CLIENT_ID.apps.googleusercontent.com"
      google_client_secret: "YOUR_CLIENT_SECRET"
      # Optional; defaults to 600 seconds.
      # poll_interval_secs: 600
    - id: holidays
      type: ics
      # Set exactly one of path or an HTTP(S) URL.
      url: "https://example.com/holidays.ics"
      # Optional #RRGGBB; ICS events use red when omitted.
      # color: "#E53935"
      # Default: true. Creates 30-, 10-, and 2-minute event reminders.
      # notify_for_events: true
```

Each source ID must be unique. The former `calendar.google_client_id` and
`calendar.google_client_secret` layout is no longer supported; move those
credentials into a `type: google` item under `calendar.calendars`.

**3. Authorise on first run**

The first time you open the clock panel after adding credentials, an authorisation card will appear in place of the events list. It shows:

- A URL — open it in any browser (it's the standard `accounts.google.com/device` flow).
- A short code — enter it when prompted.

After you approve access in the browser, close and reopen the clock panel. Events for the selected day will appear. The token is cached at `$XDG_CONFIG_HOME/alice/calendar_token.json` and refreshed automatically, so you only need to do this once.

**Permissions**

Alice requests the `calendar.readonly` scope — read-only access to your calendar events. No data leaves your machine except for the OAuth token exchange with Google's servers.

### CalDAV tasks (Vikunja)

Alice can optionally synchronize tasks from one CalDAV account. Vikunja projects are exposed as CalDAV collections and can be selected with an explicit href allowlist. When this section is absent or invalid, no CalDAV network service is started and the task module is omitted.

1. In Vikunja, open **Settings → API Tokens** and create a dedicated token for Alice. Do not reuse an administrator or general-purpose token.
2. Use the Vikunja CalDAV principal URL for your user, normally: `https://vikunja.example.com/dav/principals/USERNAME/`. Alice follows `current-user-principal` and `calendar-home-set` discovery from this URL.
3. Add only the project collection hrefs Alice may read and update. Vikunja exposes its calendar home at `/dav/projects/` and each project collection at `/dav/projects/PROJECT_ID`. Do not allowlist the `/dav/projects/` home itself.

```yaml
caldav:
  principal_url: "https://vikunja.example.com/dav/principals/USERNAME/"
  # DANGEROUS: permits cleartext credentials; false by default.
  allow_http: false
  username: "USERNAME"
  token: "YOUR_DEDICATED_TOKEN"
  collection_hrefs:
    - "/dav/projects/PROJECT_ID"
  # Default: 60; minimum: 1.
  poll_interval_secs: 60
  # Optional PEM CA certificate, added alongside system trust roots.
  # ca_certificate_path: "/etc/alice/vikunja-ca.pem"
```

The token is stored inline, so restrict the configuration to your account:

```bash
chmod 600 "$XDG_CONFIG_HOME/alice/config.yaml"
```

HTTPS is required by default. Cleartext `http://` URLs are accepted only when `caldav.allow_http: true`; this sends the username and token without transport encryption and should be limited to trusted test networks. For HTTPS, TLS certificate and hostname verification cannot be disabled. A custom CA is additive to system trust roots. Authenticated redirects and collection hrefs that change scheme, host, or effective port are always rejected. Tokens and Authorization headers are redacted from logs and are never returned to Flutter or written to the CalDAV cache.

Alice discovers projects with `PROPFIND /dav/projects` and then synchronizes VTODO resources from each explicitly allowlisted `/dav/projects/PROJECT_ID` collection. Task GET/PUT requests use the resource href returned by Vikunja. A trailing slash on a configured project href is accepted even when Vikunja advertises the same collection without one.

The task panel combines active overdue tasks into one **Overdue** section, sorted by priority and title. Checkbox outlines match the named priority colors; only the checkbox changes completion. Click a title/project area or its chevron to expand one task at a time, including completed-today tasks. Click unused space in an expanded row to collapse it. Small pencil icons mark the editable title, priority, and due date; clicking a pencil opens that field's editor. Expansion smoothly resizes the row and fades in the editing affordances, respecting reduced-motion settings. Click the expanded title to edit: Enter or focus loss saves a nonblank change, Escape cancels, and failed drafts remain available while the panel is open. The compact priority dropdown saves a changed selection immediately. Click the expanded calendar icon or due-date label to choose a calendar date (today for an undated task); cancellation or unchanged values do not save, and dates cannot be cleared. Confirmed server snapshots update labels, colors, sorting, and counts; field edits are not optimistic.

**Reschedule Overdue Tasks** captures today's local date and the current overdue active task set, then saves sequentially with progress feedback. Undated, today, future, completed, and cancelled tasks are excluded. Tasks no longer eligible when reached are skipped, and new arrivals wait for the next click. Successful writes are retained even if other tasks fail; the result reports succeeded/failed/skipped counts and remaining overdue tasks can be retried. Existing due times/timezones are preserved by the same native date-edit path. Other task controls remain usable except while that task has a pending save; duplicate bulk activation is disabled.

Alice performs an immediate startup sync, polls every 60 seconds by default, and refreshes when the task panel opens or its refresh button is used. Its versioned cache is `$XDG_CACHE_HOME/alice/caldav-v1.json` (falling back to `~/.cache/alice/caldav-v1.json`) and is written atomically with mode `0600`. Cached tasks remain visible as stale if the server is unavailable.

This integration reads VTODO tasks and permits completion/un-completion and field-scoped title, priority, and due-date edits of existing tasks. It does not create or delete tasks. Writes use ETags and retry one conflict against the latest resource, preserving unrelated calendar content. Alice targets the unique recurrence master (without RECURRENCE-ID), preserves detached exceptions, and rejects resources without a unique master. Priority edits write 1, 2, 3, 5, or 9; untouched raw priorities remain unchanged. Titles use iCalendar escaping and Unicode-safe folding. Due-date selections mean machine-local calendar dates: DATE values remain DATE; undated tasks receive DATE values; timed tasks retain their clock time and UTC, named-zone, or floating representation. Alice may change the represented calendar day to display the selected local day. Unsupported zones, DST gaps, impossible local dates, and incompatible DTSTART types/order fail safely without changing DTSTART. Overlaps retain the original offset when possible, otherwise the earlier valid instant. Recurrence rules, alarms, timezone components, and detached exceptions are not rescheduled individually. VEVENT resources are cached for an approximately three-month past/future window, including recurrence and timezone metadata, but events are not shown and recurring occurrences are not expanded in this release. The existing Google Calendar integration remains separate.

## Etymology
The project name "alice" is named after a *fantastic* cocktail bar in Cheongdam-dong, Seoul, South Korea called "Alice Cheongdam". I needed a name for a bar, and the name "alice" is an homage. If you're ever in Seoul, you should visit.
