<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:990011,100:ff7055&height=180&section=header&text=YT%20Downloader&fontColor=ffffff&fontSize=48" alt="YT Downloader" width="100%">

![Windows](https://img.shields.io/badge/Windows-c1121f?style=for-the-badge)
![PowerShell](https://img.shields.io/badge/PowerShell-c1121f?style=for-the-badge&logo=powershell&logoColor=white)
![Size](https://img.shields.io/badge/Size-~120_KB-c1121f?style=for-the-badge)
![License](https://img.shields.io/badge/License-MIT-c1121f?style=for-the-badge)

<img src="Screenshots/front-page.png" alt="Home screen" width="800">

</div>

# YT Downloader

> **Tiny app: about 120 KB.** No installer. Extract and run.

Built by **Wimukthi**.

A terminal video and audio downloader for Windows, written in PowerShell on top of [yt-dlp](https://github.com/yt-dlp/yt-dlp).

> **Status:** early release. Please report problems in Issues.

## Features
- Best-quality video or 320 kbps MP3
- Playlists with three parallel downloads, pause, resume and retry
- Search, batch links, clipboard detection, playlist watching, scheduling
- Section trimming, smart folders, watched marker, internet drop recovery
- Mouse support, red/blue/green themes, data usage tracking

## Size
| Package | Purpose | Download size |
|---|---|---|
| This app | Interface and download manager | ~120 KB (unzipped) |
| yt-dlp | Downloads video and audio | ~23 MB |
| FFmpeg | Merging, MP3 and trimming | ~200-250 MB |
| Deno | Helps yt-dlp with YouTube | ~42 MB |

First-time setup downloads about 265-320 MB if all three tools are missing, and they need more space once extracted. Sizes checked December 2026.

## Requirements
- Windows 10 or 11 with Windows PowerShell 5.1
- yt-dlp, FFmpeg and Deno (the app offers to install missing ones)
- A [Nerd Font](https://www.nerdfonts.com/) selected in your terminal, for the icons

## Install
1. Download the latest zip from **Releases** and extract it.
2. Run `Start-YT-DLP-Downloader.bat`.
3. Optional: run `Create-Desktop-Shortcut.bat`.

## Keys
| Key | Action |
|---|---|
| `a` | Add a link |
| `f` `b` `w` | Search, batch file, watch a playlist |
| `p` `x` `h` | Pause, stop, pause all |
| `r` `s` `e` | In Waiting: resume, resume all, retry failed |
| `1`-`6` | Switch screens |
| `q` | Quit |

Playlists are capped at 1080p by default; change this in Settings (`x`).

## Tests
`Invoke-Pester .\tests` (written for Pester 3.4).

## Responsible use
Download only content you own or have permission to save, and follow the terms of the site you use. This project is not affiliated with YouTube or Google.

## Credits
The app is by Wimukthi. It relies on these projects, which belong to their own authors and are not bundled:

| Project | Used for | License |
|---|---|---|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Downloading | Unlicense |
| [FFmpeg](https://ffmpeg.org/) | Media processing | LGPL/GPL (depends on build) |
| [FFmpeg builds by Gyan](https://www.gyan.dev/ffmpeg/builds/) and [yt-dlp](https://github.com/yt-dlp/FFmpeg-Builds) | Windows packages | GPL |
| [Deno](https://github.com/denoland/deno) | JavaScript runtime | MIT |
| [Nerd Fonts](https://github.com/ryanoasis/nerd-fonts) | Icons (installed by the user) | Various |

Developed with AI assistance (Claude).

Early interface ideas were inspired by [tdl-next](https://github.com/beautifulrem/tdl-next).


## License
The app's own code is released under the MIT License. See `LICENSE`. Third-party tools keep their own licenses.
