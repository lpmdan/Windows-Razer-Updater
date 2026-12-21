  ///  R A Z E R    /    USB MAINTENANCE                  PACKAGE CENTER
==========================================================================

QUICK START

Open UPDATE_USB.cmd on the kit you want to refresh. Use a connected bench
PC with write access to the drive. Enter closes the menu. Leave the drive
connected until the transfer and verification finish.

  1   Refresh Windows and .NET to newer Catalog releases.
  2   Verify all active update and prerequisite files by SHA-256.
  3   Show release dates and KB numbers.
  4   Download selected KBs again at the same version.
  5   Verify the approved Windows 11 ISO and optionally download it again.

The utility updates the copy you launched. A copy in Downloads changes
only that folder. Launch from the USB to update the USB. Maintenance
does not install anything on the bench PC. Unit checkpoints and update
receipts stay intact. Use POST_UPDATES.cmd to check the laptop itself.

ALREADY DOWNLOADED OR INTERRUPTED

PRESENT means the expected files and sizes are on the USB. Current means
the online check found no newer matching release. Run 2 to verify hashes.
If a file is missing or damaged, or a transfer was interrupted, choose 4.
Select 1 for Windows, 2 for .NET, 3 for both or 4 for the fixed preparation
set. Check the KBs and size and press Y then Enter to approve. Any other
answer leaves the existing copies alone. Repeat the same selection after
a power loss to resume a partial transfer. The selected packages and their
checkpoints must still match fresh Catalog hashes and sizes. They replace
the active files together only after verification. A release that has been
withdrawn or changed needs option 1 or a verified master.

Option 5 checks the approved Windows 11 26H2 English (United States) x64
ISO. To keep a verified copy, press Enter. To replace it, confirm with Y
and follow the prompt for a fresh direct link from Microsoft. The tool
checks the approved size and SHA-256 before activating the replacement.
Keep any custom media separately. Regular KB refreshes never change the ISO.

DAILY NOTICE DURING POST-UPDATES

The first approved post-update pass of the local calendar day checks
Microsoft Update Catalog for Windows 11 26H2 x64 and .NET Framework.
Setup itself does not wait for a network check. Both lookups run together
with a shared six-second budget. An incomplete result is never recorded
as current. The next connected pass can retry.

A successful result is shared by laptops using this kit for the rest of
the day. An inventory change, a different day, a future timestamp or an
invalid entry forces a fresh lookup. If the clock is wrong, correct the
laptop clock or use UPDATE_USB.cmd check.

When new releases exist, look for the KB, date and estimated download.
Press Y within 12 seconds to update this USB before the laptop runs.
Press N or Enter, or ignore the notice, to use the current set. Only this
notice takes a single key. The approval and restart prompts use Enter.
Later runs can still show the new KBs. To act later, open UPDATE_USB.cmd
and choose 1. The download can be several GiB and take considerably
longer than the update itself. A failed refresh leaves a usable active
set whenever possible. Check the log and verify before copying the kit.

COMMAND PROMPT

  UPDATE_USB.cmd           Check online now and show the menu.
  UPDATE_USB.cmd check     Show a fresh report without downloading MSUs.
  UPDATE_USB.cmd refresh   Download and activate updates without prompts.
  UPDATE_USB.cmd verify    Verify managed packages and fixed prerequisites.
  UPDATE_USB.cmd demo      Preview sample data without a network request.

Check and refresh always request fresh Microsoft metadata. Exit codes
are 0 for success, 1 for failure and 2 for bad usage. Close other toolkit
windows first. Normal maintenance needs write access to the kit and
usually runs without elevation.

HOW IT CHOOSES AND STORES FILES

The Catalog lookup requires matching release, architecture, product,
classification, title and package identity. It excludes previews, Dynamic
Updates, feature releases, drivers and other branches. Windows uses the
highest OS revision. Framework uses release month and date. They refresh
independently. The kit needs no monthly edits to KB numbers or filenames.

The Security release line shows the highest matching Windows security
build in the results. A newer cumulative release can replace that KB even
if Microsoft classifies the newer one as Updates. For example, KB5143899
(26300.10253) replaces KB5143579 (26300.10251) on 26H2 x64. Do not install
the older release over the newer build. Check the actual machine again
after its restart. KB890830 is the Malicious Software Removal Tool. Its
version changes under the same KB. Open POST_UPDATES.cmd and select 2
to review applicable online software. It is separate from the MSU cache.

Microsoft lists the Windows target and any checkpoints it needs. The
tool copies unchanged prerequisites locally when possible. Each Windows
target stays with its own checkpoints. Keep both KB5043080 copies when
both sets list it. Never add files to a package directory yourself.

Packages.json under POST_UPDATES identifies the active files. The refresh
writes versioned folders alongside the old ones. A repeat download may
use a folder ending in -Repair. It verifies size and SHA-256 before
activating the new inventory. It retires only the superseded kit files.
LastCheck.json stores the daily notice. It cannot supply download links.
Leave .part, pending and previous inventory files in place for recovery.

The September preparation set and both Platform folders are fixed.
Option 4 can recover the exact approved September preview KB5124010.
Ordinary refresh never selects previews. Restore a damaged Platform
folder from a verified master. Option 2 checks all these prerequisites.
See POST_UPDATES\README.txt for the approved 24H2 and 25H2 routes.
A future Microsoft change to prerequisites, the Catalog page format,
or the Windows servicing branch may need a kit revision. Do not force a
package past Windows applicability checks. Use the online scan instead.

TROUBLESHOOTING

  Interrupted download   Repeat the same menu action to resume.
  Low space               Free unrelated space or use a larger kit.
  File in use             Close other utilities, reconnect and refresh.
  Bad active file         Run 2 and use 4 for the affected set. If still
                          damaged, restore POST_UPDATES from a verified
                          master. Never edit the expected hash.
  Offline or timeout      Keep the saved set. Try check on a connected PC.
  Catalog mismatch        Keep the current kit. Forward the log to the lead.

MAINTENANCE\Maintenance.log records checks, transfers and errors. It rotates
at the next launch after 1 MiB and retains one previous log. The drive
needs room for the incoming files plus 128 MiB alongside the active set.
Use NTFS or exFAT. A 64 GB USB leaves room for growth. FAT32 cannot hold
the ISO or current Windows packages.

VALIDATION

Run Debugging\RUN_TESTS.cmd for offline checks. On a current master with
at least 7 GiB free, Debugging\RUN_TESTS.cmd live tests against Microsoft
and stages a refresh in a temporary copy. A server that does not resume
can require a full download. The tests never install Windows updates.

Microsoft Update Catalog
https://www.catalog.update.microsoft.com/

26H2 x64 KB5143899 replacement list under Package Details
https://www.catalog.update.microsoft.com/ScopedViewInline.aspx?updateid=81212b30-5f54-4b3f-8131-49f1625db979

Microsoft Malicious Software Removal Tool
https://support.microsoft.com/en-us/servicing/os/windows/2021/01/remove-specific-prevalent-malware-with-windows-malicious-software-removal-tool-kb890830

Checkpoint cumulative updates
https://learn.microsoft.com/windows/deployment/update/catalog-checkpoint-cumulative-updates
