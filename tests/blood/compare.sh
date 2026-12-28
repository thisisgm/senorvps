#!/usr/bin/env bash
# Runs each case with the standard tool and the Blood tool; compares stdout and exit code.
B=/w; T=/w/src; export LC_ALL=C.UTF-8
RG=$(type -P rg); FD=$(type -P fd); JQ=$(type -P jq); L=/w/bin
declare -A P F X
c(){ # tool std blood sort? args...
 local t=$1 s=$2 b=$3 o=$4; shift 4
 local a b1 ra rb; a=$("$s" "$@" 2>/dev/null </dev/null; echo "rc=$?"); b1=$("$b" "$@" 2>/dev/null </dev/null; echo "rc=$?")
 ra=${a##*rc=}; rb=${b1##*rc=}
 if [ "$o" = s ]; then a=$(sort <<<"$a"); b1=$(sort <<<"$b1"); fi
 if [ "$a" = "$b1" ]; then P[$t]=$((${P[$t]:-0}+1)); elif [ "$rb" = 2 ] || { [ $t = jq ] && [ "$rb" = 3 ]; }; then F[$t]=$((${F[$t]:-0}+1)); echo "fallback $t rc=$ra/$rb: $*"; else X[$t]=$((${X[$t]:-0}+1)); echo "DIFFERENT $t rc=$ra/$rb: $*"; fi; }
mkdir -p /w/data; cd "$T" || exit; J=/w/data/small.json; python3 /w/gen.py; $JQ -c ".[]" $J > /w/data/s.ndjson
g(){ c rg $RG $L/bgrep s "$@"; }
g -n set .; g -c apt apps; g -l systemctl; g -i -w user apps; g -n '^\s*(if|for)\b' -g '*.sh'; g -o 'T3[A-Z_]+' .; g -v a README.md; g -A2 -B1 -n tailscale apps/bgrep; g --json linger apps; g -F 'a.b(' .; g -U 'if.*\n.*then' apps; g -P '(?<=sudo )\w+' .; g --files; g --files -g '!*.md'; g -tsh -n echo; g --hidden -n uses .github; g nomatchatall_zz .; g -r X -n install apps; g --count-matches the .; g -m1 -n the .; g --vimgrep curl apps; g --type-list; g -e foo -e bar .; g --stats zzz .; g --no-heading -N curl README.md; g '(' .; g -uu -l node; g --max-depth 1 the .; g -x 'fi' apps; g --sort path -n run0 .; g -S Apt .; g --passthru -N curl README.md; g -q the .; g -nH --column curl README.md
f(){ c fd $FD $L/bfd s "$@"; }
f; f -e sh; f -t d; f -t x; f -H; f -HI config; f '^t3' apps; f -g '*.sh'; f -p root/etc; f -d 2; f -a sh; f -E apps; f -0 md; f -e md -x echo '{/.}'; f -e md -X echo; f -S +10k; f -t l; f --changed-within 1000d; f -i README; f -s readme; f . apps/bgrep; f nomatch_zz; f -1 sh; f --max-results 3 --threads 1 md README.md .; f -e sh -e md; f -F .service; f -l md; f --format '{/}' -e md; f '[' .; f --and lib sh
j(){ c jq $JQ $L/bjq n "$@"; }
for q in . '.[0]' '.[].name' 'length' 'map(.id)|add' 'group_by(.tags[2])|map(length)' '[.[]|select(.id%7==0)|{id,x:.v.x}]' 'to_entries[0:2]' '.[0]|keys' 'map(.v.x)|max,min' '.[]|.name|test("9$")' '[.[].name|sub("item";"i")]' 'unique_by(.tags[2])|length' 'sort_by(-.id)[0:3]' '.[0]|@json' '.[0].tags|@csv' '.[0].tags|join("-")' 'reduce .[] as $x (0;.+$x.id)' '[limit(3;.[])]' '.[0]|del(.v)' '.[0].v.x|=.+1' 'any(.[];.id>400)' 'paths|select(length==2)' '[paths]|length' '.[0]|tojson|fromjson' 'def f:.+1;.[0].id|f' '.[]|.zz?' '.[0].name.zz' '[.[]|.v.x|floor]|add' '.[1].v.x|tostring' 'input' 'now|type' '$ENV|type' 'splits("a")' '.[0]|with_entries(.value|=tostring)' '[.[0:3][]|.name|ascii_upcase]' 'getpath([0,"v","x"])' 'walk(if type=="number" then 0 else . end)|.[0]' '1/3' '[1,2]|contains([1])' '"\u00e9"|@uri' '100000000000000000001' '1e1000' 'ltrimstr("a")' '.[0]|tostream' 'error("x")' 'env|type' 'strptime("%Y")' '"2026-12-26T00:00:00Z"|fromdate' '[.[]|.tags]|flatten|length' 'INDEX(.id)|length' 'label $f|.[]|if .id>2 then break $f else .id end' 'try error("a") catch .' 'getpath(["a"])?' '@text "v: \(.[0].id)"' 'ascii' 'input_line_number' 'have_decnum' 'ltrimstr(1)|type' 'splits("a";null)' 'pick(.[0].id)' 'toarray|length' 'abs' '[.[0].id,1.0,1.10]' ; do j "$q" $J; j -c "$q" $J; done
j -r '.[].name' $J; j -s length $B/data/s.ndjson; j -n '[inputs.id]|add' $B/data/s.ndjson; j -c .id $B/data/s.ndjson; j -e '.[0].zz' $J; j --arg a 1 '$a' $J; j --argjson a '{"b":1}' '$a.b' $J; j -R . README.md; j -Rs 'split("\n")|length' README.md; j -S . $J; j --tab '.[0]' $J; j --indent 1 '.[0]' $J; j -j '.[0].name' $J; j '.a' README.md; j -C '.[0]' $J; j --slurpfile s $J -n '$s|length'; j -n '$__prog_args' ; j -n --args '$ARGS' a b; j --stream -c . $J; j --seq . $J; j -f /dev/null $J; j -n 'input' /dev/null; j . /nofile
$JQ -r '.[]|[.id,.name,.v.x]|@tsv' $J > $B/data/t.tsv; W=$B/data/t.tsv; GA=$(type -P gawk)
a(){ c awk $GA $L/bawk2 n "$@"; }
a '{print $1}' $W; a -F'\t' '{s+=$3}END{print s}' $W; a 'NR%50==0' $W; a '{n[$1%7]++}END{for(i=0;i<7;i++)print i,n[i]}' $W; a -F: '{print $NF}' /etc/passwd; a '/item9/{c++}END{print c}' $W; a '{gsub(/item/,"x");print}' $W; a 'BEGIN{printf "%5.2f|%-8s|%03d|%x\n",3.14159,"ab",7,255}'; a 'length($0)>18' $W; a '{print toupper(substr($2,1,2))}' $W; a -v x=3 '$1==x' $W; a 'BEGIN{split("a:b:c",q,":");print q[2],length(q)}'; a '{$2="z"}1' $W; a 'BEGIN{while(("echo hi"|getline l)>0)print l}'; a 'BEGIN{print 2^10,int(3.9),sqrt(16),1e6,0.1+0.2,100000000}'; a 'BEGIN{OFS="-"}{$1=$1;print}' $W; a 'NR==FNR{m[$1];next}$1 in m{c++}END{print c}' $W $W; a 'BEGIN{print match("foobar","o+"),RSTART,RLENGTH}'; a 'BEGIN{print substr("hello",0,3),index("abc","c")}'; a 'BEGIN{print length("é")}'; a '{print > "/dev/stderr"}' $W; a 'BEGIN{exit 3}'; a 'BEGIN{print strftime("%Y",0)}'; a 'BEGIN{n=asort(a);print n}'; a 'BEGIN{print gensub(/a/,"b","g","aaa")}'; a '{print $(NF-1)}' $W; a 'syntax{{' $W; a 'BEGINFILE{print "f"}' $W; a 'BEGIN{print tolower("ABC") 1==1}'; a -F'[\t ]' '{print NF}' $W; a 'BEGIN{RS=""}{print NR": "$1}' README.md
s(){ c sort "$(type -P sort)" $L/bsort n "$@"; }
for o in '' -n -r -u -nr -k2 '-k2,2 -k1,1n' '-t: -k3n' -V -h -g -f -s -b -R -M '-c' '-z' '-k1,1nr -s'; do s $o /etc/passwd; s $o $W; done; s -m $W $W; s -o /dev/stdout $W; s /nofile
printf 'a\nb\nc\n' >$B/data/1; printf 'a\nx\nc\nd' >$B/data/2; mkdir -p $B/data/d1 $B/data/d2; echo q >$B/data/d1/q; echo w >$B/data/d2/q; echo o >$B/data/d2/o
d(){ c diff "$(type -P diff)" $L/bdiff n "$@"; }
for o in '' -u -c -y -q -s -w -B -i -e -U0 -U1 -N -a --normal '--label a --label b -u' --brief -rq -ru -rN; do d $o $B/data/1 $B/data/2; d $o $B/data/1 $B/data/1; d $o $B/data/d1 $B/data/d2; done
u(){ c du "$(type -P du)" $L/bdu s "$@"; }
for o in '' -s -h -sh -a -c -b -k -m -d1 '-x -s' --apparent-size -sch -S -0 --inodes '-t 10k'; do u $o apps; done; u -s apps README.md; u --exclude='*.sh' apps; u /nofile
echo; for t in rg fd jq awk sort diff du; do echo "$t same=${P[$t]:-0} fallback=${F[$t]:-0} different=${X[$t]:-0}"; done
e(){ c sed "$(type -P sed)" $L/bsed n "$@"; }
R=README.md
for x in 's/a/b/' 's/a/b/g' 's/\(B[a-z]*\)/<\1>/2' '/^#/d' '1,5p' '$p' '2q' 's/B/&&/gI' 'y/abc/xyz/' '/Blood/!d' 'N;s/\n/ /' '1~3p' '/^$/,/^#/p' 'G' '$!N;P;D' '=' 's/.*/\U&/' 's/\bblood\b/X/' '1i\hi' '$a end' '3c\new' 'l' '/a/{s//b/;p}' ':a;s/aa/a/;ta' '1h;2,3H;$G' 's/é/e/' 's/x/\n/' 's|/|_|3g' '0,/Blood/s//X/' 'w /dev/null' 's/a/b/w /dev/stdout' '2r /etc/hosts' '/[[:upper:]]\{3\}/p' 'zz' 's/a/b' '$=' 'F' 'e echo hi' ; do e "$x" $R; e -n "$x" $R; done
for x in 's/(B\w+)/[\1]/g' 's/a+|b?/X/g' '/^(#|>)/p' 's/\s+$//' 's/^.{10}//' 's/(a)(b)?/\2\1/g'; do e -E "$x" $R; e -nE "$x" $R; e -r "$x" $R; done
e -n -e 1p -e 3p $R; e -s -n '$p' $R LICENSE; e -z 's/\n/,/g' $R; e --posix 's/a/b/' $R; e -u p $R; e --debug p $R; e s/a/b/ /nofile
i(){ for m in "-i" "-i.bak" "-E -i"; do cp README.md /w/data/x1; cp README.md /w/data/x2; sed $m "$1" /w/data/x1; $L/bsed $m "$1" /w/data/x2; cmp -s /w/data/x1 /w/data/x2 && P[sed]=$((P[sed]+1)) || { X[sed]=$((${X[sed]:-0}+1)); echo "DIFFERENT sed inplace $m $1"; }; done; }; i 's/Blood/X/g'; i '/^$/d'; i '$d'
z(){ c sd "$(type -P sd)" $L/blood-sd n "$@"; }
sdc(){ local a b; a=$(sd "$@" < README.md 2>/dev/null; echo rc=$?); b=$($L/blood-sd "$@" < README.md 2>/dev/null; echo rc=$?); [ "$a" = "$b" ] && P[sd]=$((${P[sd]:-0}+1)) || { X[sd]=$((${X[sd]:-0}+1)); echo "DIFFERENT sd ${a##*rc=}/${b##*rc=}: $*"; }; }
sdc Blood X; sdc '(\w+)-(\w+)' '$2-$1'; sdc -F '.' '!'; sdc '(?P<a>B\w+)' '<$a>'; sdc '^#' '//'; sdc '(?i)blood' x; sdc '\n' ' '; sdc -n 2 a b; sdc -f i BLOOD x; sdc -f w lood x; sdc '(' x; sdc 'a' '$1x'; sdc 'a' '\n'; sdc '\s+$' ''; sdc 'é|a' 'ü'; sdc '(a)(z)?' '$2'; sdc -f m '^' '> '; sdc nomatch_z y; sdc '\bthe\b' THE; sdc 'a{2,}' b
w(){ c wc "$(type -P wc)" $L/bwc n "$@"; }; for o in '' -l -w -c -m -L -lw -cm; do w $o $R; w $o $R LICENSE; w $o /nofile; done
[ "$(sha256sum $R | cut -c1-64)" = "$($L/bhash --help 2>&1 | grep -q sha256 && $L/bhash --sha256 $R 2>/dev/null | cut -c1-64)" ] && echo bhash-sha-same || { echo bhash-sha-differs; $L/bhash --help 2>&1 | head -15; }
echo; for t in rg fd jq awk sort diff du sed sd wc; do echo "$t same=${P[$t]:-0} fallback=${F[$t]:-0} different=${X[$t]:-0}"; done
