  ///  R A Z E R    /    LAPTOP UPDATES                         WINDOWS 11
==========================================================================

At the first working country or language screen, keep AC and USB connected.
Finish the upgrade and any Audit steps first. Do not make a customer account.

QUICK START
-----------
  After RUN_WORKFLOW.cmd verifies 26H2 or finishes ISO cleanup, answer Y
  to the optional update question. This starts the same recommended pass
  as choosing Y in POST_UPDATES.cmd. Never start both windows. Both use the same unit
  records and check the installed build and .NET package after restart.

  To start later or continue after a restart, press Shift+F10 and run
  E:\POST_UPDATES.cmd or "E:\FINAL BUILD\POST_UPDATES.cmd". Substitute
  the drive letter Windows assigned this time. Choose Y and press Enter.

  Y accepts the applicable terms for recommended updates. Read any separate
  license prompt. N or Enter skips a question. Confirm a restart with Y
  only after saving work. If you defer it, restart normally before more
  servicing. From the command prompt you can run shutdown /r /t 0

  When Windows returns to the welcome screen, reopen POST_UPDATES.cmd
  and choose Y. Repeat while Windows requests a restart. The tool checks
  the new boot and installed versions before choosing the next packages.

ONCE PER DAY ON THIS USB
------------------------
  The first approved pass with a connection checks Microsoft's Catalog for
  newer Windows and .NET packages. A new release shows its KB and date.
  Press Y within 12 seconds to refresh the shared USB first. This can add
  several GB and take considerably longer. N, Enter, Esc or no response
  keeps the existing files. The same day's later passes show a reminder.
  UPDATE_USB.cmd can refresh the kit at any time between jobs. An offline
  pass uses the existing files. Verification and downloads are separate
  from the approval to install changes on this laptop.

OPTIONS
-------
  Y   Recommended. Use the USB and the configured Windows Update service.
      When a large local Windows package is due, the early online scan
      selects independent security tools, including KB890830 when Windows
      allows it. A potential MSRT restart is checked before the USB batch.
      Other online offers wait for the full scan after Windows is current.
      After a successful batch the tool looks for newly available versions.
      It can install up to three batches with the same approval. It skips
      repeat update IDs and stops scanning on a failure, required restart
      or no further progress. Separate license terms still require approval.
      Offline, run eligible local updates and finish online later.

  1   USB Windows + .NET. Confirm with Y. Use the local batch without an
      online software scan. The optional USB refresh still appears if due.

  2   Review online. Y installs all software in the current list and accepts
      its terms. To pick a subset, enter numbers such as 1,3 and confirm
      with Y. Enter alone skips installation. This runs one scan only.

  3   Drivers. Choose individual device numbers only, then confirm with Y.
      Match the actual hardware. Skip uncertain offers and check Razer
      support for the exact model. Follow the bench procedure for firmware.

  4   USB .NET Framework 4.8.1 only. Confirm with Y. This update changes a
      servicing package version, so the Windows build number can stay put.

  5   Retry or reinstall. Choose W for the next eligible Windows package
      or D for .NET. Inspect the previous result, then confirm with Y.
      If the target is already installed, the kit asks explicitly before
      submitting it again. Enter cancels. DISM may keep an installed copy.
      The kit never uninstalls anything to force a reinstall or downgrade.
      This option skips the daily refresh. Close the tool and choose
      UPDATE_USB.cmd option 4 first if you want fresh KB files.

  After a power loss let Windows settle. Check POST_UPDATES.cmd status.
  Finish any required restart first. If a retry is offered after a prior
  attempt, review the log, choose Y to retry or press Enter to stop.
  The history records starts before submitting work and keeps prior
  results after the restart receipt is retired. A target confirmation
  means the required version or a newer version was found. It cannot
  distinguish a reinstall from Windows retaining an installed version.
  Older logs may provide evidence of an attempt without a result.
  A damaged restart record or a .new file requires review before USB retry.

  Online offers are checked by update ID and revision, with recent Windows
  Update history and prior USB KBs also checked. Previously attempted
  offers need another Y. A different revision can share a KB number.
  Windows owns its online download cache. The kit leaves that cache intact.
  KB890830 is a versioned online tool. Finish with option 2 after restarts.

WHAT WINDOWS CAN COMBINE
------------------------
  Only x64 Windows 11 26H2 (build 26300) uses these local monthly batches.
  For a feature upgrade start RUN_WORKFLOW.cmd. The .NET MSU here is for
  26H2. Earlier Windows versions can use the online scan.

  A build below 26300.9550 first needs the fixed September baseline.
  The main monthly package follows on a subsequent pass. If required,
  the kit installs the approved servicing stack and checks it before
  continuing. When both Windows and .NET are due it sends both targets
  to one DISM /Add-Package session with /NoRestart. DISM can find an
  adjacent checkpoint MSU automatically. Keep each set together.

  On the same date, a completed early scan is remembered through the
  restart record, even if there were no independent tools to install.
  It never replaces the full scan. A declined selection is still pending.

  A successful pass can still require a reboot. Dependent packages must
  wait for Windows to commit the prerequisite. A pending reboot or another
  installer defers new work. Never force a second DISM or WUSA process.
  The tool checks CBS package versions so newer .NET fixes are kept.

  Online scans filter recognized previews, upgrades, interactive installers
  and firmware. Software excludes optional offers. Drivers can include
  optional items. Normal selected updates install together. Windows can
  require a separate session for an exclusive update. Rescan after restarts.

HOW THE MAIN LAUNCHER PREPARES 26H2
------------------------------------
  RUN_WORKFLOW.cmd handles this step at the first welcome screen on x64
  Windows 11 Home, Home N, Home Single Language, Pro and Pro N. It checks
  the actual release and build, known local compatibility holds and the
  factory session. Approve each step separately. After each restart,
  wait for the welcome screen, press Shift+F10 and reopen RUN_WORKFLOW.cmd.

  Source build                    First job
  26100 or 26200, revision 9550+  Enable 26H2 with KB5121794.
  Revision 4349 through 9549       Prepare with the approved KB5143899
                                   if still on the USB. This includes the
                                   monthly Windows fix. Check the required
                                   servicing stack first.
  Earlier or changed monthly set   Prepare with the fixed KB5124010 set.
                                   This September preview is retained for
                                   Microsoft's specific prerequisite.
  26300 with version 26H2          Skip the feature change. Check monthly
                                   updates, including .NET, as usual.

  A future 26H2 Catalog entry alone does not establish compatibility with
  24H2 or 25H2. After a refresh, the fixed baseline remains available.
  Prepare and enable on separate boots. The switch must result in 26300.
  No ISO or Audit step runs during a successful package upgrade.
  Do not use the switch on 26H1, LTSC or a machine under a safeguard hold.
  Use Windows Update if compatibility is uncertain.

  Platform\Enablement contains Microsoft's x64 KB5121794 MSU. Microsoft
  lists Windows Update and WSUS as its distribution channels. This kit
  uses a verified copy from Microsoft's delivery network for offline DISM.
  Platform\Stack contains the servicing CAB from the supplied KB5143899
  MSU. The kit checks for SSU 26100.9971 or higher before that Windows
  package. Both fixed files have exact sizes and SHA-256 hashes in
  Platform.ps1. Restore a damaged folder from the verified master.

PROGRESS AND RECOVERY
---------------------
  For 0x800F081F on KB5143899, connect to Windows Update. Microsoft
  reports that Windows can repair missing components automatically. Try
  option 2 after repair. Keep CBS and DISM logs if the error repeats.

  A blue recovery screen or an unresponsive OOBE
  blocks handoff. Stop kit work. Leave AC connected and follow the Windows
  recovery prompts on a network. Keep logs for the lead if it repeats.

  The timer tracks the current operation. BUSY means Windows has not
  provided a recent percentage. Unpacking can reach 100% before installation
  begins. DISM wait measures time since the last progress change. The
  USB log includes the last phase and recent CBS and DISM file activity.
  A long wait alone cannot establish a hang. Look for the result and
  restart instructions. Do not unplug the
  USB, power off or close the window while servicing is active.

  If a file fails verification, other independent fixes may still run.
  Use option 2 to retry online. Ask the lead to verify the USB. If a network
  or policy blocks updates, log the outstanding work. Never bypass policy
  or create an account just to scan. A zero exit code alone is not proof
  that the machine has every update.

  Keep STATE\<unit>.history.jsonl, LOGS\<unit>\*_updates.log and
  STATE\<unit>.updates.json, including
  any interrupted .new file. This restart record is separate from the
  upgrade checkpoint. A missing target after a restart blocks automatic
  reinstallation. Use option 2 to review or 5 for a confirmed retry. Check
  %WINDIR%\Logs\DISM\dism.log and %WINDIR%\Logs\CBS\CBS.log for errors.

HANDOFF
-------
  Finish every restart. Recheck option 2 until there are no outstanding
  eligible software updates. Check Windows Update for hardware drivers
  and Razer support for this model. Test Wi-Fi, graphics, audio and input.
  Confirm the welcome screen responds after booting without the USB. Stop
  there. Check unresolved servicing or activation warnings before handoff.

  POST_UPDATES.cmd status    Read OS, restart status and USB targets.
  POST_UPDATES.cmd verify    Verify all approved USB payloads. No install.
  POST_UPDATES.cmd demo      Preview the progress display only.

  See ..\MAINTENANCE\README.txt for USB refresh and repair.
  See ..\Debugging\VM_CHECKLIST.txt for pilot and recovery checks.

https://support.microsoft.com/en-us/servicing/os/windows-11/2026/09/kb5124010-windows-11-24h2-25h2-update
https://support.microsoft.com/en-us/servicing/os/windows-11/2026/12/kb5143899-windows-11-24h2-25h2-26h2-update
https://support.microsoft.com/en-us/servicing/os/windows-11/2026/09/kb5121794-feature-update-to-windows-11-version-26h2
https://learn.microsoft.com/windows/deployment/update/catalog-checkpoint-cumulative-updates
https://learn.microsoft.com/windows/win32/wua_sdk/searching--downloading--and-installing-updates
https://learn.microsoft.com/windows/win32/api/wuapi/ne-wuapi-installationimpact
