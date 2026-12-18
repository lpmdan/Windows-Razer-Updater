  ///  R A Z E R    /    USB MAINTENANCE                  PACKAGE CENTER
==========================================================================

QUICK START

Open UPDATE_USB.cmd on the kit you want to refresh. Use a connected bench
PC with write access to the drive. Pick 1 to refresh, 2 to verify the
active files, or 3 for KB numbers. Enter closes the menu. Leave the drive
connected until the transfer and verification finish.

The utility updates the copy you launched. A copy in Downloads changes
only that folder. Launch from the USB to update the USB. Maintenance
does not install anything on the bench PC. It leaves the Windows ISO,
factory recovery, drivers, scripts and unit checkpoints alone.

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

Microsoft lists the Windows target and any checkpoints it needs. The
tool copies unchanged prerequisites locally when possible. Each Windows
target stays with its own checkpoints. Keep both KB5043080 copies when
both sets list it. Never add files to a package directory yourself.

Packages.json under POST_UPDATES identifies the active files. The refresh
writes new Cumulative-KB... and DotNet-KB... folders alongside the old
ones. It verifies size and SHA-256 against fresh Catalog data before
activating the new inventory. It retires only the superseded kit files.
LastCheck.json stores the daily notice. It cannot supply download links.
Leave .part, pending and previous inventory files in place for recovery.

The September preparation set and the two Platform folders are fixed
prerequisites. They are checked by verify and do not rotate monthly.
See POST_UPDATES\README.txt for the approved 24H2 and 25H2 routes.
A future Microsoft change to prerequisites, the Catalog page format,
or the Windows servicing branch may need a kit revision. Do not force a
package past Windows applicability checks. Use the online scan instead.

TROUBLESHOOTING

  Interrupted download   Run refresh again. Valid partial transfers resume.
  Low space               Free unrelated space or use a larger kit.
  File in use             Close other utilities, reconnect and refresh.
  Bad active file         Restore the complete POST_UPDATES folder from
                          a verified master. Never edit the expected hash.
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

Checkpoint cumulative updates
https://learn.microsoft.com/windows/deployment/update/catalog-checkpoint-cumulative-updates
