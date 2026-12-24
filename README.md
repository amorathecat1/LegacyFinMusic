# LegacyFinMusic

A native Jellyfin music client for ARMv7 iPhones and iPads running iOS 8.0 or iOS 9.x. It uses UIKit and AVPlayer. It is an independent project inspired by [Finamp](https://github.com/finamp-app/finamp).

Browse cover art in the album grid or scroll through the track list. The mini-player keeps playback controls available while browsing, and a landscape iPad can show Now Playing next to the library. Tap a track to play it and queue the remaining loaded tracks. Supported audio containers are streamed directly when possible. Jellyfin transcodes other tracks to AAC over HLS. Now Playing includes previous, next, pause, and seeking when the stream is seekable. It is set up for background playback and system media controls.

Search by track title or artist from **Tracks**. Tap a matching artist or a linked artist name in **Now Playing** to open their tracks.

Use **Shuffle All** to shuffle the entire music library or **Shuffle Album** to shuffle one album. In **Now Playing**, Shuffle changes the queue without interrupting the current track. Repeat cycles through **Off**, **All**, and **One**.

Tap the bitrate button in **Now Playing** to choose an AAC transcoding target from 96 to 320 kbps. The default is 192 kbps. The saved setting applies to new transcoded streams. Direct play uses the original file.

The app remembers the server address and username on the device. It stores the session token in the device’s Keychain so you stay signed in after reopening the app. Your password is never saved. Signing out clears the saved session from the device. HTTPS uses the device's certificate validation. An explicitly entered HTTP address is intended for a trusted local network.

## Build on GitHub

Open **Actions → Build legacy IPA → Run workflow**, choose the main branch, and open the run once it finishes. Download the **LegacyFinMusic-armv7** artifact and extract the IPA. Pushes also run the workflow.

The workflow uses a Linux runner, a pinned ARMv7 cross-toolchain, and the Theos iPhoneOS 12.4 SDK. It checks the executable for ARMv7, an iOS 8.0 deployment target, and a legacy ad-hoc signature with sealed bundle resources. Use a compatible jailbroken IPA installation method, such as the one already used for NineFin.

For a local build on 64-bit Linux with Bash, curl, Python 3, tar, xz, zip, and unzip, run `bash scripts/build-ipa.sh`. The script downloads and verifies the toolchain and SDK archives. The IPA is written to `packages/`.

The bundle signing and verification follow the [EightFin iOS 8 build](https://github.com/amorathecat1/EightFin/commit/61b014101f9d7aa7c7e0c609d0a03aab35a6a4c3). The adapted verifier is under the [MIT license](ci/LICENSE).

## License

LegacyFinMusic is available under the [Mozilla Public License 2.0](LICENSE). The build downloads its toolchain and SDK separately under their respective terms.
