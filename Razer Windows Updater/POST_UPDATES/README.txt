  ///  R A Z E R    /    LAPTOP UPDATES                     AFTER STAGE 4
==========================================================================

Leave the laptop at a working Windows welcome screen for the customer.
Keep power connected. Do not sign in or create an account for them.

START HERE
----------
1. Wait for COMPLETE at the end of the four-stage upgrade. At the welcome
   screen press Shift+F10. Run "E:\FINAL BUILD\POST_UPDATES.cmd" using
   the actual drive letter. For a kit at the root use E:\POST_UPDATES.cmd.
2. Follow the recommendation beneath the choices. The tool checks the
   Windows build and pending restarts. No update starts until you type
   INSTALL. Enter skips the menu and leaves outstanding fixes for later.
3. When a restart is needed, let the installer finish and close the tool.
   At the command prompt run shutdown /r /t 0. At the welcome screen,
   reopen the tool. The tool never restarts Windows on its own.

WHAT TO CHOOSE
--------------
[1] Windows from USB
    Use this when recommended. The tool picks the next Windows package.
    Some laptops need a preparation update first. Restart when directed,
    then choose 1 again if recommended. When Windows has reached or passed
    the version stored here, move to 2.

[2] Check online
    Connect to the network. Review the list. Type ALL for the listed
    software fixes, then INSTALL to approve them. To select individual
    fixes, type their numbers separated by commas. If a fix needs to be
    installed alone, select just its number. Restart when directed and
    scan again. This finds recommended fixes released since the last
    USB refresh. It does not update the files on the USB.

[3] Device drivers
    Drivers help Windows use hardware such as Wi-Fi, audio and the touchpad.
    Select only the relevant numbers for missing or malfunctioning devices.
    Skip if unsure. Follow your RMA procedure for Razer software, firmware
    and model-specific driver work.

[4] Offline .NET fixes
    Some apps need a Windows component called .NET Framework. This option
    uses the USB copy of its update. On a connected laptop, usually use
    2 instead. A .NET update does not change the Windows build number.

READY FOR HANDOFF
-----------------
Finish required restarts. Check that another online scan finds no
outstanding recommended software fixes and that essential hardware works.
Remove the USB and confirm the machine boots back to a responsive region
or language screen without a sign-in prompt or loop. Leave it there.
If Windows blocks scanning at this screen, report that the online check
is incomplete. Do not create a temporary customer account.

PROGRESS AND RECOVERY
---------------------
First the tool verifies the files on the USB. Next Windows unpacks and
installs them. The bar shows one task at a time. A new task can restart
at zero. During quiet periods the timer keeps moving. Leave the window
open until the result appears. Unpacking at 100% is only one step.

If a window closed unexpectedly, check that Windows servicing has stopped
before attempting another update. Reopen the tool for its recommendation.
A log ending with "Expand" only proves that unpacking started. Check the
build after a requested restart. If the same preparation step is offered
again after reboot, save the log for review before repeating it.

Find the latest _updates.log in LOGS\<unit>\. It contains the package,
progress, elapsed time and installer result. For a Windows servicing
failure, also check %WINDIR%\Logs\DISM\dism.log and
%WINDIR%\Logs\CBS\CBS.log.

FOR THE LEAD TECHNICIAN
-----------------------
A KB number identifies Microsoft's article about an update. An MSU is
the installer file. One update may need several MSUs. The tool passes
the target file to Windows servicing, which can use adjacent checkpoint
files. Leave those files together. Never install each one by hand.

Use UPDATE_USB.cmd for kit maintenance. The active list in Packages.json
records the target build, release dates, prerequisites, Microsoft file
URLs, sizes and SHA-256 digests. If the Windows branch or architecture
does not match these cached updates, choose 2 for the online check.

Online software scans use the laptop's configured Windows Update service.
They omit optional offers and recognized previews and feature upgrades.
The driver list can include optional drivers. Recognized firmware and
BIOS updates are filtered.

  POST_UPDATES.cmd demo     Simulate the one-line progress display.
  POST_UPDATES.cmd verify   Check every MSU without installing anything.

Microsoft package deployment and Windows Update Agent
https://learn.microsoft.com/windows/deployment/update/catalog-checkpoint-cumulative-updates
https://learn.microsoft.com/windows/win32/wua_sdk/searching--downloading--and-installing-updates
