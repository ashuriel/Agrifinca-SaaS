-- =============================================================================
-- AgriNexo / Everfield-SaaS · KAN-23
-- Script 02: Dominio 2 — Fincas, unidades productivas, cultivos, ciclos y labores (15 tablas)
-- Autor: Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)
-- Prerrequisito: 01_dominio1_identidad_multitenant.sql
-- =============================================================================

BEGIN;

SET LOCAL search_path = public;

-- =============================================================================
-- DOMINIO 2: Estructura agrícola, cultivos, ciclos y operaciones de campo (15 tablas)
-- =============================================================================



CREATE TABLE estandares_medida (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	codigo text NOT NULL UNIQUE CHECK (codigo ~ '^[a-z0-9_]+$'),
	nombre text NOT NULL CHECK (btrim(nombre) <> ''),
	dimension text NOT NULL CHECK (dimension IN ('area', 'masa', 'volumen', 'conteo')),
	numerador_factor numeric(18,4) CHECK (numerador_factor > 0 AND numerador_factor < 'Infinity'::numeric),
	denominador_factor numeric(18,4) CHECK (denominador_factor > 0 AND denominador_factor < 'Infinity'::numeric),
	CONSTRAINT ck_estandares_medida_factor_par CHECK ((numerador_factor IS NULL) = (denominador_factor IS NULL))
);

CREATE TABLE unidades_medida (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	estandar_id uuid,
	codigo text NOT NULL CHECK (codigo ~ '^[a-z0-9_]+$'),
	nombre text NOT NULL CHECK (btrim(nombre) <> ''),
	dimension text NOT NULL CHECK (dimension IN ('area', 'masa', 'volumen', 'conteo')),
	numerador_factor numeric(18,4) CHECK (numerador_factor > 0 AND numerador_factor < 'Infinity'::numeric),
	denominador_factor numeric(18,4) CHECK (denominador_factor > 0 AND denominador_factor < 'Infinity'::numeric),
	esta_activo boolean NOT NULL DEFAULT true,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, codigo),
	UNIQUE (organizacion_id, estandar_id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (estandar_id) REFERENCES estandares_medida(id),
	CONSTRAINT ck_unidades_medida_factor_par CHECK ((numerador_factor IS NULL) = (denominador_factor IS NULL)),
	CONSTRAINT ck_unidades_medida_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_unidades_medida_version CHECK (version_fila > 0)
);

CREATE INDEX ix_unidades_medida_estandar_id
	ON unidades_medida (estandar_id);

CREATE TABLE fincas (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	nombre text NOT NULL CHECK (btrim(nombre) <> ''),
	usuario_responsable_id uuid NOT NULL,
	localidad text NOT NULL CHECK (btrim(localidad) <> ''),
	valor_area numeric(18,4) CHECK (valor_area > 0 AND valor_area < 'Infinity'::numeric),
	unidad_area_id uuid,
	latitud numeric(18,4) CHECK (latitud BETWEEN -90 AND 90),
	longitud numeric(18,4) CHECK (longitud BETWEEN -180 AND 180),
	esta_activo boolean NOT NULL DEFAULT true,
	UNIQUE (organizacion_id, id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (usuario_responsable_id) REFERENCES usuarios(id),
	FOREIGN KEY (organizacion_id, unidad_area_id) REFERENCES unidades_medida(organizacion_id, id),
	CONSTRAINT ck_fincas_area_par CHECK ((valor_area IS NULL) = (unidad_area_id IS NULL)),
	CONSTRAINT ck_fincas_gps_par CHECK ((latitud IS NULL) = (longitud IS NULL)),
	CONSTRAINT ck_fincas_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_fincas_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_fincas_version CHECK (version_fila > 0)
);

CREATE INDEX ix_fincas_esta_activo_nombre
	ON fincas (organizacion_id, esta_activo, nombre);

CREATE INDEX ix_fincas_lote_importacion_id
	ON fincas (organizacion_id, lote_importacion_id);

CREATE INDEX ix_fincas_usuario_responsable_id
	ON fincas (organizacion_id, usuario_responsable_id);

CREATE INDEX ix_fincas_unidad_area_id
	ON fincas (organizacion_id, unidad_area_id);

CREATE TABLE unidades_productivas (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	finca_id uuid NOT NULL,
	unidad_padre_id uuid,
	codigo text NOT NULL CHECK (codigo ~ '^[a-z0-9_]+$'),
	nombre text NOT NULL CHECK (btrim(nombre) <> ''),
	clase_unidad text NOT NULL CHECK (clase_unidad IN ('fisica', 'logica')),
	tipo_unidad text NOT NULL CHECK (btrim(tipo_unidad) <> ''),
	valor_area numeric(18,4) CHECK (valor_area > 0 AND valor_area < 'Infinity'::numeric),
	unidad_area_id uuid,
	latitud numeric(18,4) CHECK (latitud BETWEEN -90 AND 90),
	longitud numeric(18,4) CHECK (longitud BETWEEN -180 AND 180),
	texto_geojson text,
	esta_activo boolean NOT NULL DEFAULT true,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, finca_id, codigo),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, finca_id) REFERENCES fincas(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_padre_id) REFERENCES unidades_productivas(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_area_id) REFERENCES unidades_medida(organizacion_id, id),
	CONSTRAINT ck_unidades_productivas_area_par CHECK ((valor_area IS NULL) = (unidad_area_id IS NULL)),
	CONSTRAINT ck_unidades_productivas_gps_par CHECK ((latitud IS NULL) = (longitud IS NULL)),
	CONSTRAINT ck_unidades_productivas_padre_no_mismo CHECK (unidad_padre_id <> id),
	CONSTRAINT ck_unidades_productivas_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_unidades_productivas_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_unidades_productivas_version CHECK (version_fila > 0)
);

CREATE INDEX ix_unidades_productivas_lote_importacion_id
	ON unidades_productivas (organizacion_id, lote_importacion_id);

CREATE INDEX ix_unidades_productivas_unidad_padre_id
	ON unidades_productivas (organizacion_id, unidad_padre_id);

CREATE INDEX ix_unidades_productivas_unidad_area_id
	ON unidades_productivas (organizacion_id, unidad_area_id);

CREATE TABLE cultivos (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	codigo text NOT NULL CHECK (codigo ~ '^[a-z0-9_]+$'),
	nombre text NOT NULL CHECK (btrim(nombre) <> ''),
	nombre_cientifico text,
	unidad_produccion_id uuid NOT NULL,
	esta_activo boolean NOT NULL DEFAULT true,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, codigo),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_produccion_id) REFERENCES unidades_medida(organizacion_id, id),
	CONSTRAINT ck_cultivos_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_cultivos_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_cultivos_version CHECK (version_fila > 0)
);

CREATE INDEX ix_cultivos_esta_activo_nombre
	ON cultivos (organizacion_id, esta_activo, nombre);

CREATE INDEX ix_cultivos_lote_importacion_id
	ON cultivos (organizacion_id, lote_importacion_id);

CREATE INDEX ix_cultivos_unidad_produccion_id
	ON cultivos (organizacion_id, unidad_produccion_id);

CREATE TABLE variedades_cultivo (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	cultivo_id uuid NOT NULL,
	codigo text NOT NULL CHECK (codigo ~ '^[a-z0-9_]+$'),
	nombre text NOT NULL CHECK (btrim(nombre) <> ''),
	notas text,
	esta_activo boolean NOT NULL DEFAULT true,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, cultivo_id, codigo),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, cultivo_id) REFERENCES cultivos(organizacion_id, id),
	CONSTRAINT ck_variedades_cultivo_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_variedades_cultivo_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_variedades_cultivo_version CHECK (version_fila > 0)
);

CREATE INDEX ix_variedades_cultivo_lote_importacion_id
	ON variedades_cultivo (organizacion_id, lote_importacion_id);

CREATE TABLE ciclos_produccion (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	codigo text NOT NULL CHECK (codigo ~ '^[a-z0-9_]+$'),
	nombre text NOT NULL CHECK (btrim(nombre) <> ''),
	estado text NOT NULL DEFAULT 'planificado' CHECK (estado IN ('borrador', 'planificado', 'programado', 'activo', 'en_cosecha', 'cosechado', 'suspendido', 'cerrado', 'archivado', 'cancelado')),
	usuario_estado_id uuid NOT NULL,
	motivo_estado text,
	clonado_de_ciclo_id uuid,
	fecha_inicio_prevista date,
	fecha_fin_prevista date,
	notas text,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, codigo),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (usuario_estado_id) REFERENCES usuarios(id),
	FOREIGN KEY (organizacion_id, clonado_de_ciclo_id) REFERENCES ciclos_produccion(organizacion_id, id),
	CONSTRAINT ck_ciclos_produccion_fechas_plan CHECK (fecha_fin_prevista IS NULL OR (fecha_inicio_prevista IS NOT NULL AND fecha_fin_prevista >= fecha_inicio_prevista)),
	CONSTRAINT ck_ciclos_produccion_clon_no_mismo CHECK (clonado_de_ciclo_id <> id),
	CONSTRAINT ck_ciclos_produccion_motivo_estado_no_blanco CHECK (motivo_estado IS NULL OR btrim(motivo_estado) <> ''),
	CONSTRAINT ck_ciclos_produccion_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_ciclos_produccion_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_ciclos_produccion_version CHECK (version_fila > 0)
);

CREATE INDEX ix_ciclos_produccion_estado_fecha_inicio_prevista
	ON ciclos_produccion (organizacion_id, estado, fecha_inicio_prevista);

CREATE INDEX ix_ciclos_produccion_lote_importacion_id
	ON ciclos_produccion (organizacion_id, lote_importacion_id);

CREATE INDEX ix_ciclos_produccion_usuario_estado_id
	ON ciclos_produccion (organizacion_id, usuario_estado_id);

CREATE INDEX ix_ciclos_produccion_clonado_de_ciclo_id
	ON ciclos_produccion (organizacion_id, clonado_de_ciclo_id);

CREATE TABLE unidades_ciclo (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	ciclo_produccion_id uuid NOT NULL,
	unidad_productiva_id uuid NOT NULL,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, ciclo_produccion_id, unidad_productiva_id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, ciclo_produccion_id) REFERENCES ciclos_produccion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_productiva_id) REFERENCES unidades_productivas(organizacion_id, id),
	CONSTRAINT ck_unidades_ciclo_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_unidades_ciclo_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_unidades_ciclo_version CHECK (version_fila > 0)
);

CREATE INDEX ix_unidades_ciclo_lote_importacion_id
	ON unidades_ciclo (organizacion_id, lote_importacion_id);

CREATE INDEX ix_unidades_ciclo_unidad_productiva_id
	ON unidades_ciclo (organizacion_id, unidad_productiva_id);

CREATE TABLE eventos_estado_ciclo (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'derivado_sistema',
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	ciclo_produccion_id uuid NOT NULL,
	estado_anterior text CHECK (estado_anterior IN ('borrador', 'planificado', 'programado', 'activo', 'en_cosecha', 'cosechado', 'suspendido', 'cerrado', 'archivado', 'cancelado')),
	estado_destino text NOT NULL CHECK (estado_destino IN ('borrador', 'planificado', 'programado', 'activo', 'en_cosecha', 'cosechado', 'suspendido', 'cerrado', 'archivado', 'cancelado')),
	usuario_actor_id uuid NOT NULL,
	motivo text,
	version_fila_ciclo integer NOT NULL CHECK (version_fila_ciclo > 0),
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, ciclo_produccion_id, version_fila_ciclo),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, ciclo_produccion_id) REFERENCES ciclos_produccion(organizacion_id, id),
	FOREIGN KEY (usuario_actor_id) REFERENCES usuarios(id),
	CONSTRAINT ck_eventos_estado_ciclo_cambio_estado CHECK (estado_anterior IS DISTINCT FROM estado_destino),
	CONSTRAINT ck_eventos_estado_ciclo_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo'))
);

CREATE INDEX ix_eventos_estado_ciclo_ciclo_produccion_id_creat_1
	ON eventos_estado_ciclo (organizacion_id, ciclo_produccion_id, fecha_creacion);

CREATE INDEX ix_eventos_estado_ciclo_usuario_actor_id
	ON eventos_estado_ciclo (organizacion_id, usuario_actor_id);

CREATE TABLE cultivos_unidad_ciclo (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	unidad_ciclo_id uuid NOT NULL,
	cultivo_id uuid NOT NULL,
	variedad_cultivo_id uuid,
	fecha_establecimiento date,
	metodo_establecimiento text,
	valor_area_asignada numeric(18,4) CHECK (valor_area_asignada > 0 AND valor_area_asignada < 'Infinity'::numeric),
	unidad_area_asignada_id uuid,
	fraccion_asignada numeric(18,4) CHECK (fraccion_asignada > 0 AND fraccion_asignada <= 1),
	densidad_plantas_m2 numeric(18,4) CHECK (densidad_plantas_m2 > 0 AND densidad_plantas_m2 < 'Infinity'::numeric),
	fecha_cosecha_estimada date,
	valor_rendimiento_estimado numeric(18,4) CHECK (valor_rendimiento_estimado >= 0 AND valor_rendimiento_estimado < 'Infinity'::numeric),
	unidad_rendimiento_estimado_id uuid,
	UNIQUE (organizacion_id, id),
	UNIQUE NULLS NOT DISTINCT (organizacion_id, unidad_ciclo_id, cultivo_id, variedad_cultivo_id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_ciclo_id) REFERENCES unidades_ciclo(organizacion_id, id),
	FOREIGN KEY (organizacion_id, cultivo_id) REFERENCES cultivos(organizacion_id, id),
	FOREIGN KEY (organizacion_id, variedad_cultivo_id) REFERENCES variedades_cultivo(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_area_asignada_id) REFERENCES unidades_medida(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_rendimiento_estimado_id) REFERENCES unidades_medida(organizacion_id, id),
	CONSTRAINT ck_cultivos_unidad_ciclo_allocated_area_par CHECK ((valor_area_asignada IS NULL) = (unidad_area_asignada_id IS NULL)),
	CONSTRAINT ck_cultivos_unidad_ciclo_expected_yield_par CHECK ((valor_rendimiento_estimado IS NULL) = (unidad_rendimiento_estimado_id IS NULL)),
	CONSTRAINT ck_cultivos_unidad_ciclo_cosecha_post_siembra CHECK (fecha_cosecha_estimada IS NULL OR fecha_establecimiento IS NULL OR fecha_cosecha_estimada >= fecha_establecimiento),
	CONSTRAINT ck_cultivos_unidad_ciclo_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_cultivos_unidad_ciclo_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_cultivos_unidad_ciclo_version CHECK (version_fila > 0)
);

CREATE INDEX ix_cultivos_unidad_ciclo_lote_importacion_id
	ON cultivos_unidad_ciclo (organizacion_id, lote_importacion_id);

CREATE INDEX ix_cultivos_unidad_ciclo_cultivo_id
	ON cultivos_unidad_ciclo (organizacion_id, cultivo_id);

CREATE INDEX ix_cultivos_unidad_ciclo_variedad_cultivo_id
	ON cultivos_unidad_ciclo (organizacion_id, variedad_cultivo_id);

CREATE INDEX ix_cultivos_unidad_ciclo_unidad_area_asignada_id
	ON cultivos_unidad_ciclo (organizacion_id, unidad_area_asignada_id);

CREATE INDEX ix_cultivos_unidad_ciclo_unidad_rendimiento_estimado_id
	ON cultivos_unidad_ciclo (organizacion_id, unidad_rendimiento_estimado_id);

CREATE TABLE labores_campo (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	unidad_productiva_id uuid,
	unidad_ciclo_id uuid,
	tipo_labor text NOT NULL CHECK (tipo_labor IN ('siembra', 'riego', 'fertilizacion', 'proteccion_cultivo', 'inspeccion', 'mantenimiento', 'cosecha', 'general')),
	estado text NOT NULL DEFAULT 'planificado' CHECK (estado IN ('planificado', 'en_progreso', 'completado', 'confirmado', 'cancelado')),
	usuario_actor_id uuid NOT NULL,
	fecha_inicio_planificada timestamptz,
	fecha_fin_planificada timestamptz,
	fecha_inicio_real timestamptz,
	fecha_fin_real timestamptz,
	fecha_confirmacion timestamptz,
	confirmado_por_usuario_id uuid,
	notas text,
	latitud numeric(18,4) CHECK (latitud BETWEEN -90 AND 90),
	longitud numeric(18,4) CHECK (longitud BETWEEN -180 AND 180),
	UNIQUE (organizacion_id, id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_productiva_id) REFERENCES unidades_productivas(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_ciclo_id) REFERENCES unidades_ciclo(organizacion_id, id),
	FOREIGN KEY (usuario_actor_id) REFERENCES usuarios(id),
	FOREIGN KEY (confirmado_por_usuario_id) REFERENCES usuarios(id),
	CONSTRAINT ck_labores_campo_ubicacion_xor CHECK (num_nonnulls(unidad_productiva_id, unidad_ciclo_id) = 1),
	CONSTRAINT ck_labores_campo_gps_par CHECK ((latitud IS NULL) = (longitud IS NULL)),
	CONSTRAINT ck_labores_campo_planned_periodo CHECK (fecha_fin_planificada IS NULL OR (fecha_inicio_planificada IS NOT NULL AND fecha_fin_planificada >= fecha_inicio_planificada)),
	CONSTRAINT ck_labores_campo_actual_periodo CHECK (fecha_fin_real IS NULL OR (fecha_inicio_real IS NOT NULL AND fecha_fin_real >= fecha_inicio_real)),
	CONSTRAINT ck_labores_campo_inicio_ejecucion CHECK (estado NOT IN ('en_progreso', 'completado', 'confirmado') OR fecha_inicio_real IS NOT NULL),
	CONSTRAINT ck_labores_campo_confirmacion CHECK ((estado = 'confirmado') = (fecha_confirmacion IS NOT NULL) AND (fecha_confirmacion IS NULL) = (confirmado_por_usuario_id IS NULL)),
	CONSTRAINT ck_labores_campo_confirmacion_tiempo CHECK (fecha_confirmacion IS NULL OR fecha_confirmacion >= COALESCE(fecha_fin_real, fecha_inicio_real)),
	CONSTRAINT ck_labores_campo_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_labores_campo_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_labores_campo_version CHECK (version_fila > 0)
);

CREATE INDEX ix_labores_campo_unidad_ciclo_id_fecha_inicio_planificada
	ON labores_campo (organizacion_id, unidad_ciclo_id, fecha_inicio_planificada);

CREATE INDEX ix_labores_campo_unidad_productiva_id_fecha_inicio_real
	ON labores_campo (organizacion_id, unidad_productiva_id, fecha_inicio_real);

CREATE INDEX ix_labores_campo_estado_fecha_inicio_planificada
	ON labores_campo (organizacion_id, estado, fecha_inicio_planificada);

CREATE INDEX ix_labores_campo_lote_importacion_id
	ON labores_campo (organizacion_id, lote_importacion_id);

CREATE INDEX ix_labores_campo_usuario_actor_id
	ON labores_campo (organizacion_id, usuario_actor_id);

CREATE INDEX ix_labores_campo_confirmado_por_usuario_id
	ON labores_campo (organizacion_id, confirmado_por_usuario_id);

CREATE TABLE insumos_labor (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	labor_campo_id uuid NOT NULL,
	articulo_catalogo_id uuid NOT NULL,
	cantidad numeric(18,4) NOT NULL CHECK (cantidad > 0 AND cantidad < 'Infinity'::numeric),
	unidad_medida_id uuid NOT NULL,
	movimiento_inventario_id uuid,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, movimiento_inventario_id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, labor_campo_id) REFERENCES labores_campo(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_medida_id) REFERENCES unidades_medida(organizacion_id, id),
	CONSTRAINT ck_insumos_labor_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_insumos_labor_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_insumos_labor_version CHECK (version_fila > 0)
);

CREATE INDEX ix_insumos_labor_lote_importacion_id
	ON insumos_labor (organizacion_id, lote_importacion_id);

CREATE INDEX ix_insumos_labor_labor_campo_id
	ON insumos_labor (organizacion_id, labor_campo_id);

CREATE INDEX ix_insumos_labor_articulo_catalogo_id
	ON insumos_labor (organizacion_id, articulo_catalogo_id);

CREATE INDEX ix_insumos_labor_unidad_medida_id
	ON insumos_labor (organizacion_id, unidad_medida_id);

CREATE TABLE mano_obra_labor (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	labor_campo_id uuid NOT NULL,
	usuario_trabajador_id uuid,
	nombre_participante text,
	cantidad_trabajadores integer NOT NULL DEFAULT 1 CHECK (cantidad_trabajadores > 0),
	horas_persona numeric(18,4) CHECK (horas_persona >= 0 AND horas_persona < 'Infinity'::numeric),
	monto_jornal_diario numeric(18,4) CHECK (monto_jornal_diario >= 0 AND monto_jornal_diario < 'Infinity'::numeric),
	monto_costo_mano_obra numeric(18,4) CHECK (monto_costo_mano_obra >= 0 AND monto_costo_mano_obra < 'Infinity'::numeric),
	codigo_moneda text CHECK (codigo_moneda ~ '^[A-Z]{3}$'),
	UNIQUE (organizacion_id, id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, labor_campo_id) REFERENCES labores_campo(organizacion_id, id),
	FOREIGN KEY (usuario_trabajador_id) REFERENCES usuarios(id),
	CONSTRAINT ck_mano_obra_labor_identidad_trabajador CHECK ((usuario_trabajador_id IS NOT NULL AND cantidad_trabajadores = 1) OR (usuario_trabajador_id IS NULL AND nombre_participante IS NOT NULL AND btrim(nombre_participante) <> '')),
	CONSTRAINT ck_mano_obra_labor_moneda_montos CHECK ((codigo_moneda IS NOT NULL) = (num_nonnulls(monto_jornal_diario, monto_costo_mano_obra) > 0)),
	CONSTRAINT ck_mano_obra_labor_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_mano_obra_labor_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_mano_obra_labor_version CHECK (version_fila > 0)
);

CREATE INDEX ix_mano_obra_labor_lote_importacion_id
	ON mano_obra_labor (organizacion_id, lote_importacion_id);

CREATE INDEX ix_mano_obra_labor_labor_campo_id
	ON mano_obra_labor (organizacion_id, labor_campo_id);

CREATE INDEX ix_mano_obra_labor_usuario_trabajador_id
	ON mano_obra_labor (organizacion_id, usuario_trabajador_id);

CREATE TABLE incidencias_operativas (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	lote_importacion_id uuid,
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	unidad_productiva_id uuid,
	unidad_ciclo_id uuid,
	tipo_incidencia text NOT NULL CHECK (tipo_incidencia IN ('plaga', 'enfermedad', 'desviacion_operativa', 'evento_adverso', 'otro')),
	fenomeno text,
	fecha_ocurrencia timestamptz NOT NULL,
	fecha_fin timestamptz,
	usuario_autor_id uuid NOT NULL,
	descripcion text NOT NULL CHECK (btrim(descripcion) <> ''),
	latitud numeric(18,4) CHECK (latitud BETWEEN -90 AND 90),
	longitud numeric(18,4) CHECK (longitud BETWEEN -180 AND 180),
	UNIQUE (organizacion_id, id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_productiva_id) REFERENCES unidades_productivas(organizacion_id, id),
	FOREIGN KEY (organizacion_id, unidad_ciclo_id) REFERENCES unidades_ciclo(organizacion_id, id),
	FOREIGN KEY (usuario_autor_id) REFERENCES usuarios(id),
	CONSTRAINT ck_incidencias_operativas_ubicacion_xor CHECK (num_nonnulls(unidad_productiva_id, unidad_ciclo_id) = 1),
	CONSTRAINT ck_incidencias_operativas_gps_par CHECK ((latitud IS NULL) = (longitud IS NULL)),
	CONSTRAINT ck_incidencias_operativas_incidencia_periodo CHECK (fecha_fin IS NULL OR (fecha_ocurrencia IS NOT NULL AND fecha_fin >= fecha_ocurrencia)),
	CONSTRAINT ck_incidencias_operativas_fenomeno_adverso CHECK (tipo_incidencia <> 'evento_adverso' OR (fenomeno IS NOT NULL AND btrim(fenomeno) <> '')),
	CONSTRAINT ck_incidencias_operativas_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_incidencias_operativas_import_origin CHECK (lote_importacion_id IS NULL OR origen_datos = 'importado'),
	CONSTRAINT ck_incidencias_operativas_version CHECK (version_fila > 0)
);

CREATE INDEX ix_incidencias_operativas_unidad_ciclo_id_fecha_ocurrencia
	ON incidencias_operativas (organizacion_id, unidad_ciclo_id, fecha_ocurrencia);

CREATE INDEX ix_inc_op_unidad_productiva_id_fecha_ocurrencia
	ON incidencias_operativas (organizacion_id, unidad_productiva_id, fecha_ocurrencia);

CREATE INDEX ix_incidencias_operativas_tipo_incidencia_fecha_ocurrencia
	ON incidencias_operativas (organizacion_id, tipo_incidencia, fecha_ocurrencia);

CREATE INDEX ix_incidencias_operativas_lote_importacion_id
	ON incidencias_operativas (organizacion_id, lote_importacion_id);

CREATE INDEX ix_incidencias_operativas_usuario_autor_id
	ON incidencias_operativas (organizacion_id, usuario_autor_id);

CREATE TABLE evidencias_operacion (
	id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
	organizacion_id uuid NOT NULL,
	origen_datos text NOT NULL DEFAULT 'manual',
	fecha_creacion timestamptz NOT NULL DEFAULT now(),
	fecha_modificacion timestamptz NOT NULL DEFAULT now(),
	version_fila integer NOT NULL DEFAULT 1,
	labor_campo_id uuid,
	incidencia_operativa_id uuid,
	adjunto_id uuid NOT NULL,
	vinculado_por_usuario_id uuid NOT NULL,
	UNIQUE (organizacion_id, id),
	UNIQUE (organizacion_id, labor_campo_id, adjunto_id),
	UNIQUE (organizacion_id, incidencia_operativa_id, adjunto_id),
	FOREIGN KEY (organizacion_id) REFERENCES organizaciones(id),
	FOREIGN KEY (organizacion_id, labor_campo_id) REFERENCES labores_campo(organizacion_id, id),
	FOREIGN KEY (organizacion_id, incidencia_operativa_id) REFERENCES incidencias_operativas(organizacion_id, id),
	FOREIGN KEY (organizacion_id, adjunto_id) REFERENCES adjuntos(organizacion_id, id),
	FOREIGN KEY (vinculado_por_usuario_id) REFERENCES usuarios(id),
	CONSTRAINT ck_evidencias_operacion_propietario_xor CHECK (num_nonnulls(labor_campo_id, incidencia_operativa_id) = 1),
	CONSTRAINT ck_evidencias_operacion_origen CHECK (origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')),
	CONSTRAINT ck_evidencias_operacion_version CHECK (version_fila > 0)
);

CREATE INDEX ix_operacion_adjunto_evidencia_id
	ON evidencias_operacion (organizacion_id, adjunto_id);

CREATE INDEX ix_evidencias_operacion_vinculado_por_usuario_id
	ON evidencias_operacion (organizacion_id, vinculado_por_usuario_id);



CREATE FUNCTION aprovisionar_unidades_estandar(organizacion_objetivo_id uuid)
RETURNS void
LANGUAGE sql
SET search_path = public, pg_temp
AS $$
	INSERT INTO unidades_medida
		(organizacion_id, estandar_id, codigo, nombre, dimension,
		 numerador_factor, denominador_factor, origen_datos)
	SELECT organizacion_objetivo_id, id, codigo, nombre, dimension,
	       numerador_factor, denominador_factor, 'derivado_sistema'
	FROM estandares_medida
	ORDER BY codigo
	ON CONFLICT (organizacion_id, estandar_id) DO NOTHING;
$$;


CREATE FUNCTION preparar_cambio_estado_ciclo()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
	requiere_motivo boolean;
BEGIN
	IF OLD.estado IS NOT DISTINCT FROM NEW.estado THEN
		RETURN NEW;
	END IF;

	requiere_motivo := NEW.estado IN ('suspendido', 'cancelado')
		OR (OLD.estado = 'cerrado' AND NEW.estado = 'activo');

	IF NOT requiere_motivo AND NEW.motivo_estado IS NOT DISTINCT FROM OLD.motivo_estado THEN
		NEW.motivo_estado := NULL;
	ELSIF requiere_motivo
		AND OLD.motivo_estado IS NOT NULL
		AND NEW.motivo_estado IS NOT DISTINCT FROM OLD.motivo_estado THEN
		RAISE EXCEPTION 'La transición de % a % exige un motivo nuevo explícito', OLD.estado, NEW.estado
			USING ERRCODE = '23514';
	END IF;

	RETURN NEW;
END;
$$;

CREATE TRIGGER trg_ciclos_produccion__preparar_estado
	BEFORE UPDATE OF estado ON public.ciclos_produccion
	FOR EACH ROW
	EXECUTE FUNCTION public.preparar_cambio_estado_ciclo();

CREATE FUNCTION registrar_estado_ciclo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
	estado_previo_var text;
	transicion_permitida boolean;
	actor_efectivo_id uuid;
BEGIN
	IF TG_OP = 'INSERT' THEN
		IF NEW.origen_datos <> 'importado' AND NEW.estado NOT IN ('borrador', 'planificado') THEN
			RAISE EXCEPTION 'El ciclo debe iniciar en borrador o planificado' USING ERRCODE = '23514';
		END IF;
	ELSE
		IF OLD.estado = NEW.estado THEN
			RETURN NEW;
		END IF;

		estado_previo_var := OLD.estado;
		transicion_permitida := CASE estado_previo_var
			WHEN 'borrador' THEN NEW.estado IN ('planificado', 'cancelado')
			WHEN 'planificado' THEN NEW.estado IN ('borrador', 'programado', 'activo', 'cancelado')
			WHEN 'programado' THEN NEW.estado IN ('planificado', 'activo', 'cancelado')
			WHEN 'activo' THEN NEW.estado IN ('en_cosecha', 'cosechado', 'suspendido', 'cerrado', 'cancelado')
			WHEN 'en_cosecha' THEN NEW.estado IN ('cosechado', 'suspendido', 'cancelado')
			WHEN 'cosechado' THEN NEW.estado = 'cerrado'
			WHEN 'suspendido' THEN NEW.estado IN ('activo', 'en_cosecha', 'cancelado')
			WHEN 'cerrado' THEN NEW.estado IN ('archivado', 'activo')
			ELSE false
		END;
		IF NOT transicion_permitida THEN
			RAISE EXCEPTION 'Transición de ciclo inválida (% a %)', estado_previo_var, NEW.estado
				USING ERRCODE = '23514';
		END IF;
	END IF;

	IF (NEW.estado IN ('suspendido', 'cancelado')
		OR (estado_previo_var = 'cerrado' AND NEW.estado = 'activo'))
		AND NULLIF(btrim(NEW.motivo_estado), '') IS NULL THEN
		RAISE EXCEPTION 'La transición exige un motivo' USING ERRCODE = '23514';
	END IF;

	actor_efectivo_id := COALESCE(
		NULLIF(current_setting('app.usuario_id', true), '')::uuid,
		NEW.usuario_estado_id
	);

	INSERT INTO public.eventos_estado_ciclo
		(organizacion_id, ciclo_produccion_id, estado_anterior, estado_destino,
		 usuario_actor_id, motivo, version_fila_ciclo)
	VALUES
		(NEW.organizacion_id, NEW.id, estado_previo_var, NEW.estado,
		 actor_efectivo_id, NEW.motivo_estado, NEW.version_fila);
	RETURN NEW;
END;
$$;

CREATE TRIGGER ciclos_produccion_registrar_estado
	AFTER INSERT OR UPDATE OF estado ON ciclos_produccion
	FOR EACH ROW
	EXECUTE FUNCTION registrar_estado_ciclo();

-- Triggers de concurrencia (actualizar_fila) e inmutabilidad del Dominio 2
CREATE TRIGGER trg_eventos_estado_ciclo__inmutable
    BEFORE UPDATE OR DELETE ON public.eventos_estado_ciclo
    FOR EACH ROW EXECUTE FUNCTION public.impedir_mutacion();
CREATE TRIGGER trg_eventos_estado_ciclo__sin_truncar
    BEFORE TRUNCATE ON public.eventos_estado_ciclo
    FOR EACH STATEMENT EXECUTE FUNCTION public.impedir_mutacion();
CREATE TRIGGER trg_unidades_medida__actualizar
    BEFORE UPDATE ON public.unidades_medida
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_fincas__actualizar
    BEFORE UPDATE ON public.fincas
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_unidades_productivas__actualizar
    BEFORE UPDATE ON public.unidades_productivas
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_cultivos__actualizar
    BEFORE UPDATE ON public.cultivos
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_variedades_cultivo__actualizar
    BEFORE UPDATE ON public.variedades_cultivo
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_ciclos_produccion__actualizar
    BEFORE UPDATE ON public.ciclos_produccion
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_unidades_ciclo__actualizar
    BEFORE UPDATE ON public.unidades_ciclo
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_cultivos_unidad_ciclo__actualizar
    BEFORE UPDATE ON public.cultivos_unidad_ciclo
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_labores_campo__actualizar
    BEFORE UPDATE ON public.labores_campo
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_insumos_labor__actualizar
    BEFORE UPDATE ON public.insumos_labor
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_mano_obra_labor__actualizar
    BEFORE UPDATE ON public.mano_obra_labor
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_incidencias_operativas__actualizar
    BEFORE UPDATE ON public.incidencias_operativas
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_evidencias_operacion__actualizar
    BEFORE UPDATE ON public.evidencias_operacion
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();

COMMIT;
