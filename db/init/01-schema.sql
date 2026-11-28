-- PAGE_RUR — schema Postgres (reemplaza el almacenamiento en JSON plano)
-- Corregido contra la forma real de api/data/*.json (no solo contra el DDL viejo):
--   - users.roles es JSONB (array), no un VARCHAR singular: el código de la app
--     hace req.user.roles.includes(...) en todas partes.
--   - posts.id es TEXT (ids tipo "seed-deliver-e"), no SERIAL.
--   - posts tiene category / is_hidden / image (no image_url) en los datos reales.
--   - robots tiene settings variables (maxSpeed, steeringSensitivity, digForce, ...)
--     -> JSONB en vez de columnas fijas, mismo patrón que control_mappings.
--   - robots.livekit_api_secret nunca se guarda en texto plano: se cifra en la
--     capa de aplicación (AES-256-GCM) antes del INSERT/UPDATE.
--   - robots.is_public_event controla el endpoint anónimo de espectador LiveKit.

CREATE TABLE IF NOT EXISTS users (
    id SERIAL PRIMARY KEY,
    -- El id de la URL pública (/member-1, PerfilMiembro.tsx). GENERATED
    -- STORED en vez de calculado en la aplicación: así queda fijo desde el
    -- momento en que la fila existe, sin que el código de creación de
    -- usuarios tenga que acordarse de ponerlo, y sin poder desincronizarse
    -- del id nunca. A propósito NO es la matrícula ni el nombre: la
    -- matrícula es la mitad de las credenciales de acceso de cada persona
    -- (publicarla sería regalarla), y un slug basado en el nombre cambiaría
    -- -o colisionaría con otro- cada vez que alguien edita su perfil,
    -- rompiendo cualquier enlace que ya se hubiera compartido.
    slug VARCHAR(80) UNIQUE GENERATED ALWAYS AS ('member-' || id) STORED,
    matricula VARCHAR(50) NOT NULL UNIQUE,
    -- Nullable a propósito: quien activa el 2FA cambia la contraseña por el
    -- autenticador y este campo pasa a NULL. Ver totp_enabled más abajo y el
    -- CHECK del final, que impide quedarse sin ninguno de los dos.
    password_hash VARCHAR(255),
    nombre VARCHAR(100) NOT NULL,
    grupo VARCHAR(50),
    telefono VARCHAR(20),
    roles JSONB NOT NULL DEFAULT '[]'::jsonb,
    alias VARCHAR(100),
    bio TEXT,
    foto VARCHAR(255),
    github VARCHAR(255),
    instagram VARCHAR(255),
    reddit VARCHAR(255),
    facebook VARCHAR(255),
    -- Perfil público (sección de miembros). Aparecer es voluntario y está
    -- apagado por defecto: nadie se publica por el hecho de tener cuenta.
    -- `rol_publico` y `area` son lo que la persona quiere que se lea de
    -- ella; `roles`, arriba, sigue siendo solo permisos del sistema y no se
    -- publica nunca.
    perfil_publico BOOLEAN NOT NULL DEFAULT false,
    rol_publico VARCHAR(80),
    area VARCHAR(80),
    generacion VARCHAR(20),
    linkedin VARCHAR(255),
    show_alias BOOLEAN NOT NULL DEFAULT false,
    push_notifications BOOLEAN NOT NULL DEFAULT false,
    -- Preferencias de accesibilidad. Viven en la base y no en el navegador
    -- porque son del usuario, no del dispositivo: quien necesita texto grande
    -- lo necesita también desde otra máquina, y no debe perderlo al recargar.
    large_text BOOLEAN NOT NULL DEFAULT false,
    reduce_animations BOOLEAN NOT NULL DEFAULT false,
    control_mappings JSONB NOT NULL DEFAULT '{}'::jsonb,
    -- Permisos sueltos de esta persona, además de los que le den sus roles.
    -- Es lo que evita inventar un rol entero para una excepción de una sola
    -- persona. Los nombres válidos son los de services/shared/permisos.js.
    permisos_extra JSONB NOT NULL DEFAULT '[]'::jsonb,
    -- Contraseñas. La que pone un administrador nace temporal y con fecha de
    -- caducidad: sirve para entrar y para cambiarla, nada más. Sin esto, la
    -- provisional se queda puesta para siempre y la saben dos personas.
    password_temporal BOOLEAN NOT NULL DEFAULT false,
    password_expira TIMESTAMPTZ,
    password_changed_at TIMESTAMPTZ,
    -- Segundo factor por aplicación autenticadora, en modo passwordless: no
    -- es contraseña + código, es el código EN LUGAR de la contraseña.
    -- `totp_enabled` va aparte del secreto porque entre generar el QR y
    -- validar el primer código el secreto ya existe y todavía no debe
    -- autenticar a nadie.
    totp_secret VARCHAR(64),
    totp_enabled BOOLEAN NOT NULL DEFAULT false,
    -- Último paso de tiempo (ventana de 30s) de un código ya aceptado. Sin
    -- esto un código TOTP es una credencial reutilizable durante toda su
    -- ventana de validez -- en passwordless el código ES la contraseña, así
    -- que "válido" tiene que significar también "no usado ya".
    totp_last_step BIGINT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Una cuenta sin contraseña y sin 2FA no la puede usar nadie, ni su dueño
    -- ni un administrador, y desde fuera parece una cuenta normal que "no
    -- deja entrar". Que falle el UPDATE aquí y no la persona al intentar
    -- entrar.
    CONSTRAINT users_metodo_acceso_check CHECK (totp_enabled OR password_hash IS NOT NULL)
);

-- Cuando se borra un rol el servidor busca quién lo tiene con
-- `WHERE roles ? $1`. Sin este índice, Postgres recorre la tabla entera.
CREATE INDEX IF NOT EXISTS idx_users_roles ON users USING GIN (roles);

CREATE TABLE IF NOT EXISTS posts (
    id TEXT PRIMARY KEY,
    title VARCHAR(255) NOT NULL,
    type VARCHAR(50) NOT NULL DEFAULT 'simple',
    author VARCHAR(100),
    content TEXT,
    image TEXT,
    video_url TEXT,
    model_url TEXT,
    category VARCHAR(50),
    is_hidden BOOLEAN NOT NULL DEFAULT false,
    pages JSONB NOT NULL DEFAULT '[]'::jsonb,
    -- Campos específicos de un tipo de post (ej. countdownDate en
    -- 'aviso'/'evento') sin necesitar una migración por cada campo nuevo
    -- que el panel de administración decida enviar.
    extra JSONB NOT NULL DEFAULT '{}'::jsonb,
    date TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Respalda el ORDER BY date DESC de GET /api/posts (services/content/server.js),
-- la query pública más frecuente del sitio (landing, /explora, /archivo).
CREATE INDEX IF NOT EXISTS idx_posts_date ON posts (date DESC);

CREATE TABLE IF NOT EXISTS robots (
    id VARCHAR(100) PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    status VARCHAR(50) NOT NULL DEFAULT 'offline',
    room VARCHAR(255),
    model_url TEXT,
    livekit_url TEXT,
    livekit_api_key TEXT,
    livekit_api_secret_encrypted TEXT,
    settings JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_public_event BOOLEAN NOT NULL DEFAULT false,
    config_version INTEGER NOT NULL DEFAULT 1,
    config_updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION robots_bump_config_version() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.config_version := 1;
    NEW.config_updated_at := now();
    RETURN NEW;
  END IF;

  IF NEW.name IS DISTINCT FROM OLD.name
     OR NEW.room IS DISTINCT FROM OLD.room
     OR NEW.livekit_url IS DISTINCT FROM OLD.livekit_url
     OR NEW.livekit_api_key IS DISTINCT FROM OLD.livekit_api_key
     OR NEW.livekit_api_secret_encrypted IS DISTINCT FROM OLD.livekit_api_secret_encrypted
     OR (COALESCE(NEW.settings, '{}'::jsonb) - 'mission') IS DISTINCT FROM (COALESCE(OLD.settings, '{}'::jsonb) - 'mission')
  THEN
    NEW.config_version := OLD.config_version + 1;
    NEW.config_updated_at := now();
  ELSE
    NEW.config_version := OLD.config_version;
    NEW.config_updated_at := OLD.config_updated_at;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_robots_config_version ON robots;
CREATE TRIGGER trg_robots_config_version
  BEFORE INSERT OR UPDATE ON robots
  FOR EACH ROW EXECUTE FUNCTION robots_bump_config_version();

-- Llaves de dispositivo para sincronización con la app de escritorio (Centro de
-- Control). Solo se guarda el SHA-256 de la llave.
CREATE TABLE IF NOT EXISTS control_center_devices (
    id SERIAL PRIMARY KEY,
    nombre VARCHAR(120) NOT NULL,
    key_hash CHAR(64) NOT NULL UNIQUE,
    key_prefix VARCHAR(16) NOT NULL,
    creado_por VARCHAR(100) NOT NULL,
    creado_en TIMESTAMPTZ NOT NULL DEFAULT now(),
    revocado BOOLEAN NOT NULL DEFAULT false,
    revocado_en TIMESTAMPTZ,
    last_seen TIMESTAMPTZ,
    last_ip VARCHAR(64)
);

CREATE TABLE IF NOT EXISTS logs (
    id SERIAL PRIMARY KEY,
    type VARCHAR(50) NOT NULL,
    message TEXT NOT NULL,
    date TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_logs_date ON logs (date DESC);

-- Caché de traducción automática (LibreTranslate) del contenido que escribe
-- el redactor. Nunca se toca `posts` para esto -- lo que el redactor ve y
-- edita en el panel es siempre el español original. Una fila por
-- publicación+idioma; se borra (no se actualiza) cuando el post se edita o
-- se borra, y se regenera sola la próxima vez que alguien la pida en ese
-- idioma. Sin FK a posts a propósito: el resto del schema tampoco usa FKs,
-- el borrado en cascada se maneja a mano en services/content/server.js.
-- Quién desarrolló cada publicación.
--
-- Es lo que hace que la sección de miembros sea un historial de trabajo real
-- y no un catálogo de personas: el recorrido de cada uno no se escribe a
-- mano, se deduce de los proyectos que el sitio ya publica.
--
-- Esta tabla SÍ lleva claves foráneas, a diferencia del resto del esquema.
-- Es una tabla de enlace y nada más: sus filas no significan nada sin las
-- dos que unen, y una fila que apunte a una publicación borrada no es un
-- dato viejo, es basura que ensuciaría la ficha de alguien. Aquí el
-- ON DELETE CASCADE es la limpieza correcta, no una comodidad.
CREATE TABLE IF NOT EXISTS post_miembros (
    post_id  VARCHAR(64) NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
    user_id  INTEGER     NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    -- Qué hizo esa persona en ESE proyecto: "electrónica", "control",
    -- "documentación". La misma persona tiene papeles distintos en
    -- proyectos distintos, así que no puede vivir en su fila de users.
    papel    VARCHAR(80),
    -- Quién lideró ese proyecto. Es lo que convierte "líder" en un hecho
    -- registrado en vez de en una opinión: sostiene una medalla que se
    -- calcula sola.
    lider    BOOLEAN     NOT NULL DEFAULT false,
    PRIMARY KEY (post_id, user_id)
);

-- La consulta natural es "los proyectos de esta persona", que va por
-- user_id; la clave primaria solo indexa bien el sentido contrario.
CREATE INDEX IF NOT EXISTS idx_post_miembros_user ON post_miembros (user_id);

CREATE TABLE IF NOT EXISTS post_translations (
    post_id TEXT NOT NULL,
    lang VARCHAR(10) NOT NULL,
    title VARCHAR(255),
    content TEXT,
    pages JSONB NOT NULL DEFAULT '[]'::jsonb,
    translated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (post_id, lang)
);


-- ---------------------------------------------------------------------------
-- Roles administrables desde el panel, con color y permisos propios.
--
-- `users.roles` sigue siendo el array de nombres de rol: es la clave foránea
-- lógica hacia roles.nombre. No hay FK real porque es un array JSONB.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS roles (
    nombre      VARCHAR(40) PRIMARY KEY,
    -- Para distinguirlos de un vistazo en el panel. Es del panel, nunca de la
    -- web pública: los roles del sistema dicen quién puede entrar dónde y eso
    -- no se publica.
    color       VARCHAR(7)  NOT NULL DEFAULT '#8c9bb0',
    -- Qué puede hacer quien lo tenga. Los nombres válidos son los del catálogo
    -- de services/shared/permisos.js: inventarse uno aquí no da acceso a nada.
    permisos    JSONB       NOT NULL DEFAULT '[]'::jsonb,
    -- Los del sistema no se pueden borrar ni renombrar desde el panel.
    del_sistema BOOLEAN     NOT NULL DEFAULT false
);

-- Los cuatro roles de partida. Sin ellos, una base recién creada no tendría
-- ningún rol con el que administrar nada, y el panel arrancaría vacío.
INSERT INTO roles (nombre, color, permisos, del_sistema) VALUES
  ('admin',    '#FBCA01', '["usuarios.gestionar","roles.gestionar","publicaciones.editar","publicaciones.borrar","publicaciones.firmar","robots.operar","robots.gestionar","transmision.gestionar","logs.ver"]'::jsonb, true),
  ('redactor', '#2ecc71', '["publicaciones.editar"]'::jsonb, false),
  ('operador', '#8c9bb0', '["robots.operar"]'::jsonb, false),
  ('hardware', '#fbbf24', '[]'::jsonb, false)
ON CONFLICT (nombre) DO NOTHING;

-- ---------------------------------------------------------------------------
-- Medallas: el catálogo y las concedidas.
--
-- El catálogo vive en la tabla y no en el código: inventar una medalla nueva
-- no debe exigir tocar tres servicios y desplegarlos. Es el mismo criterio
-- que con los roles.
--
-- La diferencia entre los dos tipos SÍ sigue en el código, porque no es una
-- preferencia:
--
--   automatica = true   Se calcula desde los proyectos firmados. Su REGLA vive
--                       en medallasDe() y no se escribe desde el panel: una
--                       regla es código. Aquí solo viven nombre, icono y
--                       color, que sí se pueden cambiar.
--   automatica = false  La otorga la coordinación con un motivo escrito.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS medallas (
    clave       VARCHAR(40) PRIMARY KEY,
    nombre      VARCHAR(80)  NOT NULL,
    -- El criterio. Se enseña al concederla, que es lo que evita que la misma
    -- medalla acabe significando cosas distintas según quién la dé.
    descripcion TEXT         NOT NULL DEFAULT '',
    -- Un solo carácter visible. Se distinguen por FORMA además de por color:
    -- fiarlo todo al tono deja fuera a quien no separa el ámbar del verde.
    icono       VARCHAR(8)   NOT NULL DEFAULT '✦',
    color       VARCHAR(7)   NOT NULL DEFAULT '#fbbf24',
    -- Se calcula sola desde post_miembros; no se otorga a mano.
    automatica  BOOLEAN      NOT NULL DEFAULT false,
    -- Las que tienen regla en el código no se pueden borrar: la regla seguiría
    -- corriendo y calcularía una medalla que ya no existe en la tabla.
    del_sistema BOOLEAN      NOT NULL DEFAULT false,
    -- En qué orden salen en el perfil y en el panel.
    orden       INTEGER      NOT NULL DEFAULT 100
);

-- Las siete de partida, con los iconos y colores que tuvieron desde el
-- principio. Una base recién creada sin esto no podría conceder ninguna.
INSERT INTO medallas (clave, nombre, descripcion, icono, color, automatica, del_sistema, orden) VALUES
  ('proyecto',       'Proyecto terminado', 'Firmó al menos un proyecto publicado.',                        '▲', '#8c9bb0', true,  true,  10),
  ('aportes',        'Grandes aportes',    'Cinco proyectos o más, o trabajo en tres facetas distintas.',  '◆', '#2ecc71', true,  true,  20),
  ('lider',          'Líder',              'Lideró al menos un proyecto.',                                 '★', '#FBCA01', true,  true,  30),
  ('excelencia',     'Excelencia',         'Trayectoria sostenida por encima de lo que se le pidió.',      '✦', '#fbbf24', false, false, 40),
  ('innovacion',     'Innovación',         'Resolvió algo que en la unidad no existía o nadie había logrado.', '◈', '#fbbf24', false, false, 50),
  ('mentoria',       'Mentoría',           'Formó a otros miembros y los dejó capaces de seguir solos.',   '❖', '#fbbf24', false, false, 60),
  ('representacion', 'Representación',     'Representó a la unidad fuera: competencia, congreso o convenio.', '◉', '#fbbf24', false, false, 70)
ON CONFLICT (clave) DO NOTHING;

-- Las concedidas. Las automáticas salen de post_miembros y no se guardan aquí:
-- esta tabla es solo de las que otorga la coordinación, con quién y por qué,
-- que es lo que las hace valer algo.
CREATE TABLE IF NOT EXISTS medallas_otorgadas (
    id           SERIAL PRIMARY KEY,
    user_id      INTEGER     NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    -- RESTRICT y no CASCADE a propósito: borrar del catálogo una medalla que
    -- alguien lleva puesta le estaría quitando un reconocimiento de paso.
    clave        VARCHAR(40) NOT NULL REFERENCES medallas(clave) ON DELETE RESTRICT,
    -- Una medalla sin motivo es un adorno; con motivo es un reconocimiento
    -- que se puede leer.
    motivo       TEXT,
    -- Quién la dio. Va a la vista en el perfil público: alguien pone su
    -- nombre detrás, y eso es lo que impide que se repartan a la ligera.
    otorgada_por VARCHAR(50) NOT NULL,
    fecha        TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (user_id, clave)
);

CREATE INDEX IF NOT EXISTS idx_medallas_user ON medallas_otorgadas (user_id);
