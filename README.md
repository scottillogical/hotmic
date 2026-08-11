# HotMic

HotMic is a macOS menu-bar push-to-talk app. It mutes the system default microphone on launch, then unmutes it only while the configured key is held. In **Settings**, click the push-to-talk key field and press any key to map it. The selected key is intercepted globally, so it is not passed to the app you are using (Fn will not open the Emoji picker while selected).

## Run during development

```sh
swift run HotMic
```

## Build the app bundle

```sh
chmod +x scripts/build-app.sh
scripts/build-app.sh
open dist/HotMic.app
```

On its first run, macOS asks for **Accessibility** and **Input Monitoring** permissions. Allow HotMic in both sections of **System Settings → Privacy & Security**, then relaunch it. Input Monitoring lets HotMic observe the hold key; Accessibility lets it reserve that key so macOS does not act on it. HotMic uses the default input device’s system mute control; devices that do not expose a hardware/system mute control are reported in the menu.

Quit the app to restore the microphone's mute state from when HotMic first changed it.

## Publish a GitHub download

The included GitHub Actions workflow creates a release containing a universal (Apple Silicon and Intel) `HotMic.app` ZIP whenever you push a tag beginning with `v`.

```sh
git init
git add .
git commit -m "Initial HotMic release"
git branch -M main
git remote add origin git@github.com:YOUR-USER/hotmic.git
git push -u origin main
git tag v1.0.0
git push origin v1.0.0
```

After the workflow finishes, the ZIP is available from the repository's **Releases** page. The app is ad-hoc signed, so downloaders may need to Control-click it and choose **Open**. To distribute without the Gatekeeper warning, add Apple Developer ID signing and notarization credentials to the release workflow.
