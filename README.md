# Media Stack — Jellyfin + *arr auto-hospedado

Stack completo en Docker/Podman para correr tu propio servidor de medios en casa: películas, series, música, subtítulos, descargas y una UI estilo Netflix para pedir contenido, todo detrás de un único reverse proxy con routing por path.

## ¿Qué incluye?

- **Caddy** — reverse proxy con routing automático por path (un dominio, muchas apps)
- **Jellyfin** — servidor de medios (películas, series, música)
- **Sonarr** / **Radarr** — automatización de bibliotecas (TV, películas)
- **Jackett** — gestor de indexers (expuesto en `:9117`, sin subpath)
- **FlareSolverr** — proxy que resuelve challenges de Cloudflare para indexers (`:8191`)
- **Bazarr** — subtítulos automáticos
- **qBittorrent** — cliente torrent
- **Jellyseerr** — UI de pedidos (un Netflix para tus usuarios)
- **Wizarr** — invitaciones de usuarios

Mirá [`architecture.excalidraw`](architecture.excalidraw) para el diagrama completo de topología (abrilo en <https://excalidraw.com>).

## Diagrama del stack

Vista rápida de cómo se conectan las piezas. El pelado apunta al server con dos devices (celu y PC), Caddy rutea por subpath a Jellyfin/Sonarr/Radarr/Bazarr, Sonarr/Radarr/Jackett mandan torrents a qBittorrent que escribe en `/data/torrents/`, y Jellyfin escanea la biblioteca final en `/data/media/`.

![Diagrama del stack](docs/media-stack-diagram.jpg)

La estructura interna de carpetas sigue la convención de [TRaSH Guides](https://trash-guides.info/File-and-Folder-Structure/How-to-set-up/Docker/) para que los *arr puedan usar hardlinks y moves atómicos. Ver [docs/DATA_LAYOUT.md](docs/DATA_LAYOUT.md) para el detalle.

## Requisitos

- Servidor Linux (o VM) con **Docker 24+** (y Docker Compose v2) o **Podman 4+** (y `podman-compose`)
- ~20 GB libres en disco para configs y descargas (más si vas a tener una biblioteca grande)
- Puertos **80**, **443**, **8080**, **9117** y **8191** abiertos
- Un dominio público (recomendado para HTTPS) o entradas de DNS local — el stack funciona con `http://localhost` también, pero el HTTPS automático necesita un dominio real

## Soporte Podman (Rootless) y Quadlets

El repositorio cuenta con detección automática de runtime (**Podman** o **Docker**):
- Si se detecta **Podman**, todos los scripts ajustan automáticamente los comandos y verifican que el puerto mínimo para contenedores rootless permita abrir los puertos 80 y 443 de Caddy.
- Si `net.ipv4.ip_unprivileged_port_start` es mayor a 80, **el script lo avisará por pantalla** e intentará aplicar la configuración mediante `sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80`.
- **Integración con Systemd (Quadlets):** En Podman, Podman Quadlet es el mecanismo nativo para integrar contenedores con `systemd`. Al finalizar el `setup.sh` (o ejecutando `bash scripts/generate-quadlets.sh`), se pueden generar los archivos `.container` en `~/.config/containers/systemd/` para que todo el stack inicie automáticamente al arrancar la máquina (boot).
- Podés forzar el motor a utilizar seteando la variable de entorno `CONTAINER_CLI=podman` o `CONTAINER_CLI=docker`.

## Inicio rápido

### Opción 1: Instalación automática en una sola pasada (Recomendada)

Ejecutá el script de instalación automática. Este script se encarga de crear el `.env`, detectar **Podman** o **Docker**, configurar los puertos < 1024 (avisando por pantalla si se requiere `sudo`), crear las carpetas de datos, levantar los contenedores, configurar los URL Base y reiniciar los servicios automáticamente:

```bash
git clone https://github.com/Pelado-Nerdworks/media-stack.git
cd media-stack
./setup.sh
```

---

### Opción 2: Instalación paso a paso

1. Cloná el repo:

   ```bash
   git clone https://github.com/Pelado-Nerdworks/media-stack.git
   cd media-stack
   ```

2. Copiá el archivo de ejemplo de variables de entorno:

   ```bash
   cp .env.example .env
   ```

   Por defecto, las configs se guardan en `./config/` y las descargas/bibliotecas en `./data/`. Editá `.env` si querés apuntarlas a otro lado (ver [Configuración](#configuración) más abajo).

3. Inicializá la estructura de `data/` y verifica los requisitos del sistema:

   ```bash
   bash scripts/init-data-dirs.sh
   ```

   Esto detecta si usás **Podman** o **Docker**, configura si hace falta los puertos < 1024 (avisando por pantalla si requiere `sudo`), y crea `data/torrents/{movies,series,music}` (staging) y `data/media/{movies,series,music}` (biblioteca final) siguiendo la convención de TRaSH Guides. Es idempotente. Ver [docs/DATA_LAYOUT.md](docs/DATA_LAYOUT.md) para el detalle.

4. Levantá el stack:

   Con **Podman**:
   ```bash
   podman-compose up -d
   ```
   Con **Docker**:
   ```bash
   docker compose up -d
   ```

5. Esperá un minuto a que cada app genere su config inicial y corré el setup de subpaths:

   ```bash
   bash scripts/configure-base-urls.sh
   ```

   Esto configura la URL base interna de cada app para que responda bajo `/jellyfin`, `/sonarr`, etc. Es idempotente — se puede volver a correr sin problema.

6. Reiniciá las apps para que tomen las nuevas URLs:

   Con **Podman**:
   ```bash
   podman-compose restart
   ```
   Con **Docker**:
   ```bash
   docker compose restart
   ```

7. Abrí las URLs en tu navegador:

   | App | URL |
   | --- | --- |
   | Jellyfin | `http://tu-servidor/jellyfin` |
   | Sonarr | `http://tu-servidor/sonarr` |
   | Radarr | `http://tu-servidor/radarr` |
   | Bazarr | `http://tu-servidor/bazarr` |
   | Jellyseerr | `http://tu-servidor/jellyseerr` |
   | Wizarr | `http://tu-servidor/wizarr` |
   | **qBittorrent** | **`http://tu-servidor:8080`** |
   | **Jackett** | **`http://tu-servidor:9117`** |
   | **FlareSolverr** | **`http://tu-servidor:8191`** |

   La primera vez, cada app te pide crear una cuenta. Mirá [Configuración inicial](#configuración-inicial) más abajo.

> **Por qué Jackett, qBittorrent y FlareSolverr no usan subpath**: emiten URLs internas que no son compatibles con que un proxy strippee el prefijo (Jackett y FlareSolverr porque no tienen setting oficial de base URL, qBittorrent porque sus URLs son relativas en el HTML). Es la práctica estándar exponerlos en puertos dedicados. Ver [docs/DATA_LAYOUT.md](docs/DATA_LAYOUT.md) para más detalle.

## Configuración

### Rutas de almacenamiento

Por defecto, el stack guarda configs en `./config/` y medios/descargas en `./data/`, relativas al `docker-compose.yml`. Para moverlas a otro lado (por ejemplo `/srv/media-stack/`), editá `.env`:

```env
CONFIG_DIR=/srv/media-stack/config
DATA_DIR=/srv/media-stack/data
```

Después mové el contenido existente:

```bash
rsync -av ./config/ /srv/media-stack/config/
rsync -av ./data/ /srv/media-stack/data/
podman-compose down # o docker compose down
podman-compose up -d # o docker compose up -d
```

`./config/` y `./data/` están en `.gitignore`, así no se filtran datos personales al repo.

### Zona horaria

Todas las apps están configuradas con `America/Argentina/Mendoza`. Para cambiarla, editá las entradas `TZ=` de cada servicio en `docker-compose.yml`.

### Usuario / permisos

Las apps corren con `PUID=1000` / `PGID=1000` (típico del primer usuario en Ubuntu/Debian). Para que coincidan con tu usuario, corré `id -u` y `id -g`, y actualizá esos valores en `docker-compose.yml`.

### HTTPS

Caddy está listo para HTTPS automático vía Let's Encrypt. Para activarlo, apuntá un dominio real a tu servidor (registro A en DNS) y editá el `caddy/Caddyfile` para agregar el `email` y el dominio. Mirá la [doc de Caddy](https://caddyserver.com/docs/automatic-https).

## Configuración inicial

Una vez que el stack está arriba y accesible:

1. **Jackett** (en `:9117`) — `Add Indexer` y agregá tus trackers favoritos. Copiate el Torznab feed URL de cada indexer (botón "Copy Feed" en la lista de indexers).
2. **Sonarr / Radarr** — `Settings → Indexers → Add → Torznab` (no "Prowlarr"). Pegá el Torznab feed URL de Jackett y la API key (`Settings → Dashboard` en Jackett, arriba a la derecha).
3. **FlareSolverr** — andá a `:8191` y verificá que responde JSON con `{"msg":"..."}` (no requiere config). Después en cada app (Sonarr/Radarr) andá a `Settings → Indexers → [tu indexer] → Tags` y activá el tag `flaresolverr` (o el que use la app), y en `Settings → Indexer Proxies → Add → FlareSolverr` poné `http://flaresolverr:8191/`. Esto permite que los indexers con CloudflareChallenge funcionen.

> 📘 Para el setup detallado de indexers (cómo agregar trackers en Jackett, configurar FlareSolverr por indexer, conectar los feeds Torznab en Sonarr/Radarr, categorías y troubleshooting), ver [`docs/INDEXERS.md`](docs/INDEXERS.md).
4. **Sonarr / Radarr** — `Settings → Media Management → Root Folders` y agregá:
   - Sonarr: `/data/series`
   - Radarr: `/data/movies`
5. **Sonarr / Radarr** — `Settings → Download Clients → Add → qBittorrent`. Hostname: `qbittorrent` (resolución por la red interna), puerto `8080`. Los *arr no necesitan tocar el puerto publicado en el host, solo el nombre del service.
6. **qBittorrent** (en `:8080`) — iniciá sesión con la contraseña temporal que imprime el container en los logs:
   ```bash
   podman logs qbittorrent | grep -i 'temporary password' # o docker logs
   ```
   Cambiala apenas entres. Después andá a `Tools → Options → Downloads` y poné `Default Save Path = /data/torrents` (sin subcarpeta — los *arr la arman solitos al asignar la descarga).
7. **Jellyfin** — agregá bibliotecas apuntando a `/data/media/movies`, `/data/media/series`, `/data/media/music`.
8. **Bazarr** — `Settings → Sonarr/Radarr → Connect` (pegá la API key de cada app).
9. **Jellyseerr** — conectalo a Jellyfin (API key en `Dashboard → API Keys`) y a Sonarr/Radarr.
10. **Wizarr** — generá links de invitación desde la UI web para sumar amigos o familia.

## Operaciones diarias

```bash
# Ver qué está corriendo
podman-compose ps  # o docker compose ps

# Ver logs en vivo de una app
podman-compose logs -f jellyfin  # o docker compose logs -f jellyfin

# Actualizar una imagen
podman-compose pull sonarr
podman-compose up -d sonarr

# Actualizar todo
podman-compose pull
podman-compose up -d

# Frenar el stack (conserva configs y datos)
podman-compose down

# Frenar y borrar TODO — configs incluidas (¡destructivo!)
podman-compose down -v
```

## Troubleshooting

- **La app muestra página en blanco o 404 después de `podman-compose up`.** Probablemente no se aplicó la config de subpath. Corré `bash scripts/configure-base-urls.sh` y después `podman-compose restart`.
- **qBittorrent / Jackett piden contraseña y no la aceptás.** Son contraseñas temporales que imprimen los containers en el primer arranque. Sacalas con `podman logs qbittorrent` o `podman logs jackett`.
- **Caddy devuelve 502 / no llega a las apps.** Verificá que Caddy esté arriba (`podman-compose ps caddy`) y que los demás containers estén en la red `proxy` (lo están por default).
- **En Podman rootless Caddy falla al iniciar con "permission denied" en puerto 80/443.** Ejecutá `bash scripts/detect-runtime.sh` o `sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80`.
- **Caddy se queja de "Caddyfile is a directory" o todos los subpaths devuelven 404.** El bind mount no encontró el archivo en el host y el motor creó un directorio vacío adentro del contenedor. Asegurate de haber clonado el repo con `caddy/Caddyfile` presente (no debe estar ignorado por `.gitignore`). Si no existe, copialo manualmente a `./caddy/Caddyfile` y reintenta `podman-compose up -d --force-recreate caddy`.
- **Errores de "Permission denied" escribiendo a `/data/torrents` o `/data/media`.** Los valores `PUID`/`PGID` en `docker-compose.yml` no coinciden con tu usuario del host. Actualizalos y reiniciá.
- **"Address already in use" en los puertos 80/443/8080/9117/8191.** Hay otro servicio ocupando esos puertos. Frenalo o cambialos en `docker-compose.yml`.
- **Los *arr no encuentran las descargas / Jellyfin no muestra archivos nuevos.** Mirá [docs/DATA_LAYOUT.md](docs/DATA_LAYOUT.md): cada *arr necesita el Root Folder correcto y qBittorrent tiene que tener como Default Save Path `/data/torrents`.
- **Un indexer con CloudflareChallenge falla constantemente.** FlareSolverr no quedó configurado como proxy en Sonarr/Radarr. Revisá el paso 3 de [Configuración inicial](#configuración-inicial).

## Estructura del repo

```
media-stack/
├── config/                 # Settings de cada app (ignorado por git)
│   ├── jellyfin/
│   ├── sonarr/
│   ├── radarr/
│   ├── jackett/
│   ├── bazarr/
│   ├── qbittorrent/
│   ├── jellyseerr/
│   ├── wizarr/
│   └── flaresolverr/
├── caddy/                  # Caddyfile estático, commiteado (es infra-as-code)
│   └── Caddyfile
├── data/                   # Medios + descargas (ignorado por git)
│   ├── torrents/           # staging (escribe qBittorrent)
│   │   ├── movies/
│   │   ├── series/
│   │   └── music/
│   └── media/              # biblioteca final (lee Jellyfin/Bazarr)
│       ├── movies/
│       ├── series/
│       └── music/
├── scripts/
│   ├── detect-runtime.sh         # auto-detecta Podman/Docker y configura puertos < 1024
│   ├── init-data-dirs.sh         # crea la estructura de data/ y verifica runtime (idempotente)
│   └── configure-base-urls.sh    # setea los subpaths en cada app post-boot usando $CONTAINER_CLI
├── docs/
│   ├── DATA_LAYOUT.md            # explica por qué la estructura sigue TRaSH Guides
│   └── INDEXERS.md               # setup detallado de Jackett, FlareSolverr e indexers
├── architecture.excalidraw       # diagrama top-down del stack
├── docker-compose.yml
├── podman-compose.yml -> docker-compose.yml
├── .env.example
├── .gitignore
└── README.md
```

## Contribuciones

Pull requests bienvenidos. Mantené los cambios enfocados y actualizá este README cuando agregues o cambies servicios.

## Agradecimientos

- [TRaSH Guides](https://trash-guides.info/) — por la convención de folder structure que seguimos
- [LinuxServer.io](https://docs.linuxserver.io/) — por mantener la mayoría de las imágenes Docker
- El proyecto [Servarr](https://wiki.servarr.com/) (Sonarr, Radarr, Bazarr)
- [Jackett](https://github.com/Jackett/Jackett) — por la implementación de indexers
- [FlareSolverr](https://github.com/FlareSolverr/FlareSolverr) — por resolver challenges de Cloudflare
- [Jellyfin](https://jellyfin.org) — por el servidor de medios
- [Jellyseerr](https://github.com/Fallenbagel/jellyseerr) — por la UI de pedidos
- [Wizarr](https://github.com/Wizarrrr/wizarr) — por el sistema de invitaciones
