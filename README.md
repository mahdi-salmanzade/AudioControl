<img src="Support/icon.png" width="96" alt="">

# AudioControl

A volume slider for every app on your Mac. That's it.

- Pick your output device and set the main volume
- Turn any app down, or mute it
- Mute your microphone for every app at once, also with a keyboard shortcut of your choice
- Volumes are remembered
- Updates itself from GitHub Releases when you click **Update and Relaunch**
- Simulators running in Xcode's Device Hub each get their own slider, plus one for all of them
- Speaks Arabic, Chinese (Simplified and Traditional), English, French, German, Italian, Japanese, Korean, Portuguese (Brazil), Russian, Spanish and Turkish

It opens as a normal window with a Dock icon, and there's a menu bar icon too. On macOS 26 and later it's made of Liquid Glass.

## Install

Needs macOS 15 or later. With [Homebrew](https://brew.sh):

```
brew install --cask mahdi-salmanzade/tap/audiocontrol
```

Or download the zip from [Releases](https://github.com/mahdi-salmanzade/AudioControl/releases), unzip it and move AudioControl to Applications.

Or build it yourself with Xcode:

```
git clone https://github.com/mahdi-salmanzade/AudioControl
cd AudioControl
./build.sh --install
```

macOS will ask for **System Audio Recording** permission. That's how one app is allowed to change another's volume; nothing is recorded or sent anywhere.

## Good to know

- App volumes only apply while AudioControl is running. Quit it and everything goes back to normal. Turn on **Open at login** to have them after a restart too; then it starts in the menu bar, without its window.
- Apps at 100% aren't touched at all.
- An app you've turned down plays through the selected output, in stereo, even if it was set to use a different device.
- It asks GitHub for the latest version when it opens and once a day. Nothing about you or your audio is sent, and nothing is installed until you click. Updates must be signed by the same developer or they're refused.
- The microphone button mutes the input device selected in System Settings. It stays muted after you quit AudioControl, and a few devices can't be muted this way.
- Don't run it alongside FineTune, or you may hear sound twice.
- It's in the language of your Mac. To have it in another one, add AudioControl in System Settings, under General → Language & Region → Applications.

## Development

`swift test` runs the tests and `./build.sh` makes `build/AudioControl.app`. `./build.sh --release` makes the signed zip for Releases.

`swift run AudioControl --demo` opens it with made-up apps and leaves your sound alone. `Demo.swift` lists what else it can show, such as an update.

The texts are in [`Support/Languages`](Support/Languages), with the English on the left and the translation on the right. If something reads oddly in your language, that's the place to fix it. To add a language, copy `en.lproj`, name it after the language and translate the right side. Names of things in macOS should be the ones that macOS itself uses. When you add a text to the app, add it to every language too, or it shows up in English. `swift test` checks that no language misses any.

The icon is `Support/AppIcon.icon`, which opens in Icon Composer. Building it takes Xcode 26 or later.

To publish an update, raise both versions in `Support/Info.plist`, run `NOTARY_PROFILE=<profile> ./build.sh --release` and attach `build/AudioControl-<version>.zip` to a GitHub release tagged `v<version>`. The app looks for exactly that tag and file name, and skips drafts and pre-releases. Then put the new `version` and `sha256` in the [Homebrew cask](https://github.com/mahdi-salmanzade/homebrew-tap/blob/main/Casks/audiocontrol.rb): `shasum -a 256 build/AudioControl-<version>.zip` prints the second one.

## Credits and licence

AudioControl is a stripped-down rebuild of [FineTune](https://github.com/ronitsingh10/FineTune) by Ronit Singh, made in December 2026. The audio tap and app detection code is derived from it. Like FineTune, it is licensed under the [GPL-3.0](LICENSE).
