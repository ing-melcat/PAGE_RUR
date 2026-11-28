# Guía de instalación desde cero y migración de servidor (`PAGE_RUR`)

Guía completa paso a paso para montar **`PAGE_RUR`** desde cero en una PC o VPS nuevo con **Ubuntu Server 24.04 LTS (64-bit / `amd64`)**, restaurar tu respaldo (`migracion-rur-*.tar.gz`), levantar CrowdSec + Caddy + Postgres + microservicios y rotar credenciales con seguridad.

---

## Requisitos del equipo nuevo

- **Sistema operativo**: **Ubuntu Server 24.04 LTS (Noble Numbat, 64-bit / `amd64`)** (recomendado; igual al servidor anterior).
- **Hardware recomendado**: 8 GB RAM (mínimo 6 GB por LibreTranslate + Postgres), 4 núcleos CPU y 30–50 GB libres en disco.
- **Red / DNS**:
  - Registro DNS `A` de `rur.unipolidgo.edu.mx` apuntando a la IP pública de la nueva PC.
  - Puertos abiertos en router/firewall hacia esta PC: **80/TCP**, **443/TCP** y **443/UDP** (HTTP/3 y certificado TLS automático de Caddy).

---

## Paso 1 — Preparar Ubuntu Server 24.04 LTS

Conéctate por SSH o consola a la PC nueva y actualiza el sistema + herramientas base:

```bash
sudo apt update && sudo apt upgrade -y
sudo apt install -y git curl ca-certificates gnupg openssl ufw tar
```

### Configurar el firewall (UFW)

```bash
sudo ufw allow OpenSSH
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw allow 443/udp
sudo ufw enable
sudo ufw status
```

*(Si también vas a administrar la PC por Tailscale, instálalo ahora:)*

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

---

## Paso 2 — Instalar Docker Engine + Docker Compose v2 (repositorio oficial)

> **Importante:** Instala Docker desde el repositorio oficial de Docker y **NO desde Snap** (`snap install docker` suele dar problemas de permisos con volúmenes fuera de `$HOME`).

```bash
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

Permite usar `docker` sin `sudo` con tu usuario actual y verifica la instalación:

```bash
sudo usermod -aG docker "$USER"
newgrp docker

docker --version
docker compose version
```

---

## Paso 3 — Levantar CrowdSec y la red `crowdsec_crowdsec_net`

`docker-compose.yml` conecta a `caddy` y `svc-robots` a la red externa `crowdsec_crowdsec_net` y consulta la LAPI en `http://crowdsec:8080`. Levántalo primero:

```bash
mkdir -p ~/crowdsec
cat > ~/crowdsec/docker-compose.yml <<'EOF'
services:
  crowdsec:
    image: crowdsecurity/crowdsec:latest
    container_name: crowdsec
    restart: unless-stopped
    environment:
      - COLLECTIONS=crowdsecurity/caddy crowdsecurity/http-cve crowdsecurity/whitelist-good-actors
    volumes:
      - crowdsec_db:/var/lib/crowdsec/data
      - crowdsec_config:/etc/crowdsec
    networks:
      - crowdsec_net

networks:
  crowdsec_net:
    name: crowdsec_crowdsec_net
    driver: bridge

volumes:
  crowdsec_db:
  crowdsec_config:
EOF

cd ~/crowdsec
docker compose up -d
```

Espera unos segundos y verifica que el contenedor y la red existan:

```bash
docker ps --filter name=crowdsec
docker network ls | grep crowdsec_crowdsec_net
```

Genera las dos llaves API de CrowdSec y guárdalas para el paso siguiente (solo se muestran una vez):

```bash
docker exec crowdsec cscli bouncers add caddy-bouncer
docker exec crowdsec cscli bouncers add rur-metrics-reader
```

- La clave de `caddy-bouncer` va en **`CROWDSEC_BOUNCER_API_KEY`**.
- La clave de `rur-metrics-reader` va en **`CROWDSEC_API_KEY`**.

---

## Paso 4 — Copiar tu paquete de respaldo a la PC nueva

Desde tu PC Windows (PowerShell) donde guardaste `migracion-rur-<fecha>.tar.gz`, súbelo al nuevo servidor Ubuntu:

```powershell
scp "$HOME\Downloads\migracion-rur-<fecha>.tar.gz" <usuario>@<ip-nueva-pc>:~/
```

Luego, en el nuevo servidor Ubuntu, descomprímelo en un directorio privado (`chmod 700`):

```bash
cd ~
tar -xzf migracion-rur-*.tar.gz
chmod 700 migracion-rur-*
ls -la migracion-rur-*/
```

Deberías ver:
- `rur_<fecha>.dump` (respaldo de Postgres)
- `uploads_<fecha>.tar.gz` (imágenes y modelos 3D `.glb` del CMS)
- `CHECKLIST.txt`
- `.env.servidor-anterior` (solo como referencia si necesitas consultar `ROBOTS_SECRET_KEY`)

---

## Paso 5 — Clonar `PAGE_RUR` y configurar `.env`

```bash
cd ~
git clone https://github.com/ing-melcat/PAGE_RUR.git
cd ~/PAGE_RUR
cp .env.example .env
chmod 600 .env
```

Crea la carpeta externa para backups diarios de Postgres (por ejemplo `$HOME/backups/pg`):

```bash
mkdir -p "$HOME/backups/pg"
```

Genera secretos nuevos (puedes ejecutar este comando 6 veces o usar el bloque de abajo para ver valores recién generados y pegarlos en `.env`):

```bash
for k in JWT_SECRET POSTGRES_SUPERUSER_PASSWORD IDENTITY_DB_PASSWORD CONTENT_DB_PASSWORD ROBOTS_DB_PASSWORD; do
  echo "${k}=$(openssl rand -base64 32)"
done
```

Edita `.env` (`nano .env`) y rellena todas las variables:

| Variable | Qué poner |
|---|---|
| `JWT_SECRET` | Valor nuevo generado con `openssl rand -base64 32` |
| `POSTGRES_DB` | `rur` |
| `POSTGRES_SUPERUSER_PASSWORD` | Contraseña nueva aleatoria |
| `IDENTITY_DB_PASSWORD` | Contraseña nueva aleatoria |
| `CONTENT_DB_PASSWORD` | Contraseña nueva aleatoria |
| `ROBOTS_DB_PASSWORD` | Contraseña nueva aleatoria |
| `ROBOTS_SECRET_KEY` | **Ojo:** ver nota abajo |
| `CROWDSEC_BOUNCER_API_KEY` | Llave emitida por `cscli bouncers add caddy-bouncer` |
| `CROWDSEC_API_KEY` | Llave emitida por `cscli bouncers add rur-metrics-reader` |
| `CORS_ORIGIN` | `https://rur.unipolidgo.edu.mx` (o el nuevo dominio si cambia) |
| `DISCORD_WEBHOOK_URL` | Webhook de Discord para avisos del formulario de contacto (opcional) |
| `PG_BACKUPS_DIR` | Ruta absoluta de respaldos, p. ej. `/home/<tu-usuario>/backups/pg` |

> **Nota importante sobre `ROBOTS_SECRET_KEY`:**
> La columna `robots.livekit_api_secret_encrypted` del dump está cifrada con AES-256-GCM usando la `ROBOTS_SECRET_KEY` del servidor anterior.
> - **Opción A (migración rápida):** copia temporalmente la `ROBOTS_SECRET_KEY` de `~/migracion-rur-*/.env.servidor-anterior` para que todos los robots ya guardados funcionen de inmediato sin reconfigurarlos.
> - **Opción B (rotación total recomendada):** genera una nueva `ROBOTS_SECRET_KEY=$(openssl rand -base64 32)`, rota las llaves en LiveKit Cloud y vuelve a guardar el *API Key* y *API Secret* nuevo de cada robot en el panel `/login`.

*(Si el dominio cambia respecto a `rur.unipolidgo.edu.mx`, actualiza también `Caddyfile` y los meta tags de `index.html`.)*

---

## Paso 6 — Restaurar Postgres y `uploads/`

### 6.1 Levantar Postgres y esperar a que inicialice `db/init/`

```bash
cd ~/PAGE_RUR
docker compose up -d db
```

Espera a que el estado sea `healthy` (5–15 segundos):

```bash
docker compose ps db
```

Al arrancar por primera vez con el volumen vacío, Postgres ejecuta `db/init/01-schema.sql`, `db/init/02-contact.sql` y `db/init/02-roles.sh`, creando las tablas y los roles `svc_identity_role`, `svc_content_role` y `svc_robots_role` con las contraseñas de tu `.env` nuevo.

### 6.2 Restaurar el dump del servidor anterior

```bash
DUMP_FILE=$(ls -1 ~/migracion-rur-*/rur_*.dump | head -n 1)
docker exec -i page_rur_db pg_restore \
  -U postgres -d rur \
  --clean --if-exists --no-owner --no-privileges \
  < "$DUMP_FILE"
```

Reaplica permisos de roles (garantiza que los 3 microservicios tengan exactamente sus privilegios sobre las tablas recién restauradas y sus contraseñas de `.env` sincronizadas):

```bash
set -a && source .env && set +a
docker exec -i page_rur_db psql -U postgres -d "${POSTGRES_DB}" <<EOF
ALTER ROLE svc_identity_role WITH PASSWORD '${IDENTITY_DB_PASSWORD}';
ALTER ROLE svc_content_role  WITH PASSWORD '${CONTENT_DB_PASSWORD}';
ALTER ROLE svc_robots_role   WITH PASSWORD '${ROBOTS_DB_PASSWORD}';
GRANT SELECT, INSERT, UPDATE, DELETE ON users, roles, medallas, medallas_otorgadas TO svc_identity_role;
GRANT SELECT ON posts, post_miembros TO svc_identity_role;
GRANT INSERT ON logs TO svc_identity_role;
GRANT USAGE, SELECT ON SEQUENCE users_id_seq, logs_id_seq, medallas_otorgadas_id_seq TO svc_identity_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON posts, post_translations, post_miembros TO svc_content_role;
GRANT SELECT ON users, roles TO svc_content_role;
GRANT INSERT ON logs, contact_messages TO svc_content_role;
GRANT USAGE, SELECT ON SEQUENCE logs_id_seq, contact_messages_id_seq TO svc_content_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON robots, logs TO svc_robots_role;
GRANT SELECT, INSERT, UPDATE ON control_center_devices TO svc_robots_role;
GRANT SELECT ON roles TO svc_robots_role;
GRANT SELECT (matricula, permisos_extra) ON users TO svc_robots_role;
GRANT USAGE, SELECT ON SEQUENCE logs_id_seq, control_center_devices_id_seq TO svc_robots_role;
EOF
```

### 6.3 Restaurar la carpeta `uploads/`

```bash
UPLOADS_TAR=$(ls -1 ~/migracion-rur-*/uploads_*.tar.gz | head -n 1)
tar -xzf "$UPLOADS_TAR" -C ~/PAGE_RUR
ls -la ~/PAGE_RUR/uploads | head -n 10
```

*(Si `svc-content` reporta `EACCES` al subir nuevas imágenes desde el panel, ajusta el propietario de `uploads/` al usuario `node` del contenedor, UID `1000`: `sudo chown -R 1000:1000 ~/PAGE_RUR/uploads`.)*

---

## Paso 7 — Compilar el frontend y levantar todo el stack

1. Compila la SPA y crea `dist-releases/current`:
   ```bash
   cd ~/PAGE_RUR
   ./scripts/deploy-frontend.sh
   ```
2. Construye y levanta Caddy (con bouncer CrowdSec), `svc-identity`, `svc-content`, `svc-robots`, `libretranslate` y `db-backup`:
   ```bash
   docker compose up -d --build
   ```
   *(El primer build de `caddy` compila el bouncer con `xcaddy` y puede tardar 1–3 minutos; `libretranslate` descarga los modelos `en,es` la primera vez que arranca.)*

---

## Paso 8 — Verificación post-migración

Revisa que todos los contenedores estén arriba y saludables:

```bash
docker compose ps
docker compose logs --tail=30 svc-identity svc-content svc-robots caddy db-backup
```

Comprueba cada flujo:
- [ ] `curl -I https://rur.unipolidgo.edu.mx` responde `200 OK` con certificado TLS válido.
- [ ] `curl -s https://rur.unipolidgo.edu.mx/api/posts | head -c 200` devuelve tus publicaciones restauradas.
- [ ] Imágenes, avatares y modelos 3D `.glb` de `uploads/` cargan sin `404`.
- [ ] Inicio de sesión en `/login` (incluyendo 2FA TOTP) funciona.
- [ ] Consola de operador LiveKit y modo espectador `/espectador/:robotId` conectan bien.
- [ ] `ls -lh "$PG_BACKUPS_DIR"` muestra el primer `.dump` generado por `db-backup`.

### (Opcional) Receptor del robot / banco de pruebas

Si usas `robot_receiver/` en este equipo o en la computadora del robot:

```bash
cd ~/PAGE_RUR/robot_receiver
cp .env.example .env
chmod 600 .env
# Rellenar LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET y LIVEKIT_ROOM
docker compose up -d --build
```

---

## Paso 9 — Limpieza y rotación final de credenciales

Cuando confirmes que la nueva PC está operando al 100%:

1. **Borra las carpetas temporales de migración** (contienen dumps y `.env.servidor-anterior`):
   - En la PC nueva: `rm -rf ~/migracion-rur-*`
   - En tu PC intermedia (Windows/macOS/Linux): elimina `migracion-rur-*.tar.gz` y la carpeta descomprimida de `Downloads` y vacía la Papelera.
   - En el servidor anterior: `rm -rf ~/migracion-rur-*` (y `~/backups/pg` si ya no se conservará ahí).
2. **Rota cualquier secreto que haya existido antes de limpiar el historial de Git**:

| Credencial | Dónde vive | Cómo rotar |
|---|---|---|
| `JWT_SECRET` | `.env` | `openssl rand -base64 32` + `docker compose up -d svc-identity svc-content svc-robots` |
| Passwords Postgres (`POSTGRES_SUPERUSER_PASSWORD`, `IDENTITY_DB_PASSWORD`, `CONTENT_DB_PASSWORD`, `ROBOTS_DB_PASSWORD`) | `.env` + roles Postgres | `ALTER ROLE ... WITH PASSWORD` + actualizar `.env` + recrear servicios |
| `ROBOTS_SECRET_KEY` | `.env` (`svc-robots`) | Generar nueva clave + reingresar secrets de robots desde `/login` |
| LiveKit API Key / Secret | LiveKit Cloud + BD (`robots`) + `robot_receiver/.env` | Revocar llaves viejas en LiveKit Cloud, crear nuevas y actualizar en panel y robot |
| `CROWDSEC_BOUNCER_API_KEY` / `CROWDSEC_API_KEY` | `.env` + CrowdSec | Generadas nuevas en el Paso 3 |
| `DISCORD_WEBHOOK_URL` | `.env` | Regenerar webhook en Discord y actualizar `.env` |
