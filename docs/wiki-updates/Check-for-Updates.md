# Check for Updates (menu 16)

Check for Updates looks for a newer TeknoParrot Manager on GitHub. If a newer version exists, TPM asks Y, N, V or D first: Y = Yes, update now. N = No, not now (Enter means N). V = View what's new. It opens in your web browser. D = Details. Only a typed Y installs the update. Then the new version starts in the same window.

---

## How to run it

1. Start TeknoParrot Manager and type `16` at the main menu.
2. If you already have the newest version, you see `You have the newest version (<version>).` That is the end.
3. If a newer version exists, you see `A new version of TeknoParrot Manager is ready.` and the question `Type Y, N, V or D, then press Enter. Just pressing Enter means N.` D shows details. Type `V` to view what's new (it opens in your web browser); the question comes back. Type `N` or press Enter to skip the update: you see `Not updated.` and return to the menu. Type `Y` to update: you see `Updating TeknoParrot Manager to <new version>...` and a progress bar, then `TeknoParrot Manager updated to <new version>. Restarting.` and the new version starts in the same window.

If GitHub cannot be reached, you see `TeknoParrot Manager could not check for updates right now. Your current version is unchanged.` Try again later.

---

## What happens during an update

RC8.1 is the first version that can update itself like this. If you run a build before RC8.1 (for example RC8 or RC7), see "Updating from a build before RC8.1" below.

1. It downloads the update and checks that it is the real file. GitHub's own SHA-256 checksum for that file is required. If it is missing or does not match, nothing is installed and the download is removed.
2. It looks inside the ZIP before it changes anything.
3. It backs up every file it replaces.
4. It installs the files and checks them.
5. You see `TeknoParrot Manager updated to <new version>. Restarting.` The new version starts in the same window. You do not start it again yourself. (RC9.5 and older ask you to restart it yourself.)

What it touches:

- It replaces the program files that are different in the new release. Files that are the same are left alone. New files are added.
- It never deletes your own files, `UserProfiles` or your backups. Older program files that the new release no longer has stay where they are. It does remove two things of its own when it finishes, whether the update worked or not: its temporary update folder and the downloaded ZIP. If an update fails, it also removes any new file it just added, to put things back as they were.

The backup goes to `UpdateBackups\TeknoParrotManager_<date and time>\` next to the script. A backup is never reused or overwritten.

If any file cannot be replaced, TeknoParrot Manager puts every replaced file back and removes any new file it added, so nothing changes. The message says your old version is back only when that was checked. If it could not check, it says so, and your backup is in the `UpdateBackups` folder next to TeknoParrot Manager. Keep that folder.

## Game rules updates (no new release needed)

TPM can learn new game notes and new graphics-card warnings without a new TPM release. The update is a small signed data file. It never changes your game or TeknoParrot files. TPM tells you once the first time it checks.

To turn it off, open `TeknoParrot-Manager.config.json` and set `GameRulesUpdate` to `false`. TPM then asks for no game rules. The default is `true`.

## When TeknoParrot has been updated

At start, TPM tells you how many games are new or changed since your last run, and says if a profile cannot be read. Games that TeknoParrot adds later register and show up in your Game Notes file without a new TPM version.

If the drive is too full, you see `There is not enough free space for the update` and nothing is installed. Free some space and try again.

---

## Updating from a build before RC8.1

Builds before RC8.1 (for example RC8 or RC7) cannot install a whole release. Do this once:

1. Download the newest release ZIP from [GitHub Releases](https://github.com/Jumpstile/teknoparrot-manager/releases).
2. Extract all of its files over your TeknoParrot Manager folder (or into a new folder).
3. Start `TeknoParrot-Manager.bat` again.

After that, menu 16 does the updating.

---

## Check at start

TeknoParrot Manager also checks once when it starts, before it asks about your saved settings. If you are current, or GitHub cannot be reached, you see nothing. If a newer version exists, TPM asks the same Y, N, V or D question as menu 16. N is remembered for that version, so TPM asks again only when a newer one comes out. Only a typed Y installs the update and starts the new version in the same window. It is skipped on the run right after an update and when TeknoParrot Manager was opened from inside a ZIP.

To turn the start check off, set `CheckForUpdatesOnStartup` to `false` in `TeknoParrot-Manager.config.json`. The file is in `<your TeknoParrot folder>\TeknoParrotManager\State\`. The start check never runs in an unattended run.

<details><summary>Details</summary>

- Only the latest GitHub release of the TeknoParrot Manager project is used.
- The script inside the ZIP is checked before it is installed, and its version must match the release. Anything else is refused.
- The download goes to a temporary folder first and is checked before the ZIP is opened.
- The separate command-line helper `tools\Invoke-TpmAutoUpdate.ps1` has `-CheckOnly` (the default) and `-Apply`. `-Apply` still refuses a release that has many files and changes nothing; it tells you to use menu 16 instead.
- Before it installs, the free space on the drive must be at least twice the unpacked size. Files are unpacked into a temporary `tpm-update-staging-...` folder first, and that folder is removed at the end. If an update is cut off, that folder stays; the next start tells you, and your old files are in `UpdateBackups`. Nothing is deleted for you.

</details>

If an update keeps failing, download the complete ZIP yourself from [GitHub Releases](https://github.com/Jumpstile/teknoparrot-manager/releases). See also [[Troubleshooting]].
