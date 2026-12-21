  ///  R A Z E R    /    WINDOWS BENCH                       QUICK START
==========================================================================

  RUN_WORKFLOW.cmd     Start here. Return here after an upgrade restart.
  POST_UPDATES.cmd     Finish Windows and .NET updates or review drivers.
  UPDATE_USB.cmd       Refresh or verify KBs and the approved ISO on this drive.

TWO MANUAL LAUNCHES ON THE ISO ROUTE
------------------------------------
  After personalization, on the defaultuser0 desktop, open the USB in
  File Explorer. Right-click RUN_WORKFLOW.cmd and select Run as
  administrator. Approve elevation. Look for 02 / 04. If that step is
  already open, use it. Do not wait for a startup window.

  Audit Mode can open the console automatically. Cancel the idle System
  Preparation Tool dialog. Complete 03 / 04 and let Windows restart.

  At the NEW country or language screen, press Shift+F10. Check the USB
  letter again with dir E:\ and substitute the correct letter below.
  Run exactly one of these commands. Look for 04 / 04.

      E:\RUN_WORKFLOW.cmd
      "E:\FINAL BUILD\RUN_WORKFLOW.cmd"

  Wait for verified cleanup. If you choose Y for updates, that starts the
  same pass as choosing Y in POST_UPDATES.cmd. After a monthly restart, use Shift+F10
  and E:\POST_UPDATES.cmd or "E:\FINAL BUILD\POST_UPDATES.cmd".
  Never start a second installer while the first window is working.

NETWORK AND ACTIVATION
----------------------
  Keep Ethernet disconnected and Wi-Fi offline through Setup, Audit and
  cleanup when background updates or drivers would interfere. These steps
  use local media. If Windows Settings is available, you can use Windows
  Update > Pause updates temporarily. From a command prompt you can try
  start ms-settings:windowsupdate
  Wait for existing installations and restarts to finish. OOBE may block
  Settings. Pause alone cannot guarantee that all device setup stops.
  The kit checks for an active installer and leaves services and policies
  unchanged. Use Windows Update > Resume updates before online servicing.

  After successful ISO cleanup the kit runs Windows activation (/ato)
  and checks its expiration (/xpr) if Windows detects Internet access.
  Check both command results and the independent license status. A
  completed cleanup does not prove activation. If offline, reconnect
  and rerun RUN_WORKFLOW.cmd at final OOBE. It skips completed cleanup.
  A later approved POST_UPDATES.cmd pass can also catch up at this screen.
  If activation remains unconfirmed, check Settings > System > Activation
  and give the error to the lead. The kit never changes product keys.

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
      Finish personalization, then launch RUN_WORKFLOW.cmd as administrator
      from the USB unless step 2 is already open. Y records the old
      temporary account's security identifier (SID) and enters Audit Mode.
      If Windows still has servicing to finish, the launcher first offers
      one normal restart. Y preserves both accounts and rollback. Reopen
      on the same desktop. If servicing is still pending, check the log.
      Do not send this desktop straight back to OOBE.

  3   BUILT-IN ADMINISTRATOR / AUDIT
      Cancel the idle System Preparation Tool dialog. Do not click OK or
      Generalize. If it is working, wait. The launcher can wait two minutes
      for the idle dialog to close. Run as administrator if needed.
      Y removes only the recorded defaultuser0 and its unloaded profile
      via Windows. It checks the result before asking Sysprep for OOBE.

  4   NEW OOBE
      At the new country or language screen use Shift+F10. Run
      RUN_WORKFLOW.cmd manually. Check the screen responds. The old SID
      must be gone. Windows must have made a replacement with a different
      SID. Leave this new account alone. Y permanently removes Windows.old,
      old installation files and the option to roll back. If uncertain,
      press Enter to preserve rollback. Disk Cleanup gets a window refresh
      every 30 seconds when possible. Wait for folder verification and
      COMPLETE, even if the window shows 100%. Check the activation result.

  Desktop reminders are best effort. Allow the Windows PowerShell prompt
  for your approved upgrade if asked. A reminder cannot approve a step.
  RUN_WORKFLOW.cmd manual skips setting up the next
  reminder. Use Shift+F10 at OOBE. If OOBE detection is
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

  Recommended mode checks for new software that becomes available as
  preceding updates finish. It runs up to three online batches and stops
  at a required restart. If the console asks for a final check, choose 2.
  With option 2, Y installs all listed software. Use numbers to pick a subset.

  POST_UPDATES.cmd choices
      Y   Recommended USB + eligible online software.
      1   Local Windows and .NET batch.
      2   Online software review. Y selects all, or enter listed numbers.
      3   Hardware drivers. Choose only the relevant device numbers.
      4   Local .NET Framework update only.
      5   Retry or reinstall one USB target. W for Windows, D for .NET.

  Normal passes skip already satisfied USB targets. A recorded attempt
  needs a separate Y before a retry. Option 5 checks the live version and
  asks again before submitting an installed target. Enter cancels.
  Windows can skip an installed package. Newer versions are never removed.
  To get fresh files first, close the installer and use UPDATE_USB.cmd.

  An older ISO can need two different Windows KBs. On the supplied kit
  KB5124010 prepares build 26300.9550, then KB5143899 targets 26300.10253.
  This includes the KB5143579 security fixes for 26300.10251. KB890830 is
  the online Malicious Software Removal Tool. Confirm with option 2 after
  the last restart. A future Catalog refresh can change the target.

  Finish all restarts. Check that an online scan found no remaining
  eligible software. Use 2 if you still need that check. Review
  Windows Update for hardware drivers and Razer support for the exact model.
  Test Wi-Fi, sound, graphics, keyboard and touchpad. Verify the unit boots
  to a responsive welcome screen without the USB.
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
  * Wrong SID or unresponsive welcome screen. Stop before
    deletion or cleanup. Keep the old installation. Report the unit ID.
  * Recovery OOBE. A blue "Hi there" page may lead to "Why did my PC
    restart?" even after successful updates. Do not hand off or proceed
    with cleanup. Connect AC and a network and follow Windows recovery.
    If this repeats, keep the logs and ask the lead to review the image.
  * Cleanup left files. Wait for file locks to clear, close other cleanup
    sessions and retry the final step. Preserve any interrupted .new files.
  * Confirmed Sysprep failure. Do not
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

  Run UPDATE_USB.cmd on the copy you want to refresh. Choose 1 for newer
  Windows and .NET packages, 2 to verify KB files, or 3 for details.
  Choose 4 for fresh copies of the saved versions, even if current.
  Choose 5 to verify Windows11_26H2.iso or replace it from a fresh
  Microsoft 64-bit Download link. Select English (United States), x64.
  That filename is reserved for the approved ISO. Both size and SHA-256
  must match. A different release requires a new media review. See
  MAINTENANCE\README.txt for download recovery and verification.

  Make new kits from a clean master. Keep the working drive's existing
  STATE and LOGS intact. Do not overwrite an in-progress unit's records.
  The five most recently used unit log folders are retained. Export needed
  diagnostics before rotation. STATE\<unit>.json tracks upgrade checkpoints.
  STATE\<unit>.updates.json tracks pending monthly work independently.
  STATE\<unit>.history.jsonl keeps attempts and results across both launchers.

  Debugging\SHOW_STATUS.cmd        Inspect this unit and the current route.
  Debugging\PREVIEW_LOADER.cmd     Preview the progress bar.
  Debugging\RUN_TESTS.cmd          Run the safe offline regression tests.
  Debugging\VM_CHECKLIST.txt       Live tests, troubleshooting and references.
  Debugging\VALIDATION.txt         Pilot results and known limitations.

  Debugging\STAGE_1.cmd through STAGE_4.cmd perform real individual actions.
  They bypass normal checkpoint history. Keep them for disposable tests.
  Pilot the final kit on a representative F9-reset model before wider use.
