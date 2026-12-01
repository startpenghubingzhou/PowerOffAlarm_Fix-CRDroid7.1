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
#            dangerous window (~60s past boot_completed), THEN release it. The
#            HAL simply never runs while the bad state would be produced, so it
#            is never produced. Normal boot is untouched.
#  Delay   : 60s, intentionally NOT reduced (verified working value).
#  Requires: KernelSU / Magisk style root. `ctl.stop/start` under enforcing was
#            verified avc-free on this device (u:r:ksu:s0).
# =============================================================================

LOG=/data/local/tmp/fp_latch.log
HAL=vendor.fps_hal
DELAY=60   # seconds to keep HAL down after boot_completed (do NOT lower)

echo "=== service.sh start $(date '+%T') ===" >> $LOG
ro_boot_alarm=$(getprop ro.boot.alarmboot)
echo "ro.boot.alarmboot=[$ro_boot_alarm]" >> $LOG

# ---- Normal boot: do nothing, keep stock behaviour --------------------------
if [ "$ro_boot_alarm" != "true" ]; then
    echo "normal boot -> do nothing, exit" >> $LOG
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
