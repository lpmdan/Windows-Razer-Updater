  ///  R A Z E R    /    WINDOWS BENCH                       QUICK START
==========================================================================

  RUN_WORKFLOW.cmd     Start here. Return here after an upgrade restart.
  POST_UPDATES.cmd     Finish Windows and .NET updates or review drivers.
  UPDATE_USB.cmd       Refresh or verify the packages saved on this drive.

FOR THE TECHNICIAN
------------------
  1   Begin with a freshly F9-reset bench unit at the first Windows welcome
      screen (OOBE). Leave AC power and the same trusted, writable USB
      connected. Start Windows normally from the internal drive. Do not
      make a customer account or continue through the region questions.

  2   Press Shift+F10 (sometimes Shift+Fn+F10). Replace E with the USB
      drive letter. For a kit in a folder, include the quotes.

          E:\RUN_WORKFLOW.cmd
          "E:\FINAL BUILD\RUN_WORKFLOW.cmd"

      Use dir E:\ to check the drive. The letter can change after a restart.
      Use RUN_WORKFLOW.cmd status to see the build and next step safely.

  3   Check the unit, build and instruction on screen. Type Y and press
      Enter to approve the displayed step. N or Enter skips it. Approving
      an upgrade accepts the Microsoft license terms and includes a restart.
      During an install keep the window open. LIVE or BUSY means the timer
      is running without a current percentage. Unpacking may reach 100%
      before installation starts. Windows controls the restart screens.

  4   Follow the route shown below. At a working welcome screen you can
      answer Y for the optional recommended updates, or N to leave them
      for later. The normal route never needs a KB number or a long word.

FAST PATH   /   24H2 AND 25H2
-----------------------------
  The launcher checks the actual build, version, edition and architecture.
  On supported x64 Home and Pro family images, it uses Microsoft's small
  26H2 enablement package. This route stays at the welcome screen. There
  is no ISO setup, Audit Mode, account deletion or rollback cleanup.

  If Windows needs preparation, Y stages the required stack when needed
  and the selected cumulative update. Let all Windows restarts finish.
  Use Shift+F10 and RUN_WORKFLOW.cmd again. Check the displayed version
  and answer Y to the 26H2 switch. If already prepared, only this switch
  is needed. After the restart, reopen the same launcher to verify build
  26300 and choose whether to run post-updates.

  An existing 26H2 image goes straight to the update offer. An older,
  compatible image can use the ISO route. Unsupported branches, conflicting
  versions and detected compatibility holds stop for review. The offline
  check cannot see every Microsoft hold. Use approved factory images only.

ISO PATH   /   FOUR SCREENS
---------------------------
  1   FIRST OOBE
      Confirm the correct media, sufficient space and AC power. Y starts
      in-place Windows Setup. Let all restarts finish. If Windows requests
      personalization, complete the required screen before continuing.
      Never restart Setup just because a desktop has not appeared yet.

  2   DEFAULTUSER0 DESKTOP
      Wait for a usable desktop. If the console does not appear, right-click
      RUN_WORKFLOW.cmd and choose Run as administrator. Y records the old
      temporary account's security identifier (SID) and enters Audit Mode.
      Do not send this desktop straight back to OOBE. Never guess a password.

  3   BUILT-IN ADMINISTRATOR / AUDIT
      Cancel the idle System Preparation Tool dialog. Do not click OK or
      Generalize. If it is working, wait. The launcher can wait two minutes
      for the idle dialog to close. Run as administrator if needed.
      Y removes only the recorded defaultuser0 and its unloaded profile
      via Windows. It checks the result before asking Sysprep for OOBE.

  4   NEW OOBE
      At the new country or language screen use Shift+F10 and the launcher.
      Check the screen responds and there is no sign-in loop. The old SID
      must be gone. Windows must have made a replacement with a different
      SID. Leave this new account alone. Y permanently removes Windows.old,
      old installation files and the option to roll back. If uncertain,
      press Enter to preserve rollback. Wait for COMPLETE.

  During ISO steps the kit tries to reopen its console at the two expected
  desktop sign-ins. No password is stored. It cannot accept personalization
  or approve a step for you. Use Shift+F10 at OOBE. If OOBE detection is
  inconclusive the launcher can accept a matching factory session with a
  manual confirmation. Always check the actual screen first.

MONTHLY UPDATES AND HANDOFF
---------------------------
  Choose Y at the completion offer or reopen POST_UPDATES.cmd and choose Y.
  The first connected pass of the day checks Microsoft for newer USB files.
  A new KB notice waits 12 seconds. Press Y to refresh the USB first.
  This can take considerably longer. N, Enter or no input keeps the current
  files. The recommended pass continues. Only the timed notice accepts a
  single key without Enter.

  Windows and .NET fixes are grouped when possible. Some prerequisites
  need their own restart. Confirm the restart with Y. When the country
  screen returns, press Shift+F10 and run POST_UPDATES.cmd again to verify
  the last pass and pick up the rest. The main launcher can also offer
  further updates after a completed job. It never repeats account cleanup.

  POST_UPDATES.cmd choices
      Y   Recommended USB + eligible online software.
      1   Local Windows and .NET batch.
      2   Online software review. Y selects all, or enter listed numbers.
      3   Hardware drivers. Choose only the relevant device numbers.
      4   Local .NET Framework update only.

  Finish all restarts. Use 2 for the final online software check. Check
  Windows Update for hardware drivers and Razer support for the exact model.
  Test Wi-Fi, sound, graphics, keyboard and touchpad. Verify the unit boots
  to a responsive welcome screen without the USB or a password prompt.
  Leave it at that screen. Record any incomplete checks before handoff.
  See POST_UPDATES\README.txt for the update and recovery guide.

IF A STEP STOPS
---------------
  Keep the unit's LOGS and STATE files and the exact error code. Check
  RUN_WORKFLOW.cmd status. Never edit a checkpoint to skip a screen.

  * Busy tool, missing elevation or pending restart. Finish current work,
    fix the condition and reopen the indicated launcher.
  * Package problem. Check POST_UPDATES.cmd verify. Try online option 2
    for missing fixes. A failed feature step can offer the ISO after
    checking the logs. RUN_WORKFLOW.cmd iso requests the full ISO route
    on an eligible source. It cannot override a hold or an active job.
  * Setup error. Review Panther and SetupDiag. Resolve the issue before
    retrying. Keep rollback files if Setup rolled back or is interrupted.
  * Wrong SID, sign-in prompt or unresponsive welcome screen. Stop before
    deletion or cleanup. Keep the old installation. Report the unit ID.
  * Recovery OOBE. A blue "Hi there" page may lead to "Why did my PC
    restart?" even after successful updates. Do not hand off or proceed
    with cleanup. Connect AC and a network and follow Windows recovery.
    If this repeats, keep the logs and ask the lead to review the image.
  * Cleanup left files. Wait for file locks to clear, close other cleanup
    sessions and retry the final step. Preserve any interrupted .new files.
  * Confirmed Sysprep failure or unrecoverable boot/sign-in loop. Do not
    retry Sysprep. Have the lead review the evidence. Reset a failed bench
    image and use standard Windows Update if it cannot be recovered.

PREPARE AND MAINTAIN THE USB
----------------------------
  Use writable NTFS or exFAT media. A 64 GB drive leaves room for growth.
  FAT32 cannot hold the big packages. Copy all three launchers and the
  complete ENGINE, ISO, POST_UPDATES, MAINTENANCE and Debugging folders.
  Keep exactly one approved Windows 11 26H2 ISO. Verify the media supports
  the source edition, architecture and system UI language. Do not mix
  script versions, edit package hashes or drop extra MSUs into folders.

  Run UPDATE_USB.cmd on the copy you want to refresh. Choose 1 to update,
  2 to verify, or 3 for details. The tool updates the Windows and .NET
  cache only. See MAINTENANCE\README.txt for offline and recovery behavior.

  Make new kits from a clean master. Keep the working drive's existing
  STATE and LOGS intact. Do not overwrite an in-progress unit's records.
  The five most recently used unit log folders are retained. Export needed
  diagnostics before rotation. STATE\<unit>.json tracks upgrade checkpoints.
  STATE\<unit>.updates.json tracks pending monthly work independently.

  Debugging\SHOW_STATUS.cmd        Inspect this unit and the current route.
  Debugging\PREVIEW_LOADER.cmd     Preview the progress bar.
  Debugging\RUN_TESTS.cmd          Run the safe offline regression tests.
  Debugging\VM_CHECKLIST.txt       Live tests, troubleshooting and references.
  Debugging\VALIDATION.txt         Pilot results and known limitations.

  Debugging\STAGE_1.cmd through STAGE_4.cmd perform real individual actions.
  They bypass normal checkpoint history. Keep them for disposable tests.
  Pilot the final kit on a representative F9-reset model before wider use.
