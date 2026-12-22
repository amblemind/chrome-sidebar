<img src="docs/icon.png" alt="" width="96" />

# Chrome Sidebar

All your Chrome profiles in one place. Click a face, get that profile.

A small Mac app that puts your Google Chrome profiles in a sidebar and keeps every Chrome window
docked beside it, so you stop hunting for the window you had open five minutes ago.

**[Download for Mac →](https://github.com/amblemind/chrome-sidebar/releases/latest)** &nbsp;·&nbsp; Free, open source, macOS 14 or later

![Clicking through four Chrome profiles from the sidebar](docs/switching.gif)

## Why

Chrome gives every profile its own window. With one profile for work, one for home and one per
client, that means a pile of identical-looking windows spread over several screens and desktops.

Apps that solve this usually replace Chrome with their own browser. This one doesn't. It is your
real Chrome, with your extensions, passwords and logins exactly where they were. The sidebar only
decides where the windows go and which one is in front.

## What it does

- **One click per profile.** The sidebar shows each profile's photo. Click to bring it forward, or
  to open it if it has no window yet.
- **Windows snap into place.** New Chrome windows land beside the sidebar on their own.
- **Pull a window out when you need it.** Drag it to another monitor and it stays there. Drag it
  back and its tabs join that profile's main window, so there is only ever one.
- **Keyboard shortcuts.** <kbd>⌃ Control</kbd> <kbd>⌥ Option</kbd> <kbd>1</kbd> to <kbd>9</kbd>
  jump to a profile from any app.
- **Stays with Chrome.** The sidebar lives on Chrome's desktop and slides with it when you swipe.
- **Yours to arrange.** Drag photos to reorder them. Pick the colour, the size and which profiles
  show.

![The same sidebar in Graphite, Navy, Forest and Light](docs/themes.png)

## Install

You need a Mac on macOS 14 or later, Google Chrome, and at least two Chrome profiles.

1. **[Download the latest release](https://github.com/amblemind/chrome-sidebar/releases/latest)**,
   unzip it, and drag **Chrome Sidebar** into your Applications folder.
2. Open it. macOS will say it can't verify the app, because it isn't notarized by Apple. Go to
   **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.
3. Allow **Accessibility** when asked. That is the permission that lets an app move another app's
   windows, and nothing works without it.

The first time you drag a window back to merge it, macOS also asks to let the app control Google
Chrome. That is used only to combine the tabs.

Prefer not to trust a download? [Build it yourself](#build-it-yourself). It is one Swift file.

## Using it

| To do this | Do this |
| --- | --- |
| Switch profile | Click its photo, or press <kbd>⌃</kbd><kbd>⌥</kbd> and its number |
| Step through a profile's windows | Click its photo again |
| Reorder profiles | Drag a photo up or down |
| Open a new window, change the photo, or hide a profile | Right-click its photo |
| Change colour or size, choose profiles, start at login | Click the gear at the bottom |

<img src="docs/settings.png" alt="The settings menu, with the colour choices open" width="420" />

It works best with Chrome on a desktop of its own: open Mission Control, add a desktop, and move
Chrome there.

## Privacy

The app makes no network requests of its own, and has no analytics and no account. It reads
Chrome's list of profile names and photos from your disk, and window titles to tell which profile
a window belongs to. When you merge two windows it reads those tabs' addresses to reopen them. It
keeps a small log at `~/Library/Logs/ChromeSidebar.log`, which stays on your Mac.

## Good to know

- **Merged tabs reload.** Chrome has no reliable way for another app to move a tab, so each page
  is reopened in the main window, and the old window closes only once every tab has arrived. An
  unsent form in a merged tab is lost.
- **Main display only.** The sidebar lives on your main monitor.
- **Chrome in English.** Profiles are recognised from Chrome's English window titles and menus.
- **Google Chrome only.** Not Beta, Canary, Chromium, Brave, Edge or Arc.
- **Tested on** macOS 26 on Apple silicon. The download also includes an Intel build and allows
  macOS 14 and up, but those are untested. If you try one,
  [say how it went](https://github.com/amblemind/chrome-sidebar/issues).

## Troubleshooting

**The sidebar doesn't appear.** It only shows on the desktop where Chrome is. Check that Chrome
is open there, and that Chrome Sidebar is switched on in **System Settings → Privacy & Security →
Accessibility**. If it is already on, remove it from that list and open the app again.

**A new profile photo doesn't show.** The sidebar uses the copy Chrome keeps on disk, and Chrome
can take a while to fetch a new one. Restarting Chrome usually helps.

**Windows fight over position.** Another window manager may be moving Chrome too. Tell it to
ignore Google Chrome.

## Build it yourself

You need Apple's Command Line Tools (`xcode-select --install`). Xcode is not required.

```bash
git clone https://github.com/amblemind/chrome-sidebar.git
cd chrome-sidebar
./build.sh
```

That compiles the app, installs it in `/Applications` and opens it. The first run also creates a
local signing key in its own keychain, `chrome-sidebar-signing`. Without one, macOS would treat
every rebuild as a new app and ask for Accessibility again.

## How it works

macOS doesn't let one app embed another's windows, so the "container" is an illusion:

| Part | What happens |
| --- | --- |
| **The frame** | One borderless panel the size of the screen sits just behind Chrome. The left strip holds the photos, and the rest shows through at Chrome's rounded corners. |
| **The magnet** | The Accessibility API reports when a Chrome window opens, moves or closes. Every event leads to the same step: compare the windows with the rules and fix what differs. |
| **Which profile** | Chrome ends each window's accessible title with the profile name. |
| **The merge** | A window coming back from another monitor has its tabs reopened in the main one through AppleScript, checked address by address before the old window closes. |

All of it is in [`Sources/main.swift`](Sources/main.swift). AppKit, no dependencies.

## Uninstall

Turn off **Start at login** in the gear menu, choose **Quit Chrome Sidebar**, and move the app to
the Trash. If you built it yourself, also remove the signing key:

```bash
security delete-keychain chrome-sidebar-signing.keychain-db
```

## Contributing

Bug reports and pull requests are welcome. Good places to start: other display languages, Chrome
Beta and other Chromium browsers, and choosing which monitor to use.

If it saves you some window hunting, a star helps other people find it.

## License

MIT. See [LICENSE](LICENSE).

---

A passion project by [Darren Alderman](https://github.com/amblemind). © AmbleMind LLC

Not affiliated with or endorsed by Google. Google Chrome is a trademark of Google LLC.
