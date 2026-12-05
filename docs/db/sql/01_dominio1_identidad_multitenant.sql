-- =============================================================================
-- AgriNexo / Everfield-SaaS · KAN-23
-- Script 01: Dominio 1 — Identidad, multi-tenant, RBAC, auditoria y adjuntos (13 tablas)
-- Autor: Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)
-- Uso: DDL de referencia oficial para migraciones EF Core y pruebas en Testcontainers.
-- =============================================================================

BEGIN;

SET LOCAL search_path = public;

-- =============================================================================
-- DOMINIO 1: Núcleo multi-tenant, identidad, sesiones, auditoría y adjuntos (13 tablas)
-- =============================================================================

-- =====================================================================
-- KAN-23 · Dominio 1 · Núcleo multi-tenant (PostgreSQL 17)
-- DDL de referencia del Dominio 1 (aplicar en ambientes compartidos únicamente mediante la secuencia de migraciones EF Core).
-- =====================================================================

SET LOCAL search_path = public;

-- ---------------------------------------------------------------------
-- Funciones de soporte
-- ---------------------------------------------------------------------

-- Mantiene fecha_modificacion y version_fila en cada UPDATE (fuente de verdad del ETag).
CREATE OR REPLACE FUNCTION public.actualizar_fila()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.fecha_modificacion  := now();
    NEW.version_fila := OLD.version_fila + 1;
    RETURN NEW;
END;
$$;

-- Variante para tablas sin version_fila (catálogos).
CREATE OR REPLACE FUNCTION public.actualizar_fecha_modificacion()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.fecha_modificacion := now();
    RETURN NEW;
END;
$$;

-- Bloquea UPDATE y DELETE en tablas de auditoría (solo inserción).
CREATE OR REPLACE FUNCTION public.impedir_mutacion()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'La tabla % es de solo inserción', TG_TABLE_NAME
        USING ERRCODE = 'insufficient_privilege';
END;
$$;

-- ---------------------------------------------------------------------
-- usuarios
-- ---------------------------------------------------------------------
CREATE TABLE public.usuarios (
    id                       uuid        NOT NULL DEFAULT gen_random_uuid(),
    nombre_usuario                text        NOT NULL,
    nombre_usuario_normalizado     text        NOT NULL,
    correo                    text        NULL,
    correo_normalizado         text        NULL,
    correo_confirmado          boolean     NOT NULL DEFAULT false,
    numero_telefono             text        NULL,
    telefono_confirmado   boolean     NOT NULL DEFAULT false,
    nombre_visible             text        NOT NULL,
    hash_contrasena            text        NULL,
    sello_seguridad           text        NOT NULL DEFAULT gen_random_uuid()::text,
    mfa_habilitado       boolean     NOT NULL DEFAULT false,
    bloqueo_habilitado          boolean     NOT NULL DEFAULT true,
    fin_bloqueo              timestamptz NULL,
    conteo_intentos_fallidos      integer     NOT NULL DEFAULT 0,
    estado                   text        NOT NULL DEFAULT 'activo',
    fecha_deshabilitacion              timestamptz NULL,
    es_personal_plataforma        boolean     NOT NULL DEFAULT false,
    puede_crear_organizaciones boolean     NOT NULL DEFAULT false,
    fecha_ultimo_acceso            timestamptz NULL,
    version_fila              integer     NOT NULL DEFAULT 1,
    fecha_creacion               timestamptz NOT NULL DEFAULT now(),
    fecha_modificacion               timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_usuarios PRIMARY KEY (id),
    CONSTRAINT uq_usuarios__nombre_usuario_normalizado UNIQUE (nombre_usuario_normalizado),
    CONSTRAINT ck_usuarios__nombre_usuario_format
        CHECK (length(nombre_usuario) BETWEEN 3 AND 256 AND nombre_usuario ~ '^[A-Za-z0-9._@+-]+$'),
    CONSTRAINT ck_usuarios__nombre_usuario_normalizado_not_blank
        CHECK (length(nombre_usuario_normalizado) BETWEEN 3 AND 256),
    CONSTRAINT ck_usuarios__correo_format
        CHECK (correo IS NULL OR (length(correo) <= 320 AND position('@' IN correo) > 1)),
    CONSTRAINT ck_usuarios__correo_normalizado_pairing
        CHECK ((correo IS NULL) = (correo_normalizado IS NULL)),
    CONSTRAINT ck_usuarios__telefono_e164
        CHECK (numero_telefono IS NULL OR numero_telefono ~ '^\+[1-9][0-9]{6,14}$'),
    CONSTRAINT ck_usuarios__nombre_visible
        CHECK (length(nombre_visible) BETWEEN 1 AND 200 AND nombre_visible = btrim(nombre_visible)),
    CONSTRAINT ck_usuarios__sello_seguridad_not_blank
        CHECK (length(sello_seguridad) > 0),
    CONSTRAINT ck_usuarios__conteo_intentos_fallidos
        CHECK (conteo_intentos_fallidos >= 0),
    CONSTRAINT ck_usuarios__estado
        CHECK (estado IN ('activo', 'deshabilitado')),
    CONSTRAINT ck_usuarios__fecha_deshabilitacion
        CHECK ((estado = 'deshabilitado') = (fecha_deshabilitacion IS NOT NULL)),
    CONSTRAINT ck_usuarios__staff_requires_mfa
        CHECK (NOT es_personal_plataforma OR mfa_habilitado),
    CONSTRAINT ck_usuarios__version_fila
        CHECK (version_fila >= 1)
);

CREATE UNIQUE INDEX uq_usuarios__correo_normalizado
    ON public.usuarios (correo_normalizado)
    WHERE correo_normalizado IS NOT NULL;

CREATE TRIGGER trg_usuarios__actualizar
    BEFORE UPDATE ON public.usuarios
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();

COMMENT ON TABLE public.usuarios IS
    'Identidad global del usuario, independiente de las organizaciones (FR-001, SEC-001).';

-- ---------------------------------------------------------------------
-- sesiones_usuario
-- ---------------------------------------------------------------------
CREATE TABLE public.sesiones_usuario (
    id                uuid        NOT NULL DEFAULT gen_random_uuid(),
    usuario_id           uuid        NOT NULL,
    hash_token        bytea       NOT NULL,
    ticket_sesion            bytea       NOT NULL,
    fecha_creacion        timestamptz NOT NULL DEFAULT now(),
    fecha_ultima_renovacion   timestamptz NULL,
    fecha_expiracion        timestamptz NOT NULL,
    fecha_revocacion        timestamptz NULL,
    motivo_revocacion text        NULL,
    ip_cliente         inet        NULL,
    agente_usuario        text        NULL,
    CONSTRAINT pk_sesiones_usuario PRIMARY KEY (id),
    CONSTRAINT uq_sesiones_usuario__hash_token UNIQUE (hash_token),
    CONSTRAINT fk_sesiones_usuario__usuarios
        FOREIGN KEY (usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT ck_sesiones_usuario__largo_hash_token
        CHECK (octet_length(hash_token) = 32),
    CONSTRAINT ck_sesiones_usuario__ticket_sesion_length
        CHECK (octet_length(ticket_sesion) BETWEEN 1 AND 16384),
    CONSTRAINT ck_sesiones_usuario__expiry
        CHECK (fecha_expiracion > fecha_creacion),
    CONSTRAINT ck_sesiones_usuario__revocation_pairing
        CHECK ((fecha_revocacion IS NULL) = (motivo_revocacion IS NULL)),
    CONSTRAINT ck_sesiones_usuario__motivo_revocacion
        CHECK (motivo_revocacion IS NULL OR motivo_revocacion IN
            ('cierre_sesion', 'usuario_deshabilitado', 'cambio_contrasena', 'revocado_admin', 'evento_seguridad')),
    CONSTRAINT ck_sesiones_usuario__agente_usuario_length
        CHECK (agente_usuario IS NULL OR length(agente_usuario) <= 512)
);

CREATE INDEX ix_sesiones_usuario__usuario_id_activo
    ON public.sesiones_usuario (usuario_id)
    WHERE fecha_revocacion IS NULL;

CREATE INDEX ix_sesiones_usuario__fecha_expiracion
    ON public.sesiones_usuario (fecha_expiracion);

COMMENT ON TABLE public.sesiones_usuario IS
    'Sesiones revocables en servidor (ITicketStore de la cookie __Host-Everfield.Session).';

-- ---------------------------------------------------------------------
-- organizaciones (directorio de tenants)
-- ---------------------------------------------------------------------
CREATE TABLE public.organizaciones (
    id                 uuid        NOT NULL DEFAULT gen_random_uuid(),
    nombre               text        NOT NULL,
    tipo_organizacion  text        NOT NULL DEFAULT 'productor',
    estado             text        NOT NULL DEFAULT 'activo',
    fecha_suspension       timestamptz NULL,
    fecha_cierre          timestamptz NULL,
    estado_configuracion       text        NOT NULL DEFAULT 'borrador',
    fecha_configuracion_completada timestamptz NULL,
    codigo_pais       char(2)     NOT NULL DEFAULT 'DO',
    zona_horaria          text        NOT NULL DEFAULT 'America/Santo_Domingo',
    moneda_predeterminada   char(3)     NOT NULL DEFAULT 'DOP',
    modo_tenancy       text        NOT NULL DEFAULT 'compartido',
    ubicacion_datos      text        NOT NULL DEFAULT 'compartido-base',
    version_esquema     text        NULL,
    codigo_plan          text        NULL,
    creado_por_usuario_id uuid        NOT NULL,
    version_fila        integer     NOT NULL DEFAULT 1,
    fecha_creacion         timestamptz NOT NULL DEFAULT now(),
    fecha_modificacion         timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_organizaciones PRIMARY KEY (id),
    CONSTRAINT fk_organizaciones__usuarios_creado_por
        FOREIGN KEY (creado_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT ck_organizaciones__nombre
        CHECK (length(nombre) BETWEEN 1 AND 200 AND nombre = btrim(nombre)),
    CONSTRAINT ck_organizaciones__tipo_organizacion
        CHECK (tipo_organizacion IN ('productor', 'agroempresa', 'asociacion', 'cooperativa', 'distribuidor')),
    CONSTRAINT ck_organizaciones__estado
        CHECK (estado IN ('activo', 'suspendido', 'cerrado')),
    CONSTRAINT ck_organizaciones__fecha_suspension
        CHECK (estado <> 'suspendido' OR fecha_suspension IS NOT NULL),
    CONSTRAINT ck_organizaciones__fecha_cierre
        CHECK (estado <> 'cerrado' OR fecha_cierre IS NOT NULL),
    CONSTRAINT ck_organizaciones__estado_configuracion
        CHECK (estado_configuracion IN ('borrador', 'completado')),
    CONSTRAINT ck_organizaciones__fecha_configuracion_completada
        CHECK ((estado_configuracion = 'completado') = (fecha_configuracion_completada IS NOT NULL)),
    CONSTRAINT ck_organizaciones__codigo_pais
        CHECK (codigo_pais ~ '^[A-Z]{2}$'),
    CONSTRAINT ck_organizaciones__zona_horaria
        CHECK (length(zona_horaria) BETWEEN 1 AND 64),
    CONSTRAINT ck_organizaciones__moneda_predeterminada
        CHECK (moneda_predeterminada ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_organizaciones__modo_tenancy
        CHECK (modo_tenancy IN ('compartido', 'dedicado')),
    CONSTRAINT ck_organizaciones__ubicacion_datos
        CHECK (ubicacion_datos ~ '^[a-z0-9][a-z0-9-]{1,62}$'),
    CONSTRAINT ck_organizaciones__codigo_plan
        CHECK (codigo_plan IS NULL OR codigo_plan ~ '^[a-z][a-z0-9_]{1,62}$'),
    CONSTRAINT ck_organizaciones__version_fila
        CHECK (version_fila >= 1)
);

CREATE INDEX ix_organizaciones__creado_por_usuario_id
    ON public.organizaciones (creado_por_usuario_id);

CREATE INDEX ix_organizaciones__ubicacion_datos_silo
    ON public.organizaciones (ubicacion_datos)
    WHERE modo_tenancy = 'dedicado';

CREATE TRIGGER trg_organizaciones__actualizar
    BEFORE UPDATE ON public.organizaciones
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();

COMMENT ON TABLE public.organizaciones IS
    'Directorio de tenants: estado, tipo, setup mínimo y ubicación lógica de datos (FR-002, FR-007, SAD §6).';
COMMENT ON COLUMN public.organizaciones.ubicacion_datos IS
    'Clave lógica resuelta por el Tenant Resolver contra el gestor de secretos. Nunca una cadena de conexión.';

-- ---------------------------------------------------------------------
-- roles, permisos, permisos_rol (catálogos globales)
-- ---------------------------------------------------------------------
CREATE TABLE public.roles (
    id            uuid        NOT NULL DEFAULT gen_random_uuid(),
    codigo          text        NOT NULL,
    nombre          text        NOT NULL,
    descripcion   text        NULL,
    es_asignable boolean     NOT NULL DEFAULT true,
    fecha_creacion    timestamptz NOT NULL DEFAULT now(),
    fecha_modificacion    timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_roles PRIMARY KEY (id),
    CONSTRAINT uq_roles__codigo UNIQUE (codigo),
    CONSTRAINT ck_roles__codigo CHECK (codigo ~ '^[a-z][a-z0-9_]{1,62}$'),
    CONSTRAINT ck_roles__nombre CHECK (length(nombre) BETWEEN 1 AND 100),
    CONSTRAINT ck_roles__descripcion CHECK (descripcion IS NULL OR length(descripcion) <= 1000)
);

CREATE TRIGGER trg_roles__actualizar
    BEFORE UPDATE ON public.roles
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fecha_modificacion();

CREATE TABLE public.permisos (
    id          uuid        NOT NULL DEFAULT gen_random_uuid(),
    codigo        text        NOT NULL,
    modulo      text        NOT NULL,
    descripcion text        NULL,
    fecha_creacion  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_permisos PRIMARY KEY (id),
    CONSTRAINT uq_permisos__codigo UNIQUE (codigo),
    CONSTRAINT ck_permisos__codigo
        CHECK (codigo ~ '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$' AND length(codigo) <= 128),
    CONSTRAINT ck_permisos__modulo CHECK (modulo ~ '^[a-z][a-z0-9_]{1,62}$'),
    CONSTRAINT ck_permisos__descripcion CHECK (descripcion IS NULL OR length(descripcion) <= 1000)
);

CREATE TABLE public.permisos_rol (
    rol_id       uuid        NOT NULL,
    permiso_id uuid        NOT NULL,
    fecha_creacion    timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_permisos_rol PRIMARY KEY (rol_id, permiso_id),
    CONSTRAINT fk_permisos_rol__roles
        FOREIGN KEY (rol_id) REFERENCES public.roles (id) ON DELETE CASCADE,
    CONSTRAINT fk_permisos_rol__permisos
        FOREIGN KEY (permiso_id) REFERENCES public.permisos (id) ON DELETE CASCADE
);

CREATE INDEX ix_permisos_rol__permiso_id
    ON public.permisos_rol (permiso_id);

-- ---------------------------------------------------------------------
-- membresias_organizacion
-- ---------------------------------------------------------------------
CREATE TABLE public.membresias_organizacion (
    id                     uuid        NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id        uuid        NOT NULL,
    usuario_id                uuid        NOT NULL,
    rol_id                uuid        NOT NULL,
    estado                 text        NOT NULL DEFAULT 'activo',
    invitado_por_usuario_id     uuid        NULL,
    fecha_activacion           timestamptz NULL,
    fecha_desactivacion         timestamptz NULL,
    desactivado_por_usuario_id uuid        NULL,
    version_fila            integer     NOT NULL DEFAULT 1,
    fecha_creacion             timestamptz NOT NULL DEFAULT now(),
    fecha_modificacion             timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_membresias_organizacion PRIMARY KEY (id),
    CONSTRAINT uq_membresias_organizacion__organizacion_id_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_membresias_organizacion__organizacion_id_usuario_id UNIQUE (organizacion_id, usuario_id),
    CONSTRAINT fk_membresias_organizacion__organizaciones
        FOREIGN KEY (organizacion_id) REFERENCES public.organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_membresias_organizacion__usuarios
        FOREIGN KEY (usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_membresias_organizacion__roles
        FOREIGN KEY (rol_id) REFERENCES public.roles (id) ON DELETE RESTRICT,
    CONSTRAINT fk_membresias_organizacion__usuarios_inv_por
        FOREIGN KEY (invitado_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_membresias_organizacion__usuarios_desact_por
        FOREIGN KEY (desactivado_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT ck_membresias_organizacion__estado
        CHECK (estado IN ('invitado', 'activo', 'inactivo')),
    CONSTRAINT ck_membresias_organizacion__fecha_activacion
        CHECK (estado <> 'activo' OR fecha_activacion IS NOT NULL),
    CONSTRAINT ck_membresias_organizacion__fecha_desactivacion
        CHECK ((estado = 'inactivo') = (fecha_desactivacion IS NOT NULL)),
    CONSTRAINT ck_membresias_organizacion__desact_por
        CHECK (desactivado_por_usuario_id IS NULL OR fecha_desactivacion IS NOT NULL),
    CONSTRAINT ck_membresias_organizacion__version_fila
        CHECK (version_fila >= 1)
);

CREATE INDEX ix_membresias_organizacion__usuario_id_activo
    ON public.membresias_organizacion (usuario_id, organizacion_id)
    WHERE estado = 'activo';

CREATE INDEX ix_membresias_organizacion__rol_id
    ON public.membresias_organizacion (rol_id);

CREATE TRIGGER trg_membresias_organizacion__actualizar
    BEFORE UPDATE ON public.membresias_organizacion
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();

COMMENT ON TABLE public.membresias_organizacion IS
    'Membresía usuario-organización con rol y estado; una por usuario y organización (FR-001, FR-003, FR-004).';

-- ---------------------------------------------------------------------
-- auditoria_membresias (solo inserción)
-- ---------------------------------------------------------------------
CREATE TABLE public.auditoria_membresias (
    id               uuid        NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id  uuid        NOT NULL,
    membresia_id    uuid        NOT NULL,
    usuario_actor_id    uuid        NOT NULL,
    accion           text        NOT NULL,
    rol_anterior_id uuid        NULL,
    rol_nuevo_id      uuid        NULL,
    estado_previo_var  text        NULL,
    estado_nuevo       text        NOT NULL,
    motivo           text        NULL,
    id_correlacion   text        NULL,
    fecha_ocurrencia      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_auditoria_membresias PRIMARY KEY (id),
    CONSTRAINT uq_auditoria_membresias__organizacion_id_id UNIQUE (organizacion_id, id),
    CONSTRAINT fk_auditoria_membresias__membresias_organizacion
        FOREIGN KEY (organizacion_id, membresia_id)
        REFERENCES public.membresias_organizacion (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_auditoria_membresias__usuarios_actor
        FOREIGN KEY (usuario_actor_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_auditoria_membresias__roles_previous
        FOREIGN KEY (rol_anterior_id) REFERENCES public.roles (id) ON DELETE RESTRICT,
    CONSTRAINT fk_auditoria_membresias__rol_nuevo
        FOREIGN KEY (rol_nuevo_id) REFERENCES public.roles (id) ON DELETE RESTRICT,
    CONSTRAINT ck_auditoria_membresias__accion
        CHECK (accion IN ('creado', 'invitado', 'aceptado', 'cambio_rol', 'desactivado', 'reactivado')),
    CONSTRAINT ck_auditoria_membresias__estado_previo
        CHECK (estado_previo_var IS NULL OR estado_previo_var IN ('invitado', 'activo', 'inactivo')),
    CONSTRAINT ck_auditoria_membresias__estado_nuevo
        CHECK (estado_nuevo IN ('invitado', 'activo', 'inactivo')),
    CONSTRAINT ck_auditoria_membresias__rol_change
        CHECK (accion <> 'cambio_rol'
               OR (rol_anterior_id IS NOT NULL AND rol_nuevo_id IS NOT NULL
                   AND rol_anterior_id <> rol_nuevo_id)),
    CONSTRAINT ck_auditoria_membresias__motivo
        CHECK (motivo IS NULL OR length(motivo) <= 1000),
    CONSTRAINT ck_auditoria_membresias__id_correlacion
        CHECK (id_correlacion IS NULL OR length(id_correlacion) <= 128)
);

CREATE INDEX ix_auditoria_membresias__membership_fecha_ocurrencia
    ON public.auditoria_membresias (organizacion_id, membresia_id, fecha_ocurrencia DESC);

CREATE INDEX ix_auditoria_membresias__usuario_actor_id
    ON public.auditoria_membresias (usuario_actor_id);

CREATE TRIGGER trg_auditoria_membresias__inmutable
    BEFORE UPDATE OR DELETE ON public.auditoria_membresias
    FOR EACH ROW EXECUTE FUNCTION public.impedir_mutacion();

-- ---------------------------------------------------------------------
-- adjuntos
-- ---------------------------------------------------------------------
CREATE TABLE public.adjuntos (
    id                  uuid        NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id     uuid        NOT NULL,
    proposito             text        NOT NULL,
    proveedor_almacenamiento    text        NOT NULL DEFAULT 'azure_blob',
    contenedor_almacenamiento   text        NOT NULL,
    clave_almacenamiento         text        NOT NULL,
    nombre_archivo_original  text        NOT NULL,
    tipo_contenido        text        NOT NULL,
    tamano_bytes          bigint      NOT NULL,
    sha256              bytea       NULL,
    estado              text        NOT NULL DEFAULT 'pendiente_carga',
    origen              text        NOT NULL DEFAULT 'manual',
    fecha_captura         timestamptz NULL,
    subido_por_usuario_id uuid        NOT NULL,
    fecha_eliminacion          timestamptz NULL,
    eliminado_por_usuario_id  uuid        NULL,
    version_fila         integer     NOT NULL DEFAULT 1,
    fecha_creacion          timestamptz NOT NULL DEFAULT now(),
    fecha_modificacion          timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_adjuntos PRIMARY KEY (id),
    CONSTRAINT uq_adjuntos__organizacion_id_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_adjuntos__contenedor_almacenamiento_clave_almacenamiento UNIQUE (contenedor_almacenamiento, clave_almacenamiento),
    CONSTRAINT fk_adjuntos__organizaciones
        FOREIGN KEY (organizacion_id) REFERENCES public.organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_adjuntos__usuarios_subido_por
        FOREIGN KEY (subido_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_adjuntos__usuarios_elim_por
        FOREIGN KEY (eliminado_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT ck_adjuntos__proposito
        CHECK (proposito IN ('evidencia', 'foto', 'documento', 'archivo_importacion', 'exportacion')),
    CONSTRAINT ck_adjuntos__proveedor_almacenamiento
        CHECK (proveedor_almacenamiento IN ('azure_blob')),
    CONSTRAINT ck_adjuntos__contenedor_almacenamiento
        CHECK (contenedor_almacenamiento ~ '^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$'),
    CONSTRAINT ck_adjuntos__clave_almacenamiento_tenant_prefix
        CHECK (length(clave_almacenamiento) <= 1024
               AND left(clave_almacenamiento, 37) = organizacion_id::text || '/'
               AND length(clave_almacenamiento) > 37),
    CONSTRAINT ck_adjuntos__nombre_archivo_original
        CHECK (length(nombre_archivo_original) BETWEEN 1 AND 255),
    CONSTRAINT ck_adjuntos__tipo_contenido
        CHECK (tipo_contenido ~ '^[a-z]+/[a-z0-9.+-]+$' AND length(tipo_contenido) <= 255),
    CONSTRAINT ck_adjuntos__tamano_bytes
        CHECK (tamano_bytes > 0 AND tamano_bytes <= 104857600),
    CONSTRAINT ck_adjuntos__sha256_length
        CHECK (sha256 IS NULL OR octet_length(sha256) = 32),
    CONSTRAINT ck_adjuntos__estado
        CHECK (estado IN ('pendiente_carga', 'disponible', 'en_cuarentena', 'rechazado', 'eliminado')),
    CONSTRAINT ck_adjuntos__sha256_when_stored
        CHECK (estado NOT IN ('disponible', 'en_cuarentena') OR sha256 IS NOT NULL),
    CONSTRAINT ck_adjuntos__origen
        CHECK (origen IN ('manual', 'importacion', 'sistema', 'externo', 'sensor')),
    CONSTRAINT ck_adjuntos__fecha_eliminacion
        CHECK ((estado = 'eliminado') = (fecha_eliminacion IS NOT NULL)),
    CONSTRAINT ck_adjuntos__elim_por
        CHECK (eliminado_por_usuario_id IS NULL OR fecha_eliminacion IS NOT NULL),
    CONSTRAINT ck_adjuntos__version_fila
        CHECK (version_fila >= 1)
);

CREATE INDEX ix_adjuntos__organizacion_id_fecha_creacion
    ON public.adjuntos (organizacion_id, fecha_creacion DESC);

CREATE INDEX ix_adjuntos__organizacion_id_sha256
    ON public.adjuntos (organizacion_id, sha256)
    WHERE sha256 IS NOT NULL;

CREATE INDEX ix_adjuntos__subido_por_usuario_id
    ON public.adjuntos (subido_por_usuario_id);

CREATE TRIGGER trg_adjuntos__actualizar
    BEFORE UPDATE ON public.adjuntos
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();

COMMENT ON TABLE public.adjuntos IS
    'Metadatos de archivos; el binario vive en Azure Blob privado bajo el prefijo del tenant (FR-022, SEC-007).';

-- ---------------------------------------------------------------------
-- lotes_importacion
-- ---------------------------------------------------------------------
CREATE TABLE public.lotes_importacion (
    id                   uuid        NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id      uuid        NOT NULL,
    tipo_entidad          text        NOT NULL,
    version_plantilla     integer     NOT NULL DEFAULT 1,
    formato_archivo          text        NOT NULL,
    adjunto_origen_id uuid        NULL,
    nombre_archivo_original   text        NOT NULL,
    sha256_archivo          bytea       NOT NULL,
    mapeo_columnas       jsonb       NOT NULL DEFAULT '{}'::jsonb,
    estado               text        NOT NULL DEFAULT 'cargado',
    total_filas           integer     NULL,
    filas_validas           integer     NULL,
    filas_con_error           integer     NULL,
    filas_confirmadas       integer     NULL,
    creado_por_usuario_id   uuid        NOT NULL,
    confirmado_lote_por_usuario_id uuid        NULL,
    fecha_confirmacion_lote         timestamptz NULL,
    fecha_reversion       timestamptz NULL,
    motivo_reversion      text        NULL,
    version_fila          integer     NOT NULL DEFAULT 1,
    fecha_creacion           timestamptz NOT NULL DEFAULT now(),
    fecha_modificacion           timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_lotes_importacion PRIMARY KEY (id),
    CONSTRAINT uq_lotes_importacion__organizacion_id_id UNIQUE (organizacion_id, id),
    CONSTRAINT fk_lotes_importacion__organizaciones
        FOREIGN KEY (organizacion_id) REFERENCES public.organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_importacion__adjuntos_origen
        FOREIGN KEY (organizacion_id, adjunto_origen_id)
        REFERENCES public.adjuntos (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_importacion__usuarios_creado_por
        FOREIGN KEY (creado_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_importacion__usuarios_conf_lote_por
        FOREIGN KEY (confirmado_lote_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT ck_lotes_importacion__tipo_entidad
        CHECK (tipo_entidad ~ '^[a-z][a-z0-9_]{1,62}$'),
    CONSTRAINT ck_lotes_importacion__version_plantilla
        CHECK (version_plantilla >= 1),
    CONSTRAINT ck_lotes_importacion__formato_archivo
        CHECK (formato_archivo IN ('csv', 'xlsx')),
    CONSTRAINT ck_lotes_importacion__nombre_archivo_original
        CHECK (length(nombre_archivo_original) BETWEEN 1 AND 255),
    CONSTRAINT ck_lotes_importacion__sha256_archivo_length
        CHECK (octet_length(sha256_archivo) = 32),
    CONSTRAINT ck_lotes_importacion__mapeo_columnas
        CHECK (jsonb_typeof(mapeo_columnas) = 'object'),
    CONSTRAINT ck_lotes_importacion__estado
        CHECK (estado IN ('cargado', 'mapeado', 'validando', 'validado', 'confirmando_lote',
                          'confirmado_lote', 'fallido', 'cancelado', 'revertido_lote')),
    CONSTRAINT ck_lotes_importacion__counts_non_negative
        CHECK (COALESCE(total_filas, 0) >= 0 AND COALESCE(filas_validas, 0) >= 0
               AND COALESCE(filas_con_error, 0) >= 0 AND COALESCE(filas_confirmadas, 0) >= 0),
    CONSTRAINT ck_lotes_importacion__counts_consistent
        CHECK (total_filas IS NULL OR filas_validas IS NULL OR filas_con_error IS NULL
               OR filas_validas + filas_con_error <= total_filas),
    CONSTRAINT ck_lotes_importacion__filas_confirmadas
        CHECK (filas_confirmadas IS NULL OR filas_validas IS NULL OR filas_confirmadas <= filas_validas),
    CONSTRAINT ck_lotes_importacion__fecha_confirmacion_lote
        CHECK (estado NOT IN ('confirmado_lote', 'revertido_lote')
               OR (fecha_confirmacion_lote IS NOT NULL AND confirmado_lote_por_usuario_id IS NOT NULL)),
    CONSTRAINT ck_lotes_importacion__rolled_back
        CHECK ((estado = 'revertido_lote') = (fecha_reversion IS NOT NULL)
               AND (estado <> 'revertido_lote' OR motivo_reversion IS NOT NULL)),
    CONSTRAINT ck_lotes_importacion__motivo_reversion_length
        CHECK (motivo_reversion IS NULL OR length(motivo_reversion) <= 1000),
    CONSTRAINT ck_lotes_importacion__version_fila
        CHECK (version_fila >= 1)
);

CREATE INDEX ix_lotes_importacion__organizacion_id_fecha_creacion
    ON public.lotes_importacion (organizacion_id, fecha_creacion DESC);

CREATE UNIQUE INDEX uq_lotes_importacion__archivo_confirmado
    ON public.lotes_importacion (organizacion_id, tipo_entidad, sha256_archivo)
    WHERE estado = 'confirmado_lote';

CREATE INDEX ix_lotes_importacion__creado_por_usuario_id
    ON public.lotes_importacion (creado_por_usuario_id);

CREATE TRIGGER trg_lotes_importacion__actualizar
    BEFORE UPDATE ON public.lotes_importacion
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();

COMMENT ON TABLE public.lotes_importacion IS
    'Lotes de importación CSV/XLSX con mapeo, validación, confirmación y rollback lógico (FR-012, FR-080, INT-001).';

-- ---------------------------------------------------------------------
-- errores_importacion
-- ---------------------------------------------------------------------
CREATE TABLE public.errores_importacion (
    id              uuid        NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id uuid        NOT NULL,
    lote_importacion_id uuid        NOT NULL,
    numero_fila      integer     NOT NULL,
    nombre_columna     text        NULL,
    severidad        text        NOT NULL DEFAULT 'error',
    codigo_error      text        NOT NULL,
    mensaje         text        NOT NULL,
    valor_crudo       text        NULL,
    fecha_creacion      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_errores_importacion PRIMARY KEY (id),
    CONSTRAINT uq_errores_importacion__organizacion_id_id UNIQUE (organizacion_id, id),
    CONSTRAINT fk_errores_importacion__lotes_importacion
        FOREIGN KEY (organizacion_id, lote_importacion_id)
        REFERENCES public.lotes_importacion (organizacion_id, id) ON DELETE CASCADE,
    CONSTRAINT ck_errores_importacion__numero_fila CHECK (numero_fila >= 1),
    CONSTRAINT ck_errores_importacion__nombre_columna
        CHECK (nombre_columna IS NULL OR length(nombre_columna) <= 255),
    CONSTRAINT ck_errores_importacion__severidad CHECK (severidad IN ('error', 'advertencia')),
    CONSTRAINT ck_errores_importacion__codigo_error CHECK (codigo_error ~ '^[a-z][a-z0-9_.]{1,62}$'),
    CONSTRAINT ck_errores_importacion__mensaje CHECK (length(mensaje) BETWEEN 1 AND 1000),
    CONSTRAINT ck_errores_importacion__valor_crudo CHECK (valor_crudo IS NULL OR length(valor_crudo) <= 1000)
);

CREATE INDEX ix_errores_importacion__lote_fila
    ON public.errores_importacion (organizacion_id, lote_importacion_id, numero_fila);

-- ---------------------------------------------------------------------
-- claves_idempotencia
-- ---------------------------------------------------------------------
CREATE TABLE public.claves_idempotencia (
    id                   uuid        NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id      uuid        NOT NULL,
    operacion            text        NOT NULL,
    clave_idempotencia      text        NOT NULL,
    hash_solicitud         bytea       NOT NULL,
    solicitado_por_usuario_id uuid        NOT NULL,
    estado               text        NOT NULL DEFAULT 'en_progreso',
    bloqueado_hasta         timestamptz NULL,
    codigo_estado_respuesta smallint    NULL,
    cuerpo_respuesta        jsonb       NULL,
    tipo_recurso        text        NULL,
    recurso_id          uuid        NULL,
    fecha_creacion           timestamptz NOT NULL DEFAULT now(),
    fecha_completado         timestamptz NULL,
    fecha_expiracion           timestamptz NOT NULL DEFAULT (now() + interval '7 days'),
    CONSTRAINT pk_claves_idempotencia PRIMARY KEY (id),
    CONSTRAINT uq_claves_idempotencia__organizacion_id_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_claves_idempotencia__org_operacion_clave
        UNIQUE (organizacion_id, operacion, clave_idempotencia),
    CONSTRAINT fk_claves_idempotencia__organizaciones
        FOREIGN KEY (organizacion_id) REFERENCES public.organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_claves_idempotencia__usuarios_solic_por
        FOREIGN KEY (solicitado_por_usuario_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT ck_claves_idempotencia__operacion
        CHECK (operacion ~ '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$' AND length(operacion) <= 128),
    CONSTRAINT ck_claves_idempotencia__clave
        CHECK (clave_idempotencia ~ '^[\x21-\x7E]{8,255}$'),
    CONSTRAINT ck_claves_idempotencia__largo_hash_solicitud
        CHECK (octet_length(hash_solicitud) = 32),
    CONSTRAINT ck_claves_idempotencia__estado
        CHECK (estado IN ('en_progreso', 'completado', 'fallido')),
    CONSTRAINT ck_claves_idempotencia__lease
        CHECK (estado <> 'en_progreso' OR bloqueado_hasta IS NOT NULL),
    CONSTRAINT ck_claves_idempotencia__codigo_estado_respuesta
        CHECK (codigo_estado_respuesta IS NULL OR codigo_estado_respuesta BETWEEN 100 AND 599),
    CONSTRAINT ck_claves_idempotencia__completed
        CHECK (estado <> 'completado' OR codigo_estado_respuesta IS NOT NULL),
    CONSTRAINT ck_claves_idempotencia__fecha_completado
        CHECK ((estado = 'en_progreso') = (fecha_completado IS NULL)),
    CONSTRAINT ck_claves_idempotencia__tipo_recurso
        CHECK (tipo_recurso IS NULL OR tipo_recurso ~ '^[a-z][a-z0-9_]{1,62}$'),
    CONSTRAINT ck_claves_idempotencia__expiry
        CHECK (fecha_expiracion > fecha_creacion)
);

CREATE INDEX ix_claves_idempotencia__fecha_expiracion
    ON public.claves_idempotencia (fecha_expiracion);

COMMENT ON TABLE public.claves_idempotencia IS
    'Claves de idempotencia por tenant y operación con la respuesta registrada (regla 7.2, NFR-010).';

-- ---------------------------------------------------------------------
-- registros_auditoria (solo inserción)
-- ---------------------------------------------------------------------
CREATE TABLE public.registros_auditoria (
    id              uuid        NOT NULL DEFAULT gen_random_uuid(),
    alcance           text        NOT NULL DEFAULT 'organizacion',
    organizacion_id uuid        NULL,
    tipo_entidad     text        NOT NULL,
    entidad_id       uuid        NULL,
    version_entidad  integer     NULL,
    accion          text        NOT NULL,
    tipo_actor      text        NOT NULL,
    usuario_actor_id   uuid        NULL,
    origen          text        NOT NULL DEFAULT 'manual',
    motivo          text        NULL,
    cambios         jsonb       NULL,
    lote_importacion_id uuid        NULL,
    id_correlacion  text        NULL,
    ip_cliente       inet        NULL,
    fecha_ocurrencia     timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_registros_auditoria PRIMARY KEY (id),
    CONSTRAINT uq_registros_auditoria__organizacion_id_id UNIQUE (organizacion_id, id),
    CONSTRAINT fk_registros_auditoria__organizaciones
        FOREIGN KEY (organizacion_id) REFERENCES public.organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_registros_auditoria__usuarios_actor
        FOREIGN KEY (usuario_actor_id) REFERENCES public.usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_registros_auditoria__lotes_importacion
        FOREIGN KEY (organizacion_id, lote_importacion_id)
        REFERENCES public.lotes_importacion (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT ck_registros_auditoria__alcance
        CHECK (alcance IN ('organizacion', 'plataforma')),
    CONSTRAINT ck_registros_auditoria__alcance_org
        CHECK ((alcance = 'organizacion') = (organizacion_id IS NOT NULL)),
    CONSTRAINT ck_registros_auditoria__import_lote_alcance
        CHECK (lote_importacion_id IS NULL OR organizacion_id IS NOT NULL),
    CONSTRAINT ck_registros_auditoria__tipo_entidad
        CHECK (tipo_entidad ~ '^[a-z][a-z0-9_]{1,62}$'),
    CONSTRAINT ck_registros_auditoria__version_entidad
        CHECK (version_entidad IS NULL OR version_entidad >= 1),
    CONSTRAINT ck_registros_auditoria__accion
        CHECK (accion ~ '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)*$' AND length(accion) <= 128),
    CONSTRAINT ck_registros_auditoria__tipo_actor
        CHECK (tipo_actor IN ('usuario', 'sistema', 'soporte', 'importacion', 'integracion')),
    CONSTRAINT ck_registros_auditoria__actor_usuario
        CHECK (tipo_actor NOT IN ('usuario', 'soporte', 'importacion') OR usuario_actor_id IS NOT NULL),
    CONSTRAINT ck_registros_auditoria__origen
        CHECK (origen IN ('manual', 'importacion', 'sistema', 'externo', 'sensor')),
    CONSTRAINT ck_registros_auditoria__motivo_requerido
        CHECK ((tipo_actor <> 'soporte' AND accion NOT IN ('anulado', 'corregido'))
               OR motivo IS NOT NULL),
    CONSTRAINT ck_registros_auditoria__motivo_length
        CHECK (motivo IS NULL OR length(motivo) <= 2000),
    CONSTRAINT ck_registros_auditoria__cambios
        CHECK (cambios IS NULL OR jsonb_typeof(cambios) = 'object'),
    CONSTRAINT ck_registros_auditoria__id_correlacion
        CHECK (id_correlacion IS NULL OR length(id_correlacion) <= 128)
);

CREATE INDEX ix_registros_auditoria__organizacion_id_entity
    ON public.registros_auditoria (organizacion_id, tipo_entidad, entidad_id, fecha_ocurrencia DESC);

CREATE INDEX ix_registros_auditoria__organizacion_id_fecha_ocurrencia
    ON public.registros_auditoria (organizacion_id, fecha_ocurrencia DESC);

CREATE INDEX ix_registros_auditoria__usuario_actor_id_fecha_ocurrencia
    ON public.registros_auditoria (usuario_actor_id, fecha_ocurrencia DESC)
    WHERE usuario_actor_id IS NOT NULL;

CREATE INDEX ix_registros_auditoria__import_lote
    ON public.registros_auditoria (organizacion_id, lote_importacion_id)
    WHERE lote_importacion_id IS NOT NULL;

CREATE TRIGGER trg_registros_auditoria__inmutable
    BEFORE UPDATE OR DELETE ON public.registros_auditoria
    FOR EACH ROW EXECUTE FUNCTION public.impedir_mutacion();

COMMENT ON TABLE public.registros_auditoria IS
    'Auditoría transversal solo-inserción de cambios críticos y accesos sensibles (SEC-004, FR-053).';
COMMENT ON COLUMN public.registros_auditoria.organizacion_id IS
    'Nulo solo para eventos de plataforma (scope = platform). Excepción documentada a la convención de tenant.';

-- Proteccion contra TRUNCATE en bitacoras inmutables del Dominio 1
CREATE TRIGGER trg_auditoria_membresias__sin_truncar
    BEFORE TRUNCATE ON public.auditoria_membresias
    FOR EACH STATEMENT EXECUTE FUNCTION public.impedir_mutacion();
CREATE TRIGGER trg_registros_auditoria__sin_truncar
    BEFORE TRUNCATE ON public.registros_auditoria
    FOR EACH STATEMENT EXECUTE FUNCTION public.impedir_mutacion();

COMMIT;
