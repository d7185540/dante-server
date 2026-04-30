#!/usr/bin/env bash
set -e

PORT=""
PROXY_USER=""
PROXY_PASS=""

for arg in "$@"; do
    case "$arg" in
        --port=*)
            PORT="${arg#*=}"
            ;;
        --user=*)
            PROXY_USER="${arg#*=}"
            ;;
        --passwd=*)
            PROXY_PASS="${arg#*=}"
            ;;
        *)
            echo "Unknown option: $arg"
            echo "Usage: bash install.sh --port=8899 --user=upfine --passwd=password"
            exit 1
            ;;
    esac
done

if [ -z "$PORT" ] || [ -z "$PROXY_USER" ] || [ -z "$PROXY_PASS" ]; then
    echo "Usage: bash install.sh --port=8899 --user=upfine --passwd=password"
    exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "Please run as root:"
    echo "sudo bash install.sh --port=$PORT --user=$PROXY_USER --passwd='******'"
    exit 1
fi

echo "[1/6] Checking dante-server..."

if dpkg -s dante-server >/dev/null 2>&1; then
    echo "dante-server already installed, skip apt install."
else
    echo "dante-server not installed, installing from apt..."
    apt update

    if ! apt install -y dante-server; then
        echo "Install failed. Trying to enable universe repo..."
        apt install -y software-properties-common
        add-apt-repository -y universe
        apt update
        apt install -y dante-server
    fi
fi

echo "[2/6] Detecting external network interface..."

EXT_IF=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')

if [ -z "$EXT_IF" ]; then
    echo "Cannot detect external network interface."
    exit 1
fi

echo "External interface: $EXT_IF"

echo "[3/6] Creating or updating proxy user..."

NOLOGIN="/usr/sbin/nologin"
[ -x "$NOLOGIN" ] || NOLOGIN="/bin/false"

if id "$PROXY_USER" >/dev/null 2>&1; then
    usermod -s "$NOLOGIN" "$PROXY_USER"
else
    useradd -r -M -s "$NOLOGIN" "$PROXY_USER"
fi

printf '%s:%s\n' "$PROXY_USER" "$PROXY_PASS" | chpasswd

echo "[4/6] Writing /etc/danted.conf..."

cp -f /etc/danted.conf /etc/danted.conf.bak.$(date +%s) 2>/dev/null || true

cat > /etc/danted.conf <<CONF
logoutput: syslog
user.privileged: root
user.unprivileged: nobody

internal: 0.0.0.0 port = $PORT
external: $EXT_IF

clientmethod: none
socksmethod: username

client pass {
    from: 0.0.0.0/0 to: 0.0.0.0/0
    log: connect disconnect error
}

socks pass {
    from: 0.0.0.0/0 to: 0.0.0.0/0
    command: connect bind udpassociate
    protocol: tcp udp
    log: connect disconnect error
    socksmethod: username
}
CONF

echo "[5/6] Checking config..."

if ! danted -V -f /etc/danted.conf; then
    echo "Dante config check failed."
    exit 1
fi

echo "[6/6] Starting danted..."

systemctl enable danted
systemctl restart danted

echo
echo "======================================"
echo "Dante SOCKS5 installed successfully"
echo "Port: $PORT"
echo "User: $PROXY_USER"
echo "Pass: $PROXY_PASS"
echo "Config: /etc/danted.conf"
echo "======================================"
echo

systemctl status danted --no-pager || true
ss -lntp | grep ":$PORT" || true
