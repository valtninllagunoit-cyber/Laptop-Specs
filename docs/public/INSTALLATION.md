# Installation and workflow

## Target

- **Platform:** interactive Windows 10 or 11 x64. Windows PowerShell 5.1 is built in.
- **Elevation:** administrator elevation is required. UAC is never bypassed, and Windows security policy must not be changed to make an inspection work.
- **Compatibility** depends on Windows utility accessibility, DPI, policy and device configuration.

## Getting a package

- **No public executable yet.** Build one from source (see [DEVELOPMENT.md](DEVELOPMENT.md)).
- **Self-contained.** Packages need no separate .NET runtime on the inspected computer.

## Placing it on a USB drive

1. Copy the `Laptop Specs Alpha <version> - <revision>` folder and its `START Laptop Specs <version>.exe` launcher to the root of a FAT32 or NTFS USB drive.
   - Keep earlier versions in their own folders as fallbacks.
   - Never overwrite an older version.
2. Verify the copy. Running the launcher with `--verify-package` checks every file against the package's SHA-256 manifest without starting an inspection.
3. Use a reliable USB 3 drive. Reports are written to the drive the application was launched from, so a drive that disconnects under sustained writes can lose a report.

## Running an inspection

1. Double-click `START Laptop Specs <version>.exe` and approve UAC. The package is verified before the dashboard opens.
2. Answer the single consent prompt. Collection and screenshot capture then run automatically.
3. Review the screenshots. Use **Retry Missing** for missing targets.
4. Click **Save All Images**, then confirm.
5. Eject the drive with Windows' safe removal before unplugging it.

## Handling failures

- **Keep the drive connected** until the save confirmation appears.
- **Keep the private folders.** After a failure, keep `Working` and `Logs`: they contain the recovery data and diagnostics.
- **Don't mix runs.** Never combine evidence from different inspections or builds.
