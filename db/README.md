# db/

Schema, roles y migraciones de Postgres para `PAGE_RUR`.

- `init/01-schema.sql` — tablas (`users`, `posts`, `post_miembros`,
  `post_translations`, `robots`, `logs`, `roles`, `medallas`,
  `medallas_otorgadas`, `control_center_devices`) más índices y triggers.
- `init/02-contact.sql` — tabla `contact_messages`.
- `init/02-roles.sh` — crea un rol Postgres de mínimo privilegio por
  microservicio (`svc_identity_role`, `svc_content_role`, `svc_robots_role`).
  Requiere `IDENTITY_DB_PASSWORD`, `CONTENT_DB_PASSWORD` y `ROBOTS_DB_PASSWORD`
  en el entorno del contenedor.

Docker ejecuta todo lo que hay en `docker-entrypoint-initdb.d/` en orden
alfabético **solo la primera vez** que el volumen `pg_data` está vacío. Si
cambias estos archivos después del primer arranque, no se vuelven a aplicar
solos — hay que correrlos a mano o recrear el volumen.

## `migrations/`

Por lo anterior, `init/` solo aplica a instalaciones nuevas. Todo cambio de
esquema sobre una base ya existente va además como archivo numerado en
`migrations/`, escrito para ser idempotente (`ADD COLUMN IF NOT EXISTS`,
`CREATE TABLE IF NOT EXISTS`, etc.). `init/` refleja el estado final y
`migrations/` el camino incremental hasta él.

Aplicar una migración a la base en marcha (no requiere reiniciar servicios):

```sh
docker exec -i page_rur_db psql -U postgres -d "$POSTGRES_DB" \
  < db/migrations/015-control-center.sql
```

El servicio `db` en `docker-compose.yml` nunca debe publicar el puerto 5432 al
host (`expose`, no `ports`) — la base de datos solo es alcanzable desde los
servicios backend en la red interna `rur_db_net`.
