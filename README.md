# Moz

A native Spotify client for OS X 10.9 Mavericks, written in Objective-C and AppKit. It plays the music itself, without the official app or a web browser. Named after Mozart.

![Moz playing a song](Resources/screenshot.png)

*This picture is from a newer Mac, as the tests run on one, and shows made-up music. On Mavericks, the controls look like Mavericks.*

- Your songs, albums, artists, podcasts and playlists, which show up at once as they are kept on disk
- Search, recently played, your favorites, and pages for artists, albums and podcasts
- Gapless playback, Up Next, shuffle and repeat, and equal volume for all songs
- Make, rename and delete playlists, and drag songs onto them
- Media keys, the Dock menu, notifications, full screen, and most things with the keyboard
- Small and quick: one program without a web view, Electron, or any framework that is not part of OS X

You need an Intel Mac with OS X 10.9 or later, and **Spotify Premium**.

## Set up

Moz opens its preferences the first time.

**1. Your account**

1. Create an app in the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard). Choose "Web API", and add this redirect URI exactly: `http://127.0.0.1:8888/login`
2. Paste the Client ID of that app into Moz, and click "Sign In".
3. If the Safari of Mavericks cannot show the page of Spotify, click "Copy Link" instead, and open the link in the browser of a newer computer or a phone. It ends at a page that does not load. Paste the address of that page into Moz, and click "Continue".

**2. Playback**

Music plays through [Spotify Soloist](https://developer.spotify.com/documentation/soloist), a player made by Spotify. There is none for old Macs, so Moz runs the one for Linux in a small virtual machine. You never see that machine: it starts and stops together with Moz.

1. Click "Get API Key" in the Playback preferences, and create a key on that page. It is not the Client ID. Do not share it with anybody.
2. Paste it, and click "Set Up Playback". Moz downloads [VirtualBox](https://www.virtualbox.org) and Soloist, about 110 MB. Your Mac asks for your password once, as VirtualBox installs drivers. If you have VirtualBox already, Moz uses that.
3. Open Spotify on your phone in the same network, and choose "Moz" as the device to play on. This connects Soloist to your account, and is only needed once.

If you have used an earlier version of Moz, it takes over your key and login by itself.

Music can play about half a minute after you open Moz. Every version of Soloist stops working after 90 days, and Moz then gets the next one by itself.

### What runs in the background

| | |
| --- | --- |
| Memory | 256 MB for the Linux, and what VirtualBox needs itself |
| Processor | One core at most |
| Disk | About 90 MB in the app, and up to 4 GB in `~/Library/Application Support/Moz/Machine`, of which 1 GB is for songs |
| Network | The Linux appears as another device called "moz" in your home network, so that phones find it. Only your Mac can control it |

The machine does not show up in the window of VirtualBox, and leaves your own machines alone. Moz only installs VirtualBox 5.1.38, the last version for Mavericks, on macOS 10.12 and older. On newer ones, install a current VirtualBox first; nobody has tried that yet.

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
| ⌘[ and ⌘] | Back and forward |

## If something does not work

"Save Report" in the Playback preferences writes `moz-status.txt` to your Desktop. It tells what Moz and Soloist said to each other lately, and how the virtual machine is doing. It leaves out keys, tokens and names, but look at it before you send it to anybody.

If no phone finds "Moz", your network may keep devices apart, as guest networks do.

Moz keeps everything in `~/Library/Application Support/Moz`. Your sign-in is in `account.json` there, which only your user can read. To start over, quit Moz, wait ten seconds, and delete that folder. To remove VirtualBox, too, use the uninstaller in [its disk image](https://download.virtualbox.org/virtualbox/5.1.38/VirtualBox-5.1.38-122592-OSX.dmg).

What Moz cannot do: local files, downloads, and lyrics. Spotify limits how many requests a Client ID can make, so very large libraries take a while the first time.

## Build

```bash
sudo Machine/build.sh
```

```bash
Scripts/build.sh
```

The first makes `build/moz-linux.iso`, the Linux for Soloist, and only runs on Debian or Ubuntu; the script tells what it needs. The second makes `build/Moz.app` on Linux or a Mac. It needs clang, lld, llvm, make, python3, curl and xz. The first time it downloads the SDKs of OS X 10.9 and 11.3 from a [collection on GitHub](https://github.com/phracker/MacOSX-SDKs); set `MAVERICKS_SDK` and `NEWER_SDK` to use your own.

The app is compiled and linked with the 10.9 SDK itself, so anything newer is an error and not a crash on your Mac.

| | |
| --- | --- |
| `Source/Core` | The Web API, signing in, the library and its caches, covers |
| `Source/Player` | The queue, and controlling Soloist |
| `Source/UI` | Everything you see |
| `Machine` | The Linux that runs Soloist, and the scripts that run it in VirtualBox |

Moz has its own HTTPS, with curl and Mbed TLS, as the one in Mavericks is too old for many servers by now.

To test on a Mac, run `Scripts/build.sh --tests` and then `Tests/run.sh`. This uses `Tests/mock.py` in place of Spotify, and stand-ins for VirtualBox and Linux. `Machine/test.sh` starts the real Linux and Soloist in QEMU. GitHub does the same for every change, with an Intel Mac with macOS 15, as there are no older ones to rent.

## License

[MIT](LICENSE). The app includes the licenses of the libraries in it. Moz is not made or endorsed by Spotify, and does not contain Soloist. The Linux in it consists of packages of Debian with licenses of their own.
