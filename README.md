# RUR — Research Unit of Robotics

Sitio público + panel de control de robots de **Research Unit of Robotics**,
publicado en `rur.unipolidgo.edu.mx`. SPA de React/TypeScript sobre un
conjunto de microservicios en Node/Express con Postgres, servido por Caddy.

Repositorio privado. Consulta [`LICENSE`](./LICENSE) antes de reutilizar
cualquier parte del código.

## Qué hace

- **Sitio público / CMS**: publicaciones, archivo, perfiles públicos de
  miembros, formulario de contacto y traducción automática ES/EN.
- **Panel de administración**: gestión de usuarios (con 2FA passwordless TOTP),
  roles/permisos, medallas, publicaciones, dispositivos del Centro de Control y
  unidades robóticas.
- **Consola del operador**: teleoperación de los robots vía WebRTC (LiveKit) —
  joystick, modo tanque, mando o teclado, video en vivo y telemetría.
- **Modo espectador y OBS**: `/espectador/:robotId` (transmisión pública de
  solo lectura), `/recorder/:robotId` y `/overlay/:robotId`.

## Estructura del proyecto

```text
.
├── src/                  # Frontend SPA (React + TypeScript + Three.js + LiveKit)
├── public/               # Activos estáticos servidos tal cual (favicons, modelos base)
├── services/
│   ├── identity/         # Login, sesión, 2FA, CSRF, usuarios, roles, medallas, perfil
│   ├── content/          # CMS público, uploads (sharp) y caché de traducción
│   ├── robots/           # CRUD de robots, tokens LiveKit, logs, CrowdSec, Centro de Control
│   └── shared/           # Código compartido: auth, CSRF, pool Postgres, cifrado, permisos
├── db/
│   ├── init/             # Schema inicial y roles Postgres de mínimo privilegio
│   ├── migrations/       # Migraciones SQL idempotentes sobre bases existentes
│   └── backup/           # Contenedor de respaldo diario con pg_dump
├── robot_receiver/       # Receptor Python (LiveKit -> robot) y banco de pruebas Docker
├── scripts/              # Deploy atómico de frontend, optimización de uploads y migración
├── docs/                 # Guías técnicas y runbook de migración de servidor
├── Caddyfile             # Reverse proxy TLS + bouncer CrowdSec + caché de SPA/assets
└── docker-compose.yml    # Orquestación de producción
```

## Desarrollo local

```bash
npm install
npm run dev        # servidor de Vite (frontend)
```

Para levantar el backend completo (Postgres + los 3 microservicios):

```bash
cp .env.example .env   # rellenar valores reales antes del primer arranque
docker compose up -d db svc-identity svc-content svc-robots
```

Cada servicio bajo `services/*/` tiene su propio `package.json` y `package-lock.json`;
instala dependencias dentro de cada carpeta, no en la raíz.

## Comandos útiles

```bash
npm run build      # build de producción -> dist/
npm run lint       # oxlint
npm run typecheck  # tsc --noEmit -p tsconfig.app.json
npm run preview    # previsualizar un build de producción
```

## Documentación adicional

- [`docs/MIGRACION_SERVIDOR.md`](./docs/MIGRACION_SERVIDOR.md) — **guía completa desde cero en Ubuntu Server 24.04 LTS** (Docker, CrowdSec, restauración de Postgres/`uploads/`, despliegue y rotación de secretos).
- [`DEPLOY.md`](./DEPLOY.md) — operación y despliegues cotidianos en producción.
- [`db/README.md`](./db/README.md) — esquema y migraciones de Postgres.
- [`docs/INTEGRACION_ROBOT.md`](./docs/INTEGRACION_ROBOT.md) y [`docs/TELEMETRIA_ROBOT.md`](./docs/TELEMETRIA_ROBOT.md) — contrato de control y telemetría con el robot.
- [`docs/TAMANOS_IMAGENES.md`](./docs/TAMANOS_IMAGENES.md) — dimensiones recomendadas para portadas y perfiles.
