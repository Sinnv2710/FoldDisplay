#!/bin/bash
# End-to-end check that does not disturb the Mac: no cursor warps, no touch injection (--no-touch),
# no focus change. A pattern window is drawn on the FoldDisplay virtual screen only.
# usage: tools/e2e.sh [seconds]   exit 0 = pass
export PATH=$PATH:/opt/homebrew/bin
H="$(cd "$(dirname "$0")/.." && pwd)"; S=${1:-12}; D=${SERIAL:-$(adb devices | awk 'NR>1&&$2=="device"{print $1;exit}')}
mkdir -p "$H/.scratch"; [ -x "$H/.scratch/pattern" ] || swiftc -O "$H/tools/pattern.swift" -o "$H/.scratch/pattern" || exit 1
[ -n "$D" ] || { echo "FAIL no phone"; exit 1; }
adb -s "$D" shell am force-stop app.folddisplay; sleep 1
L="$H/.scratch/e2e-host.log"
FD_TRACE=1 perl -e 'alarm 90; exec @ARGV' "$H/mac/.build/release/fold-display" --no-touch --no-menu --seconds $((S*2+14)) >"$L" 2>&1 & HP=$!
for i in $(seq 1 20); do grep -q "streaming " "$L" && break; sleep 1; done
grep -q "streaming " "$L" || { echo "FAIL no stream (phone did not connect)"; kill $HP; exit 1; }
"$H/.scratch/pattern" anim $S >/dev/null & sleep 3
adb -s "$D" exec-out screencap -p -d "$(adb -s "$D" shell dumpsys display | grep -m1 -o 'uniqueId "local:[0-9]*"' | grep -o '[0-9]*')" > "$H/.scratch/e2e-phone.png" 2>/dev/null
wait %2 2>/dev/null; sleep 1
"$H/.scratch/pattern" pulse 10 >/dev/null & sleep 11
kill $HP 2>/dev/null; wait 2>/dev/null
python3 -I - "$L" "$H/.scratch/e2e-phone.png" <<'PY'
import re,sys
rows=[l for l in open(sys.argv[1]) if 'e2e p50' in l]
def f(l,k): return float(re.search(k,l).group(1))
anim=[l for l in rows if f(l,r'cap +(\d+) fps')>=40]
ok=True
def chk(n,c,d):
    global ok; print(('PASS' if c else 'FAIL'),n,d); ok&=c
print('INFO',len(anim),'busy seconds (the pattern window sometimes draws slowly; fps and e2e are checked on those seconds only)')
chk('stream runs',len(rows)>=8,f'{len(rows)} stats lines')
if len(anim)>=1:
    fp=sum(f(l,r'cap +(\d+) fps') for l in anim)/len(anim); e=sorted(f(l,r'e2e p50 +([\d.]+)') for l in anim)[len(anim)//2]
    dr=max(f(l,r'dropped (\d+)') for l in rows)
    chk('fps >= 45 (pattern window draws ~48)',fp>=45,f'{fp:.0f}'); chk('e2e p50 < 45 ms',e<45,f'{e:.1f} ms'); chk('no drops',dr==0,f'{dr:.0f}')
# static-screen held-frame test: every real (non-push) frame must be shown fast, also the single update after idle
real=[float(m.group(1)) for l in open(sys.argv[1]) for m in [re.search(r'ack real ([\d.]+) ms',l)] if m]
if len(real)>20:
    real=sorted(real[3:]); w=real[-1]; p99=real[int(len(real)*.99)]
    chk('every real frame acked < 150 ms (no held frame)',w<150,f'p99 {p99:.0f} ms, worst {w:.0f} ms over {len(real)} frames')
else: chk('real acks seen',False,f'{len(real)}')
try:
    from PIL import Image
    im=Image.open(sys.argv[2]).convert('RGB').resize((64,64)); px=set(im.getdata())
    chk('phone picture not blank',len(px)>20,f'{len(px)} distinct colours')
except Exception as ex: chk('phone picture',False,str(ex))
sys.exit(0 if ok else 1)
PY
