#!/bin/bash
# Installs an nvfd package and checks it as a running service, with nvml-stub.c in place of NVIDIA's library.
#   usage: test/test.sh <package.deb>
# Run it as root on a disposable Ubuntu machine that has systemd and a C compiler: it replaces libnvidia-ml.so.1 and
# nvfd's configuration.
#
# The packages update themselves on machines where nobody looks at them first, so this checks what such a machine relies
# on: the configuration still means the same, the fan follows it, and nvfd hands the fan back whenever it goes away.
set -uo pipefail

[ "$#" -eq 1 ] || { echo "usage: test/test.sh <package.deb>" >&2; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run this as root" >&2; exit 2; }
[ ! -e /proc/driver/nvidia ] || { echo "this machine has an NVIDIA driver, and this test replaces its library" >&2; exit 2; }
deb=$(realpath "$1")
here=$(dirname "$(realpath "$0")")
gpu=/dev/shm/nvml-stub
fails=0

# check <what> <command...>
check() {
    local what=$1
    shift
    if "$@"; then
        echo "ok    $what"
    else
        echo "FAIL  $what"
        echo "      temperature $(gpu temperature), fan $(gpu fan-speed)%, policy $(gpu fan-policy)," \
            "service $(systemctl is-active nvfd.service || true)"
        fails=$((fails + 1))
    fi
}
gpu() { cat "$gpu/$1" 2>/dev/null || echo none; }

# within <seconds> <command...>: succeeds as soon as the command does. nvfd looks at the GPU every 5 s.
within() {
    local end=$((SECONDS + $1))
    shift
    until "$@"; do
        [ "$SECONDS" -lt "$end" ] || return 1
        sleep 0.2
    done
}
# holds <seconds> <command...>: succeeds if the command does for the whole time.
holds() {
    local end=$((SECONDS + $1))
    shift
    while [ "$SECONDS" -lt "$end" ]; do
        "$@" || return 1
        sleep 0.2
    done
}
# at_temperature <°C> <%>: the fan is there once nvfd has seen the new temperature. Without the wait, a speed that doesn't
# change would pass before nvfd looked.
at_temperature() {
    mkdir -p "$gpu"
    echo "$1" >"$gpu/temperature"
    sleep 6
    fan_at "$2"
}
fan_at() { [ "$(gpu fan-policy)" = 1 ] && [ "$(gpu fan-speed)" = "$1" ]; }
handed_back() { [ "$(gpu fan-policy)" = 0 ]; }
running() { systemctl is-active --quiet nvfd.service; }
not() { ! "$@"; }
main_pid() { systemctl show --property MainPID --value nvfd.service; }
restarted_since() { running && [ "$(main_pid)" != "$1" ]; }
has_failed() { [ "$(systemctl show --property NRestarts --value nvfd.service)" -gt 0 ]; }

echo "== install $(basename "$deb")"
rm -rf "$gpu"
cc -shared -fPIC -Wall -Wextra -Werror -Wl,-soname,libnvidia-ml.so.1 \
    -o /usr/local/lib/libnvidia-ml.so.1 "$here/nvml-stub.c" || exit 1
ldconfig
apt-get install --yes --quiet=2 "$deb" >/dev/null || exit 1
check "the installed version is the package's" \
    [ "$(dpkg-query --show --showformat='${Version}' nvfd)" = "$(dpkg-deb --field "$deb" Version)" ]
check "installing it doesn't start it" not running
check "nvfd list names the GPU and its fan" grep -qxF '  GPU 0: Stand-in GPU (1 fan)' <(nvfd list)

echo "== a curve: 30% up to 50 °C, then a straight line to 100% at 75 °C"
echo '{"50": 30, "75": 100}' >/etc/nvfd/curve.json
echo '{"gpu0": {"mode": "curve"}}' >/etc/nvfd/config.json
check "the service starts" systemctl start nvfd.service
for point in 45:30 60:58 74:97 75:100 94:100 45:30; do
    check "at ${point%:*} °C the fan is at ${point#*:}%" at_temperature "${point%:*}" "${point#*:}"
done
echo '{"40": 80}' >/etc/nvfd/curve.json
check "it picks up a changed curve by itself" within 7 fan_at 80
echo '{"50": 30, "75": 100}' >/etc/nvfd/curve.json
check "and the old one again" within 7 fan_at 30

echo "== nvfd 0 100, and back"
nvfd 0 100 >/dev/null
check "a fixed speed holds against the curve" holds 7 fan_at 100
nvfd 0 curve >/dev/null
check "nvfd 0 curve goes back to the curve" within 7 fan_at 30

echo "== going away"
pid=$(main_pid)
systemctl kill --signal KILL nvfd.service
check "killed, it hands the fan back" within 3 handed_back
check "and comes back by itself" within 12 restarted_since "$pid"
check "with the fan on the curve" within 7 fan_at 30
pid=$(main_pid)
dpkg --install "$deb" >/dev/null
check "upgrading the package restarts it" within 3 restarted_since "$pid"
check "with the fan on the curve" within 7 fan_at 30
systemctl stop nvfd.service
check "stopped, it hands the fan back" handed_back
systemctl start nvfd.service
check "started, it takes the fan again" within 7 fan_at 30

echo "== a driver that refuses the fan"
# Whoever installs these packages can only see whether nvfd stays up. That says something about the fan as long as nvfd exits
# when it can't set it.
echo 4 >"$gpu/set-error"
check "refused, it doesn't carry on as if nothing happened" within 12 has_failed
check "and leaves the fan to the card" handed_back
rm "$gpu/set-error"
check "once the driver allows it, it takes the fan again" within 12 fan_at 30

echo "== going away for good"
apt-get remove --yes --quiet=2 nvfd >/dev/null
check "removing the package hands the fan back" handed_back
check "and leaves nothing running" not running
check "but keeps the configuration" test -s /etc/nvfd/curve.json

if [ "$fails" -gt 0 ]; then
    echo "== $fails failed. nvfd's journal:"
    journalctl --unit nvfd.service --no-pager --lines 60 || true
    exit 1
fi
echo "== all passed"
