-- =============================================================================
-- AgriNexo / Everfield-SaaS · KAN-23
-- Script 03: Dominio 3 — Cosecha, inventario inmutable, costos y ventas (11 tablas)
-- Autor: Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)
-- Prerrequisito: 01_dominio1_identidad_multitenant.sql y 02_dominio2_fincas_ciclos_operaciones.sql
-- =============================================================================

BEGIN;

SET LOCAL search_path = public;

-- =============================================================================
-- DOMINIO 3: Cosecha, inventario inmutable, costos operativos y ventas (11 tablas)
-- =============================================================================

-- =============================================================================
-- AgriNexo / Everfield-SaaS · KAN-23 · Dominio 3
-- Motor: PostgreSQL 17 (Neon) | ORM: EF Core 10 + Npgsql 10
-- Dominio: Cosecha, Inventario, Costos Operativos, Compradores, Ventas y Vistas
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. ubicaciones_inventario
-- -----------------------------------------------------------------------------
CREATE TABLE ubicaciones_inventario (
    id                   uuid          NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id      uuid          NOT NULL,
    finca_id              uuid          NULL,
    codigo                 varchar(40)   NOT NULL,
    nombre                 varchar(150)  NOT NULL,
    tipo_ubicacion        varchar(32)   NOT NULL DEFAULT 'almacen',
    direccion_referencia text          NULL,
    es_predeterminada           boolean       NOT NULL DEFAULT false,
    esta_activo            boolean       NOT NULL DEFAULT true,
    origen_datos          varchar(20)   NOT NULL DEFAULT 'manual',
    version_fila          integer       NOT NULL DEFAULT 1,
    creado_por_usuario_id   uuid          NOT NULL,
    modificado_por_usuario_id   uuid          NULL,
    fecha_creacion           timestamptz   NOT NULL DEFAULT now(),
    fecha_modificacion           timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT pk_ubicaciones_inventario PRIMARY KEY (id),
    CONSTRAINT uq_ubicaciones_inventario_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_ubicaciones_inventario_org_codigo UNIQUE (organizacion_id, codigo),

    CONSTRAINT fk_ubicaciones_inventario_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_ubicaciones_inventario_finca
        FOREIGN KEY (organizacion_id, finca_id)
        REFERENCES fincas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_ubicaciones_inventario_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_ubicaciones_inventario_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_ubicaciones_inventario_codigo_no_vacio CHECK (length(trim(codigo)) > 0),
    CONSTRAINT ck_ubicaciones_inventario_nombre_no_vacio CHECK (length(trim(nombre)) > 0),
    CONSTRAINT ck_ubicaciones_inventario_tipo CHECK (
        tipo_ubicacion IN (
            'almacen', 'galpon_almacen', 'cuarto_frio',
            'empacadora', 'acopio_campo', 'vehiculo', 'otro'
        )
    ),
    CONSTRAINT ck_ubicaciones_inventario_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_ubicaciones_inventario_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 2. articulos_catalogo
-- -----------------------------------------------------------------------------
CREATE TABLE articulos_catalogo (
    id                  uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id     uuid           NOT NULL,
    sku                 varchar(64)    NOT NULL,
    nombre                varchar(180)   NOT NULL,
    descripcion         text           NULL,
    tipo_articulo           varchar(24)    NOT NULL,
    categoria            varchar(64)    NOT NULL,
    unidad_predeterminada_id     uuid           NOT NULL,
    cultivo_id             uuid           NULL,
    variedad_cultivo_id     uuid           NULL,
    ubicacion_predeterminada_id uuid           NULL,
    controla_lotes         boolean        NOT NULL DEFAULT false,
    controla_vencimiento   boolean        NOT NULL DEFAULT false,
    umbral_stock_minimo numeric(18,4)  NULL,
    costo_unitario_referencia numeric(18,4)  NULL,
    codigo_moneda       char(3)        NOT NULL DEFAULT 'DOP',
    esta_activo           boolean        NOT NULL DEFAULT true,
    origen_datos         varchar(20)    NOT NULL DEFAULT 'manual',
    version_fila         integer        NOT NULL DEFAULT 1,
    creado_por_usuario_id  uuid           NOT NULL,
    modificado_por_usuario_id  uuid           NULL,
    fecha_creacion          timestamptz    NOT NULL DEFAULT now(),
    fecha_modificacion          timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_articulos_catalogo PRIMARY KEY (id),
    CONSTRAINT uq_articulos_catalogo_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_articulos_catalogo_org_sku UNIQUE (organizacion_id, sku),

    CONSTRAINT fk_articulos_catalogo_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_articulos_catalogo_unidad_predet
        FOREIGN KEY (organizacion_id, unidad_predeterminada_id)
        REFERENCES public.unidades_medida (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_articulos_catalogo_cultivo
        FOREIGN KEY (organizacion_id, cultivo_id)
        REFERENCES cultivos (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_articulos_catalogo_cultivo_variedad
        FOREIGN KEY (organizacion_id, variedad_cultivo_id)
        REFERENCES variedades_cultivo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_articulos_catalogo_ubicacion_predet
        FOREIGN KEY (organizacion_id, ubicacion_predeterminada_id)
        REFERENCES ubicaciones_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_articulos_catalogo_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_articulos_catalogo_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_articulos_catalogo_sku_no_vacio CHECK (length(trim(sku)) > 0),
    CONSTRAINT ck_articulos_catalogo_nombre_no_vacio CHECK (length(trim(nombre)) > 0),
    CONSTRAINT ck_articulos_catalogo_categoria_no_vacio CHECK (length(trim(categoria)) > 0),
    CONSTRAINT ck_articulos_catalogo_tipo CHECK (
        tipo_articulo IN ('insumo', 'producto_agricola', 'doble_proposito')
    ),
    CONSTRAINT ck_articulos_catalogo_variedad_requires_cultivo CHECK (
        variedad_cultivo_id IS NULL OR cultivo_id IS NOT NULL
    ),
    CONSTRAINT ck_articulos_catalogo_min_stock CHECK (
        umbral_stock_minimo IS NULL OR umbral_stock_minimo >= 0
    ),
    CONSTRAINT ck_articulos_catalogo_ref_costo CHECK (
        costo_unitario_referencia IS NULL OR costo_unitario_referencia >= 0
    ),
    CONSTRAINT ck_articulos_catalogo_moneda CHECK (codigo_moneda ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_articulos_catalogo_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_articulos_catalogo_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 3. cosechas
-- -----------------------------------------------------------------------------
CREATE TABLE cosechas (
    id                      uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id         uuid           NOT NULL,
    finca_id                 uuid           NOT NULL,
    ciclo_produccion_id     uuid           NOT NULL,
    unidad_productiva_id      uuid           NULL,
    cultivo_unidad_ciclo_id      uuid           NULL,
    labor_campo_id       uuid           NULL,
    codigo_cosecha            varchar(40)    NOT NULL,
    tipo_cosecha            varchar(16)    NOT NULL DEFAULT 'parcial',
    estado                  varchar(24)    NOT NULL DEFAULT 'borrador',
    fecha_cosecha            timestamptz    NOT NULL,
    cantidad_total_reportada numeric(18,4)  NOT NULL,
    unidad_medida_id      uuid           NOT NULL,
    usuario_responsable_id     uuid           NOT NULL,
    notas                   text           NULL,
    adjunto_evidencia_id  uuid           NULL,
    fecha_confirmacion            timestamptz    NULL,
    confirmado_por_usuario_id    uuid           NULL,
    fecha_anulacion               timestamptz    NULL,
    anulado_por_usuario_id       uuid           NULL,
    motivo_anulacion             text           NULL,
    clave_idempotencia_id      uuid           NULL,
    origen_datos             varchar(20)    NOT NULL DEFAULT 'manual',
    version_fila             integer        NOT NULL DEFAULT 1,
    creado_por_usuario_id      uuid           NOT NULL,
    modificado_por_usuario_id      uuid           NULL,
    fecha_creacion              timestamptz    NOT NULL DEFAULT now(),
    fecha_modificacion              timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_cosechas PRIMARY KEY (id),
    CONSTRAINT uq_cosechas_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_cosechas_org_codigo UNIQUE (organizacion_id, codigo_cosecha),

    CONSTRAINT fk_cosechas_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_finca
        FOREIGN KEY (organizacion_id, finca_id)
        REFERENCES fincas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_production_ciclo
        FOREIGN KEY (organizacion_id, ciclo_produccion_id)
        REFERENCES ciclos_produccion (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_productive_unidad
        FOREIGN KEY (organizacion_id, unidad_productiva_id)
        REFERENCES unidades_productivas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_ciclo_unidad_cultivo
        FOREIGN KEY (organizacion_id, cultivo_unidad_ciclo_id)
        REFERENCES cultivos_unidad_ciclo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_field_labor
        FOREIGN KEY (organizacion_id, labor_campo_id)
        REFERENCES labores_campo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_unidad_of_medida
        FOREIGN KEY (organizacion_id, unidad_medida_id)
        REFERENCES public.unidades_medida (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_responsable_usuario
        FOREIGN KEY (usuario_responsable_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_evidencia_adjunto
        FOREIGN KEY (organizacion_id, adjunto_evidencia_id)
        REFERENCES adjuntos (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_confirmacion_por
        FOREIGN KEY (confirmado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_anul_por
        FOREIGN KEY (anulado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_clave_idempotencia
        FOREIGN KEY (organizacion_id, clave_idempotencia_id)
        REFERENCES claves_idempotencia (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_cosechas_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_cosechas_codigo_no_vacio CHECK (length(trim(codigo_cosecha)) > 0),
    CONSTRAINT ck_cosechas_tipo CHECK (tipo_cosecha IN ('parcial', 'final')),
    CONSTRAINT ck_cosechas_estado CHECK (
        estado IN ('borrador', 'pendiente_aprobacion', 'confirmado', 'anulado')
    ),
    CONSTRAINT ck_cosechas_reported_cant_pos CHECK (cantidad_total_reportada > 0),
    CONSTRAINT ck_cosechas_campos_conf CHECK (
        estado <> 'confirmado'
        OR (fecha_confirmacion IS NOT NULL AND confirmado_por_usuario_id IS NOT NULL)
    ),
    CONSTRAINT ck_cosechas_voided_fields CHECK (
        estado <> 'anulado'
        OR (
            fecha_anulacion IS NOT NULL
            AND anulado_por_usuario_id IS NOT NULL
            AND length(trim(COALESCE(motivo_anulacion, ''))) > 0
        )
    ),
    CONSTRAINT ck_cosechas_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_cosechas_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 4. lotes_cosecha
-- Nota: la FK hacia movimientos_inventario se agrega inmediatamente después de
-- crear movimientos_inventario para resolver limpiamente la referencia mutua.
-- -----------------------------------------------------------------------------
CREATE TABLE lotes_cosecha (
    id                       uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id          uuid           NOT NULL,
    cosecha_id               uuid           NOT NULL,
    articulo_catalogo_id          uuid           NOT NULL,
    ubicacion_destino_id       uuid           NOT NULL,
    codigo_lote                 varchar(64)    NOT NULL,
    grado_calidad            varchar(40)    NOT NULL DEFAULT 'standard',
    clasificacion_calibre      varchar(40)    NULL,
    clasificacion_condicion varchar(40)    NULL,
    unidad_medida_id       uuid           NOT NULL,
    factor_conversion_unidad   numeric(18,6)  NOT NULL DEFAULT 1.000000,
    cantidad_producida        numeric(18,4)  NOT NULL,
    cantidad_comercializable      numeric(18,4)  NOT NULL,
    cantidad_rechazada        numeric(18,4)  NOT NULL DEFAULT 0,
    cantidad_merma       numeric(18,4)  NOT NULL DEFAULT 0,
    motivo_merma              varchar(120)   NULL,
    disposicion_merma         varchar(64)    NULL,
    fecha_vencimiento          date           NULL,
    movimiento_inventario_id    uuid           NULL,
    notas                    text           NULL,
    origen_datos              varchar(20)    NOT NULL DEFAULT 'manual',
    version_fila              integer        NOT NULL DEFAULT 1,
    creado_por_usuario_id       uuid           NOT NULL,
    modificado_por_usuario_id       uuid           NULL,
    fecha_creacion               timestamptz    NOT NULL DEFAULT now(),
    fecha_modificacion               timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_lotes_cosecha PRIMARY KEY (id),
    CONSTRAINT uq_lotes_cosecha_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_lotes_cosecha_org_codigo_lote UNIQUE (organizacion_id, codigo_lote),

    CONSTRAINT fk_lotes_cosecha_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_cosecha_harvest
        FOREIGN KEY (organizacion_id, cosecha_id)
        REFERENCES cosechas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_cosecha_catalog_articulo
        FOREIGN KEY (organizacion_id, articulo_catalogo_id)
        REFERENCES articulos_catalogo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_cosecha_ubicacion_destino
        FOREIGN KEY (organizacion_id, ubicacion_destino_id)
        REFERENCES ubicaciones_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_cosecha_unidad_of_medida
        FOREIGN KEY (organizacion_id, unidad_medida_id)
        REFERENCES public.unidades_medida (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_cosecha_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_lotes_cosecha_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_lotes_cosecha_codigo_lote_no_vacio CHECK (length(trim(codigo_lote)) > 0),
    CONSTRAINT ck_lotes_cosecha_grado_no_vacio CHECK (length(trim(grado_calidad)) > 0),
    CONSTRAINT ck_lotes_cosecha_conv_factor_pos CHECK (factor_conversion_unidad > 0),
    CONSTRAINT ck_lotes_cosecha_produced_pos CHECK (cantidad_producida > 0),
    CONSTRAINT ck_lotes_cosecha_marketable_no_neg CHECK (cantidad_comercializable >= 0),
    CONSTRAINT ck_lotes_cosecha_rejected_no_neg CHECK (cantidad_rechazada >= 0),
    CONSTRAINT ck_lotes_cosecha_shrinkage_no_neg CHECK (cantidad_merma >= 0),
    CONSTRAINT ck_lotes_cosecha_cantidad_saldo CHECK (
        cantidad_comercializable + cantidad_rechazada + cantidad_merma = cantidad_producida
    ),
    CONSTRAINT ck_lotes_cosecha_motivo_merma_requerido CHECK (
        (cantidad_rechazada = 0 AND cantidad_merma = 0)
        OR (motivo_merma IS NOT NULL AND length(trim(motivo_merma)) > 0)
    ),
    CONSTRAINT ck_lotes_cosecha_disposicion_merma CHECK (
        disposicion_merma IS NULL
        OR disposicion_merma IN (
            'descartado', 'compost', 'alimento_animal',
            'reprocesado', 'autoconsumo', 'otro'
        )
    ),
    CONSTRAINT ck_lotes_cosecha_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_lotes_cosecha_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 5. saldos_inventario
-- -----------------------------------------------------------------------------
CREATE TABLE saldos_inventario (
    id                  uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id     uuid           NOT NULL,
    articulo_catalogo_id     uuid           NOT NULL,
    ubicacion_id         uuid           NOT NULL,
    lote_cosecha_id      uuid           NULL,
    codigo_lote_proveedor   varchar(64)    NULL,
    nombre_proveedor       varchar(150)   NULL,
    fecha_vencimiento     date           NULL,
    unidad_medida_id  uuid           NOT NULL,
    cantidad_existencia    numeric(18,4)  NOT NULL DEFAULT 0,
    cantidad_reservada   numeric(18,4)  NOT NULL DEFAULT 0,
    cantidad_bloqueada    numeric(18,4)  NOT NULL DEFAULT 0,
    cantidad_disponible  numeric(18,4)  GENERATED ALWAYS AS (
        cantidad_existencia - cantidad_reservada - cantidad_bloqueada
    ) STORED,
    umbral_stock_minimo numeric(18,4)  NULL,
    costo_unitario_promedio   numeric(18,4)  NULL,
    codigo_moneda       char(3)        NOT NULL DEFAULT 'DOP',
    fecha_ultimo_movimiento    timestamptz    NULL,
    origen_datos         varchar(20)    NOT NULL DEFAULT 'derivado_sistema',
    version_fila         integer        NOT NULL DEFAULT 1,
    fecha_creacion          timestamptz    NOT NULL DEFAULT now(),
    fecha_modificacion          timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_saldos_inventario PRIMARY KEY (id),
    CONSTRAINT uq_saldos_inventario_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_saldos_inventario_bucket UNIQUE NULLS NOT DISTINCT (
        organizacion_id, articulo_catalogo_id, ubicacion_id, lote_cosecha_id, codigo_lote_proveedor
    ),

    CONSTRAINT fk_saldos_inventario_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_saldos_inventario_catalog_articulo
        FOREIGN KEY (organizacion_id, articulo_catalogo_id)
        REFERENCES articulos_catalogo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_saldos_inventario_ubicacion
        FOREIGN KEY (organizacion_id, ubicacion_id)
        REFERENCES ubicaciones_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_saldos_inventario_harvest_lote
        FOREIGN KEY (organizacion_id, lote_cosecha_id)
        REFERENCES lotes_cosecha (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_saldos_inventario_unidad_of_medida
        FOREIGN KEY (organizacion_id, unidad_medida_id)
        REFERENCES public.unidades_medida (organizacion_id, id) ON DELETE RESTRICT,

    CONSTRAINT ck_saldos_inventario_supplier_lote_no_vacio CHECK (
        codigo_lote_proveedor IS NULL OR length(trim(codigo_lote_proveedor)) > 0
    ),
    CONSTRAINT ck_saldos_inventario_existencia_no_neg CHECK (cantidad_existencia >= 0),
    CONSTRAINT ck_saldos_inventario_reserved_no_neg CHECK (cantidad_reservada >= 0),
    CONSTRAINT ck_saldos_inventario_blocked_no_neg CHECK (cantidad_bloqueada >= 0),
    CONSTRAINT ck_saldos_inventario_res_le_exist CHECK (
        cantidad_reservada <= cantidad_existencia
    ),
    CONSTRAINT ck_saldos_inventario_comp_le_exist CHECK (
        cantidad_reservada + cantidad_bloqueada <= cantidad_existencia
    ),
    CONSTRAINT ck_saldos_inventario_min_stock CHECK (
        umbral_stock_minimo IS NULL OR umbral_stock_minimo >= 0
    ),
    CONSTRAINT ck_saldos_inventario_avg_costo CHECK (
        costo_unitario_promedio IS NULL OR costo_unitario_promedio >= 0
    ),
    CONSTRAINT ck_saldos_inventario_moneda CHECK (codigo_moneda ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_saldos_inventario_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_saldos_inventario_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 6. movimientos_inventario (ledger inmutable / append-only)
-- -----------------------------------------------------------------------------
CREATE TABLE movimientos_inventario (
    id                      uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id         uuid           NOT NULL,
    saldo_inventario_id    uuid           NOT NULL,
    articulo_catalogo_id         uuid           NOT NULL,
    ubicacion_id             uuid           NOT NULL,
    lote_cosecha_id          uuid           NULL,
    tipo_movimiento           varchar(24)    NOT NULL,
    cantidad                numeric(18,4)  NOT NULL,
    variacion_cantidad          numeric(18,4)  NOT NULL,
    unidad_medida_id      uuid           NOT NULL,
    saldo_anterior          numeric(18,4)  NOT NULL,
    saldo_posterior           numeric(18,4)  NOT NULL,
    costo_unitario               numeric(18,4)  NULL,
    costo_total              numeric(18,4)  NULL,
    codigo_moneda           char(3)        NOT NULL DEFAULT 'DOP',
    tipo_origen             varchar(32)    NOT NULL,
    origen_id               uuid           NULL,
    grupo_transferencia_id       uuid           NULL,
    reversion_de_movimiento_id uuid           NULL,
    motivo                  text           NOT NULL,
    clave_idempotencia         varchar(128)   NOT NULL,
    clave_idempotencia_id      uuid           NULL,
    fecha_ocurrencia             timestamptz    NOT NULL,
    ejecutado_por_usuario_id    uuid           NOT NULL,
    origen_datos             varchar(20)    NOT NULL DEFAULT 'derivado_sistema',
    version_fila             integer        NOT NULL DEFAULT 1,
    fecha_creacion              timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_movimientos_inventario PRIMARY KEY (id),
    CONSTRAINT uq_movimientos_inventario_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_movimientos_inventario_org_idempotencia UNIQUE (organizacion_id, clave_idempotencia),

    CONSTRAINT fk_movimientos_inventario_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_saldo
        FOREIGN KEY (organizacion_id, saldo_inventario_id)
        REFERENCES saldos_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_catalog_articulo
        FOREIGN KEY (organizacion_id, articulo_catalogo_id)
        REFERENCES articulos_catalogo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_ubicacion
        FOREIGN KEY (organizacion_id, ubicacion_id)
        REFERENCES ubicaciones_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_harvest_lote
        FOREIGN KEY (organizacion_id, lote_cosecha_id)
        REFERENCES lotes_cosecha (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_unidad_of_medida
        FOREIGN KEY (organizacion_id, unidad_medida_id)
        REFERENCES public.unidades_medida (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_reversion
        FOREIGN KEY (organizacion_id, reversion_de_movimiento_id)
        REFERENCES movimientos_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_clave_idempotencia
        FOREIGN KEY (organizacion_id, clave_idempotencia_id)
        REFERENCES claves_idempotencia (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_movimientos_inventario_ejec_por
        FOREIGN KEY (ejecutado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_movimientos_inventario_tipo CHECK (
        tipo_movimiento IN (
            'entrada', 'entrada_cosecha', 'consumo', 'despacho_venta',
            'merma', 'ajuste_entrada', 'ajuste_salida',
            'transferencia_entrada', 'transferencia_salida', 'devolucion_entrada', 'devolucion_salida', 'reversion'
        )
    ),
    CONSTRAINT ck_movimientos_inventario_cant_pos CHECK (cantidad > 0),
    CONSTRAINT ck_movimientos_inventario_delta_no_cero CHECK (variacion_cantidad <> 0),
    CONSTRAINT ck_movimientos_inventario_delta_magnitud CHECK (abs(variacion_cantidad) = cantidad),
    CONSTRAINT ck_movimientos_inventario_delta_signo CHECK (
        (
            tipo_movimiento IN ('entrada', 'entrada_cosecha', 'ajuste_entrada', 'transferencia_entrada', 'devolucion_entrada')
            AND variacion_cantidad > 0
        )
        OR (
            tipo_movimiento IN ('consumo', 'despacho_venta', 'merma', 'ajuste_salida', 'transferencia_salida', 'devolucion_salida')
            AND variacion_cantidad < 0
        )
        OR (
            tipo_movimiento = 'reversion'
            AND reversion_de_movimiento_id IS NOT NULL
        )
    ),
    CONSTRAINT ck_movimientos_inventario_saldo_anterior_no_neg CHECK (saldo_anterior >= 0),
    CONSTRAINT ck_movimientos_inventario_saldo_posterior_no_neg CHECK (saldo_posterior >= 0),
    CONSTRAINT ck_movimientos_inventario_saldo_ecuacion CHECK (
        saldo_anterior + variacion_cantidad = saldo_posterior
    ),
    CONSTRAINT ck_movimientos_inventario_costo_unitario CHECK (costo_unitario IS NULL OR costo_unitario >= 0),
    CONSTRAINT ck_movimientos_inventario_costo_total CHECK (costo_total IS NULL OR costo_total >= 0),
    CONSTRAINT ck_movimientos_inventario_moneda CHECK (codigo_moneda ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_movimientos_inventario_tipo_origen CHECK (
        tipo_origen IN (
            'lote_cosecha', 'labor_campo', 'detalle_venta', 'recepcion_compra',
            'conteo_inventario', 'transferencia', 'devolucion', 'ajuste_manual', 'reversion'
        )
    ),
    CONSTRAINT ck_movimientos_inventario_origen_id_requerido CHECK (
        tipo_origen NOT IN ('lote_cosecha', 'labor_campo', 'detalle_venta', 'reversion')
        OR origen_id IS NOT NULL
    ),
    CONSTRAINT ck_movimientos_inventario_grupo_transf_requerido CHECK (
        tipo_movimiento NOT IN ('transferencia_entrada', 'transferencia_salida')
        OR grupo_transferencia_id IS NOT NULL
    ),
    CONSTRAINT ck_movimientos_inventario_reversion_consistencia CHECK (
        (tipo_movimiento = 'reversion' AND reversion_de_movimiento_id IS NOT NULL)
        OR (tipo_movimiento <> 'reversion' AND reversion_de_movimiento_id IS NULL)
    ),
    CONSTRAINT ck_movimientos_inventario_reversion_no_mismo CHECK (
        reversion_de_movimiento_id IS NULL OR reversion_de_movimiento_id <> id
    ),
    CONSTRAINT ck_movimientos_inventario_motivo_no_vacio CHECK (length(trim(motivo)) > 0),
    CONSTRAINT ck_movimientos_inventario_idempotency_no_vacio CHECK (length(trim(clave_idempotencia)) > 0),
    CONSTRAINT ck_movimientos_inventario_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_movimientos_inventario_inmutable_version CHECK (version_fila = 1)
);

-- Cierre de la relación trazable lotes_cosecha -> movimientos_inventario (FR-029)
ALTER TABLE lotes_cosecha
    ADD CONSTRAINT fk_lotes_cosecha_inventory_movimiento
    FOREIGN KEY (organizacion_id, movimiento_inventario_id)
    REFERENCES movimientos_inventario (organizacion_id, id) ON DELETE RESTRICT;

-- -----------------------------------------------------------------------------
-- 7. categorias_costo
-- -----------------------------------------------------------------------------
CREATE TABLE categorias_costo (
    id                 uuid          NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id    uuid          NOT NULL,
    codigo               varchar(40)   NOT NULL,
    nombre               varchar(120)  NOT NULL,
    categoria_canonica varchar(24)   NOT NULL,
    descripcion        text          NULL,
    es_predeterminada_sistema  boolean       NOT NULL DEFAULT false,
    esta_activo          boolean       NOT NULL DEFAULT true,
    origen_datos        varchar(20)   NOT NULL DEFAULT 'manual',
    version_fila        integer       NOT NULL DEFAULT 1,
    creado_por_usuario_id uuid          NOT NULL,
    modificado_por_usuario_id uuid          NULL,
    fecha_creacion         timestamptz   NOT NULL DEFAULT now(),
    fecha_modificacion         timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT pk_categorias_costo PRIMARY KEY (id),
    CONSTRAINT uq_categorias_costo_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_categorias_costo_org_codigo UNIQUE (organizacion_id, codigo),

    CONSTRAINT fk_categorias_costo_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_categorias_costo_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_categorias_costo_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_categorias_costo_codigo_no_vacio CHECK (length(trim(codigo)) > 0),
    CONSTRAINT ck_categorias_costo_nombre_no_vacio CHECK (length(trim(nombre)) > 0),
    CONSTRAINT ck_categorias_costo_canonical CHECK (
        categoria_canonica IN (
            'insumo', 'mano_obra', 'maquinaria', 'combustible',
            'transporte', 'servicios', 'mantenimiento', 'otro'
        )
    ),
    CONSTRAINT ck_categorias_costo_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_categorias_costo_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 8. costos_operativos
-- -----------------------------------------------------------------------------
CREATE TABLE costos_operativos (
    id                     uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id        uuid           NOT NULL,
    categoria_costo_id       uuid           NOT NULL,
    finca_id                uuid           NULL,
    unidad_productiva_id     uuid           NULL,
    ciclo_produccion_id    uuid           NULL,
    labor_campo_id      uuid           NULL,
    articulo_catalogo_id        uuid           NULL,
    movimiento_inventario_id  uuid           NULL,
    tipo_asiento             varchar(16)    NOT NULL DEFAULT 'cargo',
    reversion_de_costo_id    uuid           NULL,
    estado                 varchar(24)    NOT NULL DEFAULT 'confirmado',
    fecha_incurrido            timestamptz    NOT NULL,
    descripcion            varchar(300)   NOT NULL,
    cantidad               numeric(18,4)  NULL,
    unidad_medida_id     uuid           NULL,
    costo_unitario              numeric(18,4)  NULL,
    monto                 numeric(18,4)  NOT NULL,
    codigo_moneda          char(3)        NOT NULL DEFAULT 'DOP',
    alcance_asignacion       varchar(24)    NOT NULL DEFAULT 'directo',
    base_prorrateo       varchar(24)    NOT NULL DEFAULT 'ninguno',
    usuario_responsable_id    uuid           NOT NULL,
    adjunto_evidencia_id uuid           NULL,
    fecha_anulacion              timestamptz    NULL,
    anulado_por_usuario_id      uuid           NULL,
    motivo_anulacion            text           NULL,
    clave_idempotencia_id     uuid           NULL,
    origen_datos            varchar(20)    NOT NULL DEFAULT 'manual',
    version_fila            integer        NOT NULL DEFAULT 1,
    creado_por_usuario_id     uuid           NOT NULL,
    modificado_por_usuario_id     uuid           NULL,
    fecha_creacion             timestamptz    NOT NULL DEFAULT now(),
    fecha_modificacion             timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_costos_operativos PRIMARY KEY (id),
    CONSTRAINT uq_costos_operativos_org_id UNIQUE (organizacion_id, id),

    CONSTRAINT fk_costos_operativos_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_categoria
        FOREIGN KEY (organizacion_id, categoria_costo_id)
        REFERENCES categorias_costo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_finca
        FOREIGN KEY (organizacion_id, finca_id)
        REFERENCES fincas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_productive_unidad
        FOREIGN KEY (organizacion_id, unidad_productiva_id)
        REFERENCES unidades_productivas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_production_ciclo
        FOREIGN KEY (organizacion_id, ciclo_produccion_id)
        REFERENCES ciclos_produccion (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_field_labor
        FOREIGN KEY (organizacion_id, labor_campo_id)
        REFERENCES labores_campo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_catalog_articulo
        FOREIGN KEY (organizacion_id, articulo_catalogo_id)
        REFERENCES articulos_catalogo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_inventory_movimiento
        FOREIGN KEY (organizacion_id, movimiento_inventario_id)
        REFERENCES movimientos_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_reversion
        FOREIGN KEY (organizacion_id, reversion_de_costo_id)
        REFERENCES costos_operativos (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_unidad_of_medida
        FOREIGN KEY (organizacion_id, unidad_medida_id)
        REFERENCES public.unidades_medida (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_responsable_usuario
        FOREIGN KEY (usuario_responsable_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_evidencia_adjunto
        FOREIGN KEY (organizacion_id, adjunto_evidencia_id)
        REFERENCES adjuntos (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_anul_por
        FOREIGN KEY (anulado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_clave_idempotencia
        FOREIGN KEY (organizacion_id, clave_idempotencia_id)
        REFERENCES claves_idempotencia (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_costos_operativos_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_costos_operativos_tipo_asiento CHECK (tipo_asiento IN ('cargo', 'reversion')),
    CONSTRAINT ck_costos_operativos_estado CHECK (
        estado IN ('borrador', 'pendiente_aprobacion', 'confirmado', 'revertido', 'anulado')
    ),
    CONSTRAINT ck_costos_operativos_desc_no_vacio CHECK (length(trim(descripcion)) > 0),
    CONSTRAINT ck_costos_operativos_cant_pos CHECK (cantidad IS NULL OR cantidad > 0),
    CONSTRAINT ck_costos_operativos_unidad_par CHECK (
        (cantidad IS NULL AND unidad_medida_id IS NULL)
        OR (cantidad IS NOT NULL AND unidad_medida_id IS NOT NULL)
    ),
    CONSTRAINT ck_costos_operativos_costo_unitario_no_neg CHECK (
        costo_unitario IS NULL OR costo_unitario >= 0
    ),
    CONSTRAINT ck_costos_operativos_monto_signo CHECK (
        (tipo_asiento = 'cargo' AND monto > 0 AND reversion_de_costo_id IS NULL)
        OR (tipo_asiento = 'reversion' AND monto < 0 AND reversion_de_costo_id IS NOT NULL)
    ),
    CONSTRAINT ck_costos_operativos_reversion_no_mismo CHECK (
        reversion_de_costo_id IS NULL OR reversion_de_costo_id <> id
    ),
    CONSTRAINT ck_costos_operativos_moneda CHECK (codigo_moneda ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_costos_operativos_alcance_asignacion CHECK (
        alcance_asignacion IN ('directo', 'compartido_finca', 'compartido_organizacion')
    ),
    CONSTRAINT ck_costos_operativos_base_prorrateo CHECK (
        base_prorrateo IN (
            'ninguno', 'proporcion_area', 'volumen_produccion',
            'reparto_igualitario', 'porcentaje_manual'
        )
    ),
    CONSTRAINT ck_costos_operativos_contexto_ancla CHECK (
        finca_id IS NOT NULL
        OR unidad_productiva_id IS NOT NULL
        OR ciclo_produccion_id IS NOT NULL
        OR labor_campo_id IS NOT NULL
        OR alcance_asignacion = 'compartido_organizacion'
    ),
    CONSTRAINT ck_costos_operativos_anulacion_fields CHECK (
        estado NOT IN ('anulado', 'revertido')
        OR (
            fecha_anulacion IS NOT NULL
            AND anulado_por_usuario_id IS NOT NULL
            AND length(trim(COALESCE(motivo_anulacion, ''))) > 0
        )
    ),
    CONSTRAINT ck_costos_operativos_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_costos_operativos_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 9. compradores
-- -----------------------------------------------------------------------------
CREATE TABLE compradores (
    id                     uuid          NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id        uuid          NOT NULL,
    codigo_comprador             varchar(40)   NOT NULL,
    nombre_visible           varchar(180)  NOT NULL,
    tipo_comprador             varchar(24)   NOT NULL DEFAULT 'individual',
    tipo_identificacion_operativa    varchar(24)   NULL,
    numero_identificacion_operativa  varchar(50)   NULL,
    nombre_contacto           varchar(150)  NULL,
    telefono                  varchar(40)   NULL,
    correo                  varchar(254)  NULL,
    direccion           text          NULL,
    notas_condiciones_comerciales text          NULL,
    esta_activo              boolean       NOT NULL DEFAULT true,
    origen_datos            varchar(20)   NOT NULL DEFAULT 'manual',
    version_fila            integer       NOT NULL DEFAULT 1,
    creado_por_usuario_id     uuid          NOT NULL,
    modificado_por_usuario_id     uuid          NULL,
    fecha_creacion             timestamptz   NOT NULL DEFAULT now(),
    fecha_modificacion             timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT pk_compradores PRIMARY KEY (id),
    CONSTRAINT uq_compradores_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_compradores_org_codigo UNIQUE (organizacion_id, codigo_comprador),

    CONSTRAINT fk_compradores_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_compradores_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_compradores_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_compradores_codigo_no_vacio CHECK (length(trim(codigo_comprador)) > 0),
    CONSTRAINT ck_compradores_nombre_no_vacio CHECK (length(trim(nombre_visible)) > 0),
    CONSTRAINT ck_compradores_tipo CHECK (
        tipo_comprador IN (
            'individual', 'mayorista', 'minorista',
            'cooperativa', 'agroindustria', 'exportador', 'otro'
        )
    ),
    CONSTRAINT ck_compradores_tipo_identificacion_operativa CHECK (
        tipo_identificacion_operativa IS NULL
        OR tipo_identificacion_operativa IN ('cedula', 'rnc', 'pasaporte', 'codigo_interno', 'otro')
    ),
    CONSTRAINT ck_compradores_operational_id_par CHECK (
        (tipo_identificacion_operativa IS NULL AND numero_identificacion_operativa IS NULL)
        OR (
            tipo_identificacion_operativa IS NOT NULL
            AND numero_identificacion_operativa IS NOT NULL
            AND length(trim(numero_identificacion_operativa)) > 0
        )
    ),
    CONSTRAINT ck_compradores_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_compradores_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 10. ventas (comercial operativa no fiscal — explícitamente separada de e-CF)
-- -----------------------------------------------------------------------------
CREATE TABLE ventas (
    id                      uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id         uuid           NOT NULL,
    finca_id                 uuid           NULL,
    comprador_id                uuid           NOT NULL,
    codigo_referencia_interna varchar(40)    NOT NULL,
    clasificacion_documento varchar(32)    NOT NULL DEFAULT 'interno_no_fiscal',
    es_documento_fiscal      boolean        NOT NULL DEFAULT false,
    estado                  varchar(24)    NOT NULL DEFAULT 'borrador',
    estado_cumplimiento      varchar(24)    NOT NULL DEFAULT 'despachado',
    estado_pago          varchar(20)    NOT NULL DEFAULT 'no_registrado',
    fecha_venta                 timestamptz    NOT NULL,
    codigo_moneda           char(3)        NOT NULL DEFAULT 'DOP',
    monto_subtotal         numeric(18,4)  NOT NULL DEFAULT 0,
    monto_descuento         numeric(18,4)  NOT NULL DEFAULT 0,
    monto_total            numeric(18,4)  NOT NULL DEFAULT 0,
    monto_pagado_reportado    numeric(18,4)  NOT NULL DEFAULT 0,
    notas_pago           text           NULL,
    notas                   text           NULL,
    usuario_responsable_id     uuid           NOT NULL,
    fecha_confirmacion            timestamptz    NULL,
    confirmado_por_usuario_id    uuid           NULL,
    fecha_cancelacion            timestamptz    NULL,
    cancelado_por_usuario_id    uuid           NULL,
    motivo_cancelacion     text           NULL,
    clave_idempotencia_id      uuid           NULL,
    origen_datos             varchar(20)    NOT NULL DEFAULT 'manual',
    version_fila             integer        NOT NULL DEFAULT 1,
    creado_por_usuario_id      uuid           NOT NULL,
    modificado_por_usuario_id      uuid           NULL,
    fecha_creacion              timestamptz    NOT NULL DEFAULT now(),
    fecha_modificacion              timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_ventas PRIMARY KEY (id),
    CONSTRAINT uq_ventas_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_ventas_org_internal_ref UNIQUE (organizacion_id, codigo_referencia_interna),

    CONSTRAINT fk_ventas_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_finca
        FOREIGN KEY (organizacion_id, finca_id)
        REFERENCES fincas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_comprador
        FOREIGN KEY (organizacion_id, comprador_id)
        REFERENCES compradores (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_responsable_usuario
        FOREIGN KEY (usuario_responsable_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_confirmacion_por
        FOREIGN KEY (confirmado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_cancelacion_por
        FOREIGN KEY (cancelado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_clave_idempotencia
        FOREIGN KEY (organizacion_id, clave_idempotencia_id)
        REFERENCES claves_idempotencia (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_creado_por
        FOREIGN KEY (creado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,
    CONSTRAINT fk_ventas_modif_por
        FOREIGN KEY (modificado_por_usuario_id)
        REFERENCES usuarios (id) ON DELETE RESTRICT,

    CONSTRAINT ck_ventas_internal_ref_no_vacio CHECK (length(trim(codigo_referencia_interna)) > 0),
    CONSTRAINT ck_ventas_non_fiscal_clasif CHECK (
        clasificacion_documento = 'interno_no_fiscal'
    ),
    CONSTRAINT ck_ventas_not_fiscal_document CHECK (es_documento_fiscal = false),
    CONSTRAINT ck_ventas_estado CHECK (estado IN ('borrador', 'confirmado', 'cancelado')),
    CONSTRAINT ck_ventas_estado_cumplimiento CHECK (
        estado_cumplimiento IN (
            'no_aplica', 'pendiente_despacho', 'parcialmente_despachado',
            'despachado', 'entregado', 'devuelto'
        )
    ),
    CONSTRAINT ck_ventas_estado_pago CHECK (
        estado_pago IN ('no_registrado', 'pendiente', 'parcial', 'pagado')
    ),
    CONSTRAINT ck_ventas_moneda CHECK (codigo_moneda ~ '^[A-Z]{3}$'),
    CONSTRAINT ck_ventas_subtotal_no_neg CHECK (monto_subtotal >= 0),
    CONSTRAINT ck_ventas_descuento_no_neg CHECK (monto_descuento >= 0),
    CONSTRAINT ck_ventas_descuento_le_subtotal CHECK (monto_descuento <= monto_subtotal),
    CONSTRAINT ck_ventas_total_no_neg CHECK (monto_total >= 0),
    CONSTRAINT ck_ventas_calculo_total CHECK (monto_total = monto_subtotal - monto_descuento),
    CONSTRAINT ck_ventas_pagado_no_neg CHECK (monto_pagado_reportado >= 0),
    CONSTRAINT ck_ventas_pagado_le_total CHECK (monto_pagado_reportado <= monto_total),
    CONSTRAINT ck_ventas_campos_conf CHECK (
        estado <> 'confirmado'
        OR (fecha_confirmacion IS NOT NULL AND confirmado_por_usuario_id IS NOT NULL)
    ),
    CONSTRAINT ck_ventas_cancelled_fields CHECK (
        estado <> 'cancelado'
        OR (
            fecha_cancelacion IS NOT NULL
            AND cancelado_por_usuario_id IS NOT NULL
            AND length(trim(COALESCE(motivo_cancelacion, ''))) > 0
        )
    ),
    CONSTRAINT ck_ventas_origen_datos CHECK (
        origen_datos IN ('manual', 'importado', 'derivado_sistema', 'externo')
    ),
    CONSTRAINT ck_ventas_version_fila CHECK (version_fila >= 1)
);

-- -----------------------------------------------------------------------------
-- 11. detalles_venta
-- -----------------------------------------------------------------------------
CREATE TABLE detalles_venta (
    id                    uuid           NOT NULL DEFAULT gen_random_uuid(),
    organizacion_id       uuid           NOT NULL,
    venta_id               uuid           NOT NULL,
    numero_linea           integer        NOT NULL,
    articulo_catalogo_id       uuid           NOT NULL,
    ubicacion_id           uuid           NULL,
    lote_cosecha_id        uuid           NULL,
    ciclo_produccion_id   uuid           NULL,
    movimiento_inventario_id uuid           NULL,
    unidad_medida_id    uuid           NOT NULL,
    cantidad              numeric(18,4)  NOT NULL,
    precio_unitario            numeric(18,4)  NOT NULL,
    monto_descuento_linea  numeric(18,4)  NOT NULL DEFAULT 0,
    monto_subtotal       numeric(18,4)  NOT NULL,
    notas                 text           NULL,
    version_fila           integer        NOT NULL DEFAULT 1,
    fecha_creacion            timestamptz    NOT NULL DEFAULT now(),
    fecha_modificacion            timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT pk_detalles_venta PRIMARY KEY (id),
    CONSTRAINT uq_detalles_venta_org_id UNIQUE (organizacion_id, id),
    CONSTRAINT uq_detalles_venta_venta_linea UNIQUE (organizacion_id, venta_id, numero_linea),

    CONSTRAINT fk_detalles_venta_org
        FOREIGN KEY (organizacion_id)
        REFERENCES organizaciones (id) ON DELETE RESTRICT,
    CONSTRAINT fk_detalles_venta_venta
        FOREIGN KEY (organizacion_id, venta_id)
        REFERENCES ventas (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_detalles_venta_catalog_articulo
        FOREIGN KEY (organizacion_id, articulo_catalogo_id)
        REFERENCES articulos_catalogo (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_detalles_venta_ubicacion
        FOREIGN KEY (organizacion_id, ubicacion_id)
        REFERENCES ubicaciones_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_detalles_venta_harvest_lote
        FOREIGN KEY (organizacion_id, lote_cosecha_id)
        REFERENCES lotes_cosecha (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_detalles_venta_production_ciclo
        FOREIGN KEY (organizacion_id, ciclo_produccion_id)
        REFERENCES ciclos_produccion (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_detalles_venta_inventory_movimiento
        FOREIGN KEY (organizacion_id, movimiento_inventario_id)
        REFERENCES movimientos_inventario (organizacion_id, id) ON DELETE RESTRICT,
    CONSTRAINT fk_detalles_venta_unidad_of_medida
        FOREIGN KEY (organizacion_id, unidad_medida_id)
        REFERENCES public.unidades_medida (organizacion_id, id) ON DELETE RESTRICT,

    CONSTRAINT ck_detalles_venta_numero_linea_pos CHECK (numero_linea >= 1),
    CONSTRAINT ck_detalles_venta_cant_pos CHECK (cantidad > 0),
    CONSTRAINT ck_detalles_venta_precio_unitario_no_neg CHECK (precio_unitario >= 0),
    CONSTRAINT ck_detalles_venta_descuento_no_neg CHECK (monto_descuento_linea >= 0),
    CONSTRAINT ck_detalles_venta_subtotal_no_neg CHECK (monto_subtotal >= 0),
    CONSTRAINT ck_detalles_venta_calculo_subtotal CHECK (
        monto_subtotal = ROUND(cantidad * precio_unitario, 4) - monto_descuento_linea
    ),
    CONSTRAINT ck_detalles_venta_version_fila CHECK (version_fila >= 1)
);

-- Enlaces diferidos de insumos en campo hacia catálogo e inventario (Dominio 2 -> Dominio 3)


ALTER TABLE insumos_labor
	ADD CONSTRAINT fk_insumos_labor_articulo_catalogo_id
	FOREIGN KEY (organizacion_id, articulo_catalogo_id) REFERENCES articulos_catalogo(organizacion_id, id);

ALTER TABLE insumos_labor
	ADD CONSTRAINT fk_insumos_labor_movimiento_inventario_id
	FOREIGN KEY (organizacion_id, movimiento_inventario_id) REFERENCES movimientos_inventario(organizacion_id, id);


-- Índices de rendimiento y unicidad parcial (Dominio 3)
-- =============================================================================
-- Índices únicos parciales de integridad de negocio
-- =============================================================================

-- Máximo un almacén activo por defecto por finca (o a nivel organización si finca_id IS NULL)
CREATE UNIQUE INDEX uq_ubicaciones_inventario_predet_alcance
    ON ubicaciones_inventario (
        organizacion_id,
        COALESCE(finca_id, '00000000-0000-0000-0000-000000000000'::uuid)
    )
    WHERE es_predeterminada = true AND esta_activo = true;

-- Un movimiento de entrada de cosecha no puede vincularse a más de un lote
CREATE UNIQUE INDEX uq_lotes_cosecha_inventory_movimiento
    ON lotes_cosecha (organizacion_id, movimiento_inventario_id)
    WHERE movimiento_inventario_id IS NOT NULL;

-- Garantiza una única entrada 'harvest_entry' por lote de cosecha (FR-029)
CREATE UNIQUE INDEX uq_movimientos_inventario_entrada_lote_cosecha
    ON movimientos_inventario (organizacion_id, origen_id)
    WHERE tipo_origen = 'lote_cosecha' AND tipo_movimiento = 'entrada_cosecha';

-- Garantiza una única salida 'sale_dispatch' por línea de venta (FR-045)
CREATE UNIQUE INDEX uq_movimientos_inventario_despacho_detalle_venta
    ON movimientos_inventario (organizacion_id, origen_id)
    WHERE tipo_origen = 'detalle_venta' AND tipo_movimiento = 'despacho_venta';

-- Impide revertir dos veces el mismo movimiento de inventario
CREATE UNIQUE INDEX uq_movimientos_inventario_reversion_unica
    ON movimientos_inventario (organizacion_id, reversion_de_movimiento_id)
    WHERE reversion_de_movimiento_id IS NOT NULL;

-- Un movimiento de despacho no puede vincularse a más de una línea de venta
CREATE UNIQUE INDEX uq_detalles_venta_inventory_movimiento
    ON detalles_venta (organizacion_id, movimiento_inventario_id)
    WHERE movimiento_inventario_id IS NOT NULL;

-- Impide revertir dos veces el mismo costo operativo
CREATE UNIQUE INDEX uq_costos_operativos_reversion_unica
    ON costos_operativos (organizacion_id, reversion_de_costo_id)
    WHERE reversion_de_costo_id IS NOT NULL;

-- Impide generar dos cargos de costo operativo para el mismo movimiento de inventario
CREATE UNIQUE INDEX uq_costos_operativos_cargo_movimiento_inv
    ON costos_operativos (organizacion_id, movimiento_inventario_id)
    WHERE movimiento_inventario_id IS NOT NULL AND tipo_asiento = 'cargo';

-- =============================================================================
-- Índices de consulta multi-tenant (tenant-first B-Tree)
-- =============================================================================

-- ubicaciones_inventario
CREATE INDEX ix_ubicaciones_inventario_org_finca_activo
    ON ubicaciones_inventario (organizacion_id, finca_id, esta_activo);

-- articulos_catalogo
CREATE INDEX ix_articulos_catalogo_org_tipo_activo
    ON articulos_catalogo (organizacion_id, tipo_articulo, esta_activo);
CREATE INDEX ix_articulos_catalogo_org_cultivo
    ON articulos_catalogo (organizacion_id, cultivo_id)
    WHERE cultivo_id IS NOT NULL;

-- cosechas
CREATE INDEX ix_cosechas_org_ciclo_estado_fecha
    ON cosechas (organizacion_id, ciclo_produccion_id, estado, fecha_cosecha DESC);
CREATE INDEX ix_cosechas_org_finca_fecha
    ON cosechas (organizacion_id, finca_id, fecha_cosecha DESC);
CREATE INDEX ix_cosechas_org_unidad_fecha
    ON cosechas (organizacion_id, unidad_productiva_id, fecha_cosecha DESC)
    WHERE unidad_productiva_id IS NOT NULL;

-- lotes_cosecha
CREATE INDEX ix_lotes_cosecha_org_harvest
    ON lotes_cosecha (organizacion_id, cosecha_id);
CREATE INDEX ix_lotes_cosecha_org_articulo
    ON lotes_cosecha (organizacion_id, articulo_catalogo_id);

-- saldos_inventario
CREATE INDEX ix_saldos_inventario_org_ubicacion_articulo
    ON saldos_inventario (organizacion_id, ubicacion_id, articulo_catalogo_id);
CREATE INDEX ix_saldos_inventario_org_articulo_disponible
    ON saldos_inventario (organizacion_id, articulo_catalogo_id, cantidad_disponible)
    WHERE cantidad_existencia > 0;
CREATE INDEX ix_saldos_inventario_org_expiration
    ON saldos_inventario (organizacion_id, fecha_vencimiento)
    WHERE fecha_vencimiento IS NOT NULL AND cantidad_existencia > 0;

-- movimientos_inventario
CREATE INDEX ix_movimientos_inventario_org_saldo_occurred
    ON movimientos_inventario (organizacion_id, saldo_inventario_id, fecha_ocurrencia DESC);
CREATE INDEX ix_movimientos_inventario_org_articulo_occurred
    ON movimientos_inventario (organizacion_id, articulo_catalogo_id, fecha_ocurrencia DESC);
CREATE INDEX ix_movimientos_inventario_org_origen
    ON movimientos_inventario (organizacion_id, tipo_origen, origen_id)
    WHERE origen_id IS NOT NULL;
CREATE INDEX ix_movimientos_inventario_org_grupo_transf
    ON movimientos_inventario (organizacion_id, grupo_transferencia_id)
    WHERE grupo_transferencia_id IS NOT NULL;

-- categorias_costo
CREATE INDEX ix_categorias_costo_org_canonical_activo
    ON categorias_costo (organizacion_id, categoria_canonica, esta_activo);

-- costos_operativos
CREATE INDEX ix_costos_operativos_org_ciclo_estado_fecha
    ON costos_operativos (organizacion_id, ciclo_produccion_id, estado, fecha_incurrido DESC)
    WHERE ciclo_produccion_id IS NOT NULL;
CREATE INDEX ix_costos_operativos_org_finca_fecha
    ON costos_operativos (organizacion_id, finca_id, fecha_incurrido DESC)
    WHERE finca_id IS NOT NULL;
CREATE INDEX ix_costos_operativos_org_labor
    ON costos_operativos (organizacion_id, labor_campo_id)
    WHERE labor_campo_id IS NOT NULL;
CREATE INDEX ix_costos_operativos_org_categoria_fecha
    ON costos_operativos (organizacion_id, categoria_costo_id, fecha_incurrido DESC);

-- compradores
CREATE INDEX ix_compradores_org_activo_nombre
    ON compradores (organizacion_id, esta_activo, nombre_visible);

-- ventas
CREATE INDEX ix_ventas_org_estado_fecha_venta
    ON ventas (organizacion_id, estado, fecha_venta DESC);
CREATE INDEX ix_ventas_org_comprador_fecha_venta
    ON ventas (organizacion_id, comprador_id, fecha_venta DESC);
CREATE INDEX ix_ventas_org_estado_pago
    ON ventas (organizacion_id, estado_pago, fecha_venta DESC)
    WHERE estado = 'confirmado';

-- detalles_venta
CREATE INDEX ix_detalles_venta_org_venta
    ON detalles_venta (organizacion_id, venta_id);
CREATE INDEX ix_detalles_venta_org_articulo
    ON detalles_venta (organizacion_id, articulo_catalogo_id);
CREATE INDEX ix_detalles_venta_org_ciclo
    ON detalles_venta (organizacion_id, ciclo_produccion_id)
    WHERE ciclo_produccion_id IS NOT NULL;
CREATE INDEX ix_detalles_venta_org_harvest_lote
    ON detalles_venta (organizacion_id, lote_cosecha_id)
    WHERE lote_cosecha_id IS NOT NULL;

-- Triggers de concurrencia (actualizar_fila) e inmutabilidad del Dominio 3
CREATE TRIGGER trg_movimientos_inventario__sin_truncar
    BEFORE TRUNCATE ON public.movimientos_inventario
    FOR EACH STATEMENT EXECUTE FUNCTION public.impedir_mutacion();
CREATE TRIGGER trg_movimientos_inventario__inmutable
    BEFORE UPDATE OR DELETE ON public.movimientos_inventario
    FOR EACH ROW EXECUTE FUNCTION public.impedir_mutacion();
CREATE TRIGGER trg_ubicaciones_inventario__actualizar
    BEFORE UPDATE ON public.ubicaciones_inventario
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_articulos_catalogo__actualizar
    BEFORE UPDATE ON public.articulos_catalogo
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_cosechas__actualizar
    BEFORE UPDATE ON public.cosechas
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_lotes_cosecha__actualizar
    BEFORE UPDATE ON public.lotes_cosecha
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_saldos_inventario__actualizar
    BEFORE UPDATE ON public.saldos_inventario
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_categorias_costo__actualizar
    BEFORE UPDATE ON public.categorias_costo
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_costos_operativos__actualizar
    BEFORE UPDATE ON public.costos_operativos
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_compradores__actualizar
    BEFORE UPDATE ON public.compradores
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_ventas__actualizar
    BEFORE UPDATE ON public.ventas
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();
CREATE TRIGGER trg_detalles_venta__actualizar
    BEFORE UPDATE ON public.detalles_venta
    FOR EACH ROW EXECUTE FUNCTION public.actualizar_fila();

COMMIT;
