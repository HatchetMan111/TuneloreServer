#!/usr/bin/env bash
# =============================================================================
#  🧪 Tunelore-Proxmox – Mock-Harness
#  Testet install/tunelore.sh End-to-End gegen gemockte Proxmox-/Docker-Umgebung:
#   - `unshare -rm` mappt den Harness-User auf root (EUID-Prüfung des Scripts)
#   - pct/pveam/curl/apt/docker/systemctl/ip/hostname/getent/uname als Mocks (Fakebin)
#   - Inner-Script läuft ECHT (nur Pfade auf Mock-Root umgeschrieben, Docker &
#     systemctl gemockt) – inkl. Bootstrap-Reihenfolge (nacktes Debian: kein
#     curl, kein docker → apt "installiert" curl, get.docker.com docker)
#  Usage: bash harness/run.sh [-v]   (Exit 0 = alle Cases grün)
# =============================================================================
set -u
SCRIPT="/home/phil/Proxmox-Scripts/Tunelore-Proxmox/install/tunelore.sh"
[[ -f "$SCRIPT" ]] || { echo "✘ Installer nicht gefunden: $SCRIPT"; exit 1; }

MK=$(mktemp -d /tmp/tunelore-harness.XXXXXX)
KEEP="${HARNESS_KEEP:-0}"
trap 'if [[ "$KEEP" == "1" ]]; then echo "(Behalten: $MK)"; else rm -rf "$MK"; fi' EXIT
HS="$MK/state"                       # Mock-Status (ct_list, Calls, Hebel)
HOSTBIN="$MK/bin-host"               # Mocks für das HOST-Script
INNERBIN="$MK/bin-inner"             # Mocks für pct-exec (im CT)
CASES="$MK/cases"; mkdir -p "$HS" "$HOSTBIN" "$INNERBIN" "$CASES" \
    "$MK/etc" "$MK/opt" "$MK/root" "$MK/var/log" "$MK/tmp"
CT_IP="10.120.5.42"
VER_FALLBACK="v0.1.109"
VER_LATEST="v0.1.123"

echo "$CT_IP" > "$HS/ct_ip"
: > "$HS/ct_list"                    # Zeilen: "VMID Status Lock-Name(=Name letztes Feld)"
echo "getent_mode=ok" > "$HS/getent_mode"
echo "x86_64" > "$HS/host_arch"

PASSED=0; FAILED=0; CUR_NAME=""; CUR_DIR=""

pass() { PASSED=$((PASSED+1)); echo "  ✔ $CUR_NAME – $1"; }
fail() { FAILED=$((FAILED+1)); echo "  ✘ $CUR_NAME – $1"; [[ -n "${2:-}" ]] && echo "      ↳ $2"; }
# shellcheck disable=SC2329
noop() { :; }

t()    { CUR_NAME="$1"; CUR_DIR=$(mktemp -d "$CASES/case.XXXXXX"); }
assert_exit() {
    local want="$1" got="$2"
    if [[ "$got" == "$want" ]]; then pass "exit=$got (erwartet $want)"
    else fail "exit=$got, erwartet $want"; fi
}
assert_out() {
    if /bin/grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then pass "Ausgabe enthält: $1"
    else fail "Ausgabe enthält NICHT: $1"; fi
}
assert_no_out() {
    if /bin/grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then fail "Ausgabe enthält (sollte nicht): $1"
    else pass "Ausgabe enthält nicht: $1"; fi
}
assert_file() {
    if [[ -f "$1" ]]; then pass "Datei: $1"
    else fail "Datei fehlt: $1"; fi
}
assert_fcontains() {
    if [[ -f "$1" ]] && /bin/grep -qF -- "$2" "$1"; then pass "$(basename "$1") enthält: $2"
    else fail "$(basename "$1") enthält NICHT: $2"; fi
}
assert_fregex() {
    if [[ -f "$1" ]] && /bin/grep -qE -- "$2" "$1"; then pass "$(basename "$1") matcht: $2"
    else fail "$(basename "$1") matcht NICHT: $2"; fi
}
assert_no_fcontains() {
    if [[ -f "$1" ]] && /bin/grep -qF -- "$2" "$1"; then fail "$(basename "$1") enthält (sollte nicht): $2"
    else pass "$(basename "$1") enthält nicht: $2"; fi
}
assert_calls() { # COUNT needle in mock-calls log (host-mocks: pct/systemctl/apt/curl)
    local want="$1" needle="$2" got
    got=$(/bin/grep -cF -- "$needle" "$HS/calls.log" 2>/dev/null || true)
    if [[ "$got" -ge "$want" ]]; then pass "Calls ≥$want: $needle (ist $got)"
    else fail "Calls <$want: $needle (ist $got)"; fi
}
assert_docker() { # COUNT needle in docker_calls.log (docker compose …)
    local want="$1" needle="$2" got
    got=$(/bin/grep -cF -- "$needle" "$HS/docker_calls.log" 2>/dev/null || true)
    if [[ "$got" -ge "$want" ]]; then pass "Docker-Calls ≥$want: $needle (ist $got)"
    else fail "Docker-Calls <$want: $needle (ist $got)"; fi
}

# ── Mock-Umgebung bauen (env -i: Profil-Funktionen wie grep→ugrep meiden) ──
realbin() { env -i /bin/sh -c "command -v $1" || { echo "✘ real binary fehlt: $1"; exit 1; }; }
link_real() { # echte Binaries per Symlink verfügbar halten (Shadowing via PATH-Reihenfolge)
    local dest="$1"; shift
    local b
    for b in "$@"; do ln -sf "$(realbin "$b")" "$dest/$b"; done
}
link_real "$HOSTBIN" bash sh env awk sed grep cut head tail tr od mktemp tee openssl \
    seq cat mv cp rm mkdir chmod dirname basename sort uniq readlink date printf ls touch \
    stat id hostname
ln -sf "$MK/mock-curl"  "$HOSTBIN/curl"
ln -sf "$MK/mock-wget"  "$HOSTBIN/wget"
ln -sf "$MK/mock-pct"   "$HOSTBIN/pct"
ln -sf "$MK/mock-pveam" "$HOSTBIN/pveam"
ln -sf "$MK/mock-uname" "$HOSTBIN/uname"
ln -sf "$MK/mock-sleep" "$HOSTBIN/sleep"
ln -sf "$MK/mock-sleep" "$INNERBIN/sleep"

# ── Inner-Fakebin: nacktes Debian simulieren (KEIN curl, KEIN docker) ──────
# PATH im Inner ist AUSSCHLIESSLICH $INNERBIN (kein /usr/bin!) – sonst würde
# ein echtes curl/docker des Desktops das Bootstrap-Design aushebeln.
link_real "$INNERBIN" bash sh env awk sed grep cut head tail tr od seq cat mv cp rm \
    mkdir chmod dirname basename sort uniq printf ls touch readlink stat uname \
    tee openssl wc ln base64
ln -sf "$MK/mock-aptget"    "$INNERBIN/apt-get"
ln -sf "$MK/mock-systemctl" "$INNERBIN/systemctl"
ln -sf "$MK/mock-ip"        "$INNERBIN/ip"
ln -sf "$MK/mock-hostname"  "$INNERBIN/hostname"
ln -sf "$MK/mock-getent"    "$INNERBIN/getent"

seed_inner_tools() { # simuliert bereits installiertes curl+docker (Update-Pfad)
    ln -sf "$MK/mock-curl"   "$INNERBIN/curl"
    ln -sf "$MK/mock-docker" "$INNERBIN/docker"
}
unseed_inner_tools() {
    rm -f "$INNERBIN/curl" "$INNERBIN/docker"
}

# ══════════════════════════ Mock-Binaries ══════════════════════════════════
cat > "$MK/mock-sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MK/mock-uname" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
arch=$(/bin/cat "$HS/host_arch" 2>/dev/null || echo "x86_64")
if [[ "${1:-}" == "-m" ]]; then echo "$arch"; else echo "Linux"; fi
exit 0
EOF

cat > "$MK/mock-pct" <<'EOF'
#!/usr/bin/env bash
# pct-Mock: State in $HARNESS_STATE, Mock-Root = dirname davon
set -u
HS="${HARNESS_STATE:?HARNESS_STATE fehlt}"
MK="$(dirname "$HS")"
echo "pct $*" >> "$HS/calls.log"
cmd="${1:-}"; id="${2:-}"
if [[ $# -gt 0 ]]; then shift; fi
if [[ $# -gt 0 ]]; then shift; fi

case "$cmd" in
    list)
        printf 'VMID       Status     Lock Name\n'
        [[ -s "$HS/ct_list" ]] && cat "$HS/ct_list"
        exit 0 ;;
    status)
        f="$HS/ct_${id}.status"
        [[ -f "$f" ]] || exit 2
        echo "status: $(cat "$f")"; exit 0 ;;
    create)
        if [[ -f "$HS/create_fail" ]]; then echo "mock: create fehlgeschlagen" >&2; exit 255; fi
        tmpl="$1"; shift
        tmpl_base="${tmpl##*/}"
        if [[ ! -f "$HS/templates/$tmpl_base" ]]; then
            echo "mock: Template $tmpl nicht vorhanden" >&2; exit 2
        fi
        { echo "TEMPLATE=$tmpl"; echo "ARGS=$*"; } > "$HS/ct_${id}.create"
        hostname="ct-$id"
        prev=""
        for a in "$@"; do
            if [[ "$prev" == "--hostname" ]]; then hostname="$a"; fi
            prev="$a"
        done
        echo "$id running $hostname" >> "$HS/ct_list"
        echo "running" > "$HS/ct_${id}.status"
        echo "$hostname" > "$HS/ct_${id}.hostname"
        if [[ -f "$HS/spawn_fail" ]]; then
            echo "sync_wait: 34 An error occurred in another process (expected sequence number 7)" >&2
            echo "__lxc_start: 2127 Failed to spawn container \"$id\"" >&2
            /bin/sed -i "s|^$id .*|$id stopped $hostname|" "$HS/ct_list"
            echo "stopped" > "$HS/ct_${id}.status"
            exit 0
        fi
        exit 0 ;;
    start)
        [[ -f "$HS/ct_${id}.status" ]] || { echo "mock: CT $id unbekannt" >&2; exit 2; }
        echo "running" > "$HS/ct_${id}.status"
        /bin/sed -i "s|^$id .*|$id running $(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)|" "$HS/ct_list"
        exit 0 ;;
    stop)
        [[ -f "$HS/ct_${id}.status" ]] || { echo "mock: CT $id unbekannt" >&2; exit 2; }
        echo "stopped" > "$HS/ct_${id}.status"
        /bin/sed -i "s|^$id .*|$id stopped $(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)|" "$HS/ct_list"
        exit 0 ;;
    destroy)
        /bin/sed -i "/^$id /d" "$HS/ct_list"
        rm -f "$HS/ct_${id}".status "$HS/ct_${id}".create "$HS/ct_${id}".hostname
        exit 0 ;;
    push)
        src="$1"; dst="$2"; shift 2
        mkdir -p "$MK$(dirname "$dst")"
        # Inner-Script: /etc/ und /tmp/-Pfade auf Mock-Root umschreiben.
        # Reihenfolge WICHTIG: /tmp zuerst – die /etc-Ersetzung injiziert selbst
        # ein /tmp/ (Mock-Root liegt unter /tmp) und würde doppelt umgeschrieben.
        /bin/sed -e "s|/tmp/|$MK/tmp/|g" -e "s|/etc/|$MK/etc/|g" "$src" > "$MK$dst"
        exit 0 ;;
    exec)
        [[ "${1:-}" == "--" ]] && shift
        envs=()
        if [[ "${1:-}" == "env" ]]; then
            shift
            while [[ "${1:-}" == *=* && "${1:-}" != -* ]]; do envs+=("$1"); shift; done
        fi
        if [[ ! -f "$HS/ct_${id}.status" || "$(cat "$HS/ct_${id}.status" 2>/dev/null)" != "running" ]]; then
            echo "mock: CT $id läuft nicht" >&2
            echo "pct exec $id (ABGELEHNT – CT gestoppt)" >> "$HS/calls.log"
            exit 255
        fi
        if [[ -f "$HS/exec_fail" ]]; then
            echo "mock: exec erzwingt Fehler" >&2
            exit 255
        fi
        INNERBIN="$MK/bin-inner"
        rewrite_path() {
            local a="$1"
            a="${a//\/opt\/tunelore/$MK/opt/tunelore}"
            a="${a//\/root\//$MK/root/}"
            a="${a//\/var\/log/$MK/var/log}"
            a="${a//\/etc\//$MK/etc/}"
            printf '%s' "$a"
        }
        newargs=()
        for a in "$@"; do
            newargs+=("$(rewrite_path "$a")")
        done
        newenvs=()
        for a in ${envs[@]+"${envs[@]}"}; do
            newenvs+=("$(rewrite_path "$a")")
        done
        exec env -i PATH="$INNERBIN" \
            HARNESS_STATE="$HS" MKROOT="$MK" \
            HOME=/root TERM=dumb LANG=C.UTF-8 \
            ${newenvs[@]+"${newenvs[@]}"} \
            "${newargs[@]}"
        ;;
    enter|config|rollback|clone|resume|suspend|reboot|snapshot|delvolume|mount|resize|move|reindex|set)
        exit 0 ;;
    *)
        echo "mock-pct: unbekannter Befehl $cmd" >&2; exit 1 ;;
esac
EOF

cat > "$MK/mock-pveam" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "pveam $*" >> "$HS/calls.log"
TMPL="local:vztmpl/debian-13-standard_13.2-1_amd64.tar.zst"
TMPL_ARM="local:vztmpl/debian-13-standard_13.6-1_arm64.tar.zst"
case "${1:-}" in
    list)
        if [[ -f "$HS/template_downloaded" && ! -f "$HS/pveam_empty" ]]; then
            echo "$TMPL  123456789"
            [[ -f "$HS/pveam_both_arch" ]] && echo "$TMPL_ARM  123456789"
        fi
        exit 0 ;;
    available)
        if [[ ! -f "$HS/pveam_empty" ]]; then
            echo "system          $TMPL  123456789"
            [[ -f "$HS/pveam_both_arch" ]] && echo "system          $TMPL_ARM  123456789"
        fi
        exit 0 ;;
    update)   exit 0 ;;
    download)
        mkdir -p "$HS/templates"
        touch "$HS/templates/debian-13-standard_13.2-1_amd64.tar.zst"
        touch "$HS/templates/debian-13-standard_13.6-1_arm64.tar.zst"
        touch "$HS/template_downloaded"
        exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-curl" <<'EOF'
#!/usr/bin/env bash
# curl-Mock: GitHub-Release-API → JSON (oder Fehler), get.docker.com → Stub,
# Health-Checks → 200/302/000; Downloads → Stub-Dateien
set -u
HS="${HARNESS_STATE:?}"
MK="$(dirname "$HS")"
url=""; outfile=""
prev=""
for a in "$@"; do
    if [[ "$prev" == "-o" ]]; then outfile="$a"; fi
    case "$a" in http://*|https://*) url="$a" ;; esac
    prev="$a"
done
echo "curl $*" >> "$HS/calls.log" 2>/dev/null || true

case "$url" in
    https://api.github.com/repos/xinput/tunelore/releases/latest)
        [[ -f "$HS/version_api_fail" ]] && exit 22
        echo '{"tag_name":"v0.1.123"}'
        exit 0 ;;
    https://get.docker.com)
        [[ -n "$outfile" ]] || { echo "curl mock: get.docker.com ohne -o" >&2; exit 1; }
        cat > "$outfile" <<'STUB'
#!/usr/bin/env bash
# get.docker.com-Mock-Stub: installiert docker-CLI + compose-plugin
INNERBIN_DIR="${MKROOT:?MKROOT fehlt}/bin-inner"
ln -sf "$MKROOT/mock-docker" "$INNERBIN_DIR/docker" 2>/dev/null
exit 0
STUB
        chmod +x "$outfile"
        exit 0 ;;
esac

# Health-/HTTP-Checks (Web-UI/API; 2xx/3xx zählen beide als "antwortet")
code="200"
if [[ -f "$HS/host_curl_fail" && -z "${MKROOT:-}" ]]; then
    code="000"
fi
if [[ -n "${MKROOT:-}" ]]; then
    # Inner-Ebene (Setup-Health-Checks + Verifikation über pct exec)
    [[ -f "$HS/fail_web" ]] && code="000"
    if [[ -f "$HS/fail_api" && "$url" == *":8080"* ]]; then
        code="000"
    fi
fi
echo "$code"
[[ "$code" == "000" ]] && exit 7 || exit 0
EOF

cat > "$MK/mock-docker" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "docker $*" >> "$HS/docker_calls.log"
sub="${1:-}"
case "$sub" in
    --version|-v) echo "Docker version 27.5.1, build mock"; exit 0 ;;
    info) exit 0 ;;
    compose)
        shift  # "compose"
        # globale Flags mit Werten überspringen (--project-directory DIR, --file F)
        while [[ "${1:-}" == --* ]]; do
            case "$1" in
                --project-directory|--file|-f) shift 2 ;;
                *) shift ;;
            esac
        done
        c="${1:-}"
        case "$c" in
            version) echo "Docker Compose version v2.39.2"; exit 0 ;;
            config)
                [[ -f "$HS/docker_config_fail" ]] && exit 1
                exit 0 ;;
            pull)   exit 0 ;;
            up)     touch "$HS/stack_up"; exit 0 ;;
            stop)   rm -f "$HS/stack_up"; exit 0 ;;
            ps)
                [[ -f "$HS/ps_empty" ]] && exit 0
                if [[ -f "$HS/stack_up" ]]; then
                    if [[ -f "$HS/svc_down" ]]; then
                        printf 'mongo running\nserver running\n'
                    else
                        printf 'mongo running\nserver running\nclient running\n'
                    fi
                fi
                exit 0 ;;
            logs)   echo "mock-compose-log-line"; exit 0 ;;
            *)      exit 0 ;;
        esac ;;
    *) echo "mock-docker: $sub (ignored)"; exit 0 ;;
esac
EOF

cat > "$MK/mock-systemctl" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
MK="$(dirname "$HS")"
echo "systemctl $*" >> "$HS/calls.log"
unitdir="$MK/etc/systemd/system"
sub="${1:-}"
case "$sub" in
    daemon-reload) exit 0 ;;
    enable)
        mkdir -p "$unitdir"; echo "${2:-}" >> "$HS/enabled_units"; exit 0 ;;
    start)
        if [[ "${2:-}" == "tunelore" ]]; then
            [[ -f "$unitdir/tunelore.service" ]] || { echo "mock: tunelore.service fehlt" >&2; exit 1; }
            touch "$HS/tunelore_active"
        elif [[ "${2:-}" == "docker" ]]; then
            touch "$HS/docker_active"
        fi
        exit 0 ;;
    stop)
        rm -f "$HS/tunelore_active" "$HS/docker_active"; exit 0 ;;
    is-active)
        svc="${3:-${2:-}}"
        if [[ "$svc" == "tunelore" && -f "$HS/tunelore_active" ]]; then exit 0; fi
        if [[ "$svc" == "docker" && -f "$HS/docker_active" ]]; then exit 0; fi
        exit 3 ;;
    status) echo "mock: ${2:-} active-ish"; exit 0 ;;
    *) exit 0 ;;
esac
EOF

cat > "$MK/mock-ip" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
if [[ -f "$HS/no_ip" ]]; then exit 0; fi
IP=$(cat "$HS/ct_ip" 2>/dev/null || echo "10.120.5.42")
printf '2: eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc fq state UP group default qlen 1000\n'
printf '    inet %s/24 scope global eth0\n       valid_lft forever preferred_lft forever\n' "$IP"
exit 0
EOF

cat > "$MK/mock-hostname" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
if [[ -f "$HS/no_hostname_ip" ]]; then exit 0; fi
IP=$(cat "$HS/ct_ip" 2>/dev/null || echo "10.120.5.42")
if [[ "${1:-}" == "-I" ]]; then printf '%s 2601:db8::1 \n' "$IP"; exit 0; fi
echo "tunelore"; exit 0
EOF

cat > "$MK/mock-getent" <<'EOF'
#!/usr/bin/env bash
# DNS-Mock: ok | fail | flaky (jeder 4. failt) | fail_then_ok (9x fail, dann ok)
set -u
HS="${HARNESS_STATE:?}"
mode="ok"
[[ -f "$HS/getent_mode" ]] && mode=$(/bin/sed -n 's/^getent_mode=//p' "$HS/getent_mode")
case "$mode" in
    ok) exit 0 ;;
    fail) exit 2 ;;
    flaky)
        n=$(cat "$HS/getent_count" 2>/dev/null || echo 0)
        n=$((n+1)); echo "$n" > "$HS/getent_count"
        if [[ $((n % 4)) -eq 0 ]]; then exit 2; fi
        exit 0 ;;
    fail_then_ok)
        n=$(cat "$HS/getent_count" 2>/dev/null || echo 0)
        n=$((n+1)); echo "$n" > "$HS/getent_count"
        [[ "$n" -le 9 ]] && exit 2
        exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-aptget" <<'EOF'
#!/usr/bin/env bash
# apt-Mock: installiert curl real in der Inner-Fakebin (Bootstrap-Reihenfolge)
set -u
HS="${HARNESS_STATE:?}"
MK="$(dirname "$HS")"
INNERBIN_DIR="$MK/bin-inner"
echo "apt-get $*" >> "$HS/calls.log"
if [[ "${1:-}" == "install" ]]; then
    for a in "$@"; do
        if [[ "$a" == "curl" && ! -e "$INNERBIN_DIR/curl" ]]; then
            ln -sf "$MK/mock-curl" "$INNERBIN_DIR/curl"
        fi
        if [[ "$a" == docker* && ! -e "$INNERBIN_DIR/docker" ]]; then
            ln -sf "$MK/mock-docker" "$INNERBIN_DIR/docker"
        fi
    done
fi
exit 0
EOF

cat > "$MK/mock-wget" <<'EOF'
#!/usr/bin/env bash
# wget-Mock: nur für etwaige SSH-Key-URLs (im Harness nicht genutzt)
set -u
out=""; prev=""
for a in "$@"; do
    [[ "$prev" == "-O" ]] && out="$a"
    prev="$a"
done
[[ -n "$out" ]] && echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAImock test@mock" > "$out"
exit 0
EOF

chmod +x "$MK"/mock-* "$MK"/bin-host/* "$MK"/bin-inner/* 2>/dev/null

# ── CPU-Info-Mocks (AVX-Erkennung des Installers) ──────────────────────────
printf 'processor\t: 0\nvendor_id\t: GenuineIntel\nflags\t\t: fpu vme de pse sse sse2 ssse3 sse4_1 sse4_2 avx avx2\n' > "$MK/cpuinfo.avx"
printf 'processor\t: 0\nvendor_id\t: GenuineIntel\ncpu family\t: 6\nmodel\t\t: 54\nmodel name\t: Intel(R) Pentium(R) CPU G4650 @ 3.06GHz\nflags\t\t: fpu vme de pse tsc msr pae mce cx8 apic sep sse sse2 ssse3 sse4_1 sse4_2\n' > "$MK/cpuinfo.noavx"

# ── Runner ─────────────────────────────────────────────────────────────────
reset_state() {
    rm -rf "$HS" "$MK/opt/tunelore" "$MK/etc/systemd/system"; mkdir -p "$HS" "$HS/templates" \
        "$MK/etc/systemd/system" "$MK/etc/dhcp" \
        "$MK/opt" "$MK/root" "$MK/var/log" "$MK/tmp"
    echo "$CT_IP" > "$HS/ct_ip"
    : > "$HS/ct_list"
    echo "getent_mode=ok" > "$HS/getent_mode"
    echo "x86_64" > "$HS/host_arch"
    unseed_inner_tools   # Inner-Fakebin wieder auf "nacktes Debian" zurücksetzen
}
run_installer() {
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        HOST_CPUINFO="$MK/cpuinfo.avx" \
        bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_cpu() { # avx | no_avx – fixiert die CPU-Flags deterministisch
    local avx_mode="$1"; shift
    local src="$MK/cpuinfo.avx"
    [[ "$avx_mode" == "no_avx" ]] && src="$MK/cpuinfo.noavx"
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        HOST_CPUINFO="$src" \
        bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_stdin() {
    local input="$1"; shift
    ( printf '%s\n' "$input" | unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        HOST_CPUINFO="$MK/cpuinfo.avx" \
        bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_devnull() {
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        HOST_CPUINFO="$MK/cpuinfo.avx" \
        bash "$SCRIPT" "$@" < /dev/null > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_installer_bash_c() { # ECHTES bash -c-Muster: Option wird als $0 geliefert
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        HOST_CPUINFO="$MK/cpuinfo.avx" \
        bash -c "$(cat "$SCRIPT")" "--status" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
run_sync() { # führt das generierte sync-endpoints.sh im Mock-CT aus
    ( env -i PATH="$INNERBIN" HARNESS_STATE="$HS" MKROOT="$MK" \
        HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash "$SYNC_PATH" > "$CUR_DIR/out.log" 2>&1 )
    echo $?
}
seed_ct() { # laufender CT mit installiertem Stack
    reset_state
    echo "200 running tunelore" > "$HS/ct_list"
    echo "running" > "$HS/ct_200.status"
    echo "tunelore" > "$HS/ct_200.hostname"
    mkdir -p "$MK/opt/tunelore" "$MK/etc/systemd/system" "$MK/etc" "$MK/var/log"
    seed_inner_tools
    touch "$HS/stack_up" "$HS/tunelore_active" "$HS/template_downloaded"
    touch "$HS/templates/debian-13-standard_13.2-1_amd64.tar.zst"
    touch "$MK/etc/systemd/system/tunelore.service"
    cat > "$MK/opt/tunelore/docker-compose.yml" <<COMPOSESEED
name: tunelore
services:
  mongo:
    image: mongo:4.4
COMPOSESEED
    cat > "$MK/opt/tunelore/.env" <<ENVSEED
API_ENDPOINT=http://10.120.5.42:8080
CLIENT_ENDPOINT=http://10.120.5.42:3000
ENDPOINT_MODE=ip
SPOTIFY_PUBLIC=seedclientid
SPOTIFY_SECRET=seedclientsecret
TZ=Europe/Berlin
TUNELORE_VERSION=v0.1.20
MONGO_IMAGE=mongo:4.4
ENVSEED
    chmod 600 "$MK/opt/tunelore/.env"
}

ENV_PATH="$MK/opt/tunelore/.env"
COMPOSE_PATH="$MK/opt/tunelore/docker-compose.yml"
UNIT_PATH="$MK/etc/systemd/system/tunelore.service"
SYNC_PATH="$MK/opt/tunelore/sync-endpoints.sh"

echo "════════════════════════════════════════════════════════════"
echo " 🧪 Tunelore-Proxmox Harness – $(date +%H:%M:%S)"
echo "════════════════════════════════════════════════════════════"

# ════════════════ A. Argumente & Grundlagen ════════════════
t "--help"
ec=$(run_installer --help); assert_exit 0 "$ec"
assert_out "Tunelore – Proxmox-Installer"
assert_out "--update"
assert_out "--spotify-public"

t "unbekannte Option"
ec=$(run_installer --schnulli); assert_exit 1 "$ec"
assert_out "Unbekannte Option: --schnulli"

t "--port ungültig"
ec=$(run_installer --port abc); assert_exit 1 "$ec"
assert_out "Ungültiger Port: 'abc'"

t "--api-port ungültig"
ec=$(run_installer --api-port abc); assert_exit 1 "$ec"
assert_out "Ungültiger API-Port: 'abc'"

t "--port == --api-port (zwei Ports Pflicht)"
ec=$(run_installer --port 3000 --api-port 3000); assert_exit 1 "$ec"
assert_out "dürfen nicht identisch sein"

t "--version ungültig (Sonderzeichen)"
ec=$(run_installer --version "v1.2 rm -rf"); assert_exit 1 "$ec"
assert_out "Ungültige Versions-Pin-Angabe"

t "--mongo-image ungültig"
ec=$(run_installer --mongo-image "mongo"); assert_exit 1 "$ec"
assert_out "Ungültiges Mongo-Image"

t "--api-endpoint ohne --client-endpoint"
ec=$(run_installer --api-endpoint https://api.example.com); assert_exit 1 "$ec"
assert_out "müssen gemeinsam gesetzt werden"

t "Spotify-Client-ID ungültig"
ec=$(run_installer --spotify-public "bad id!"); assert_exit 1 "$ec"
assert_out "Ungültige Spotify-Client-ID"

t "\$0-Fallback (bash -c-Muster: Option als \$0)"
ec=$(run_installer_bash_c); assert_exit 0 "$ec"
assert_out "Status Tunelore"

t "nächste freie CT-ID (200-202 belegt)"
reset_state
printf '200 running foo\n201 running bar\n202 running baz\n' > "$HS/ct_list"
seed_inner_tools
touch "$HS/template_downloaded"
touch "$HS/templates/debian-13-standard_13.2-1_amd64.tar.zst"
ec=$(run_installer); assert_exit 0 "$ec"
assert_out "Nächste freie CT-ID: 203"
assert_fcontains "$HS/ct_203.create" "hostname tunelore"

t "pct list ohne Lock-Spalte (Name \$NF)"
reset_state
printf '200 running tunelore' > "$HS/ct_list"
echo "running" > "$HS/ct_200.status"
seed_inner_tools
touch "$HS/stack_up" "$HS/tunelore_active" "$HS/template_downloaded"
mkdir -p "$MK/opt/tunelore" "$MK/etc/systemd/system"
touch "$MK/etc/systemd/system/tunelore.service"
cat > "$ENV_PATH" <<'ENVMIN'
TUNELORE_VERSION=v0.1.109
MONGO_IMAGE=mongo:9
API_ENDPOINT=http://10.120.5.42:8080
CLIENT_ENDPOINT=http://10.120.5.42:3000
SPOTIFY_PUBLIC=id
SPOTIFY_SECRET=sec
ENVMIN
ec=$(run_installer --status); assert_exit 0 "$ec"
assert_out "Container:  200 (running) – tunelore"

# ════════════════ B. Install End-to-End ════════════════
t "Install End-to-End (nacktes Debian: curl+docker bootstrappen)"
reset_state
ec=$(run_installer); assert_exit 0 "$ec"
assert_out "Container-IP: $CT_IP"
assert_out "DNS im Container funktioniert (3x bestätigt)"
assert_out "Aktuelle Upstream-Version: $VER_LATEST"
assert_out "Image-Pin: $VER_LATEST"
assert_out "debian-13-standard_13.2"
assert_fcontains "$HS/ct_200.create" "unprivileged"
assert_fcontains "$HS/ct_200.create" "nesting=1,keyctl=1"
assert_fcontains "$HS/ct_200.create" "onboot 1"
assert_fcontains "$HS/ct_200.create" "memory 3072"
assert_fcontains "$HS/ct_200.create" "swap 1024"
assert_fregex "$HS/ct_200.create" "rootfs local-lvm:12"
assert_fcontains "$HS/ct_200.create" "firewall=0"
assert_fcontains "$HS/ct_200.create" "hostname tunelore"
assert_calls 1 "apt-get install"
assert_calls 1 "https://get.docker.com"
assert_docker 1 "pull"
assert_docker 1 "up"
assert_out "🎵  Tunelore ist bereit!"
assert_out "http://$CT_IP:3000"
assert_out "http://$CT_IP:8080"
assert_out "Service tunelore läuft (systemctl is-active)"
assert_out "Compose-Services laufen (mongo, server, client)"
assert_out "Web-UI antwortet (HTTP 200 auf Port 3000)"
assert_out "API antwortet (HTTP 200 auf Port 8080)"
assert_out "Vom Host erreichbar: http://$CT_IP:3000 (HTTP 200)"
assert_out "API vom Host erreichbar: http://$CT_IP:8080 (HTTP 200)"
assert_out "Spotify:   FEHLT"
assert_out "Status:     bash -c"
assert_out "Update:     bash -c"
assert_out "Deinstall:  bash -c"
assert_out "--spotify-public"

t "Compose-Datei: Pin, Härtung, Abhängigkeiten"
assert_file "$COMPOSE_PATH"
assert_fcontains "$COMPOSE_PATH" "name: tunelore"
# shellcheck disable=SC2016  # Absicht: Literal – Compose interpoliert aus .env
assert_fcontains "$COMPOSE_PATH" 'image: ${MONGO_IMAGE}'
# shellcheck disable=SC2016
assert_fcontains "$COMPOSE_PATH" 'image: ghcr.io/xinput/tunelore-server:${TUNELORE_VERSION}'
# shellcheck disable=SC2016
assert_fcontains "$COMPOSE_PATH" 'image: ghcr.io/xinput/tunelore-client:${TUNELORE_VERSION}'
assert_fcontains "$COMPOSE_PATH" 'ports:
      - "8080:8080"'
assert_fcontains "$COMPOSE_PATH" 'ports:
      - "3000:3000"'
assert_no_fcontains "$COMPOSE_PATH" "27017:27017"   # Mongo NICHT exponiert
assert_fcontains "$COMPOSE_PATH" "restart: unless-stopped"
assert_fcontains "$COMPOSE_PATH" "env_file:
      - .env"
assert_fcontains "$COMPOSE_PATH" "MONGO_ENDPOINT: mongodb://mongo:27017/tunelore"
assert_fcontains "$COMPOSE_PATH" "mongosh --quiet --eval"
assert_fcontains "$COMPOSE_PATH" "|| mongo --quiet --eval"
assert_fcontains "$COMPOSE_PATH" "condition: service_healthy"
assert_fcontains "$COMPOSE_PATH" "./tunelore_db:/data/db"
assert_fcontains "$COMPOSE_PATH" "imports:/app/data/imports"

t ".env vollständig & Rechte"
assert_file "$ENV_PATH"
assert_fregex "$ENV_PATH" "^API_ENDPOINT=http://${CT_IP}:8080$"
assert_fregex "$ENV_PATH" "^CLIENT_ENDPOINT=http://${CT_IP}:3000$"
assert_fregex "$ENV_PATH" '^ENDPOINT_MODE=ip$'
assert_fregex "$ENV_PATH" '^TZ=Europe/Berlin$'
assert_fregex "$ENV_PATH" "^TUNELORE_VERSION=${VER_LATEST}$"
assert_fregex "$ENV_PATH" '^MONGO_IMAGE=mongo:9$'
assert_fregex "$ENV_PATH" '^SPOTIFY_PUBLIC=$'
assert_fregex "$ENV_PATH" '^SPOTIFY_SECRET=$'
env_mode=$(/bin/stat -c '%a' "$ENV_PATH" 2>/dev/null || echo "?")
if [[ "$env_mode" == "600" ]]; then pass ".env chmod 600"
else fail ".env chmod 600 (ist $env_mode)"; fi

t "systemd-Unit: Restart=always + Pfade"
assert_file "$UNIT_PATH"
assert_fcontains "$UNIT_PATH" "Restart=always"
assert_fcontains "$UNIT_PATH" "RestartSec=15"
assert_fcontains "$UNIT_PATH" "ExecStartPre=/opt/tunelore/sync-endpoints.sh"
assert_fcontains "$UNIT_PATH" "ExecStart=/usr/bin/docker compose --project-directory /opt/tunelore up --pull=missing"
assert_fcontains "$UNIT_PATH" "After=network-online.target docker.service"
assert_fcontains "$UNIT_PATH" "Requires=docker.service"
assert_fcontains "$UNIT_PATH" "WantedBy=multi-user.target"

t "Sync-Script: IP-Sync + Domain-/Custom-Guard"
assert_file "$SYNC_PATH"
assert_fcontains "$SYNC_PATH" 'BASH_SOURCE[0]'
assert_fcontains "$SYNC_PATH" "eth0"
assert_fcontains "$SYNC_PATH" "custom"
assert_fcontains "$SYNC_PATH" "https://"
assert_fcontains "$SYNC_PATH" "set_key API_ENDPOINT"
assert_fcontains "$SYNC_PATH" "set_key CLIENT_ENDPOINT"

t "Install mit --port 4545 --api-port 8585"
reset_state
ec=$(run_installer --port 4545 --api-port 8585); assert_exit 0 "$ec"
assert_fcontains "$COMPOSE_PATH" '"4545:3000"'
assert_fcontains "$COMPOSE_PATH" '"8585:8080"'
assert_fregex "$ENV_PATH" "^API_ENDPOINT=http://${CT_IP}:8585$"
assert_fregex "$ENV_PATH" "^CLIENT_ENDPOINT=http://${CT_IP}:4545$"
assert_out "http://$CT_IP:4545"
assert_out "http://$CT_IP:8585"

t "Install mit --version v0.1.150 (Image-Pin)"
reset_state
ec=$(run_installer --version v0.1.150); assert_exit 0 "$ec"
assert_fregex "$ENV_PATH" '^TUNELORE_VERSION=v0\.1\.150$'
assert_out "Image-Pin (fest vorgegeben): v0.1.150"
assert_no_out "Aktuelle Upstream-Version"

t "Install mit --version 0.1.151 (v-Präfix wird ergänzt)"
reset_state
ec=$(run_installer --version 0.1.151); assert_exit 0 "$ec"
assert_fregex "$ENV_PATH" '^TUNELORE_VERSION=v0\.1\.151$'

t "Install ohne Release-API → Fallback-Pin"
reset_state
touch "$HS/version_api_fail"
ec=$(run_installer); assert_exit 0 "$ec"
assert_out "Fallback-Pin $VER_FALLBACK"
assert_fregex "$ENV_PATH" "^TUNELORE_VERSION=${VER_FALLBACK}$"

t "Install ohne AVX → mongo:4.4 (AVX-Fallback)"
reset_state
ec=$(run_installer_cpu no_avx); assert_exit 0 "$ec"
assert_out "Fallback auf mongo:4.4"
assert_fregex "$ENV_PATH" '^MONGO_IMAGE=mongo:4\.4$'

t "Install mit --mongo-image mongo:7 (explizit)"
reset_state
ec=$(run_installer --mongo-image mongo:7); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "MONGO_IMAGE=mongo:7"

t "Install mit --spotify-public/--spotify-secret"
reset_state
ec=$(run_installer --spotify-public myclientid --spotify-secret myclientsecret); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "SPOTIFY_PUBLIC=myclientid"
assert_fcontains "$ENV_PATH" "SPOTIFY_SECRET=myclientsecret"
assert_out "Spotify:   gesetzt"

t "Install mit eigenen HTTPS-Endpunkten (Reverse-Proxy-Modus)"
reset_state
ec=$(run_installer --api-endpoint https://tunelore-api.example.com --client-endpoint https://tunelore.example.com); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "API_ENDPOINT=https://tunelore-api.example.com"
assert_fcontains "$ENV_PATH" "CLIENT_ENDPOINT=https://tunelore.example.com"
assert_fcontains "$ENV_PATH" "ENDPOINT_MODE=custom"
assert_out "https://tunelore.example.com"
assert_out "https://tunelore-api.example.com"

t "Install mit statischer IP (--ip)"
reset_state
echo "192.168.178.77" > "$HS/ct_ip"
ec=$(run_installer --ip 192.168.178.77/24 --gateway 192.168.178.1); assert_exit 0 "$ec"
assert_fcontains "$HS/ct_200.create" "ip=192.168.178.77/24,gateway=192.168.178.1"
assert_out "http://192.168.178.77:3000"
assert_fcontains "$ENV_PATH" "CLIENT_ENDPOINT=http://192.168.178.77:3000"

t "arm64-Host → klarer Abbruch (Images nur amd64)"
reset_state
echo "aarch64" > "$HS/host_arch"
ec=$(run_installer); assert_exit 1 "$ec"
assert_out "nur für linux/amd64"
assert_calls 0 "pct create"

t "Install mit totem API-Port → die() + Fehlerkette"
reset_state
touch "$HS/fail_api"
ec=$(run_installer); assert_exit 1 "$ec"
assert_out "API antwortet nicht"

t "Install mit fehlendem client-Service → Verifikation schlägt fehl"
reset_state
touch "$HS/svc_down"
ec=$(run_installer); assert_exit 1 "$ec"
assert_out "Compose-Services fehlen oder sind nicht hochgekommen: client"

# ════════════════ C. Update ════════════════
t "--update: neueste Version, .env/Daten-Auswahl bleibt erhalten"
seed_ct
ec=$(run_installer --update); assert_exit 0 "$ec"
assert_out "Update abgeschlossen – Daten (Mongo-DB + Imports) blieben erhalten."
assert_docker 1 "pull"
assert_fregex "$ENV_PATH" "^TUNELORE_VERSION=${VER_LATEST}$"
assert_fcontains "$ENV_PATH" "SPOTIFY_PUBLIC=seedclientid"
assert_fcontains "$ENV_PATH" "SPOTIFY_SECRET=seedclientsecret"
assert_fcontains "$ENV_PATH" "MONGO_IMAGE=mongo:4.4"
assert_out "Mongo-Image aus .env übernommen: mongo:4.4"
assert_fregex "$ENV_PATH" '^API_ENDPOINT=http://10\.120\.5\.42:8080$'
assert_out "🎵  Tunelore ist bereit!"

t "--update --version v0.1.77"
seed_ct
ec=$(run_installer --update --version v0.1.77); assert_exit 0 "$ec"
assert_fregex "$ENV_PATH" '^TUNELORE_VERSION=v0\.1\.77$'
assert_out "Image-Pin (fest vorgegeben): v0.1.77"

t "--update ohne Release-API → behält .env-Version"
seed_ct
touch "$HS/version_api_fail"
ec=$(run_installer --update); assert_exit 0 "$ec"
assert_fregex "$ENV_PATH" '^TUNELORE_VERSION=v0\.1\.20$'
assert_out "behalte v0.1.20 aus .env"

t "--update --spotify-public/--spotify-secret überschreibt"
seed_ct
ec=$(run_installer --update --spotify-public newid --spotify-secret newsecret); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "SPOTIFY_PUBLIC=newid"
assert_fcontains "$ENV_PATH" "SPOTIFY_SECRET=newsecret"

t "--update --mongo-image mongo:8 überschreibt den .env-Pin"
seed_ct
ec=$(run_installer --update --mongo-image mongo:8); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "MONGO_IMAGE=mongo:8"
assert_out "Mongo-Image (fest vorgegeben): mongo:8"

t "--update auf gestopptem CT → startet ihn selbst"
seed_ct
echo "stopped" > "$HS/ct_200.status"
/bin/sed -i 's/^200 running/200 stopped/' "$HS/ct_list"
ec=$(run_installer --update); assert_exit 0 "$ec"
assert_calls 1 "pct start 200"
assert_out "läuft nicht (Status: stopped) – starte ihn"

t "--update --tz überschreibt die Zeitzone explizit"
seed_ct
ec=$(run_installer --update --tz America/New_York); assert_exit 0 "$ec"
assert_fregex "$ENV_PATH" '^TZ=America/New_York$'

t "--update ohne --tz behält die .env-Zeitzone"
seed_ct
/bin/sed -i 's|^TZ=.*|TZ=Europe/Vienna|' "$ENV_PATH"
ec=$(run_installer --update); assert_exit 0 "$ec"
assert_fregex "$ENV_PATH" '^TZ=Europe/Vienna$'

t "--update --api-endpoint/--client-endpoint setzt Custom-Modus"
seed_ct
ec=$(run_installer --update --api-endpoint https://api.tunelore.example --client-endpoint https://tunelore.example); assert_exit 0 "$ec"
assert_fcontains "$ENV_PATH" "API_ENDPOINT=https://api.tunelore.example"
assert_fcontains "$ENV_PATH" "CLIENT_ENDPOINT=https://tunelore.example"
assert_fcontains "$ENV_PATH" "ENDPOINT_MODE=custom"

t "--update ohne CT → die() mit Install-Hinweis"
reset_state
ec=$(run_installer --update); assert_exit 1 "$ec"
assert_out "Kein Container mit Hostname 'tunelore' gefunden"
assert_out "Erst installieren"

# ════════════════ D. Uninstall ════════════════
t "--uninstall --yes: CT stoppen + löschen"
seed_ct
ec=$(run_installer --uninstall --yes); assert_exit 0 "$ec"
assert_calls 1 "pct stop 200"
assert_calls 1 "pct destroy 200 --purge"
if /bin/grep -q "200" "$HS/ct_list" 2>/dev/null; then fail "CT noch in ct_list"; else pass "CT aus ct_list entfernt"; fi

t "--uninstall ohne CT → nichts zu tun (exit 0)"
reset_state
ec=$(run_installer --uninstall --yes); assert_exit 0 "$ec"
assert_out "nichts zu tun"

t "--uninstall ohne --yes, stdin 'nein' → Abbruch, CT bleibt"
seed_ct
ec=$(run_installer_stdin "nein" --uninstall); assert_exit 0 "$ec"
assert_out "Abgebrochen – nichts gelöscht"
assert_calls 0 "pct destroy 200"

t "--uninstall ohne --yes, kein stdin → die() mit --yes-Hinweis"
seed_ct
ec=$(run_installer_devnull --uninstall); assert_exit 1 "$ec"
assert_out "Keine Bestätigung erhalten"
assert_out "--uninstall --yes"

# ════════════════ E. Status ════════════════
t "--status (laufend): Service, Stack, Pins, Endpunkte, Web-UI/API 200"
seed_ct
ec=$(run_installer --status); assert_exit 0 "$ec"
assert_out "Container:  200 (running) – tunelore"
assert_out "Service:   tunelore läuft (systemctl is-active)"
assert_out "Stack:     mongo running server running client running"
assert_out "Image-Pin: tunelore v0.1.20 + mongo:4.4"
assert_out "API:       http://10.120.5.42:8080"
assert_out "Client:    http://10.120.5.42:3000"
assert_out "Spotify:   konfiguriert (Client-ID + Secret gesetzt)"
assert_out "Web-UI:    http://10.120.5.42:3000  (HTTP 200)"
assert_out "API:       http://10.120.5.42:8080  (HTTP 200)"

t "--status: leere Spotify-Keys → Warnung"
seed_ct
/bin/sed -i 's/^SPOTIFY_SECRET=.*/SPOTIFY_SECRET=/' "$ENV_PATH"
ec=$(run_installer --status); assert_exit 0 "$ec"
assert_out "Spotify:   NICHT konfiguriert"

t "--status: Host_curl_fail → Warnung mit HTTP 000"
seed_ct
touch "$HS/host_curl_fail"
ec=$(run_installer --status); assert_exit 0 "$ec"
assert_out "HTTP-Code 000 von http://10.120.5.42:3000"

t "--status: gestoppter CT → Start-Hinweis, keine falschen Fehler"
seed_ct
echo "stopped" > "$HS/ct_200.status"
/bin/sed -i 's/^200 running/200 stopped/' "$HS/ct_list"
ec=$(run_installer --status); assert_exit 0 "$ec"
assert_out "nicht gestartet (stopped)"
assert_out "Starten:    pct start 200"

t "--status ohne CT → Hinweis + Install-Befehl (exit 0)"
reset_state
ec=$(run_installer --status); assert_exit 0 "$ec"
assert_out "Kein Container mit Hostname 'tunelore' gefunden"

# ════════════════ F. Sync-Script zur Laufzeit ════════════════
t "Sync-Script: DHCP-IP-Wechsel aktualisiert beide Endpunkte"
reset_state
ec=$(run_installer); assert_exit 0 "$ec"
echo "10.120.5.99" > "$HS/ct_ip"
ec=$(run_sync); assert_exit 0 "$ec"
assert_fregex "$ENV_PATH" '^API_ENDPOINT=http://10\.120\.5\.99:8080$'
assert_fregex "$ENV_PATH" '^CLIENT_ENDPOINT=http://10\.120\.5\.99:3000$'

t "Sync-Script: HTTPS-Domain-Modus bleibt unangetastet"
/bin/sed -i 's|^API_ENDPOINT=.*|API_ENDPOINT=https://tunelore-api.example.com|' "$ENV_PATH"
/bin/sed -i 's|^CLIENT_ENDPOINT=.*|CLIENT_ENDPOINT=https://tunelore.example.com|' "$ENV_PATH"
ec=$(run_sync); assert_exit 0 "$ec"
assert_out "HTTPS-Domain-Modus"
assert_fcontains "$ENV_PATH" "API_ENDPOINT=https://tunelore-api.example.com"
assert_fcontains "$ENV_PATH" "CLIENT_ENDPOINT=https://tunelore.example.com"

t "Sync-Script: ENDPOINT_MODE=custom bleibt unangetastet"
/bin/sed -i 's|^API_ENDPOINT=.*|API_ENDPOINT=http://old.example:8080|' "$ENV_PATH"
/bin/sed -i 's|^CLIENT_ENDPOINT=.*|CLIENT_ENDPOINT=http://old.example:3000|' "$ENV_PATH"
/bin/sed -i 's|^ENDPOINT_MODE=.*|ENDPOINT_MODE=custom|' "$ENV_PATH"
ec=$(run_sync); assert_exit 0 "$ec"
assert_out "Custom-/Reverse-Proxy-Modus"
assert_fcontains "$ENV_PATH" "API_ENDPOINT=http://old.example:8080"

# ════════════════ Zusammenfassung ════════════════
echo "════════════════════════════════════════════════════════════"
echo " Ergebnis: $PASSED bestanden, $FAILED fehlgeschlagen"
echo "════════════════════════════════════════════════════════════"
if [[ "$FAILED" -gt 0 ]]; then
    KEEP=1   # Trap überlebt lassen – Artefakte für Fehlersuche
    echo "(Behalten für Fehlersuche: $MK)"
    exit 1
fi
exit 0
