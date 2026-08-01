#!/usr/bin/env bash
# Script de instalación y despliegue automático en una sola pasada.
# 
# Realiza los siguientes pasos:
#   1. Detecta si se trabaja con Podman o Docker y verifica/configura requisitos (puertos < 1024).
#   2. Crea el archivo .env a partir de .env.example si no existe.
#   3. Crea la estructura de directorios de data/ (staging y media).
#   4. Levanta el stack ($COMPOSE_CLI up -d).
#   5. Espera a que las apps generen sus configs e inyecta los URL base / subpaths.
#   6. Reinicia las apps necesarias y muestra el estado final.
#   7. Ofrece opcionalmente generar Quadlets de systemd (en caso de usar Podman) para auto-inicio al boot.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Cargar el detector de runtime
# shellcheck source=scripts/detect-runtime.sh
source "${SCRIPT_DIR}/scripts/detect-runtime.sh"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log()  { printf "${GREEN}[+]${NC} %s\n" "$*"; }
warn() { printf "${YELLOW}[!]${NC} %s\n" "$*"; }
err()  { printf "${RED}[x]${NC} %s\n" "$*"; }

main() {
  log "========================================================"
  log "  Iniciando instalación del Media Stack (${CONTAINER_CLI})"
  log "========================================================"
  echo

  # 1. Crear archivo .env si no existe
  if [ ! -f "${SCRIPT_DIR}/.env" ]; then
    log "Creando .env a partir de .env.example..."
    cp "${SCRIPT_DIR}/.env.example" "${SCRIPT_DIR}/.env"
  else
    log "Archivo .env ya existente."
  fi
  echo

  # 2. Inicializar carpetas de datos
  log "Paso 1/4: Inicializando estructura de directorios de datos..."
  bash "${SCRIPT_DIR}/scripts/init-data-dirs.sh"
  echo

  # 3. Levantar los contenedores
  log "Paso 2/4: Levantando el stack con '${COMPOSE_CLI} up -d'..."
  ${COMPOSE_CLI} up -d
  echo

  # 4. Configurar URLs Base / Subpaths
  log "Paso 3/4: Configurando URLs Base para Caddy..."
  bash "${SCRIPT_DIR}/scripts/configure-base-urls.sh"
  echo

  # 5. Resumen de estado
  log "Paso 4/4: Verificando estado de los contenedores..."
  ${COMPOSE_CLI} ps
  echo

  # 6. Opción de generación de Quadlets (Solo Podman)
  if [ "${CONTAINER_CLI}" = "podman" ]; then
    log "========================================================"
    log "  Integración de Inicio en Arranque con Systemd (Quadlets)"
    log "========================================================"
    log "Un Quadlet es el estándar nativo de Podman para integrar contenedores"
    log "directamente con systemd."
    log "Al generar los archivos Quadlet, todo este stack de medios se iniciará"
    log "automáticamente como un servicio del sistema al encender/reiniciar"
    log "la máquina (boot), sin requerir abrir una terminal ni iniciar sesión."
    echo

    local create_quadlets="${GENERATE_QUADLETS:-}"
    if [ -z "${create_quadlets}" ] && [ -t 0 ]; then
      read -rp "[?] ¿Deseas generar los archivos Quadlet para inicio automático al boot? (s/N): " choice
      case "$choice" in
        [sS][iI]|[sS]|[yY][eE][sS]|[yY]) create_quadlets="true" ;;
        *) create_quadlets="false" ;;
      esac
    fi

    if [ "${create_quadlets}" = "true" ]; then
      log "Generando archivos Quadlet..."
      bash "${SCRIPT_DIR}/scripts/generate-quadlets.sh"
    else
      warn "Omisión de la generación de Quadlets. Podés generarlos en cualquier momento ejecutando:"
      warn "  bash scripts/generate-quadlets.sh"
    fi
  else
    log "En Docker, los contenedores utilizan 'restart: unless-stopped' gestionado por el demonio dockerd al arranque del sistema."
  fi

  echo
  log "========================================================"
  log "  ¡Instalación completada exitosamente!"
  log "========================================================"
}

main "$@"
