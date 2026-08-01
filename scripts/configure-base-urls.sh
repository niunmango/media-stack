#!/usr/bin/env bash
# Configura las "Base URL" / "UrlBase" de cada app para que matcheen
# los subpaths de Caddy (/jellyfin, /sonarr, /radarr, etc.) y ajusta
# las rutas por defecto de qBittorrent (/data/torrents).
#
# Después de esto, cada app responde SOLO en su subpath:
#   http://<IP>/jellyfin   → Jellyfin (con BaseUrl=/jellyfin)
#   http://<IP>/sonarr     → Sonarr (con UrlBase=/sonarr)
#   etc.
#
# Idempotente: si el valor ya está seteado, no hace nada.
#
# Apps que NO soportan subpath fácilmente y quedan con un warning:
#   - jellyseerr: depende de la versión, intentamos APP_BASE_URL como env var
#   - wizarr: se configura via web UI en el primer login
#
# Uso:
#   ./scripts/configure-base-urls.sh
#
# Requiere:
#   - El stack ya levantado (podman-compose up -d / docker compose up -d)
#   - Los containers ya booteados al menos una vez (para que exista config.xml)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log()  { printf "${GREEN}[+]${NC} %s\n" "$*"; }
warn() { printf "${YELLOW}[!]${NC} %s\n" "$*"; }
err()  { printf "${RED}[x]${NC} %s\n" "$*"; }

# Trap de errores con número de línea
trap 'err "Ocurrió un error en la línea $LINENO al ejecutar configure-base-urls.sh"; exit 1' ERR

# Detector de runtime (Podman vs Docker)
# shellcheck source=scripts/detect-runtime.sh
if [ -f "${SCRIPT_DIR}/detect-runtime.sh" ]; then
  source "${SCRIPT_DIR}/detect-runtime.sh"
else
  err "No se encontró detect-runtime.sh en ${SCRIPT_DIR}"
  exit 1
fi

wait_for_config() {
  local container="$1"
  local path="$2"
  local timeout="${3:-120}"
  log "Esperando que ${container} genere ${path}..."
  for i in $(seq 1 "$timeout"); do
    if "${CONTAINER_CLI}" exec "$container" test -f "$path" 2>/dev/null; then
      log "  ${container}: ${path} listo (${i}s)"
      return 0
    fi
    sleep 1
  done
  warn "  ${container}: TIMEOUT esperando ${path} (continuando...)"
  return 0
}

set_urlbase_xml() {
  # Apps *arr: edita <UrlBase></UrlBase> en config.xml
  local container="$1"
  local path="$2"
  local value="$3"
  if "${CONTAINER_CLI}" exec "$container" test -f "$path" 2>/dev/null; then
    "${CONTAINER_CLI}" exec "$container" bash -c "
      if grep -q '<UrlBase></UrlBase>' '${path}'; then
        sed -i 's|<UrlBase></UrlBase>|<UrlBase>${value}</UrlBase>|' '${path}'
        echo '  UrlBase actualizado a ${value}'
      elif grep -q '<UrlBase>${value}</UrlBase>' '${path}'; then
        echo '  UrlBase ya estaba en ${value} (no-op)'
      else
        echo '  WARN: no se encontró <UrlBase></UrlBase> en ${path}; revisar manualmente'
      fi
    "
  else
    warn "  ${container}: ${path} no existe aún, saltando configuración de UrlBase."
  fi
}

set_baseurl_jellyfin() {
  # Jellyfin: <BaseUrl> puede no existir en network.xml, hay que insertarlo antes del cierre
  local container="$1"
  local path="$2"
  local value="$3"
  if "${CONTAINER_CLI}" exec "$container" test -f "$path" 2>/dev/null; then
    "${CONTAINER_CLI}" exec "$container" bash -c "
      if grep -q '<BaseUrl>${value}</BaseUrl>' '${path}'; then
        echo '  BaseUrl ya estaba en ${value} (no-op)'
      elif grep -q '<BaseUrl></BaseUrl>' '${path}'; then
        sed -i 's|<BaseUrl></BaseUrl>|<BaseUrl>${value}</BaseUrl>|' '${path}'
        echo '  BaseUrl actualizado a ${value}'
      else
        # No existe el tag — insertarlo antes de </NetworkConfiguration>
        sed -i 's|</NetworkConfiguration>|  <BaseUrl>${value}</BaseUrl>\n</NetworkConfiguration>|' '${path}'
        echo '  BaseUrl insertado en ${value} (no existía el tag)'
      fi
    "
  else
    warn "  ${container}: ${path} no existe aún, saltando configuración de BaseUrl."
  fi
}

set_urlbase_bazarr() {
  # Bazarr: usa config.yaml (general -> base_url en v1.6+ y url_base)
  local container="$1"
  local path="$2"
  local value="$3"
  if "${CONTAINER_CLI}" exec "$container" test -f "$path" 2>/dev/null; then
    "${CONTAINER_CLI}" exec "$container" bash -c "
      if grep -qE '^[[:space:]]*base_url:[[:space:]]*${value}' '${path}'; then
        echo '  Bazarr base_url ya estaba en ${value} (no-op)'
      elif grep -qE '^[[:space:]]*base_url:' '${path}'; then
        sed -i 's|^[[:space:]]*base_url:.*|  base_url: ${value}|' '${path}'
        echo '  Bazarr base_url actualizado en config.yaml'
      else
        echo 'url_base: ${value}' >> '${path}'
        echo '  Bazarr url_base agregado al final del YAML'
      fi
    "
  else
    warn "  ${container}: ${path} no existe aún, saltando configuración de url_base."
  fi
}

set_qbittorrent_savepath() {
  local container="$1"
  local path="/config/qBittorrent/qBittorrent.conf"
  if "${CONTAINER_CLI}" exec "$container" test -f "$path" 2>/dev/null; then
    log "Configurando ruta por defecto de descargas en qBittorrent (/data/torrents)..."
    "${CONTAINER_CLI}" exec "$container" bash -c "
      if grep -q '/downloads' '${path}'; then
        sed -i 's|/downloads/incomplete|/data/torrents/incomplete|g' '${path}'
        sed -i 's|/downloads|/data/torrents|g' '${path}'
        echo '  qBittorrent SavePath actualizado a /data/torrents'
      else
        echo '  qBittorrent SavePath ya estaba configurado en /data/torrents (no-op)'
      fi
    "
  fi
}

restart_apps() {
  log "Reiniciando apps para que apliquen las nuevas configuraciones..."
  for c in "$@"; do
    if "${CONTAINER_CLI}" ps -q -f name="^/?${c}\$" | grep -q .; then
      "${CONTAINER_CLI}" restart "$c" >/dev/null
      log "  ${c}: reiniciado"
    else
      warn "  ${c}: no estaba corriendo, skip"
    fi
  done
}

main() {
  log "============================================"
  log "  Configurando URL Base del *arr stack (${CONTAINER_CLI})"
  log "============================================"
  echo

  # *arr apps (config.xml con <UrlBase></UrlBase>)
  wait_for_config sonarr /config/config.xml 180
  set_urlbase_xml sonarr /config/config.xml /sonarr
  echo

  wait_for_config radarr /config/config.xml 180
  set_urlbase_xml radarr /config/config.xml /radarr
  echo

  # Bazarr (config.yaml en /config/config/config.yaml por la imagen LSIO)
  wait_for_config bazarr /config/config/config.yaml 180
  set_urlbase_bazarr bazarr /config/config/config.yaml /bazarr
  echo

  # Jellyfin (network.xml — puede no tener <BaseUrl>)
  wait_for_config jellyfin /config/network.xml 180
  set_baseurl_jellyfin jellyfin /config/network.xml /jellyfin
  echo

  # qBittorrent (SavePath en qBittorrent.conf)
  set_qbittorrent_savepath qbittorrent
  echo

  # Jellyseerr
  warn "Jellyseerr: verificar si soporta APP_BASE_URL como env var. Si no, queda accesible solo en root"
  echo

  # Wizarr
  warn "Wizarr: configurar URL base manualmente en el primer login (Settings → General → Application URL)"
  echo

  # Restart apps para que apliquen cambios
  restart_apps sonarr radarr bazarr jellyfin qbittorrent

  echo
  log "============================================"
  log "  Listo. URLs de acceso:"
  log "    http://<IP>/jellyfin    → Media server"
  log "    http://<IP>/sonarr      → TV shows"
  log "    http://<IP>/radarr      → Movies"
  log "    http://<IP>/bazarr      → Subtitles"
  log "    http://<IP>/jellyseerr  → Requests (si soporta subpath)"
  log "    http://<IP>/wizarr      → Invitations (configurar manualmente)"
  log "    http://<IP>:8080        → qBittorrent (puerto dedicado)"
  log "    http://<IP>:9117        → Jackett (puerto dedicado)"
  log "    http://<IP>:8191        → FlareSolverr (puerto dedicado)"
  log "============================================"
}

main "$@"
