# Guía de migración de servidor (`PAGE_RUR`)

Runbook para trasladar la plataforma desde el servidor actual a una PC o VPS nuevo sin perder datos, sin exponer secretos en Git y dejando el stack listo en producción.

---

## 0. Antes de empezar: publicar el historial limpio y rotar secretos

El historial del repositorio fue saneado con `git-filter-repo` para eliminar archivos `.env` y credenciales históricas. Antes de clonar en la PC nueva:

1. Revisa localmente los commits en `main` y `dev`, luego actualiza el remoto con `--force-with-lease`:
   ```bash
   git push --force-with-lease origin main dev
   ```
   *(Opcional: elimina ramas remotas antiguas que ya no necesites con `git push origin --delete <rama>`.)*
2. Si algún secreto estuvo alguna vez en GitHub antes de la purga, **rótalo** al migrar (ver tabla en la sección 7).

---

## 1. Respaldar datos en el servidor actual

En `/home/rur/PAGE_RUR` (con `page_rur_db` corriendo):

```bash
./scripts/export-migracion.sh
```

Esto crea una carpeta externa al repositorio (`$HOME/migracion-rur-<fecha>/`) con permisos `700` que contiene:
- `rur_<fecha>.dump` (respaldo completo de Postgres en formato custom).
- `uploads_<fecha>.tar.gz` (imágenes, modelos `.glb` y archivos subidos por el CMS).
- `CHECKLIST.txt` (recordatorio de variables que no se exportan automáticamente).

> **Nota sobre `ROBOTS_SECRET_KEY`:** La columna `robots.livekit_api_secret_encrypted` del dump está cifrada con AES-256-GCM usando `ROBOTS_SECRET_KEY`.
> - Si conservas temporalmente esa clave mientras cambias de servidor, los robots existentes descifran su secreto al instante.
> - Si vas a rotar también las credenciales de LiveKit Cloud, genera una nueva `ROBOTS_SECRET_KEY` y vuelve a guardar el *API Key* y *API Secret* nuevo de cada robot desde el panel `/login`.

Transfiere esa carpeta de respaldo a la nueva PC por un canal cifrado (por ejemplo `scp` o `rsync -avz -e ssh`).

---

## 2. Preparar la nueva PC / servidor

1. **Software base**:
   - Docker Engine + Docker Compose v2 (`docker compose version`).
   - Git y `openssl`.
   - Dominio DNS apuntando a la IP pública de la nueva PC (puertos **80/TCP**, **443/TCP** y **443/UDP** abiertos hacia Caddy).
2. **CrowdSec** (requerido por `docker-compose.yml` porque `crowdsec_crowdsec_net` es una red externa):
   - Levanta el stack de CrowdSec en el nuevo host creando la red `crowdsec_crowdsec_net` y el contenedor `crowdsec` (escuchando LAPI en `http://crowdsec:8080`).
   - Verifica la red:
     ```bash
     docker network ls | grep crowdsec_crowdsec_net
     ```

---

## 3. Clonar repositorio y configurar `.env`

```bash
git clone https://github.com/ing-melcat/PAGE_RUR.git
cd PAGE_RUR
cp .env.example .env
chmod 600 .env
```

Rellena `.env` (genera claves nuevas con `openssl rand -base64 32`):

- `JWT_SECRET` — nuevo valor aleatorio de 32 bytes base64.
- `POSTGRES_DB` — `rur` (o el nombre elegido).
- `POSTGRES_SUPERUSER_PASSWORD`, `IDENTITY_DB_PASSWORD`, `CONTENT_DB_PASSWORD`, `ROBOTS_DB_PASSWORD` — contraseñas independientes y aleatorias.
- `ROBOTS_SECRET_KEY` — clave AES-256-GCM en base64 (`openssl rand -base64 32`).
- `CROWDSEC_BOUNCER_API_KEY` — generada en el host nuevo con:
  ```bash
  docker exec crowdsec cscli bouncers add caddy-bouncer
  ```
- `CROWDSEC_API_KEY` — generada en el host nuevo con:
  ```bash
  docker exec crowdsec cscli bouncers add rur-metrics-reader
  ```
- `CORS_ORIGIN` — `https://rur.unipolidgo.edu.mx` (o el nuevo dominio si cambia).
- `DISCORD_WEBHOOK_URL` — nuevo webhook (opcional).
- `PG_BACKUPS_DIR` — ruta externa al repo para los dumps diarios (p. ej. `/srv/backups/pg` o `$HOME/backups/pg`). Crea el directorio antes de arrancar `db-backup`.

*(Si el dominio cambia respecto a `rur.unipolidgo.edu.mx`, actualiza también el bloque de sitio en `Caddyfile` y los meta tags en `index.html`.)*

Si usas `robot_receiver/` en una máquina de pruebas o en el robot:
```bash
cp robot_receiver/.env.example robot_receiver/.env
chmod 600 robot_receiver/.env
```
y rellena `LIVEKIT_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` y `LIVEKIT_ROOM`.

---

## 4. Restaurar Postgres y `uploads/`

1. **Arranca únicamente Postgres** para que ejecute `db/init/` (esquema completo + roles `svc_identity_role`, `svc_content_role`, `svc_robots_role`):
   ```bash
   docker compose up -d db
   ```
   Espera a que el healthcheck reporte `healthy` (`docker compose ps`).

2. **Restaura el dump** del servidor anterior:
   ```bash
   docker exec -i page_rur_db pg_restore -U postgres -d rur --clean --if-exists --no-owner --no-privileges < /ruta/rur_<fecha>.dump
   ```
   *(Si al restaurar notas errores menores de permisos sobre objetos antiguos o si rotaste contraseñas de base de datos, asegúrate de sincronizar las contraseñas de los roles con tu `.env` nuevo:)*
   ```bash
   docker exec -i page_rur_db psql -U postgres -d rur <<EOF
   ALTER ROLE svc_identity_role WITH PASSWORD '<IDENTITY_DB_PASSWORD>';
   ALTER ROLE svc_content_role  WITH PASSWORD '<CONTENT_DB_PASSWORD>';
   ALTER ROLE svc_robots_role   WITH PASSWORD '<ROBOTS_DB_PASSWORD>';
   EOF
   ```

3. **Restaura `uploads/`** en la raíz del proyecto:
   ```bash
   tar -xzf /ruta/uploads_<fecha>.tar.gz -C /ruta/a/PAGE_RUR
   ```

---

## 5. Compilar el frontend y levantar todo el stack

1. Construye la SPA estática y actualiza `dist-releases/current`:
   ```bash
   ./scripts/deploy-frontend.sh
   ```
2. Construye y levanta Caddy, los 3 microservicios, LibreTranslate y `db-backup`:
   ```bash
   docker compose up -d --build
   ```
   *(Nota: la primera vez que arranca `libretranslate`, descarga los modelos de idioma `en,es` en el volumen `libretranslate_data`; puede tardar un par de minutos.)*

---

## 6. Verificación post-migración

- [ ] Todos los servicios están arriba y saludables (`docker compose ps`).
- [ ] HTTPS responde correctamente y sirve las publicaciones existentes (`curl -I https://rur.unipolidgo.edu.mx`).
- [ ] Las imágenes y modelos `.glb` en `uploads/` cargan sin `404`.
- [ ] Login al panel `/login` (incluyendo cuentas con 2FA TOTP) funciona.
- [ ] Prueba de enlace LiveKit en modo operador y espectador `/espectador/:robotId`.
- [ ] El servicio `db-backup` generó un archivo `.dump` válido en `${PG_BACKUPS_DIR}` (`docker compose logs db-backup`).

---

## 7. Checklist de rotación recomendada de credenciales

| Credencial | Dónde vive | Cómo rotar |
|---|---|---|
| `JWT_SECRET` | `.env` | `openssl rand -base64 32` + reiniciar `svc-identity`, `svc-content`, `svc-robots` |
| Passwords Postgres (`POSTGRES_SUPERUSER_PASSWORD`, `IDENTITY_DB_PASSWORD`, `CONTENT_DB_PASSWORD`, `ROBOTS_DB_PASSWORD`) | `.env` + roles Postgres | `ALTER ROLE ... WITH PASSWORD` + actualizar `.env` + recrear servicios |
| `ROBOTS_SECRET_KEY` | `.env` (`svc-robots`) | Generar nueva clave + reingresar secrets de robots desde `/login` |
| LiveKit API Key / Secret | LiveKit Cloud + BD (`robots`) + `robot_receiver/.env` | Revocar llaves viejas en LiveKit Cloud, crear nuevas y actualizar en panel y robot |
| `CROWDSEC_BOUNCER_API_KEY` / `CROWDSEC_API_KEY` | `.env` + CrowdSec | `cscli bouncers delete` / `cscli bouncers add` |
| `DISCORD_WEBHOOK_URL` | `.env` | Regenerar webhook en Discord y actualizar `.env` |
