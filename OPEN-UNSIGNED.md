# Opening SpotRoute for the first time

SpotRoute is not notarized by Apple yet (that needs a paid Apple Developer account). So the first
time you open it, macOS stops it and says it can't verify the app. This is expected. You allow it
once in System Settings, and after that SpotRoute opens like any other app.

You don't need Terminal for this, and please don't turn off Gatekeeper. The steps below allow
SpotRoute only.

[По-русски](OPEN-UNSIGNED.ru.md)

## Before you start: check the file

The SHA-256 checksum of every release is published in two places: the release notes on GitHub and
the pinned message in https://t.me/spotroute. Compare it with your download:

```bash
shasum -a 256 ~/Downloads/SpotRoute-*.dmg
```

If it doesn't match in both places, don't open the file. Tell us in Telegram.

## Install

1. Open `SpotRoute-….dmg`.
2. Drag **SpotRoute** onto **Applications**.
3. Eject the disk image.

## macOS 15 Sequoia and macOS 26 Tahoe

On these versions right-click → Open no longer skips the check. Use System Settings instead.

1. Open **SpotRoute** from Applications. macOS says it can't verify the app.
   Click **Done**. Don't click **Move to Trash**.
2. Open **System Settings → Privacy & Security**.
3. Scroll down to **Security**. Next to the line about SpotRoute, click **Open Anyway**.
   The button appears only after step 1 and stays for about an hour. If it's gone, repeat step 1.
4. Enter your Mac password or use Touch ID.
5. macOS asks once more. Click **Open Anyway**.


## macOS 14 Sonoma (14.2 or later)

The same System Settings route works here too:

1. Open **SpotRoute** from Applications, then click **OK** in the warning.
2. **System Settings → Privacy & Security** → scroll to **Security** → **Open Anyway** next to SpotRoute.
3. Confirm with your password or Touch ID, then click **Open**.

Shorter way on Sonoma only: in Finder, Control-click **SpotRoute** in Applications, choose **Open**,
then click **Open** in the warning.

## No "Open Anyway" button?

- Open SpotRoute from Applications first. The button appears only after macOS has blocked one launch.
- More than an hour passed: open SpotRoute again and go back to Privacy & Security.
- Some unzip tools break the app's signature. Download the `.dmg` instead of the `.zip` and repeat.
- SpotRoute needs macOS 14.2 or later. On older versions it won't start at all.

## After it opens: audio permission

SpotRoute then asks for **Screen & System Audio Recording** (the "System audio only" part).
macOS calls this recording because SpotRoute reads each app's sound in order to send it to another
output. SpotRoute never saves audio to files and never sends it anywhere. Without this permission
routes can't work.

If you clicked Don't Allow by mistake: **System Settings → Privacy & Security → Screen & System
Audio Recording**, turn on SpotRoute under **System Audio Recording Only**, then quit and reopen
SpotRoute.

Stuck? Write to https://t.me/spotroute with your macOS version and a screenshot of the message.
