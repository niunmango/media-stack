#!/usr/bin/env bash
# Genera archivos Quadlet para Podman (~/.config/containers/systemd/)
# para permitir que el stack de medios se inicie automáticamente
# como servicios de systemd al arrancar la máquina.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info()  { printf "${GREEN}[+]${NC} %s\n" "$*"; }
log_warn() { printf "${YELLOW}[!]${NC} %s\n" "$*"; }
log_err()  { printf "${RED}[x]${NC} %s\n" "$*"; }

main() {
  # Cargar variables de .env si existe
  if [ -f "${SCRIPT_DIR}/.env" ]; then
    set -a
    # shellcheck disable=SC1091
    source "${SCRIPT_DIR}/.env"
    set +a
  fi

  # Determinar directorio base de Quadlets (usuario vs root)
  local target_dir
  local systemctl_cmd
  if [ "$(id -u)" -eq 0 ]; then
    target_dir="/etc/containers/systemd"
    systemctl_cmd="systemctl"
  else
    target_dir="${HOME}/.config/containers/systemd"
    systemctl_cmd="systemctl --user"
  fi

  mkdir -p "${target_dir}"

  # Resolver rutas absolutas
  local config_dir_abs
  local data_dir_abs
  config_dir_abs="$(cd "${CONFIG_DIR:-./config}" 2>/dev/null && pwd || readlink -f "${CONFIG_DIR:-./config}")"
  data_dir_abs="$(cd "${DATA_DIR:-./data}" 2>/dev/null && pwd || readlink -f "${DATA_DIR:-./data}")"
  local project_dir_abs="${SCRIPT_DIR}"

  log_info "Asegurando permisos 777 en ${data_dir_abs} y ${config_dir_abs}..."
  chmod -R 777 "${data_dir_abs}" "${config_dir_abs}" 2>/dev/null || true

  log_info "Generando archivos Quadlet en: ${target_dir}"

  # 1. Red de Podman (proxy.network)
  cat << EOF > "${target_dir}/media-proxy.network"
[Network]
NetworkName=proxy
EOF

  # 2. Volúmenes nombrados para Caddy
  cat << EOF > "${target_dir}/media-caddy_data.volume"
[Volume]
VolumeName=caddy_data
EOF

  cat << EOF > "${target_dir}/media-caddy_config.volume"
[Volume]
VolumeName=caddy_config
EOF

  # 3. Caddy
  cat << EOF > "${target_dir}/media-caddy.container"
[Unit]
Description=Media Stack - Caddy Reverse Proxy
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=caddy
Image=docker.io/library/caddy:2.10-alpine
PublishPort=80:80
PublishPort=443:443
Volume=${project_dir_abs}/caddy/Caddyfile:/etc/caddy/Caddyfile:ro,z
Volume=media-caddy_data.volume:/data
Volume=media-caddy_config.volume:/config
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 4. Jackett
  cat << EOF > "${target_dir}/media-jackett.container"
[Unit]
Description=Media Stack - Jackett Indexer Manager
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=jackett
Image=lscr.io/linuxserver/jackett:latest
PublishPort=9117:9117
Environment=PUID=1000
Environment=PGID=1000
Environment=UMASK=002
Environment=TZ=America/Argentina/Mendoza
Environment=AUTO_UPDATE=true
Volume=${config_dir_abs}/jackett:/config:z
Volume=${data_dir_abs}/downloads:/downloads:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 5. FlareSolverr
  cat << EOF > "${target_dir}/media-flaresolverr.container"
[Unit]
Description=Media Stack - FlareSolverr Cloudflare Proxy
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=flaresolverr
Image=ghcr.io/flaresolverr/flaresolverr:latest
PublishPort=8191:8191
Environment=LOG_LEVEL=info
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 6. Sonarr
  cat << EOF > "${target_dir}/media-sonarr.container"
[Unit]
Description=Media Stack - Sonarr TV Shows
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=sonarr
Image=lscr.io/linuxserver/sonarr:latest
Environment=PUID=1000
Environment=PGID=1000
Environment=UMASK=002
Environment=TZ=America/Argentina/Mendoza
Volume=${config_dir_abs}/sonarr:/config:z
Volume=${data_dir_abs}:/data:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 7. Radarr
  cat << EOF > "${target_dir}/media-radarr.container"
[Unit]
Description=Media Stack - Radarr Movies
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=radarr
Image=lscr.io/linuxserver/radarr:latest
Environment=PUID=1000
Environment=PGID=1000
Environment=UMASK=002
Environment=TZ=America/Argentina/Mendoza
Volume=${config_dir_abs}/radarr:/config:z
Volume=${data_dir_abs}:/data:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 8. Bazarr
  cat << EOF > "${target_dir}/media-bazarr.container"
[Unit]
Description=Media Stack - Bazarr Subtitles
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=bazarr
Image=lscr.io/linuxserver/bazarr:latest
Environment=PUID=1000
Environment=PGID=1000
Environment=UMASK=002
Environment=TZ=America/Argentina/Mendoza
Volume=${config_dir_abs}/bazarr:/config:z
Volume=${data_dir_abs}/media:/data/media:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 9. qBittorrent
  cat << EOF > "${target_dir}/media-qbittorrent.container"
[Unit]
Description=Media Stack - qBittorrent Download Client
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=qbittorrent
Image=lscr.io/linuxserver/qbittorrent:latest
PublishPort=8080:8080
Environment=PUID=1000
Environment=PGID=1000
Environment=UMASK=002
Environment=TZ=America/Argentina/Mendoza
Environment=WEBUI_PORT=8080
Volume=${config_dir_abs}/qbittorrent:/config:z
Volume=${data_dir_abs}/torrents:/data/torrents:z
Volume=${data_dir_abs}/torrents:/downloads:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 10. Jellyfin
  cat << EOF > "${target_dir}/media-jellyfin.container"
[Unit]
Description=Media Stack - Jellyfin Media Server
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=jellyfin
Image=lscr.io/linuxserver/jellyfin:latest
Environment=PUID=1000
Environment=PGID=1000
Environment=UMASK=002
Environment=TZ=America/Argentina/Mendoza
Environment=JELLYFIN_PublishedServerUrl=http://localhost:8096
Volume=${config_dir_abs}/jellyfin:/config:z
Volume=${data_dir_abs}/media:/data/media:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 11. Jellyseerr
  cat << EOF > "${target_dir}/media-jellyseerr.container"
[Unit]
Description=Media Stack - Jellyseerr Request Management
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=jellyseerr
Image=docker.io/fallenbagel/jellyseerr:latest
Environment=PUID=1000
Environment=PGID=1000
Environment=UMASK=002
Environment=TZ=America/Argentina/Mendoza
Environment=LOG_LEVEL=info
Volume=${config_dir_abs}/jellyseerr:/app/config:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  # 12. Wizarr
  cat << EOF > "${target_dir}/media-wizarr.container"
[Unit]
Description=Media Stack - Wizarr Invitation System
After=network-online.target
Wants=network-online.target

[Container]
ContainerName=wizarr
Image=docker.io/pablokbs/wizarr
Environment=PUID=1000
Environment=PGID=1000
Environment=TZ=America/Argentina/Mendoza
Environment=APPLICATION_ROOT=/wizarr
Volume=${config_dir_abs}/wizarr:/config:z
Network=media-proxy.network

[Install]
WantedBy=default.target
EOF

  log_info "Recargando el demonio de systemd..."
  ${systemctl_cmd} daemon-reload

  # Habilitar linger para el usuario rootless si no es root
  if [ "$(id -u)" -ne 0 ] && command -v loginctl >/dev/null 2>&1; then
    log_info "Habilitando inicio automático de usuario en arranque (loginctl enable-linger)..."
    if ! loginctl show-user "$USER" 2>/dev/null | grep -q "Linger=yes"; then
      loginctl enable-linger "$USER" 2>/dev/null || log_warn "No se pudo ejecutar 'loginctl enable-linger $USER'. Podría requerir sudo."
    fi
  fi

  log_info "Habilitando servicios Quadlet con systemd..."
  ${systemctl_cmd} enable media-caddy.service media-jackett.service media-flaresolverr.service media-sonarr.service media-radarr.service media-bazarr.service media-qbittorrent.service media-jellyfin.service media-jellyseerr.service media-wizarr.service >/dev/null 2>&1 || true

  log_info "Archivos Quadlet creados y registrados en systemd exitosamente."
  log_info "Para administrar los servicios vía systemd:"
  log_info "  ${systemctl_cmd} status media-jellyfin.service"
  log_info "  ${systemctl_cmd} restart media-caddy.service"
}

main "$@"
