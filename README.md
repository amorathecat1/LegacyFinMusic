# LegacyFinMusic

A native Jellyfin music client for ARMv7 iPhones and iPads running iOS 8.0 or iOS 9.x. It uses UIKit and AVPlayer. It is an independent project inspired by [Finamp](https://github.com/finamp-app/finamp).

The first version signs in to Jellyfin, browses albums and songs, and plays a queue from the loaded songs. Supported audio containers are streamed directly when possible. Jellyfin transcodes other tracks to MP3. Now Playing includes previous, next, pause, and seeking when the stream is seekable. It is set up for background playback and system media controls.

The app remembers the server address and username on the device. It keeps the password and access token out of persistent local storage. Sign in again after relaunching. HTTPS uses the device's certificate validation. An explicitly entered HTTP address is intended for a trusted local network.

## Build on GitHub

Open **Actions → Build legacy IPA → Run workflow**, choose the main branch, and open the run once it finishes. Download the **LegacyFinMusic-armv7** artifact and extract the IPA. Pushes also run the workflow.

The workflow uses a Linux runner, a pinned ARMv7 cross-toolchain, and the Theos iPhoneOS 12.4 SDK. It checks the executable for ARMv7, an iOS 8.0 deployment target, and a legacy ad-hoc signature with sealed bundle resources. Use a compatible jailbroken IPA installation method, such as the one already used for NineFin.

For a local build on 64-bit Linux with Bash, curl, Python 3, tar, xz, zip, and unzip, run `bash scripts/build-ipa.sh`. The script downloads and verifies the toolchain and SDK archives. The IPA is written to `packages/`.

The bundle signing and verification follow the [EightFin iOS 8 build](https://github.com/amorathecat1/EightFin/commit/61b014101f9d7aa7c7e0c609d0a03aab35a6a4c3). The adapted verifier is under the [MIT license](ci/LICENSE).

## First device test

On iOS 8.4.1 and iOS 9.3.5, sign in and open an album. Play an MP3 and a FLAC track from your own Jellyfin library. Verify that the first plays directly and that Jellyfin transcodes the FLAC to MP3. Lock the screen and check that audio continues, then try pause, next, and automatic advancement. For an album with more than 100 tracks, load the pages you want in the queue before selecting the starting track.

## License

LegacyFinMusic is available under the [Mozilla Public License 2.0](LICENSE). The build downloads its toolchain and SDK separately under their respective terms.
