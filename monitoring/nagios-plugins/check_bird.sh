#!/usr/bin/env bash
# check_bird - Nagios/Icinga plugin pro BIRD routing daemon
# Exit: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN

OK=0; WARNING=1; CRITICAL=2; UNKNOWN=3

BIRDC=birdc
SOCKET=""
TIMEOUT=10
PROTOS=""
EXCLUDE=""
ALL_BGP=0
FAIL_STATE=$CRITICAL

usage() {
  cat <<EOF
Usage: $0 [-b birdc] [-s socket] [-p proto1,proto2] [-B] [-x excl1,excl2] [-W] [-t timeout]
  -b  birdc binarka (default: birdc; pro BIRD 1.x IPv6 birdc6)
  -s  cesta k control socketu (default dle birdc, typicky /run/bird/bird.ctl)
  -p  protokoly (carkou oddelene), ktere musi byt up (BGP musi byt Established)
  -B  kontrolovat vsechny BGP protokoly
  -x  protokoly, ktere se maji ignorovat (hodi se s -B)
  -W  spadle protokoly hlasit jako WARNING misto CRITICAL
  -t  timeout v sekundach (default 10)
EOF
  exit $UNKNOWN
}

while getopts "b:s:p:Bx:Wt:h" o; do
  case $o in
    b) BIRDC=$OPTARG ;;
    s) SOCKET=$OPTARG ;;
    p) PROTOS=$OPTARG ;;
    B) ALL_BGP=1 ;;
    x) EXCLUDE=$OPTARG ;;
    W) FAIL_STATE=$WARNING ;;
    t) TIMEOUT=$OPTARG ;;
    *) usage ;;
  esac
done

command -v "$BIRDC" >/dev/null 2>&1 || { echo "UNKNOWN - $BIRDC nenalezen"; exit $UNKNOWN; }

birdc_cmd() {
  local args=(-r)                       # restricted = jen read-only prikazy
  [[ -n $SOCKET ]] && args+=(-s "$SOCKET")
  timeout "$TIMEOUT" "$BIRDC" "${args[@]}" "$@" 2>&1
}

# --- 1) stav daemonu ---------------------------------------------------------
status=$(birdc_cmd show status); rc=$?
if (( rc == 124 )); then
  echo "CRITICAL - birdc timeout po ${TIMEOUT}s"; exit $CRITICAL
elif (( rc != 0 )); then
  echo "CRITICAL - BIRD neodpovida: $(tail -n1 <<<"$status")"; exit $CRITICAL
fi

version=$(awk '/^BIRD [0-9]/ && !/ready/ {print $2; exit}' <<<"$status")
rid=$(awk '/^Router ID is/ {print $4; exit}' <<<"$status")

uptime=""
reboot=$(sed -n 's/^Last reboot on //p' <<<"$status")
if [[ -n $reboot ]] && ts=$(date -d "$reboot" +%s 2>/dev/null); then
  uptime=$(( $(date +%s) - ts ))
fi

if ! grep -q "Daemon is up and running" <<<"$status"; then
  msg=$(grep -E "^Daemon|[Rr]econfiguration" <<<"$status" | head -n1)
  echo "CRITICAL - BIRD ${version}: ${msg:-neznamy stav}"
  exit $CRITICAL
fi

# --- 2) protokoly ------------------------------------------------------------
declare -A P_TYPE P_STATE P_INFO
if [[ -n $PROTOS || $ALL_BGP -eq 1 ]]; then
  protos_out=$(birdc_cmd show protocols) || { echo "UNKNOWN - nelze vypsat protokoly"; exit $UNKNOWN; }
  while read -r name proto table state rest; do
    [[ -z $name || $name == BIRD || $name == Name || -z $state ]] && continue
    P_TYPE[$name]=$proto
    P_STATE[$name]=$state
    P_INFO[$name]=$rest
  done <<<"$protos_out"
fi

declare -A seen skip
IFS=, read -ra excl <<<"$EXCLUDE"
for e in "${excl[@]}"; do [[ -n $e ]] && skip[$e]=1; done

targets=()
add_target() { [[ -z $1 || -n ${seen[$1]} || -n ${skip[$1]} ]] && return; seen[$1]=1; targets+=("$1"); }

IFS=, read -ra req <<<"$PROTOS"
for p in "${req[@]}"; do add_target "$p"; done
if (( ALL_BGP )); then
  for n in $(printf '%s\n' "${!P_TYPE[@]}" | sort); do
    [[ ${P_TYPE[$n]} == BGP ]] && add_target "$n"
  done
fi

bad=(); good=0
for n in "${targets[@]}"; do
  if [[ -z ${P_STATE[$n]+x} ]]; then
    bad+=("$n(neexistuje)"); continue
  fi
  st=${P_STATE[$n]}
  if [[ ${P_TYPE[$n]} == BGP ]]; then
    bgpst=$(grep -oE '\b(Idle|Connect|Active|OpenSent|OpenConfirm|Established|Close)\b' <<<"${P_INFO[$n]}" | head -n1)
    if [[ $st != up || $bgpst != Established ]]; then
      bad+=("$n(${st}/${bgpst:-?})"); continue
    fi
  elif [[ $st != up ]]; then
    bad+=("$n($st)"); continue
  fi
  good=$((good + 1))
done

# --- 3) vystup ---------------------------------------------------------------
total=${#targets[@]}
perf="'protocols_up'=${good};;;0;${total}"
[[ -n $uptime ]] && perf+=" 'uptime'=${uptime}s;;;0"

if (( ${#bad[@]} > 0 )); then
  label=$([[ $FAIL_STATE -eq $WARNING ]] && echo WARNING || echo CRITICAL)
  echo "$label - BIRD ${version}: ${#bad[@]}/${total} protokolu down: ${bad[*]} | $perf"
  exit $FAIL_STATE
fi

if (( total > 0 )); then
  echo "OK - BIRD ${version} bezi (router id ${rid}), ${good}/${total} protokolu up | $perf"
else
  echo "OK - BIRD ${version} bezi (router id ${rid}) | $perf"
fi
exit $OK

