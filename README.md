<p align="center"><img src="assets/logo.png" width="128" alt="PortWatch logo"></p>

# PortWatch

A macOS menu bar app that shows which local ports are in use, and by what.

The menu bar shows how many dev ports are listening. Click it for the list.

<p align="center"><img src="assets/screenshot.png" width="480" alt="The PortWatch menu: a card of dev ports with CPU and memory, and a second card for apps and system ports"></p>

## What it shows

Each row has the port, what owns it, and its CPU and memory use.

- **Processes** are named by the folder they run from, such as `myapp/server`.
- **Docker containers** are named by container, such as `myapp-postgres-1`. This also works with OrbStack.
- **LAN** marks a port that listens on all network interfaces, so other devices can reach it.
- **Apps and system** is a collapsed section for everything else: installed apps, system services, and ports macOS assigned on its own.

## What you can do

- Open `localhost:<port>` in your browser.
- Stop the process, or the container, that owns a dev port.
- Right-click a row to copy the address, show its folder in Finder, or force stop it.
- **Copy as Markdown** copies the list as a table you can paste into a chat or an issue.
- **Launch at login** keeps it in the menu bar.

## Install

Requires macOS 13 or later and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/cobosd/PortWatch.git
cd PortWatch
./build.sh --install
```

This builds `PortWatch.app`, copies it to `/Applications` and launches it. Run `./build.sh` alone to build into `./build` without installing.

## How a port counts as "dev"

A listening TCP port is a dev port when any of these is true:

- Its process runs from a working folder, not from `/`, `/Applications`, `/System`, `/Library`, `/usr` or `~/Library`.
- Its process is a known service: Postgres, Redis, MySQL, MongoDB, nginx and similar.
- A Docker container publishes it.

Ports from 49152 up are left out of the dev list, because macOS assigns those automatically.

PortWatch only sees processes owned by your user. It reads ports with `lsof`, CPU and memory with `ps`, and container names and usage with `docker ps` and `docker stats`.

## Command line

The app binary can also print the current ports and exit:

```sh
/Applications/PortWatch.app/Contents/MacOS/PortWatch --list
/Applications/PortWatch.app/Contents/MacOS/PortWatch --markdown
```

## Design

The menu is set in one monospaced typeface, with bordered cards, dotted shadows and one orange accent. It follows light and dark mode.

The typeface is [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono), bundled under the SIL Open Font License (`Resources/Fonts/OFL.txt`).

To render the menu to an image without opening it:

```sh
/Applications/PortWatch.app/Contents/MacOS/PortWatch --snapshot menu.png --demo
```

`--demo` uses made-up ports; leave it out to render your own. Add `--dark` for dark mode.

## Logo

`scripts/make_icon.py` draws the app icon and the menu bar glyph:

```sh
uv run --with pillow python scripts/make_icon.py
```
