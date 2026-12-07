#!/bin/sh
# Cap the Adreno 650 at the highest tested clock this kernel offers.
# 925 MHz is the top OPP of the kebab-v8 kernel; 587 is the bin-0 screening clock.
# Override with GPU_MAX_HZ in /etc/default/gpu-cap.
D=/sys/class/devfreq/3d00000.gpu
f=587000000
grep -qw 750000000 "$D/available_frequencies" && f=750000000
grep -qw 925000000 "$D/available_frequencies" && f=925000000
[ -n "${GPU_MAX_HZ:-}" ] && f=$GPU_MAX_HZ
echo "$f" > "$D/max_freq"
