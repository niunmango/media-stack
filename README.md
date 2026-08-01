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

## Configuración inicial por Web (Paso a Paso)

Una vez que el stack está corriendo (`./setup.sh`), seguí este orden de configuración a través de las interfaces web (basado en la guía de [Pelado Nerd](https://www.youtube.com/watch?v=kSx2W34abKs)):

### 1. qBittorrent (`http://tu-servidor:8080`)
1. **Contraseña inicial**: Obtené la clave temporal impresa en los logs ejecutando:
   ```bash
   podman logs qbittorrent | grep -i 'temporary password'   # o docker logs
   ```
2. **Iniciar sesión**: Usuario `admin` y la clave temporal obtenida.
3. **Cambiar clave**: Ir a **Herramientas ➔ Opciones ➔ Web UI** (Tools ➔ Options ➔ Web UI) y cambiar la clave predeterminada.
4. **Ruta por defecto**: En **Opciones ➔ Descargas** (Downloads), establecer **Ruta de guardado predeterminada**:
   - `Default Save Path`: `/data/torrents`

---

### 2. Jackett (`http://tu-servidor:9117`)
1. **API Key**: Copiá la **API Key** ubicada en la esquina superior derecha del panel de Jackett.
2. **Agregar Indexers**: Hacé clic en **Add Indexer** y buscá tus trackers de torrents preferidos (públicos o privados).
3. **Obtener URLs Torznab**: En la lista de indexers agregados, hacé clic en el botón **Copy Feed** de cada tracker para copiar su URL de feed Torznab.

---

### 3. Sonarr — Series (`http://tu-servidor/sonarr`)
1. **Carpeta Raíz**: Ir a **Settings ➔ Media Management ➔ Root Folders** ➔ Hacé clic en `Add Root Folder` y agregá:
   - `/data/media/series`
2. **Cliente de Descargas**: Ir a **Settings ➔ Download Clients ➔ Add (+) ➔ qBittorrent**:
   - **Name**: `qBittorrent`
   - **Host**: `qbittorrent`
   - **Port**: `8080`
   - Hacé clic en **Test** y luego en **Save**.
3. **Indexers**: Ir a **Settings ➔ Indexers ➔ Add (+) ➔ Torznab**:
   - **Name**: Nombre del tracker.
   - **URL**: Pegá la URL de feed Torznab copiada de Jackett.
   - **API Key**: Pegá la API Key de Jackett.
   - Hacé clic en **Test** y **Save**.

---

### 4. Radarr — Películas (`http://tu-servidor/radarr`)
1. **Carpeta Raíz**: Ir a **Settings ➔ Media Management ➔ Root Folders** ➔ Agregar:
   - `/data/media/movies`
2. **Perfil de Calidad (Opcional - Máximo 1080p)**:
   - Ir a **Settings ➔ Quality Profiles**.
   - Abrir el perfil en uso y desmarcar las casillas `2160p` / `4K` si querés limitar las descargas únicamente a calidad 1080p.
3. **Cliente de Descargas**: Ir a **Settings ➔ Download Clients ➔ Add (+) ➔ qBittorrent**:
   - **Host**: `qbittorrent`
   - **Port**: `8080`
4. **Indexers**: Ir a **Settings ➔ Indexers ➔ Add (+) ➔ Torznab** y agregar tus trackers desde Jackett igual que en Sonarr.

---

### 5. Jellyfin — Servidor de Medios (`http://tu-servidor/jellyfin`)
1. **Asistente inicial**: Crear la cuenta del usuario administrador.
2. **Agregar Bibliotecas**: En **Panel de control (Dashboard) ➔ Bibliotecas**:
   - **Series**: Tipo *Programas de TV*, agregar la carpeta `/data/media/series`.
   - **Películas**: Tipo *Películas*, agregar la carpeta `/data/media/movies`.
   - **Música**: Tipo *Música*, agregar la carpeta `/data/media/music`.
3. **Refrescar**: Ejecutar **Escanear biblioteca multimedia** para indexar todo el contenido.

---

### 6. Bazarr — Subtítulos (`http://tu-servidor/bazarr`)
1. Ir a **Settings ➔ Sonarr / Radarr**:
   - **Sonarr**: Host `sonarr`, Port `8989`, URL Base `/sonarr`, pegar la API Key de Sonarr (`Settings ➔ General`).
   - **Radarr**: Host `radarr`, Port `7878`, URL Base `/radarr`, pegar la API Key de Radarr.
2. En **Settings ➔ Subtitles ➔ Providers**, agregar tus proveedores de subtítulos (ej. OpenSubtitles).

---

### 7. Jellyseerr — Solicitudes (`http://tu-servidor/jellyseerr`)
1. **Iniciar sesión**: Conectarlo con tu servidor de **Jellyfin** usando la URL `http://jellyfin:8096/jellyfin` y tus credenciales.
2. **Vincular Sonarr y Radarr**: Configurar las conexiones con Sonarr y Radarr para que los usuarios puedan solicitar películas y series directamente desde la interfaz.

---

### 8. Wizarr — Invitaciones (`http://tu-servidor/wizarr`)
1. Crear la cuenta de administrador.
2. En **Settings ➔ General**, verificar la URL de la aplicación (`http://tu-servidor/wizarr`).
3. Generar enlaces de invitación para compartir el acceso a Jellyfin con amigos o familiares.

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
