  ///  R A Z E R    /    USB MAINTENANCE                   PACKAGE CENTER
==========================================================================

REFRESH THIS KIT
----------------
1. Use a networked bench PC. Open UPDATE_USB.cmd on the kit you want to
   refresh. It checks Microsoft for newer Windows and .NET Framework fixes.
2. Choose 1. Leave the drive connected until the completion message.
   The tool picks the files, downloads them, verifies them and removes
   superseded copies. If no newer release is available, nothing downloads.
3. Choose 2 on a later launch to verify every active file, or 3 to view
   update numbers. Enter closes the menu.

Running the utility from Downloads updates the Downloads copy. Running
it from a USB updates that USB. Nothing installs on the bench PC. It does
not modify the Windows ISO, OEM recovery, drivers or toolkit scripts.

AT FIRST SETUP
--------------
The normal first stage tries a brief online check and reuses a successful
result for 24 hours on the same kit. When newer files are available,
Enter or 1 continues to the normal setup confirmation. Choose 2 to refresh
first, or 3 for details. A slow or missing network leaves Setup available.
Diagnostic stage launchers bypass the check. The standalone maintenance
menu always checks again, even during the same day.

COMMAND PROMPT
--------------
  UPDATE_USB.cmd           Open the menu and check online.
  UPDATE_USB.cmd check     Show live availability without downloading MSUs.
  UPDATE_USB.cmd refresh   Check and apply newer packages without prompts.
  UPDATE_USB.cmd verify    Verify all active package files offline.
  UPDATE_USB.cmd demo      Preview the display with simulated information.

The command modes return 0 on success, 1 on failure and 2 for bad usage.
Check and refresh require an internet connection. Close other toolkit
windows on the same PC first. No administrator rights are normally needed
for USB maintenance. The kit needs write access for logs and downloads.

IF SOMETHING STOPS
------------------
Interrupted transfer     Run refresh again. The tool tries to resume.
Insufficient space       Use a larger drive or free unrelated space.
                         Keep the active files together. The kit checks
                         for the new files plus a small space allowance.
Files locked             Close other utilities, reconnect and refresh.
Verification failed      Retry the refresh. If an active file fails the
                         offline check, restore POST_UPDATES as a complete
                         set from a verified master, or use the laptop's
                         online update option until the kit is repaired.
Catalog unavailable      Check connectivity and retry later. If the
                         problem persists, give the log to the lead.

MAINTENANCE\Maintenance.log holds scans, transfers, checks and errors.
It rotates at the next launch after 1 MiB and retains one previous log.
LastCheck.json contains daily status only. It never supplies download
addresses. An interrupted refresh can leave .part files and pending or
previous package lists. Leave them in place and run refresh again.

FOR THE LEAD TECHNICIAN
-----------------------
The lookup targets the approved Windows x64 servicing branch. See option 3
for the build number. Newer Windows revisions and newer .NET releases are
selected independently. The tool excludes previews and unrelated products.
It retains the tested preparation update and fetches the checkpoint files
listed with each newer Windows package. Old MSUs are retired only after
the incoming set is verified and its inventory is active.

Package storage is on the kit itself. Use exFAT or NTFS. A 64 GB kit
allows more room for growth. On a smaller kit the new files must fit
beside the existing ones. Check free space before disconnecting the drive.

If you change the approved ISO to another Windows release, revalidate
the servicing branch, preparation requirements and upgrade path. Catalog
searches depend on Microsoft's page format. A changed listing or missing
integrity data can stop a refresh. Keep the log and check with the lead.
The daily status describes package availability. Use verify for integrity.

TESTING
-------
Debugging\RUN_TESTS.cmd runs offline fixtures. For additional live tests
use Debugging\RUN_TESTS.cmd live on a current master with at least 7 GiB
free. It contacts Microsoft, tests download recovery, and exercises the
switch and cleanup on a temporary copy. It can use substantial bandwidth
if a server does not honor a resume request. No Windows updates install.

Microsoft Update Catalog
https://www.catalog.update.microsoft.com/
https://learn.microsoft.com/windows/deployment/update/catalog-checkpoint-cumulative-updates
