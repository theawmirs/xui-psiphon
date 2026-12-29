#!/bin/bash
# Railway bootstrap for the 3x-ui + Psiphon (DE/FR) panel.
# Runs inside a plain Ubuntu container (startCommand of the Railway service).
set -e

export DEBIAN_FRONTEND=noninteractive

if ! command -v curl >/dev/null 2>&1; then
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends curl ca-certificates tar >/dev/null
fi

RAW="https://raw.githubusercontent.com/theawmirs/xui-psiphon/main"
XUI_VERSION="${XUI_VERSION:-v3.13.0}"

REGIONS="${PSIPHON_REGIONS:-DE FR}"
mkdir -p /etc/x-ui
for cc in $REGIONS; do mkdir -p "/opt/psiphon/$cc"; done

# --- 3x-ui binary (release tarball) -----------------------------------------
if [ ! -x /opt/x-ui/x-ui ]; then
  echo "[bootstrap] downloading x-ui ${XUI_VERSION}"
  curl -fsSL -o /tmp/x-ui.tgz "https://github.com/MHSanaei/3x-ui/releases/download/${XUI_VERSION}/x-ui-linux-amd64.tar.gz"
  tar -xzf /tmp/x-ui.tgz -C /opt
  rm -f /tmp/x-ui.tgz
fi

# --- Psiphon (glibc build; the base image is Ubuntu so no gcompat needed) ---
if [ ! -x /opt/psiphon/psiphon ]; then
  echo "[bootstrap] downloading psiphon"
  curl -fsSL -o /opt/psiphon/psiphon "$RAW/psiphon-x86_64"
  chmod +x /opt/psiphon/psiphon
fi
for cc in $REGIONS; do
  curl -fsSL -o "/opt/psiphon/$cc/psiphon.config" "$RAW/psiphon-$cc.config"
done

# --- panel credentials / base path from env (idempotent) --------------------
SET_ARGS=()
if [ -n "$XUI_USERNAME" ]; then SET_ARGS+=(-username "$XUI_USERNAME"); fi
if [ -n "$XUI_PASSWORD" ]; then SET_ARGS+=(-password "$XUI_PASSWORD"); fi
if [ -n "$XUI_WEB_BASE_PATH" ]; then SET_ARGS+=(-webBasePath "$XUI_WEB_BASE_PATH"); fi
if [ ${#SET_ARGS[@]} -gt 0 ]; then
  /opt/x-ui/x-ui setting "${SET_ARGS[@]}" >/dev/null 2>&1 || true
fi

# --- merged subscription server (one URL for every client) -------------------
if [ -n "$SUB_MERGE_PORT" ]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "[bootstrap] installing python3 for the sub merger"
    apt-get install -y -qq --no-install-recommends python3 >/dev/null
  fi
  curl -fsSL -o /opt/submerge.py "$RAW/submerge.py"
  ( python3 /opt/submerge.py ) &
fi

# --- Tor (optional, ENABLE_TOR=1) -------------------------------------------
if [ "$ENABLE_TOR" = "1" ]; then
  if ! command -v tor >/dev/null 2>&1; then
    echo "[bootstrap] installing tor"
    apt-get install -y -qq --no-install-recommends tor >/dev/null
  fi
  mkdir -p /var/log/tor
  cat > /etc/tor/torrc <<'TORRC'
SocksPort 127.0.0.1:9050
SocksPolicy accept 127.0.0.1
Log notice file /var/log/tor/notices.log
TORRC
  ( while true; do tor -f /etc/tor/torrc 2>&1; sleep 5; done ) &
fi

# --- Railway TCP proxy bridges -------------------------------------------------
# A Railway TCP proxy maps  <external proxyPort>  ->  <applicationPort in container>.
# We keep the 3x-ui inbounds on the *external* port (so the panel links are correct),
# listen on the applicationPort and bridge it to 127.0.0.1:<external>.
if [ -n "$TCP_BRIDGES" ]; then
  if ! command -v socat >/dev/null 2>&1; then
    apt-get install -y -qq --no-install-recommends socat >/dev/null
  fi
  for pair in $TCP_BRIDGES; do
    app="${pair%%:*}"; ext="${pair##*:}"
    (
      while true; do
        socat TCP-LISTEN:"$app",fork,reuseaddr TCP:127.0.0.1:"$ext"
        sleep 2
      done
    ) &
  done
fi

# --- supervised Psiphon exits (DE:1086, FR:1087) ----------------------------
for cc in $REGIONS; do
  (
    while true; do
      cd "/opt/psiphon/$cc" || exit 0
      /opt/psiphon/psiphon -config "/opt/psiphon/$cc/psiphon.config" 2>&1
      sleep 5
    done
  ) &
done

cd /opt/x-ui
exec ./x-ui
