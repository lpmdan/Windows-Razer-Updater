  ///  R A Z E R    /    WINDOWS BENCH                       QUICK START
==========================================================================

  RUN_WORKFLOW.cmd     Upgrade a factory-reset laptop in four stages.
  POST_UPDATES.cmd     Finish updating that laptop at the welcome screen.
  UPDATE_USB.cmd       Refresh the copy of the updates stored on this kit.

Start after a fresh F9 factory reset. Stop at the first Windows welcome
screen (OOBE). Do not create a customer account or boot from this USB.

Keep AC power and the same USB connected. Launch RUN_WORKFLOW.cmd once at
each of the four screens. The drive letter may change. Nothing starts by
itself on the next desktop. Press Enter at a confirmation to cancel.

  SCREEN                       HOW TO LAUNCH                    TYPE
  ----------------------------------------------------------------------
  1   First OOBE               Shift+F10, E:\RUN_WORKFLOW.cmd    START
  2   defaultuser0 desktop     Run as administrator              AUDIT
  3   Administrator / Audit    Cancel Sysprep, run as admin      DELETE
  4   New OOBE                 Shift+F10, E:\RUN_WORKFLOW.cmd    CLEAN

Replace E with the USB letter. On some keyboards use Shift+Fn+F10.
For a kit inside FINAL BUILD, run "E:\FINAL BUILD\RUN_WORKFLOW.cmd".
To find the launcher at a command prompt, paste this one line.

  for %D in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do @if exist %D:\RUN_WORKFLOW.cmd echo %D:

1   FIRST OOBE
    Once a day the kit checks Microsoft for newer Windows and .NET files.
    If offered, press Enter or 1 to use the kit as it is. Choose 2 to
    refresh the USB first, or 3 for details. An unavailable network does
    not block Setup. You still confirm the actual upgrade separately.

    If the welcome screen is visible but Windows reports OOBE False, a
    fresh job offers [y/N] instead of START. Type Y to start Setup once
    and accept the license terms. N or Enter cancels without saving a job.
    Check the media name and free space. START confirms acceptance of
    Microsoft's license terms. Windows Setup upgrades in place. The loader
    shows elapsed time and Windows' reported progress. LIVE means no current
    percentage. A stationary percentage can be normal. Keep the window open.
    After the first reboot Windows controls the screen. Let all restarts
    finish. Do not start Setup again.

2   DEFAULTUSER0 DESKTOP
    Confirm the upgraded desktop is usable and check the Windows build
    shown on screen. Right-click RUN_WORKFLOW.cmd and run as administrator.
    AUDIT restarts into Audit Mode. Do not send this desktop directly back
    to OOBE. If Windows asks for an unknown password, stop and report it.

3   AUDIT MODE
    Wait for the built-in Administrator desktop. Cancel the idle System
    Preparation Tool dialog. Do not click OK or select Generalize.
    DELETE removes the old defaultuser0 profile and local account by their
    recorded security identifier (SID). The kit verifies removal and asks
    Windows to restart into OOBE.

4   NEW OOBE
    Confirm the welcome screen responds and shows no sign-in loop. The kit
    checks for a replacement account with a different SID. Leave it alone.
    If the OOBE flag is off, the Stage 3 checkpoint, new boot and replacement
    desktop can qualify for a backup question. Type Y only if the final
    welcome screen really is visible. Enter or N leaves rollback available.
    This extra question is skipped when Windows detects OOBE normally.
    CLEAN permanently removes Windows.old, including prior files and the
    option to roll back the upgrade. Wait for the green COMPLETE message.
    Keep the USB connected for the optional updates below. If skipping
    updates, close the prompt and remove the USB. Leave the first setup
    screen for the customer. Do not create an account.

OPTIONAL UPDATES AFTER COMPLETE
-------------------------------
Run "E:\FINAL BUILD\POST_UPDATES.cmd" at the welcome screen with Shift+F10.
Follow the recommendation in the menu. No update numbers to look up.

  1   Windows from USB. Type INSTALL, wait and follow the restart advice.
      Some laptops need a preparation pass. Reopen the tool after each
      restart. Choose 1 again only when the tool recommends it.
  2   Check online for remaining Windows and .NET fixes. Review the list.
      Type ALL and then INSTALL for all listed fixes, or Enter to skip.
  3   Check drivers if a device needs attention. Select individual drivers.
  4   Offline app fixes for .NET Framework. Normally handled by option 2.

After any required restart, recheck option 2. Verify the welcome screen
works before handoff. See POST_UPDATES\README.txt for the full bench guide.

REFRESH THE KIT DURING DOWNTIME
-------------------------------
Open UPDATE_USB.cmd on a networked bench PC. It checks Microsoft every
time. Choose 1 to refresh the USB. Leave it connected until the tool
finishes. Choose 2 to check the saved files, or 3 for details. Nothing
installs on the bench PC. Interrupted downloads can resume on the next
refresh. For command-line options and recovery see MAINTENANCE\README.txt.

The refresh leaves the factory recovery partition, drivers, Windows ISO
and scripts alone. Your lead technician handles new media separately.

IF A STEP STOPS
---------------
Read the STOP message. Use E:\RUN_WORKFLOW.cmd status to check the current
screen, unit ID and checkpoint without changing anything. Keep that unit's
LOGS and STATE files with the error code. A checkpoint names the next
expected screen. Never edit it to advance a job.

* If Setup or Sysprep is busy, wait. Only cancel the idle Audit welcome
  dialog. For a missing ISO or elevation error, fix that item and relaunch.
* If Setup returns an error, check the code and Windows logs listed in
  Debugging\VM_CHECKLIST.txt. A SetupFailed retry is available at the first
  OOBE after the problem has been resolved and no Windows.old exists.
* If the account, screen or unit is wrong, check the USB and wait for the
  expected screen. Do not remove an account manually. If Sysprep failed,
  preserve the diagnostics and restore the VM snapshot or F9 image.
* If Windows retains files, leave the unit at final OOBE. Wait for cleanup
  to finish, close any other Disk Cleanup session and retry CLEAN. Report
  persistent leftovers. Do not hand off the unit as complete.
* If a checkpoint was interrupted, or Windows rolls back or loops, stop
  and give the lead technician the unit ID, log and checkpoint. Do not
  force another upgrade or erase state during the job.

PREPARE A USB
-------------
Use writable NTFS or exFAT media. A 64 GB drive leaves room for growth.
A 32 GB drive works when it has enough free space for the new files
alongside the old ones. FAT32 cannot hold the large installation files.
Copy all three launchers, ENGINE, Debugging, MAINTENANCE and POST_UPDATES.
Keep exactly one approved Windows Home image in ISO\. Copy the full
POST_UPDATES folder as a unit so Packages.json matches its files.
Keep the ISO, STATE and LOGS on an existing kit intact. Never mirror
an empty STATE folder over jobs in progress.

Use a clean master when making more kits. LOGS and STATE are created
automatically on the USB. They stay with the kit and are never copied onto
the client by the scripts. Different installations get separate records.
LOGS\<unit> contains the launches and optional update logs for that unit.
The five most recently used unit folders are kept. Starting a sixth unit
expires the least recently used unit's toolkit logs. Reusing a unit
refreshes its place. Save important failure logs before rotating the USB.
Older flat kit logs are grouped on the next logged launch. The small
STATE\<unit>.json checkpoints remain independent of log rotation.

DEBUGGING
---------
For testing only. Each launcher runs exactly the selected action after
confirmation. It ignores the detected setup screen, all saved checkpoints
and previous logs. It writes a fresh log without changing production state.
Use the next debug launcher yourself if continuing a manual test.

Debugging\STAGE_1.cmd           First OOBE, start the ISO upgrade.
Debugging\STAGE_2.cmd           Upgraded defaultuser0 desktop to Audit Mode.
Debugging\STAGE_3.cmd           Audit Mode, remove defaultuser0, reboot to OOBE.
Debugging\STAGE_4.cmd           CLEAN removes Windows.old and setup files.

Confirm the screen yourself. Stage 3 targets the current local defaultuser0
and refuses a loaded profile. Stage 4 does not check for a replacement
account or require Stage 3 evidence. It permanently removes rollback files.
All four require elevation. If a Windows tool is busy, wait and try again.
Use RUN_WORKFLOW.cmd without a stage argument for normal customer units.

Debugging\SHOW_STATUS.cmd       Read the live system and checkpoint.
Debugging\PREVIEW_LOADER.cmd    Watch a five-second simulation.
Debugging\VM_CHECKLIST.txt      Pilot tests, diagnostics and Windows limits.

Validate this workflow on a disposable VM and a representative F9-reset
unit before handing out production kits.
