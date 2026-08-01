#!/usr/bin/env bash
# Crea la estructura de directorios de data/ siguiendo la convención
# de TRaSH Guides (https://trash-guides.info/File-and-Folder-Structure/How-to-set-up/Docker/).
#
# Por qué existe este script: data/ está en .gitignore (los archivos de medios
# son grandes y personales), entonces la estructura no se puede clonar del repo.
# Este script la recrea de cero y asegura permisos de escritura para Podman/Docker.
#
# Uso:
#   ./scripts/init-data-dirs.sh           # usa ./data (default)
#   DATA_DIR=/srv/media/data ./scripts/init-data-dirs.sh
#
# Idempotente: no rompe si las carpetas ya existen.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Detector de runtime (Podman vs Docker)
# shellcheck source=scripts/detect-runtime.sh
source "${SCRIPT_DIR}/detect-runtime.sh"

DATA_DIR="${DATA_DIR:-./data}"
CONFIG_DIR="${CONFIG_DIR:-./config}"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { printf "${GREEN}[+]${NC} %s\n" "$*"; }
warn() { printf "${YELLOW}[!]${NC} %s\n" "$*"; }

main() {
  log "Creando estructura de data/ en ${DATA_DIR} (layout TRaSH Guides)"

  # Torrents (staging): qBittorrent escribe acá, *arr mueven los archivos terminados a media/
  for kind in movies series music; do
    mkdir -p "${DATA_DIR}/torrents/${kind}"
  done

  # Media (biblioteca final): Jellyfin y Bazarr leen de acá
  for kind in movies series music; do
    mkdir -p "${DATA_DIR}/media/${kind}"
  done

  # Config directory
  mkdir -p "${CONFIG_DIR}"

  # Ajustar permisos para evitar Permission Denied en Podman Rootless (donde UID 1000 se mapea diferente)
  log "Ajustando permisos de escritura (chmod -R 777) en ${DATA_DIR} y ${CONFIG_DIR} para Podman/Docker..."
  chmod -R 777 "${DATA_DIR}" "${CONFIG_DIR}" 2>/dev/null || true

  log "Estructura creada:"
  if command -v tree >/dev/null 2>&1; then
    tree -L 2 "${DATA_DIR}"
  else
    find "${DATA_DIR}" -type d | sort | sed 's/^/  /'
  fi

  echo
  warn "Próximo paso: ${COMPOSE_CLI:-docker compose} up -d"
  warn "Luego: bash scripts/configure-base-urls.sh (para los subpaths)"
}

main "$@"
