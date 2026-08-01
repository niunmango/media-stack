#!/usr/bin/env bash
# Helper script para detectar el runtime de contenedores (podman vs docker),
# configurar el CLI adecuado y verificar/ajustar requisitos para Podman (ej. puertos < 1024).

set -euo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info()  { printf "${GREEN}[+]${NC} %s\n" "$*"; }
log_warn() { printf "${YELLOW}[!]${NC} %s\n" "$*"; }
log_err()  { printf "${RED}[x]${NC} %s\n" "$*"; }

detect_container_runtime() {
  # Si CONTAINER_CLI ya fue especificado por el usuario, respetarlo
  if [ -n "${CONTAINER_CLI:-}" ]; then
    log_info "Usando CONTAINER_CLI especificado: ${CONTAINER_CLI}"
  elif command -v podman >/dev/null 2>&1; then
    CONTAINER_CLI="podman"
  elif command -v docker >/dev/null 2>&1; then
    CONTAINER_CLI="docker"
  else
    log_err "No se encontró ni 'podman' ni 'docker' instalados en el sistema."
    return 1
  fi

  # Determinar COMPOSE_CLI según el runtime
  if [ -z "${COMPOSE_CLI:-}" ]; then
    if [ "$CONTAINER_CLI" = "podman" ]; then
      if command -v podman-compose >/dev/null 2>&1; then
        COMPOSE_CLI="podman-compose"
      elif podman compose version >/dev/null 2>&1; then
        COMPOSE_CLI="podman compose"
      elif command -v docker-compose >/dev/null 2>&1; then
        COMPOSE_CLI="docker-compose"
      else
        COMPOSE_CLI="podman-compose"
      fi
    else
      if docker compose version >/dev/null 2>&1; then
        COMPOSE_CLI="docker compose"
      elif command -v docker-compose >/dev/null 2>&1; then
        COMPOSE_CLI="docker-compose"
      else
        COMPOSE_CLI="docker compose"
      fi
    fi
  fi

  export CONTAINER_CLI
  export COMPOSE_CLI

  log_info "Runtime detectado: ${CONTAINER_CLI} (Compose: ${COMPOSE_CLI})"

  # Si estamos en Podman, realizar configuraciones necesarias
  if [ "$CONTAINER_CLI" = "podman" ]; then
    setup_podman_ports
  fi
}

setup_podman_ports() {
  # Verificar si se pueden abrir puertos < 1024 (ej. 80 y 443 para Caddy)
  local current_port_start=1024
  if [ -f /proc/sys/net/ipv4/ip_unprivileged_port_start ]; then
    current_port_start=$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start)
  elif command -v sysctl >/dev/null 2>&1; then
    current_port_start=$(sysctl -n net.ipv4.ip_unprivileged_port_start 2>/dev/null || echo "1024")
  fi

  if [ "$current_port_start" -gt 80 ]; then
    log_warn "Podman detectado y net.ipv4.ip_unprivileged_port_start es ${current_port_start} (> 80)."
    log_warn "Caddy necesita abrir los puertos 80 y 443. Se requiere cambiar net.ipv4.ip_unprivileged_port_start a 80."
    log_warn "ATENCIÓN: Se requieren permisos de superusuario (sudo) para modificar este parámetro sysctl del kernel."

    if command -v sudo >/dev/null 2>&1; then
      log_info "Intentando aplicar 'sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80'..."
      if sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80; then
        log_info "Puerto mínimo sin privilegios configurado exitosamente a 80."
        
        # Persistir la configuración en /etc/sysctl.d/ si existe el directorio
        if [ -d /etc/sysctl.d ]; then
          log_info "Persistiendo configuración en /etc/sysctl.d/99-podman-ports.conf..."
          echo "net.ipv4.ip_unprivileged_port_start=80" | sudo tee /etc/sysctl.d/99-podman-ports.conf >/dev/null 2>&1 || true
        fi
      else
        log_err "No se pudo cambiar ip_unprivileged_port_start automáticamente con sudo."
        log_warn "Por favor, ejecute manualmente el siguiente comando:"
        log_warn "  sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80"
      fi
    else
      log_err "'sudo' no está instalado en el sistema."
      log_warn "Por favor, configure como root:"
      log_warn "  sysctl -w net.ipv4.ip_unprivileged_port_start=80"
    fi
  else
    log_info "Puertos < 1024 ya habilitados para Podman rootless (ip_unprivileged_port_start = ${current_port_start} <= 80)."
  fi
}

detect_container_runtime
