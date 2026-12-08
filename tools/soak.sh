#!/bin/bash
# Soak: host + moving pattern on the FoldDisplay screen only (no cursor, no touch, no clipboard) for N minutes.
# Prints fps, e2e, drops, host memory at the start and end, and the phone battery temperature. usage: tools/soak.sh [minutes]
export PATH=$PATH:/opt/homebrew/bin
H="$(cd "$(dirname "$0")/.." && pwd)"; M=${1:-5}; D=$(adb devices | awk 'NR>1&&$2=="device"{print $1;exit}')
[ -x "$H/.scratch/pattern" ] || swiftc -O "$H/tools/pattern.swift" -o "$H/.scratch/pattern" || exit 1
L="$H/.scratch/soak.log"; adb -s "$D" shell am force-stop app.folddisplay; sleep 1
"$H/mac/.build/release/fold-display" --no-touch --no-menu --no-clipboard --seconds $((M*60+30)) >"$L" 2>&1 & HP=$!
for i in $(seq 1 20); do grep -q "streaming " "$L" && break; sleep 1; done
"$H/.scratch/pattern" anim $((M*60)) >/dev/null & PP=$!
t0=$(date +%s); : > "$H/.scratch/soak-mem.log"
while [ $(( $(date +%s) - t0 )) -lt $((M*60)) ]; do
  echo "$(( $(date +%s) - t0 )) $(ps -o rss= -p $HP) $(adb -s "$D" shell dumpsys battery | awk '/^ *temperature:/{print $2; exit}')" >> "$H/.scratch/soak-mem.log"; sleep 30
done
kill $PP 2>/dev/null; kill $HP 2>/dev/null; wait 2>/dev/null
python3 -I - "$L" "$H/.scratch/soak-mem.log" <<'PY'
import re,sys
rows=[l for l in open(sys.argv[1]) if 'e2e p50' in l and re.search(r'cap +(\d+) fps',l) and int(re.search(r'cap +(\d+) fps',l).group(1))>=30]
f=lambda l,k: float(re.search(k,l).group(1))
n=len(rows); a=rows[:n//4]; b=rows[-(n//4):]
med=lambda r,k: sorted(f(l,k) for l in r)[len(r)//2]
print(f"busy seconds {n}; first quarter e2e p50 {med(a,r'e2e p50 +([\d.]+)'):.1f} ms, last quarter {med(b,r'e2e p50 +([\d.]+)'):.1f} ms")
print(f"fps first {med(a,r'cap +(\d+) fps'):.0f}, last {med(b,r'cap +(\d+) fps'):.0f}; max dropped {max(f(l,r'dropped (\d+)') for l in rows):.0f}")
m=[l.split() for l in open(sys.argv[2]) if len(l.split())==3]
print(f"host memory {int(m[0][1])/1024:.0f} MB -> {int(m[-1][1])/1024:.0f} MB; phone battery temp {int(m[0][2])/10:.1f} -> {int(m[-1][2])/10:.1f} C")
PY
