# Contributing to Pointy

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Report a bug or suggest an idea

Use the [issue forms](https://github.com/oktoeight-com/oktoeight-pointy/issues/new/choose). For a bug,
say which version of Pointy and macOS you use, and how to make it happen. A short screen recording
helps a lot, because most Pointy bugs are about what shows on screen.

Pointy writes a log to `~/Library/Logs/Pointy.log`. Attach the last part of it if something goes wrong.

## Build Pointy

You need macOS 13 or later and Xcode 15 or later.

```sh
git clone https://github.com/oktoeight-com/oktoeight-pointy.git
cd oktoeight-pointy
./scripts/build-app.sh
open dist/Pointy.app
```

If the build fails because it picks up the Command Line Tools instead of Xcode, point it at Xcode:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/build-app.sh
```

The script signs the app with your Developer ID or Apple Development certificate if you have one.
Set `CODESIGN_IDENTITY` to pick a certificate. Without one, the app is signed ad hoc and macOS asks
for Accessibility again after every build.

## Screenshots

The README's screenshots and banner come from the app itself. After a change to the toolbar, the
hands or the ink, render them again and commit the new images:

```sh
./scripts/make-screenshots.sh
```

The sample window, the drawings and the blue background are in `Sources/Pointy/DemoShots.swift`. It
needs macOS 15 or later.

## Pull requests

- Keep each pull request to one change, and say what it fixes or adds.
- Follow the style of the code around your change.
- Test it by hand: Pointy draws on screen and turns clicks into taps, so try the change with the
  pointer on, in pointer mode, and in a full-screen app.
- Add a screenshot or recording for anything you can see.

By sending a pull request, you agree that your change is released under the [MIT license](LICENSE).
