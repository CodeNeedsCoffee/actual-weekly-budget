# Building the iPhone app with Xcode Cloud

Xcode Cloud builds, signs and uploads the app, so no signing keys live in this repo. The app uses standard Flutter, which is what makes this possible.

## Already in the repo
- `app/ios/ci_scripts/ci_post_clone.sh` installs Flutter and prepares the project. Apple only finds it next to `Runner.xcworkspace`, and it must stay executable.
- The `Runner` scheme is shared, and signing is automatic with the team set.
- No secrets or environment variables are needed.

## First-time setup
The first workflow can only be made in Xcode on a Mac. After that, App Store Connect works from any computer.

1. **App record.** In App Store Connect, create the app with bundle ID `com.codeneedscoffee.weeklygrind`. Text is in [APP_STORE.md](APP_STORE.md).
2. **Test group.** In the app's TestFlight tab, make an internal group and add yourself. The workflow cannot be saved with a TestFlight step until a group exists.
3. **On the Mac**, clone the repo and run `flutter build ios --config-only --no-codesign` in `app/`. Open `app/ios/Runner.xcworkspace`, not the `.xcodeproj`.
4. Choose **Product > Xcode Cloud > Create Workflow**, pick `Runner`, and grant access to this GitHub repo when asked.
5. Edit the suggested workflow:

| Setting | Value |
|---|---|
| Xcode | The newest release of Xcode 27 |
| Start when | `main` changes, only for files in `app/` |
| Action | Archive, iOS, scheme `Runner` |
| Distribution preparation | **App Store Connect**. "None" uploads nothing, and "TestFlight (Internal Testing Only)" can never go to the App Store |
| After the build | TestFlight Internal Testing, with the group from step 2 |

6. Start a build. When it finishes, look at the build in App Store Connect as well: a green archive can still be refused while Apple processes it.

Each push that changes `app/` then makes a TestFlight build. Nothing goes to App Review by itself.

## If a build fails
Read the log of `ci_post_clone.sh` first. When it stops, Xcode still carries on and reports missing packages, which only hides the real error.

| What you see | Cause |
|---|---|
| Failed to analyze workflow | The scheme is not on GitHub, or GitHub access was not granted |
| Flutter is `0.0.0-unknown` | Flutter was cloned by commit instead of by tag |
| A plugin needs a newer iOS than `FlutterGeneratedPluginSwiftPackage` | The `--config-only` step did not run |
| "The network connection was lost" | Apple's machine lost its connection. Rebuild |
| Error 90683 after upload | A plugin contains code for a permission that has no text in `Info.plist` |
| The icon is blank, or the product is called "Runner" | Normal until Apple has processed a build. The product name comes from the Xcode project, and the store name is separate |

## Keep in step
- `FLUTTER_VERSION` in the script, `.github/workflows/app.yml` and the Android build must be the same version.
- Xcode Cloud numbers its own builds from 1, so the number after `+` in `pubspec.yaml` only counts for Android.
