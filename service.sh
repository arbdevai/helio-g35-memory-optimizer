#!/system/bin/sh
# ==============================================================================
# Helio G35 Memory & Multitask Optimizer - Production Engine v3.5.1 (Dynamic)
# Target Device: Xiaomi Redmi 9C (blossom / angelica) | LineageOS 21 (Android 14)
# Target SoC: MediaTek Helio G35 (MT6765G) | 8x Cortex-A53 | 4GB LPDDR4x
# Architecture: Solusi A+ - Forensic Field-Hardened Dynamic Engine
# ==============================================================================

export PATH="/data/adb/magisk:/product/bin:/apex/com.android.runtime/bin:/apex/com.android.art/bin:/system_ext/bin:/system/bin:/system/xbin:/odm/bin:/vendor/bin:/vendor/xbin:$PATH"

MODDIR="${0%/*}"
case "$MODDIR" in
  /data/adb/modules/*) ;;
  *) MODDIR="/data/adb/modules/helio_g35_optimizer" ;;
esac

LOGFILE="$MODDIR/optimizer.log"
PIDFILE="/data/local/tmp/helio_g35_optimizer.pid"
GAMELIST="$MODDIR/game_list.txt"
CLEAN_GAMELIST="/data/local/tmp/helio_game_list.clean"
MAX_LOG_SIZE=30720 # 30 KB

# --- 1. Launcher Mode: Detach via setsid & Exit Non-Blocking ---
if [ "$1" != "--daemon" ]; then
  if [ -f "$PIDFILE" ]; then
    OLD_PID="$(cat "$PIDFILE" 2>/dev/null)"
    if [ -n "$OLD_PID" ] && [ -d "/proc/$OLD_PID" ]; then
      if grep -q "helio_g35_optimizer.*--daemon" "/proc/$OLD_PID/cmdline" 2>/dev/null; then
        exit 0
      fi
    fi
    rm -f "$PIDFILE" 2>/dev/null
  fi

  /system/bin/setsid /system/bin/sh "$MODDIR/service.sh" --daemon </dev/null >/dev/null 2>&1 &
  sleep 1
  exit 0
fi

# --- 2. Detached Session Leader Daemon (--daemon) ---
trap '' HUP
DAEMON_PID="$$"
echo "$DAEMON_PID" > "$PIDFILE"

cleanup() {
  local cur_pid
  cur_pid="$(cat "$PIDFILE" 2>/dev/null)"
  [ "$cur_pid" = "$DAEMON_PID" ] && rm -f "$PIDFILE" 2>/dev/null
}
trap cleanup EXIT INT TERM

log_msg() {
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  echo "[$ts] $1" >> "$LOGFILE"
}

rotate_log() {
  if [ -f "$LOGFILE" ]; then
    local sz
    sz="$(wc -c < "$LOGFILE" 2>/dev/null || echo 0)"
    if [ "$sz" -gt "$MAX_LOG_SIZE" ]; then
      tail -n 100 "$LOGFILE" > "$LOGFILE.tmp" 2>/dev/null
      mv -f "$LOGFILE.tmp" "$LOGFILE" 2>/dev/null
    fi
  fi
}

# Wait until Android boot completes (max ~6 menit, lalu lanjut dengan peringatan)
BOOT_WAIT=0
until [ "$(getprop sys.boot_completed)" = "1" ]; do
  BOOT_WAIT=$((BOOT_WAIT + 1))
  if [ "$BOOT_WAIT" -ge 120 ]; then
    log_msg "[WARN] sys.boot_completed tidak tercapai setelah ~6 menit, lanjut tanpa menunggu."
    break
  fi
  sleep 3
done

# Allow post-boot init scripts to settle
sleep 5
log_msg "Boot verified (Daemon PID=$DAEMON_PID). Initializing v3.3 Dynamic Engine..."

# --- 3. Resolve RisingOS RAMBoost Conflict & Tune Cgroups/VM ---
apply_vm_and_cgroup_tuning() {
  if [ "$(getprop persist.sys.ramboost_enabled)" = "true" ]; then
    resetprop -n persist.sys.ramboost_enabled false 2>/dev/null || setprop persist.sys.ramboost_enabled false 2>/dev/null
  fi

  [ -f /proc/sys/vm/swappiness ] && echo 100 > /proc/sys/vm/swappiness 2>/dev/null
  [ -f /proc/sys/vm/vfs_cache_pressure ] && echo 100 > /proc/sys/vm/vfs_cache_pressure 2>/dev/null
  [ -f /proc/sys/vm/watermark_scale_factor ] && echo 20 > /proc/sys/vm/watermark_scale_factor 2>/dev/null
  [ -f /proc/sys/vm/dirty_background_ratio ] && echo 5 > /proc/sys/vm/dirty_background_ratio 2>/dev/null
  [ -f /proc/sys/vm/dirty_ratio ] && echo 15 > /proc/sys/vm/dirty_ratio 2>/dev/null
  [ -f /proc/sys/vm/page-cluster ] && echo 0 > /proc/sys/vm/page-cluster 2>/dev/null

  [ -f /dev/memcg/apps/memory.swappiness ] && echo 100 > /dev/memcg/apps/memory.swappiness 2>/dev/null
  [ -f /dev/memcg/system/memory.swappiness ] && echo 100 > /dev/memcg/system/memory.swappiness 2>/dev/null

  # Verifikasi baca-balik (D2): kernel 4.19 menolak swappiness > 100; tulis gagal diam-diam
  local _sw
  _sw="$(cat /proc/sys/vm/swappiness 2>/dev/null)"
  [ "$_sw" != "100" ] && log_msg "[WARN] swappiness baca-balik=${_sw} (target 100)"
}

# --- 4. eMMC 5.1 Storage I/O Optimization ---
apply_storage_tuning() {
  if [ -d /sys/block/mmcblk0/queue ]; then
    echo 512 > /sys/block/mmcblk0/queue/read_ahead_kb 2>/dev/null
    echo 2 > /sys/block/mmcblk0/queue/rq_affinity 2>/dev/null
    echo 256 > /sys/block/mmcblk0/queue/nr_requests 2>/dev/null
    echo 0 > /sys/block/mmcblk0/queue/iostats 2>/dev/null
  fi
  for b in /sys/block/mmcblk0boot*/queue /sys/block/mmcblk0rpmb/queue; do
    [ -d "$b" ] && echo 512 > "$b/read_ahead_kb" 2>/dev/null
  done
}

# --- 5. CPU, Scheduler & MediaTek PPM Optimization ---
apply_cpu_and_bus_tuning() {
  [ -f /proc/sys/kernel/sched_schedstats ] && echo 0 > /proc/sys/kernel/sched_schedstats 2>/dev/null
  [ -f /sys/bus/platform/drivers/systracker/tracker_run ] && echo 0 > /sys/bus/platform/drivers/systracker/tracker_run 2>/dev/null

  # Disable MediaTek artificial PPM throttling policies (FORCE_LIMIT & PWR_THRO)
  # Retain PPM_POLICY_THERMAL (4 1) as hardware safety baseline
  local ppm_path="/proc/ppm/policy_status"
  if [ -f "$ppm_path" ]; then
    echo "2 0" > "$ppm_path" 2>/dev/null # FORCE_LIMIT off
    echo "3 0" > "$ppm_path" 2>/dev/null # PWR_THRO off
    echo "4 1" > "$ppm_path" 2>/dev/null # THERMAL on
  fi

  # Governor schedutil rate limits are owned by apply_cpu_profile() (per-mode),
  # NOT set here — otherwise the 15-min maintenance would reset them and
  # break the Balanced cap. (path GLOBAL; schedutil/ per-policy tidak ada di kernel ini)
}

# --- 5b. CPU Power Profile: Balanced (sustain) vs Game (full speed) ---
# Balanced caps peak frequency so background/social apps can't drain the battery
# at full speed; Game restores the full hardware max. Rate limits: Balanced ramps
# up slower (2000us) and down faster (5000us) so the CPU spends less time high;
# Game uses eager limits (500/20000us). Re-asserted every 15 min by maintenance
# so the cap survives any reset (sustain). Values measured on this phone (G35):
#   policy0 (CPU 0-3, big, hw max 2301000): Balanced cap 1750000
#   policy4 (CPU 4-7, little, hw max 1800000): Balanced cap 1402000
# v3.5: the cap goes through MediaTek PPM HARD_USER_LIMIT, NOT scaling_max_freq
# alone. Proven on-device (2026-12-10): writing scaling_max_freq is silently
# ignored (policy0: value never changes) or reverted within ~5s (policy4),
# because PPM re-asserts the hardware max. PPM is the authority on this SoC.
# PPM interface: /proc/ppm/policy/hard_userlimit_max_cpu_freq, format
# "<cluster> <freq_KHz>" (cluster 0 = policy0/2.30GHz, cluster 1 = policy4/
# 1.80GHz); -1 = no limit. The kernel converts KHz to the OPP index itself
# (1750000 -> idx 8, 1402000 -> idx 4; both are exact OPPs, idx 0 = highest
# freq, idx 15 = lowest). HARD_USER_LIMIT is used (not USER_LIMIT) because
# the Android framework can overwrite USER_LIMIT, while HARD_USER_LIMIT is
# untouched by the framework. Verified on-device: Balanced via PPM ->
# scaling_max_freq becomes 1750000/1402000 and cur_freq pins exactly at the
# cap under full load; Game (-1) restores 2301000/1800000.
CPUFREQ_BASE="/sys/devices/system/cpu/cpufreq"
PPM_HARD_USERLIMIT="/proc/ppm/policy/hard_userlimit_max_cpu_freq"
BALANCED_MAX_P0=1750000
BALANCED_MAX_P4=1402000
GAME_MAX_P0=2301000
GAME_MAX_P4=1800000

apply_cpu_profile() {
  local mode="$1" # balanced | game
  local max_p0 max_p4 up_rate down_rate ppm_p0 ppm_p4 actual_p0 actual_p4
  if [ "$mode" = "game" ]; then
    max_p0=$GAME_MAX_P0; max_p4=$GAME_MAX_P4; up_rate=500; down_rate=20000
    ppm_p0=-1; ppm_p4=-1
  else
    max_p0=$BALANCED_MAX_P0; max_p4=$BALANCED_MAX_P4; up_rate=2000; down_rate=5000
    ppm_p0=$BALANCED_MAX_P0; ppm_p4=$BALANCED_MAX_P4
  fi
  # PPM HARD_USER_LIMIT (authoritative cap on this MediaTek platform).
  if [ -f "$PPM_HARD_USERLIMIT" ]; then
    echo "0 $ppm_p0" > "$PPM_HARD_USERLIMIT" 2>/dev/null
    echo "1 $ppm_p4" > "$PPM_HARD_USERLIMIT" 2>/dev/null
  else
    log_msg "[CPU] WARNING: PPM hard_userlimit missing ($PPM_HARD_USERLIMIT); cap via scaling_max_freq only (may not stick)"
  fi
  # Best-effort fallback: scaling_max_freq (PPM also drives this node, so the
  # two agree when PPM is present; kept for kernels without PPM).
  [ -f "$CPUFREQ_BASE/policy0/scaling_max_freq" ] && echo "$max_p0" > "$CPUFREQ_BASE/policy0/scaling_max_freq" 2>/dev/null
  [ -f "$CPUFREQ_BASE/policy4/scaling_max_freq" ] && echo "$max_p4" > "$CPUFREQ_BASE/policy4/scaling_max_freq" 2>/dev/null
  [ -f "$CPUFREQ_BASE/schedutil/up_rate_limit_us" ] && echo "$up_rate" > "$CPUFREQ_BASE/schedutil/up_rate_limit_us" 2>/dev/null
  [ -f "$CPUFREQ_BASE/schedutil/down_rate_limit_us" ] && echo "$down_rate" > "$CPUFREQ_BASE/schedutil/down_rate_limit_us" 2>/dev/null
  # Read-back verification: the effective cap is scaling_max_freq (PPM drives
  # it). Log a warning if it did not take -- never fail silently like v3.4.
  actual_p0="$(cat "$CPUFREQ_BASE/policy0/scaling_max_freq" 2>/dev/null)"
  actual_p4="$(cat "$CPUFREQ_BASE/policy4/scaling_max_freq" 2>/dev/null)"
  if [ "$actual_p0" != "$max_p0" ] || [ "$actual_p4" != "$max_p4" ]; then
    log_msg "[CPU] WARNING: CPU cap did not stick (p0 max=$actual_p0 want $max_p0, p4 max=$actual_p4 want $max_p4)"
  fi
}

# --- 6. Network Base Tuning (Zero Domino Effect - Native Wi-Fi HAL Intact) ---
apply_network_base_tuning() {
  [ -f /proc/sys/net/ipv4/tcp_congestion_control ] && echo cubic > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null
  [ -f /proc/sys/net/ipv4/tcp_keepalive_time ] && echo 300 > /proc/sys/net/ipv4/tcp_keepalive_time 2>/dev/null
  [ -f /proc/sys/net/ipv4/tcp_keepalive_intvl ] && echo 15 > /proc/sys/net/ipv4/tcp_keepalive_intvl 2>/dev/null
  [ -f /proc/sys/net/ipv4/tcp_keepalive_probes ] && echo 4 > /proc/sys/net/ipv4/tcp_keepalive_probes 2>/dev/null
  [ -f /proc/sys/net/ipv4/tcp_fin_timeout ] && echo 20 > /proc/sys/net/ipv4/tcp_fin_timeout 2>/dev/null

  [ -f /proc/sys/net/core/somaxconn ] && echo 1024 > /proc/sys/net/core/somaxconn 2>/dev/null
  [ -f /proc/sys/net/core/netdev_max_backlog ] && echo 2500 > /proc/sys/net/core/netdev_max_backlog 2>/dev/null

  iptables -t mangle -C POSTROUTING -j TTL --ttl-set 64 2>/dev/null || iptables -t mangle -A POSTROUTING -j TTL --ttl-set 64 2>/dev/null
  settings put global wifi_scan_throttle_enabled 1 2>/dev/null
}

# --- 7. UI Responsiveness (animation scale) ---
apply_ui_tuning() {
  settings put global window_animation_scale 0.5 2>/dev/null
  settings put global transition_animation_scale 0.5 2>/dev/null
  settings put global animator_duration_scale 0.5 2>/dev/null

}

# (v3.3) Spoof identitas Pixel 9 Pro XL DIHAPUS dari sini.
# Dulu di sini: apply_pixel_identity() — definisinya dikomen di v3.2 tapi bodi +
# '}' yatim tertinggal, syntax error tiap boot (D1). Spoof identitas kini
# sepenuhnya dipegang PlayIntegrityFix "Sahal Integrity Pro" (satu sumber spoof).

# --- 8. Dynamic Mode Control: Game Boost vs Balanced Mode ---
# Note: Wi-Fi driver power save and setCAM register toggles are intentionally excluded
# from dynamic loops to eliminate MediaTek Wi-Fi firmware desync / lockups.
apply_game_mode() {
  local game_pkg="$1"
  log_msg "[DYNAMIC] Game detected ($game_pkg) -> ACTIVATING Game Boost (GPU high, CPU full speed, Glove touch on)"
  apply_cpu_profile game

  if [ -d /sys/module/ged/parameters ]; then
    echo 1 > /sys/module/ged/parameters/boost_gpu_enable 2>/dev/null
    echo 1 > /sys/module/ged/parameters/ged_smart_boost 2>/dev/null
    echo 1 > /sys/module/ged/parameters/enable_gpu_boost 2>/dev/null
    echo 1 > /sys/module/ged/parameters/gx_game_mode 2>/dev/null
  fi

  local fts_glove="/sys/devices/platform/11013000.spi/spi_master/spi3/spi3.0/fts_glove_mode"
  [ -f "$fts_glove" ] && echo 1 > "$fts_glove" 2>/dev/null
}

apply_balanced_mode() {
  log_msg "[DYNAMIC] Normal/Idle state -> RESTORING Balanced Mode (GPU idle, CPU capped 1.75/1.40GHz, Glove touch normal)"
  apply_cpu_profile balanced

  if [ -d /sys/module/ged/parameters ]; then
    echo 0 > /sys/module/ged/parameters/boost_gpu_enable 2>/dev/null
    echo 1 > /sys/module/ged/parameters/ged_smart_boost 2>/dev/null
    echo 0 > /sys/module/ged/parameters/enable_gpu_boost 2>/dev/null
    echo 0 > /sys/module/ged/parameters/gx_game_mode 2>/dev/null
  fi

  local fts_glove="/sys/devices/platform/11013000.spi/spi_master/spi3/spi3.0/fts_glove_mode"
  [ -f "$fts_glove" ] && echo 0 > "$fts_glove" 2>/dev/null
}

# --- 9. DevBox & Chroot VIP Citizen Protection ---
# Prevents Android LMKD from killing DevBox, compilation jobs, and chroot daemons
protect_devbox_and_chroot() {
  for dev_pid in $(pgrep -f "m.arbdev.devbox|agy|sshd|dropbear" 2>/dev/null); do
    [ -d "/proc/$dev_pid" ] || continue
    # Protect with negative oom_score_adj (VIP process)
    echo -900 > "/proc/$dev_pid/oom_score_adj" 2>/dev/null
  done
}

# --- 10. Foreground Game Detector (/dev/cpuset/top-app/cgroup.procs) ---
GAME_REGEX="com\.roblox\.client|com\.mobile\.legends|com\.mobilelegends|com\.olzhas\.carparking|com\.maleo\.bussimulatorid|com\.hoyoverse|com\.miHoYo|com\.fingersoft\.hillclimb|com\.kiloo\.subwaysurf|com\.HeavyMental|com\.dts\.freefire|com\.tencent\.ig|com\.pubg|com\.mojang\.minecraftpe|com\.garena\.game|com\.activision\.callofduty|com\.riotgames|com\.kitkagames|com\.supercell|com\.levelinfinite|com\.axlebolt|com\.robtopx|com\.konami\.pes|com\.ea\.gp\.fifa|com\.neptune\.domino"

detect_foreground_game() {
  [ -f /dev/cpuset/top-app/cgroup.procs ] || return 1
  local p_list=""
  for p in $(cat /dev/cpuset/top-app/cgroup.procs 2>/dev/null); do
    [ -f "/proc/$p/cmdline" ] && p_list="$p_list /proc/$p/cmdline"
  done
  [ -z "$p_list" ] && return 1

  local matched
  matched="$(grep -a -m 1 -h -E -o "$GAME_REGEX" $p_list 2>/dev/null | head -n 1)"
  if [ -n "$matched" ]; then
    echo "$matched"
    return 0
  fi

  if [ -s "$CLEAN_GAMELIST" ]; then
    local custom_match
    custom_match="$(grep -a -m 1 -h -f "$CLEAN_GAMELIST" $p_list 2>/dev/null | head -n 1)"
    if [ -n "$custom_match" ]; then
      echo "$custom_match"
      return 0
    fi
  fi

  return 1
}

# --- 11. Forensic AppZygote Zombie Purger & Maintenance Cycle ---
run_maintenance_cycle() {
  local purged_count=0
  local zram_wb_msg="skipped"
  local cache_msg="retained"

  # Protect DevBox and chroot processes every cycle
  protect_devbox_and_chroot

  local ps_snapshot
  ps_snapshot="$(ps -A -o pid=,ppid=,uid=,args= 2>/dev/null)"

  for zpid in $(pgrep -f "_zygote" 2>/dev/null); do
    [ -d "/proc/$zpid" ] || continue

    local zuid
    zuid="$(awk '/^Uid:/ {print $2}' "/proc/$zpid/status" 2>/dev/null)"
    [ -n "$zuid" ] || continue
    [ "$zuid" -lt 10000 ] && continue

    local child_count
    child_count="$(echo "$ps_snapshot" | awk -v zp="$zpid" '$2 == zp {c++} END {print c+0}')"
    [ "$child_count" -gt 0 ] && continue

    local owner_pids
    owner_pids="$(echo "$ps_snapshot" | awk -v u="$zuid" -v zp="$zpid" '$3 == u && $1 != zp && $4 !~ /_zygote/ {print $1}')"

    local should_kill=0
    if [ -z "$owner_pids" ]; then
      should_kill=1
    else
      local min_oom=1000
      for opid in $owner_pids; do
        local oom
        oom="$(cat "/proc/$opid/oom_score_adj" 2>/dev/null)"
        if [ -n "$oom" ] && [ "$oom" -lt "$min_oom" ]; then
          min_oom="$oom"
        fi
      done

      if [ "$min_oom" -ge 850 ]; then
        should_kill=1
      else
        local newer_zpid
        newer_zpid="$(echo "$ps_snapshot" | awk -v u="$zuid" -v zp="$zpid" '$3 == u && $4 ~ /_zygote/ && $1 > zp {print $1}')"
        [ -n "$newer_zpid" ] && should_kill=1
      fi
    fi

    if [ "$should_kill" -eq 1 ]; then
      kill -9 "$zpid" 2>/dev/null && purged_count=$((purged_count + 1))
    fi
  done

  # Refill ZRAM writeback quota dynamically to prevent 0-limit stall
  if [ -f /sys/block/zram0/writeback_limit_enable ] && [ -f /sys/block/zram0/writeback_limit ]; then
    echo 1 > /sys/block/zram0/writeback_limit_enable 2>/dev/null
    echo 65536 > /sys/block/zram0/writeback_limit 2>/dev/null
  fi

  # Offload incompressible huge pages (>16MB) from RAM to loop35 backing dev
  if [ -f /sys/block/zram0/mm_stat ] && [ -f /sys/block/zram0/writeback ]; then
    local huge_pages
    huge_pages="$(awk '{print $8}' /sys/block/zram0/mm_stat 2>/dev/null)"
    if [ -n "$huge_pages" ] && [ "$huge_pages" -gt 4096 ]; then
      if echo huge > /sys/block/zram0/writeback 2>/dev/null; then
        zram_wb_msg="offloaded ${huge_pages} huge_pages"
      else
        zram_wb_msg="writeback attempted (${huge_pages} huge_pages)"
      fi
    fi
  fi

  # Compact ZRAM memory pools
  [ -f /sys/block/zram0/compact ] && echo 1 > /sys/block/zram0/compact 2>/dev/null

  # Conditional pagecache drop: ONLY if MemAvailable < 600 MB (614400 kB)
  local mem_avail
  mem_avail="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null)"
  if [ -n "$mem_avail" ] && [ "$mem_avail" -lt 614400 ]; then
    sync
    echo 1 > /proc/sys/vm/drop_caches 2>/dev/null
    cache_msg="dropped (MemAvail=${mem_avail}kB < 600MB)"
  fi

  rotate_log
  log_msg "Maintenance ok: purged=${purged_count} zombies | zram_wb=${zram_wb_msg} | cache=${cache_msg}"
}

# --- 12. Startup Initialization ---
apply_vm_and_cgroup_tuning
apply_storage_tuning
apply_cpu_and_bus_tuning
apply_network_base_tuning
apply_ui_tuning
protect_devbox_and_chroot

# Initialize ZRAM Writeback Quota Token (256MB / 65536 pages)
if [ -f /sys/block/zram0/writeback_limit_enable ] && [ -f /sys/block/zram0/writeback_limit ]; then
  echo 1 > /sys/block/zram0/writeback_limit_enable 2>/dev/null
  echo 65536 > /sys/block/zram0/writeback_limit 2>/dev/null
fi

# Bersihkan game_list.txt sekali (buang baris komen/kosong) untuk grep -f (D8)
grep -v '^[[:space:]]*#' "$GAMELIST" 2>/dev/null | grep -v '^[[:space:]]*$' > "$CLEAN_GAMELIST" 2>/dev/null

# Initial State: Balanced Mode (Cool & Battery-friendly)
CURRENT_MODE="balanced"
apply_balanced_mode
run_maintenance_cycle
log_msg "v3.5.1 Dynamic Engine ready. Monitoring foreground games every 3s..."

# --- 13. Dynamic Foreground Game Listener & Maintenance Watchdog ---
TICK_COUNT=0
MAINTENANCE_TICKS=300 # 300 * 3s = 900s (~15 mins)

while true; do
  sleep 3
  TICK_COUNT=$((TICK_COUNT + 1))

  # 1. Periodic Maintenance (Zombie purge, Devbox protection & ZRAM refill every ~15m)
  if [ "$TICK_COUNT" -ge "$MAINTENANCE_TICKS" ]; then
    TICK_COUNT=0
    apply_vm_and_cgroup_tuning
    apply_storage_tuning
    apply_cpu_and_bus_tuning
    apply_cpu_profile "${CURRENT_MODE:-balanced}"
    apply_network_base_tuning
    # If currently gaming, skip heavy I/O maintenance to avoid frame drops
    if [ "$CURRENT_MODE" != "game" ]; then
      run_maintenance_cycle
    fi
  fi

  # 2. Ultra-fast Display Check (When screen is off, force balanced and deep sleep)
  bl_val="$(cat /sys/class/leds/lcd-backlight/brightness 2>/dev/null || echo 1)"
  if [ "$bl_val" = "0" ]; then
    if [ "$CURRENT_MODE" = "game" ]; then
      apply_balanced_mode
      CURRENT_MODE="balanced"
    fi
    # Extra sleep while screen is locked to minimize wakeups
    sleep 3
    continue
  fi

  # 3. Check Foreground App in top-app cpuset
  fg_game="$(detect_foreground_game)"

  if [ -n "$fg_game" ]; then
    if [ "$CURRENT_MODE" != "game" ]; then
      apply_game_mode "$fg_game"
      CURRENT_MODE="game"
    fi
  else
    if [ "$CURRENT_MODE" = "game" ]; then
      apply_balanced_mode
      CURRENT_MODE="balanced"
    fi
  fi
done
