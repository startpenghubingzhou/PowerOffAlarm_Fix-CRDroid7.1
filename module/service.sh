#!/system/bin/sh
# =============================================================================
#  Fingerprint latch (merged into PowerOffAlarm_Fix-CRDroid7.1)
# -----------------------------------------------------------------------------
#  Problem : On alarm-boot (shutdown alarm), vendor.fps_hal is auto-started by
#            `class late_start` at ~11s into boot, which falls right into the
#            alarm screen-on / auto-auth window. That auth gets cancelled and
#            leaves the fpc1020 driver / TEE in a bad state -> fingerprint dead
#            until a full cold reboot.
#  Fix     : On ALARM boot only, hold vendor.fps_hal stopped across the whole
#            dangerous window (DELAY seconds past boot_completed), THEN release
#            it. The HAL simply never runs while the bad state would be
#            produced, so it is never produced. Normal boot is untouched.
#  Requires: KernelSU / Magisk style root. `ctl.stop/start` under enforcing was
#            verified avc-free on this device (u:r:ksu:s0).
#
#  ---- Config file: /data/local/tmp/power_off_alarm_fix_data (no repack) ------
#  Format is key=value, one per line, e.g.:
#       delay=40
#       log=1
#  Supported keys (both OPTIONAL, both have safe defaults):
#       delay=N  seconds to hold the HAL after boot_completed. Default 60.
#                delay=0 turns the WHOLE latch OFF (stock behaviour), which is
#                the opt-out for kernels that don't have this bug.
#       log=1    enable the log file (/data/local/tmp/power_off_alarm_fix.log).
#                Default is 0 -> NO log file is created at all.
#  If the file is absent, or a key is missing / empty / non-numeric, the
#  defaults apply: delay=60, log=0.
#
#  Total wait after alarm-boot ~= (time to boot_completed) + delay.
#  Tune the delay down step by step (60 -> 50 -> 40 ...) until fingerprint
#  STARTS failing after alarm-boot, then go back up one step. 60 is known-safe.
#
#  Examples:
#       su -c 'printf "delay=40\nlog=1\n" > /data/local/tmp/power_off_alarm_fix_data'
#       su -c 'rm /data/local/tmp/power_off_alarm_fix_data'   # back to defaults
# =============================================================================

LOG=/data/local/tmp/power_off_alarm_fix.log
HAL=vendor.fps_hal
CONF=/data/local/tmp/power_off_alarm_fix_data
DELAY=60   # DEFAULT: seconds to keep HAL down after boot_completed.
           # Used when the conf is absent / delay missing / non-numeric.
DISABLED=0
LOGEN=0    # DEFAULT: log OFF (no log file). Set log=1 in the conf to enable.

# Runtime override without repacking. Read power_off_alarm_fix_data (key=value):
#   delay=N -> hold HAL down for N seconds (instead of default 60)
#              delay=0 DISABLEs the whole latch (opt-out for kernels that
#              don't have this bug), behave like stock
#   log=1   -> write the log file;  log=0 / absent (default) -> no log at all
# Missing / empty / non-numeric values fall back to the defaults above.
if [ -f "$CONF" ]; then
    d=$(grep -E '^[[:space:]]*delay[[:space:]]*=' "$CONF" | head -n1 | cut -d= -f2 | tr -d '[:space:]')
    case "$d" in
        ''|*[!0-9]*) : ;;                        # keep default 60
        *) if [ "$d" -eq 0 ]; then DISABLED=1; else DELAY=$d; fi ;;
    esac
    l=$(grep -E '^[[:space:]]*log[[:space:]]*=' "$CONF" | head -n1 | cut -d= -f2 | tr -d '[:space:]')
    case "$l" in
        1) LOGEN=1 ;;
        *) LOGEN=0 ;;                            # anything else -> log off
    esac
fi

# When logging is disabled, send every write to /dev/null (logic is unaffected).
if [ "$LOGEN" != "1" ]; then
    LOG=/dev/null
fi

echo "=== service.sh start $(date '+%T') === (DELAY=${DELAY}s DISABLED=${DISABLED} LOGEN=${LOGEN})" >> $LOG
ro_boot_alarm=$(getprop ro.boot.alarmboot)
echo "ro.boot.alarmboot=[$ro_boot_alarm]" >> $LOG

# ---- Normal boot: do nothing, keep stock behaviour --------------------------
if [ "$ro_boot_alarm" != "true" ]; then
    echo "normal boot -> do nothing, exit" >> $LOG
    exit 0
fi

# ---- Opt-out: delay=0 -> latch disabled even on alarm boot ------------------
if [ "$DISABLED" = "1" ]; then
    echo "delay=0 -> feature disabled, exit (stock behaviour)" >> $LOG
    echo "=== done (disabled) ===" >> $LOG
    exit 0
fi

# ---- Alarm boot: engage latch ----------------------------------------------
echo "ALARM BOOT -> latching $HAL" >> $LOG

# Phase 1: keep hammering stop until boot_completed=1.
# Covers the ~11s late_start auto-start (pid gets SIGKILLed as soon as it appears).
iter=0
while [ "$(getprop sys.boot_completed)" != "1" ]; do
    svc=$(getprop init.svc.$HAL)
    if [ "$svc" = "running" ] || [ "$svc" = "restarting" ]; then
        echo "$(date '+%T') stopping $HAL (svc=$svc)" >> $LOG
        setprop ctl.stop $HAL
    fi
    iter=$((iter + 1))
    sleep 1
done
echo "boot_completed reached at iter=$iter" >> $LOG

# Phase 2: hold DELAY more seconds past boot_completed to fully cover the
# alarm screen-on -> cancel window.
echo "holding $DELAY s past boot_completed ..." >> $LOG
end=$(( $(date +%s) + DELAY ))
while [ "$(date +%s)" -lt "$end" ]; do
    svc=$(getprop init.svc.$HAL)
    if [ "$svc" = "running" ] || [ "$svc" = "restarting" ]; then
        setprop ctl.stop $HAL
    fi
    sleep 1
done

# Phase 3: release the latch, HAL runs normally from here on.
echo "$(date '+%T') window passed -> start $HAL" >> $LOG
setprop ctl.start $HAL
sleep 2
echo "final init.svc.$HAL=[$(getprop init.svc.$HAL)]" >> $LOG
echo "=== done ===" >> $LOG
exit 0