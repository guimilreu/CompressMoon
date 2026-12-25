<p align="center">
  <img src="docs/icon.png" width="128" alt="">
</p>

<h1 align="center">CompressMoon</h1>

<p align="center">A Mac app that makes videos, pictures and sound smaller, and stops before you would notice.</p>

![Four files made smaller: a small bright moon inside the outline of the big one it was, and "26.5 MB smaller"](docs/done.png)

**No quality slider. It measures what your eyes would see, and picks the smallest file that still looks the same.**

## What you can do

| | |
| --- | --- |
| ![](docs/welcome.png) | ![](docs/compare.png) |
| **Drop your files on a moon.** The smaller the moon, the smaller they get. Videos, pictures, sound and whole folders work. | **See it before you trust it.** Before and after open at the part that changed the most, not at a flattering one. |
| ![](docs/working.png) | ![](docs/settings.png) |
| **Watch them shrink.** The moon lights up as the work goes on. Its size is how much is left of your files. | **Say where it has to open, and in what size.** On everything or only on newer devices, and under 10, 25 or 100 MB for a chat or an email. |

- **Every file gets its own setting.** CompressMoon compresses a few parts, compares them with the original using [VMAF](https://github.com/Netflix/vmaf) for video and [SSIMULACRA 2](https://github.com/cloudinary/ssimulacra2) for pictures, and tries again until it's just right.
- **It never gives you a bigger file,** unless you ask for a format. When nothing smaller keeps the look, your file stays as it is, and the app says so.
- **It converts too.** Pick JPEG, PNG, HEIC or AVIF for pictures, and H.264, HEVC or AV1 for videos, and files always come out that way. A video that only needs a new container, such as MKV to MP4, is copied in a moment with nothing lost.
- **It doesn't wear files out.** What it already compressed is left alone, so quality isn't lost a second time.
- **Your originals are safe.** New files are saved next to them, with `-small` in the name. If you prefer to replace, the originals go to the Trash.
- **Change your mind.** In before and after, pick another look and only that file is done again.

| Look | |
| --- | --- |
| **Identical** | You can't tell them apart, even when flipping between the two |
| **Looks the same** | No difference side by side |
| **Smallest** | Small differences if you look for them |

| Shortcut | |
| --- | --- |
| ⌘O | Choose files |
| ⌘V | Paste copied files |
| ⌘1, ⌘2, ⌘3 | Identical, looks the same, smallest |
| ⌘K | Clear what is finished |
| ⌘, | Settings |

## Install

You need macOS 15 or later and a Mac with Apple silicon.

### Ready-made app

1. Download `CompressMoon.zip` from [Releases](https://github.com/guimilreu/CompressMoon/releases) and drag the app to your Applications folder.
2. Open the app. It isn't signed with a paid Apple certificate, so macOS blocks it the first time. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

### Build it yourself

You need Xcode 26 or later. The first build also builds the video tools, which takes a few minutes.

```bash
brew install cmake meson ninja pkgconf
git clone https://github.com/guimilreu/CompressMoon.git
cd CompressMoon
scripts/build-app.sh
open build/CompressMoon.app
```

## Privacy

Everything happens on your Mac. The app never uses the internet, doesn't collect anything and has no account.

Information inside of the files, such as the date and the place of a photo, goes along to the new ones.

## Known limits

- Measuring takes time. A video is compressed in parts before it's compressed whole, so **Smaller** is slower than an app with a fixed quality. **Fast** uses the video chip of the Mac, for bigger files.
- Sound isn't measured. It goes to AAC at a rate that listening tests find transparent, and files that are already near it are left alone.
- A video keeps one video and one sound track. Subtitles and other tracks stay only in the original.
- Animated GIFs, pictures with many pages and RAW photos with their editing room are not for this app yet.
- WebP can be read, not written. Videos always come out as MP4, and HDR ones don't go to H.264.

## What comes next

Animated GIFs, WebP, and cutting a video before compressing it. Tell us what you miss the most in an [issue](https://github.com/guimilreu/CompressMoon/issues).

## Development

| File | What's inside |
| --- | --- |
| `Sources/MoonCore` | Everything without a screen: measuring, and compressing pictures, videos and sound. |
| `Sources/MoonCore/Score.swift` | SSIMULACRA 2 in Swift, which says how close two pictures look. |
| `Sources/CompressMoon/Shelf.swift` | The files, their queue and where the new ones go. |
| `Sources/CompressMoon/Moon.swift` | The moon in the dots. |
| `Sources/moon` | The same engine as a command line tool. |
| `scripts/build-tools.sh` | Builds a small ffmpeg from pinned sources. |

The Swift code has no external dependencies. The app runs ffmpeg as a separate program.

```bash
swift test                                      # the score, real files, and the real window
swift run -c release moon --look same photo.png # from the command line
```

The tests need ffmpeg, from `scripts/build-tools.sh` in your `PATH` or from Homebrew.

To ask for something or report a problem, open an [issue](https://github.com/guimilreu/CompressMoon/issues).

## License

The code of CompressMoon is under the [MIT](LICENSE) license.

The app comes with [ffmpeg](https://ffmpeg.org), [x264](https://www.videolan.org/developers/x264.html) and [x265](https://www.x265.org), under the GPL, and with SVT-AV1, dav1d and VMAF, under BSD licenses. Their source goes with each release, and their licenses are inside of the app. The picture score is a port of [SSIMULACRA 2](https://github.com/cloudinary/ssimulacra2), and the test pictures are from [rust-av/ssimulacra2](https://github.com/rust-av/ssimulacra2), both under BSD licenses.
