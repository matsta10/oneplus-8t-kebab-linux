#!/usr/bin/env bash
# kebab-dash v2 - tty1 dashboard: llama-server (/slots,/metrics,/props) + Adreno 650 via drm fdinfo
# env: LLAMA_URL, W (columns, default $COLUMNS or 67), TICK, UNICODE=1, KEBAB_ONCE=1
set -u
export LC_ALL=C.UTF-8

LLAMA=${LLAMA_URL:-http://127.0.0.1:8080}
W=${W:-${COLUMNS:-67}}
TICK=${TICK:-1}
UNI=${UNICODE:-0}
ONCE=${KEBAB_ONCE:-0}
[ "$W" -ge 56 ] || W=56

if [ "$UNI" = 1 ]; then
  BAR_F='█'; BAR_E='░'; SEPC='─'; SPARK=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)
else
  BAR_F='#'; BAR_E='-'; SEPC='-'; SPARK=(' ' . : - = + '*' '#' % @)
fi
SPARK_N=${#SPARK[@]}

pad()  { local s=$1 n=$2 k; [ "${#s}" -gt "$n" ] && s=${s:0:$n}
         k=$(( n - ${#s} )); printf -v SP '%*s' "$k" ''; printf '%s%s' "$s" "$SP"; }
bar()  { local p=$1 w=$2 f i o=''; [ "${p:-0}" -lt 0 ] && p=0; [ "${p:-0}" -gt 100 ] && p=100
         f=$(( ${p:-0} * w / 100 )); for ((i = 0; i < w; i++)); do
           if [ "$i" -lt "$f" ]; then o+=$BAR_F; else o+=$BAR_E; fi; done; printf '%s' "$o"; }
spark(){ local mx=$1; shift; local v o=''; [ "$mx" -lt 1 ] && mx=1
         for v in "$@"; do o+=${SPARK[$(( v * (SPARK_N - 1) / mx ))]}; done; printf '%s' "$o"; }
num()  { printf '%.*f' "${2:-2}" "${1:-0}"; }

jf() { local s=$1 k=$2 r; r=${s#*"\"$k\":"}; [ "$r" = "$s" ] && return 0
       case $r in \"*) r=${r#\"}; printf '%s' "${r%%\"*}" ;;
                  *) printf '%s' "${r%%[,\}]*}" ;; esac; }
mval(){ local l; while IFS= read -r l; do
          case $l in "llamacpp:$1 "*) printf '%s' "${l#llamacpp:$1 }"; return 0 ;; esac
        done <<<"$MTX"; }

now_ms() { local t; printf -v t '%.3f' "$EPOCHREALTIME"; printf '%s' "${t/./}"; }

# one curl invocation for all three endpoints; \x01 separates the bodies
fetch() { local raw
  raw=$(curl -s -m 1 -w $'\x01' "$LLAMA/slots" "$LLAMA/metrics" "$LLAMA/props" 2>/dev/null) || raw=''
  SLOTS=${raw%%$'\x01'*}; raw=${raw#*$'\x01'}
  MTX=${raw%%$'\x01'*};   raw=${raw#*$'\x01'}
  PROPS=${raw%$'\x01'}; }

# ---------- one-time device discovery ----------
DEVFREQ=''
for d in /sys/class/devfreq/*; do
  grep -qa adreno "$d/device/of_node/compatible" 2>/dev/null && { DEVFREQ=$d; break; }
done
if [ -z "$DEVFREQ" ]; then for d in /sys/class/devfreq/*; do
  case $(cat "$d/name" 2>/dev/null) in *gpu*) DEVFREQ=$d; break ;; esac
done; fi

GPU_ZONES=(); CPU_ZONES=()
for z in /sys/class/thermal/thermal_zone*; do
  case $(cat "$z/type" 2>/dev/null) in
    gpuss*|gpu-*) GPU_ZONES+=("$z") ;;
    cpu*|soc*) CPU_ZONES+=("$z") ;;
  esac
done
BATT=''
for b in /sys/class/power_supply/*; do
  [ "$(cat "$b/type" 2>/dev/null)" = Battery ] && { BATT=$b; break; }
done

zone_t() { local z t max=-99999; for z in "$@"; do t=$(cat "$z/temp" 2>/dev/null) || continue
             [ "$t" -gt "$max" ] && max=$t; done
           [ "$max" -gt -99999 ] || { printf '%s' '-'; return; }
           printf '%s.%s' $(( max / 1000 )) $(( max % 1000 / 100 )); }

LLPID=''; SCAN_N=0
llama_pid() { [ -n "$LLPID" ] && [ -d "/proc/$LLPID" ] && return 0
              SCAN_N=$(( SCAN_N + 1 )); [ $(( SCAN_N % 5 )) -ne 1 ] && return 0
              LLPID=''
              local p; for p in /proc/[0-9]*; do
                [ "$(cat "$p/comm" 2>/dev/null)" = llama-server ] && { LLPID=${p#/proc/}; break; }
              done; }
# max over fds, not sum: dup'ed fds report the same per-file_priv counter
gpu_ns() { local k v m=0; local -a files=(/proc/"$1"/fdinfo/*)
           for k in "${files[@]}"; do [ -r "$k" ] || continue
             while read -r a v _; do [ "$a" = 'drm-engine-gpu:' ] && [ -n "${v:-}" ] && [ "$v" -gt "$m" ] && m=$v; done <"$k"
           done; printf '%s' "$m"; }

# ---------- state ----------
declare -A ST STT TID TT
HIST=(); PEAK10=0; PROPS=''; SLOTS=''; MTX=''
PREV_NS=0; PREV_MS=0; BUSY=0; SLOW_N=0
BAT_S=''; SOC_T='-'; GPU_T='-'; MHZ_S='-'
frame=()

add()   { frame+=("$1"); }
sep()   { local s; printf -v s '%*s' "$W" ''; s=${s// /$SEPC}; add "$s"; }
head_() { add $'\e[1m'"$(pad "$1" "$W")"$'\e[0m'; }

slow_sensors() {
  local bl='?' v='' bat_p='?' c
  if [ -n "$BATT" ]; then
    bat_p=$(cat "$BATT/capacity" 2>/dev/null)
    v=$(cat "$BATT/voltage_now" 2>/dev/null)
    case $(cat "$BATT/status" 2>/dev/null) in
      Charging) bl='+' ;; Discharging) bl='-' ;; Full) bl='=' ;; esac
  fi
  BAT_S="$bat_p% $bl"
  [ -n "$v" ] && BAT_S+="   $(( v / 1000000 )).$(( v / 100000 % 10 ))V"
  SOC_T=$(zone_t "${CPU_ZONES[@]}")
  GPU_T=$(zone_t "${GPU_ZONES[@]}")
  MHZ_S='-'
  if [ -n "$DEVFREQ" ]; then c=$(cat "$DEVFREQ/cur_freq" 2>/dev/null)
    [ -n "$c" ] && MHZ_S=$(( c / 1000000 )); fi
}

render() {
  frame=()
  local tmp t d up_s load l1 l2 l3 mem_tot mem_av bat_pct
  read -r tmp </proc/uptime; up_s=${tmp%%.*}
  read -r l1 l2 l3 _ </proc/loadavg; load="$l1 $l2 $l3"
  while read -r tmp v _; do
    case $tmp in MemTotal:) mem_tot=$(( v / 1024 )) ;; MemAvailable:) mem_av=$(( v / 1024 )) ;; esac
  done </proc/meminfo
  printf -v tmp '%(%H:%M:%S %a %d %b)T' -1
  t=${tmp:0:8}; d=${tmp:9}
  [ $(( SLOW_N % 5 )) -eq 0 ] && slow_sensors
  SLOW_N=$(( SLOW_N + 1 ))

  # ---- top bar
  add $'\e[7m'"$(pad " KEBAB $t $d   up $(( up_s / 86400 ))d$(( up_s % 86400 / 3600 ))h   load $load" "$W")"$'\e[0m'
  bat_pct=${BAT_S%%%*}
  add "$(pad " bat $BAT_S  $(bar "$bat_pct" 10)   soc ${SOC_T}C  gpu ${GPU_T}C" "$W")"
  sep

  # ---- one HTTP round trip
  fetch
  local alias ftype nslots ctx health='ok'
  alias=$(jf "$PROPS" model_alias); ftype=$(jf "$PROPS" model_ftype)
  nslots=$(jf "$PROPS" total_slots); ctx=$(jf "$PROPS" n_ctx)
  [ -n "$alias" ] || { alias='(no server)'; health='DOWN'; }
  head_ " llama.cpp  $alias  $ftype"
  add "$(pad " ctx $ctx/slot  slots ${nslots:-?}  $LLAMA  $health" "$W")"

  local dec pre def dec10 peak_s
  dec=$(mval predicted_tokens_seconds); dec=${dec:-0}
  pre=$(mval prompt_tokens_seconds);    pre=${pre:-0}
  def=$(mval requests_deferred);        def=${def:-0}
  printf -v tmp '%.1f' "$dec"; dec10=$(( ${tmp/./} ))
  HIST+=("$dec10"); [ ${#HIST[@]} -gt 48 ] && HIST=("${HIST[@]:1}")
  [ "$dec10" -gt "$PEAK10" ] && PEAK10=$dec10
  printf -v peak_s '%d.%d' $(( PEAK10 / 10 )) $(( PEAK10 % 10 ))
  add "$(pad " DECODE $(num "$dec") t/s  peak $peak_s  |  PREFILL $(num "$pre" 1) t/s  def $def" "$W")"
  add "$(pad " $(spark "$PEAK10" "${HIST[@]}")" "$W")"

  # ---- slots table
  local all objs obj id ph pr nd pri tid nctx rate ravg age el tnow line phtxt busy=0
  add "$(pad " $(pad '#' 2)  $(pad phase 6) $(pad prompt 11) $(pad gen 5) $(pad ctx 11) $(pad t/s 5) req" "$W")"
  if [ -n "$SLOTS" ]; then
    all=${SLOTS#[}; all=${all%]}
    local oldifs=$IFS; IFS=$'\x1f'; read -r -a objs <<<"${all//'},{"id":'/$'\x1f'}"; IFS=$oldifs
    local i; for i in "${!objs[@]}"; do
      [ "${objs[i]:0:1}" = '{' ] || objs[i]="{\"id\":${objs[i]}"; done
    tnow=$(now_ms)
    for obj in "${objs[@]}"; do
      id=$(jf "$obj" id); ph=$(jf "$obj" is_processing)
      case $id in ""|*[!0-9]*) continue;; esac
      pr=$(jf "$obj" n_prompt_tokens_processed); nd=$(jf "$obj" n_decoded)
      pri=$(jf "$obj" n_prompt_tokens); tid=$(jf "$obj" id_task); nctx=$(jf "$obj" n_ctx)
      pr=${pr:-0}; nd=${nd:-0}; pri=${pri:-0}
      if [ "$ph" = true ]; then
        busy=$(( busy + 1 )); phtxt=gen; [ "$nd" = 0 ] && phtxt=prompt
        if [ "${TID[$id]:-}" != "$tid" ] || [ -z "${STT[$id]:-}" ]; then
          TID[$id]=$tid; TT[$id]=$tnow; ST[$id]=$nd; STT[$id]=$tnow; rate='-'
        else
          age=$(( tnow - ${STT[$id]} )); [ "$age" -lt 1 ] && age=1
          if [ "$nd" -ge "${ST[$id]}" ]; then rate=$(( (nd - ST[$id]) * 1000 / age )); else rate='-'; fi
          [ "$age" -ge 5000 ] && { ST[$id]=$nd; STT[$id]=$tnow; }
        fi
        el=$(( tnow - ${TT[$id]:-$tnow} ))
        if [ "$el" -lt 500 ]; then ravg='-'; else ravg=$(( nd * 1000 / el )); fi
        line=" $(pad "$id" 2)  $(pad "$phtxt" 6) $(pad "$pr/$pri" 11) $(pad "$nd" 5) $(pad "$nd/$nctx" 11) $(pad "$rate" 5) $ravg"
      else
        ST[$id]=''; STT[$id]=''; TT[$id]=''
        line=" $(pad "$id" 2)  $(pad idle 6) $(pad '-' 11) $(pad '-' 5) $(pad "0/${nctx:-$ctx}" 11) $(pad '-' 5) -"
      fi
      add "$(pad "$line" "$W")"
    done
  else
    add "$(pad '  (no /slots - start llama-server with --slots)' "$W")"
  fi
  add "$(pad " busy $busy/${nslots:-?}" "$W")"
  sep

  # ---- GPU + host
  local pid ns ms
  llama_pid; pid=${LLPID:-}
  if [ -n "$pid" ]; then
    ns=$(gpu_ns "$pid"); ms=$(now_ms)
    if [ "$PREV_NS" -gt 0 ] && [ "$ns" -ge "$PREV_NS" ] && [ "$ms" -gt "$PREV_MS" ]; then
      BUSY=$(( (ns - PREV_NS) * 100 / ((ms - PREV_MS) * 1000000) )); [ "$BUSY" -gt 100 ] && BUSY=100
    fi
    PREV_NS=$ns; PREV_MS=$ms
  else
    BUSY=0; PREV_NS=0
  fi
  add "$(pad " GPU Adreno 650 ${MHZ_S}MHz $(bar "$BUSY" 12) ${BUSY}%  ${GPU_T}C  pid ${pid:--}" "$W")"
  add "$(pad " CPU load $load  RAM $(( mem_tot - mem_av ))M/${mem_tot}M" "$W")"
}

draw() {
  local out='' i n=${#frame[@]}
  for ((i = 0; i < n - 1; i++)); do out+="${frame[i]}"$'\e[K\r\n'; done
  out+="${frame[n-1]}"$'\e[K'
  printf '\e[H%s' "$out"
}

trap 'printf "\e[0m\e[?25h\e[?1049l"; exit 0' INT TERM
printf '\e[?1049h\e[?25l\e[2J'
while :; do
  render; draw
  [ "$ONCE" = 1 ] && break
  sleep "$TICK"
done
printf '\e[0m\e[?25h\e[?1049l'
