#!/system/bin/sh
# Called by Magisk / KernelSU / APatch when the module is removed.
#
# resetprop changes are not persistent, so the props return to their stock
# values after the next reboot. Remove the runtime state this module created.
rm -f /data/adb/rkp_mfr_auto.conf \
      /data/adb/rkp_mfr_auto.mfr \
      /data/adb/rkp_mfr_auto.real_mfr \
      /data/adb/rkp_mfr_auto.exclude \
      /data/adb/rkp_mfr_auto.mode \
      /data/adb/rkp_mfr_auto.mode_migrated \
      /data/adb/rkp_mfr_auto.mode_notice \
      /data/adb/rkp_mfr_auto.cam_auto \
      /data/adb/rkp_mfr_auto.cam_auto.tmp \
      /data/adb/rkp_mfr_auto.reboot \
      /data/adb/rkp_mfr_auto.dev \
      /data/adb/rkp_mfr_auto.update.log \
      /data/adb/rkp_mfr_auto.log
rm -f /data/adb/rkp_mfr_auto.seen.*
rm -rf /data/adb/rkp_mfr_auto_export /data/adb/rkp_mfr_auto_backup
rm -f /data/adb/rkp_mfr_auto.update.note /data/adb/rkp_mfr_auto.update.progress /data/adb/rkp_mfr_auto.update.progress.rc
# what the WebUI keeps: the update check switch, its last answer and the updates put off, the StrongBox notice, the
# companion WebUI probe, and a downloaded update zip that was never installed
rm -f /data/adb/rkp_mfr_auto.update_autocheck /data/adb/rkp_mfr_auto.update_cache.json /data/adb/rkp_mfr_auto.update_later \
      /data/adb/rkp_mfr_auto.strongbox_ack /data/adb/rkp_mfr_auto.cross /data/adb/rkp_mfr_auto.cross.tmp \
      /data/local/tmp/rkp_mfr_auto_update.zip /data/local/tmp/rkp_mfr_auto_update.zip.part
exit 0
