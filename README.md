# Moz

A native Spotify client for OS X 10.9 Mavericks, written in Objective-C and AppKit. It plays the music itself, without the official app or a web browser. Named after Mozart.

![Moz playing a song](Resources/screenshot.png)

![Cover Flow above the songs](Resources/cover-flow.png)

*These pictures are from a newer Mac, as the tests run on one, and show made-up music. On Mavericks, the controls look like Mavericks.*

- Your songs, albums, artists, podcasts and playlists, which show up at once as they are kept on disk
- Views as in iTunes: list, album list, grid and Cover Flow, and a column browser for artists and albums
- Search, recently played, your favorites, and pages for artists, albums and podcasts
- The cover of the current song at the bottom of the sidebar
- A display like in iTunes 10, with a visualizer that follows the music
- Gapless playback, Up Next, shuffle and repeat (at the bottom left), and equal volume for all songs
- Make, rename and delete playlists, and drag songs onto them
- Media keys, the Dock menu, notifications, full screen, and most things with the keyboard
- Small and quick: one program without a web view, Electron, or any framework that is not part of OS X

You need an Intel Mac with OS X 10.9 or later, and **Spotify Premium**.

## Install

1. Download the file that ends with `.dmg` from the [latest release](https://github.com/harryfornasier/Moz/releases/latest), about 185 MB. The other files there are source code, and not the app.
2. Double-click it, and drag Moz onto the Applications folder next to it. Then open Moz from your Applications folder, and not from the window of the download.
3. Moz is not signed, so OS X may refuse to open it. If so, click it with the Control key held down, choose "Open", and confirm. This is only needed once.

Moz then opens its preferences, where you set up two things.

**1. Your account**

1. Create an app in the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard). Choose "Web API", and add this redirect URI exactly: `http://127.0.0.1:8888/login`
2. Paste the Client ID of that app into Moz, and click "Sign In".
3. If the Safari of Mavericks cannot show the page of Spotify, click "Copy Link" instead, and open the link in the browser of a newer computer or a phone. It ends at a page that does not load. Paste the address of that page into Moz, and click "Continue".

**2. Playback**

1. Click "Get API Key" in the Playback preferences, and create a key on that page. It is not the Client ID. Do not share it with anybody.
2. Paste it, and click "Set Up Playback". Moz installs [VirtualBox](https://www.virtualbox.org), which comes with it, and downloads Soloist, about 15 MB. Your Mac asks for your password once, as VirtualBox has drivers. If you have VirtualBox already, Moz uses that.
3. Open Spotify on your phone in the same network, and choose "Moz" as the device to play on. This connects Soloist to your account, and is only needed once.

If you have used an earlier version of Moz, it takes over your key and login by itself.

Music can play about half a minute after you open Moz. Every version of Soloist stops working after 90 days, and Moz then gets the next one by itself.

## Keyboard

| | |
| --- | --- |
| Space, or ⌘P | Play or pause |
| ⌘→ and ⌘← | Next and previous |
| ⌘↑ and ⌘↓ | Volume |
| ⌘L | Go to the current song |
| ⌥⌘U | Up Next |
| ⌘F | Search; a pasted link to Spotify opens |
| ⌘1 to ⌘4 | Songs, Albums, Artists, Podcasts |
| ⌥⌘1 to ⌥⌘4 | As list, album list, grid, Cover Flow |
| ⌘B | Column browser |
| ⌘G | Show or hide the cover of the current song |
| ⌘T | Show or hide the visualizer |
| ← and → in Cover Flow | Previous and next cover; Return plays or opens it |
| ⌘[ and ⌘] | Back and forward |

## If something does not work

"Save Report" in the Playback preferences writes `moz-status.txt` to your Desktop. It tells what Moz and Soloist said to each other lately, and how the virtual machine is doing. It leaves out keys, tokens and names, but look at it before you send it to anybody.

If no phone finds "Moz", your network may keep devices apart, as guest networks do.

Moz keeps everything in `~/Library/Application Support/Moz`. Your sign-in is in `account.json` there, which only your user can read. To start over, quit Moz, wait ten seconds, and delete that folder. To remove VirtualBox, too, use the uninstaller in [its disk image](https://download.virtualbox.org/virtualbox/5.1.38/VirtualBox-5.1.38-122592-OSX.dmg).

What Moz cannot do: local files, downloads, and lyrics. Spotify limits how many requests a Client ID can make, so very large libraries take a while the first time.

## How it works

Spotify has a player for other apps to use, [Soloist](https://developer.spotify.com/documentation/soloist), but not for old Macs. So Moz runs the one for Linux in a small virtual machine. You never see that machine: it starts and stops together with Moz.

```
 Your Mac
+------------------------------------------------------------------+
|  Moz.app                          VirtualBox, without a window   |
|  +----------------------+         +---------------------------+  |
|  | Library, search,     | play,   | Small Linux               |  |
|  | playlists, queue     | seek... |   Soloist, made by Spotify|--+--> songs from Spotify
|  |                      |-------->|   sends the sound to your |  |
|  |                      |<--------|   Mac's speakers          |  |
|  +----------------------+ status  +---------------------------+  |
+------------|-----------------------------------------------------+
             +--> Web API of Spotify: your library and search
```

- **Moz** is an ordinary Mac app. It gets your library from the Web API of Spotify, keeps the queue, and tells Soloist what to play over a WebSocket.
- **The Linux** comes with Moz as a CD image. It is made of a few packages of Debian, and only runs Soloist. What it has to remember, such as your key and login, is on a virtual disk.
- **Soloist** does not come with Moz. The Linux downloads it from Spotify when you set up playback, and again when a version expires.
- **A script in Moz** makes the machine, starts it, follows your Mac from one network to another, and turns the machine off when Moz ends, even after a crash.

The Linux has two network cards. One is in your home network, so that phones find "Moz" as a device. The other only reaches your Mac, which controls Soloist through it. While the visualizer is on, the Linux also sends a copy of the sound to your Mac there, and Moz turns it into the bars.

| | |
| --- | --- |
| Memory | 256 MB for the Linux, and what VirtualBox needs itself |
| Processor | One core at most |
| Disk | About 185 MB for the app, about as much for VirtualBox, and up to 4 GB in `~/Library/Application Support/Moz/Machine`, of which 1 GB is for songs |
| Network | The Linux appears as another device called "moz" in your home network, so that phones find it. Only your Mac can control it |

The machine does not show up in the window of VirtualBox, and leaves your own machines alone. Moz only installs VirtualBox 5.1.38, the last version for Mavericks, on macOS 10.12 and older. On newer ones, install a current VirtualBox first; nobody has tried that yet.

## Build

All of this works on Debian or Ubuntu, without a Mac. GitHub uses Ubuntu 24.04.

**1. Get the tools and the source**

```bash
sudo apt-get install -y git clang lld llvm make python3 curl xz-utils kmod cpio mmdebstrap debian-archive-keyring squashfs-tools xorriso isolinux syslinux-common
```

```bash
git clone https://github.com/harryfornasier/Moz.git
```

```bash
cd Moz
```

**2. Build the Linux for Soloist**

```bash
sudo Machine/build.sh
```

This makes `build/moz-linux.iso` in a few minutes. It needs root to install packages into a folder in `build`. You only have to do it again when something in `Machine` changes.

**3. Build the app**

`sudo` made the folder `build`, so take it over first:

```bash
sudo chown "$USER" build build/downloads
```

```bash
Scripts/build.sh
```

This makes `build/Moz.app`, and `build/Moz.tar.gz` to copy to your Mac. On a recent Mac, `Scripts/installer.sh` then makes the disk image `build/Moz.dmg`; GitHub does that for every change. The first time, it downloads the SDKs of OS X 10.9 and 11.3 from a [collection on GitHub](https://github.com/phracker/MacOSX-SDKs). Set `MAVERICKS_SDK` and `NEWER_SDK` to use your own.

The third step also works on a newer Mac, with `build/moz-linux.iso` from a Linux computer.

### About the source

The app is compiled and linked with the 10.9 SDK itself, so anything newer is an error and not a crash on your Mac.

| | |
| --- | --- |
| `Source/Core` | The Web API, signing in, the library and its caches, covers |
| `Source/Player` | The queue, and controlling Soloist |
| `Source/UI` | Everything you see |
| `Machine` | The Linux that runs Soloist, and the scripts that run it in VirtualBox |

Moz has its own HTTPS, with curl and Mbed TLS, as the one in Mavericks is too old for many servers by now.

### Tests

To test on a Mac, run `Scripts/build.sh --tests` and then `Tests/run.sh`. This uses `Tests/mock.py` in place of Spotify, and stand-ins for VirtualBox and Linux. `Machine/test.sh` starts the real Linux and Soloist in QEMU, and needs `qemu-system-x86`, `qemu-utils` and `uuid-runtime`. GitHub does the same for every change, with an Intel Mac with macOS 15, as there are no older ones to rent.

## License

[MIT](LICENSE). The app includes the licenses of the libraries in it. Moz is not made or endorsed by Spotify, and does not contain Soloist. The Linux in it consists of packages of Debian with licenses of their own, see [Machine/Linux.txt](Machine/Linux.txt), which also tells where to get their source code. The app also contains the installer of VirtualBox 5.1.38, with the GNU GPL version 2. If you pass Moz on, include the source code of VirtualBox, see [Machine/VirtualBox.txt](Machine/VirtualBox.txt).
