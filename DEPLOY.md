# Despliegue a producción — guía de operación

Este documento describe los pasos estándar para configurar secretos, desplegar el
frontend estático, levantar o actualizar los microservicios en Postgres y
operar respaldos/réplicas según [`docker-compose.yml`](./docker-compose.yml).

> Si vas a trasladar todo el sistema a una PC o servidor nuevo, sigue
> [`docs/MIGRACION_SERVIDOR.md`](./docs/MIGRACION_SERVIDOR.md).

## 0. Generar secretos reales

Copiar `.env.example` a `.env` (`chmod 600 .env`) y llenar cada valor con:

```bash
openssl rand -base64 32
```

Variables generadas por CrowdSec (con el contenedor `crowdsec` corriendo en el host):

```bash
docker exec crowdsec cscli bouncers add caddy-bouncer        # -> CROWDSEC_BOUNCER_API_KEY
docker exec crowdsec cscli bouncers add rur-metrics-reader   # -> CROWDSEC_API_KEY
```

Define también `PG_BACKUPS_DIR` en `.env` apuntando a una carpeta fuera del
repositorio (p. ej. `/srv/backups/pg`).

## 1. Desplegar el frontend estático

```bash
./scripts/deploy-frontend.sh
```

Construye la SPA dentro de `Dockerfile.frontend`, copia el bundle a
`dist-releases/<timestamp>/` y actualiza `dist-releases/current` con un swap
atómico sin reiniciar Caddy (conserva las últimas 5 releases para rollback
inmediato con `ln -sfn <release-anterior> dist-releases/current`).

## 2. Base de datos (Postgres)

```bash
docker compose up -d db
```

En una instalación limpia, Postgres ejecuta automáticamente `db/init/01-schema.sql`,
`db/init/02-contact.sql` y `db/init/02-roles.sh`. Para aplicar una migración
incremental sobre una base existente, ver [`db/README.md`](./db/README.md).

## 3. Levantar o reconstruir los servicios

```bash
docker compose up -d --build caddy svc-identity svc-content svc-robots libretranslate
```

Comprobar estado y respuesta básica:

```bash
docker compose ps
curl -s https://rur.unipolidgo.edu.mx/api/posts | head -c 200
```

## 4. Réplicas + failover (opcional, aditivo)

Ver [`docker-compose.replicas.example.yml`](./docker-compose.replicas.example.yml)
para ejecutar segundas réplicas de `svc-identity`, `svc-content` y `svc-robots`
detrás de Caddy.

## 5. Backups diarios

```bash
docker compose up -d db-backup
```

Confirmar que aparecen archivos `.dump` en la ruta configurada en
`PG_BACKUPS_DIR`. Restaurar un dump:

```bash
docker exec -i page_rur_db pg_restore -U postgres -d rur --clean --if-exists --no-owner --no-privileges < rur_backup.dump
```
