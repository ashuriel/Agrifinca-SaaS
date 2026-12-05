-- =============================================================================
-- AgriNexo / Everfield-SaaS · KAN-23
-- Script 04: Vistas analiticas (security_invoker = true) y privilegios minimos app_ejecucion
-- Autor: Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)
-- Prerrequisito: scripts 00, 01, 02 y 03
-- =============================================================================

BEGIN;

SET LOCAL search_path = public;

-- =============================================================================
-- VISTAS ANALÍTICAS ALPHA Y HUELLA PRODUCTIVA TRAZABLE (4 vistas, security_invoker = true)
-- =============================================================================

-- Vista 1: Resumen económico y productivo por ciclo y moneda (FR-041, FR-043, FR-051, FR-054, FR-055)
CREATE OR REPLACE VIEW public.v_resumen_economico_ciclo
WITH (security_invoker = true) AS
WITH harvest_agg AS (
    SELECT
        h.organizacion_id,
        h.ciclo_produccion_id,
        ARRAY_AGG(DISTINCT h.finca_id ORDER BY h.finca_id)              AS fincas_cosecha_ids,
        COUNT(DISTINCT h.finca_id)                                     AS conteo_fincas_cosecha,
        COUNT(DISTINCT h.id)                                          AS conteo_cosechas_confirmadas,
        COUNT(hl.id)                                                  AS conteo_lotes_cosecha,
        COUNT(DISTINCT hl.unidad_medida_id)                         AS conteo_unidades_cosecha,
        CASE
            WHEN COUNT(DISTINCT hl.unidad_medida_id) = 1
                THEN (ARRAY_AGG(DISTINCT hl.unidad_medida_id ORDER BY hl.unidad_medida_id))[1]
            ELSE NULL
        END                                                           AS unidad_cosecha_unica_id,
        CASE
            WHEN COUNT(DISTINCT hl.unidad_medida_id) = 1
                THEN SUM(hl.cantidad_producida)
            ELSE NULL
        END                                                           AS cantidad_producida_total,
        CASE
            WHEN COUNT(DISTINCT hl.unidad_medida_id) = 1
                THEN SUM(hl.cantidad_comercializable)
            ELSE NULL
        END                                                           AS cantidad_comercializable_total,
        CASE
            WHEN COUNT(DISTINCT hl.unidad_medida_id) = 1
                THEN SUM(hl.cantidad_rechazada)
            ELSE NULL
        END                                                           AS cantidad_rechazada_total,
        CASE
            WHEN COUNT(DISTINCT hl.unidad_medida_id) = 1
                THEN SUM(hl.cantidad_merma)
            ELSE NULL
        END                                                           AS cantidad_merma_total,
        MIN(h.fecha_cosecha)                                           AS primera_fecha_cosecha,
        MAX(h.fecha_cosecha)                                           AS ultima_fecha_cosecha
    FROM public.cosechas h
    INNER JOIN public.lotes_cosecha hl
        ON hl.organizacion_id = h.organizacion_id
       AND hl.cosecha_id = h.id
    WHERE h.estado = 'confirmado'
    GROUP BY h.organizacion_id, h.ciclo_produccion_id
),
cost_agg AS (
    SELECT
        oc.organizacion_id,
        oc.ciclo_produccion_id,
        oc.codigo_moneda,
        COUNT(*) FILTER (WHERE oc.tipo_asiento = 'cargo' AND oc.estado = 'confirmado') AS conteo_costos_activos,
        SUM(oc.monto)                                                               AS costo_operativo_neto
    FROM public.costos_operativos oc
    WHERE oc.ciclo_produccion_id IS NOT NULL
      AND oc.estado IN ('confirmado', 'revertido')
    GROUP BY oc.organizacion_id, oc.ciclo_produccion_id, oc.codigo_moneda
),
sales_agg AS (
    SELECT
        si.organizacion_id,
        si.ciclo_produccion_id,
        s.codigo_moneda,
        COUNT(DISTINCT s.id)                                           AS conteo_ventas_confirmadas,
        CASE
            WHEN COUNT(DISTINCT si.unidad_medida_id) = 1
                THEN SUM(si.cantidad)
            ELSE NULL
        END                                                            AS cantidad_vendida_total,
        ROUND(
            SUM(
                CASE
                    WHEN s.monto_subtotal > 0
                        THEN si.monto_subtotal - (s.monto_descuento * (si.monto_subtotal / NULLIF(s.monto_subtotal, 0)))
                    ELSE si.monto_subtotal
                END
            ),
            4
        )                                                              AS ingreso_ventas_total
    FROM public.detalles_venta si
    INNER JOIN public.ventas s
        ON s.organizacion_id = si.organizacion_id
       AND s.id = si.venta_id
    WHERE s.estado = 'confirmado'
      AND si.ciclo_produccion_id IS NOT NULL
    GROUP BY si.organizacion_id, si.ciclo_produccion_id, s.codigo_moneda
),
financial_agg AS (
    SELECT
        COALESCE(c.organizacion_id, s.organizacion_id)         AS organizacion_id,
        COALESCE(c.ciclo_produccion_id, s.ciclo_produccion_id) AS ciclo_produccion_id,
        COALESCE(c.codigo_moneda, s.codigo_moneda)             AS codigo_moneda,
        c.conteo_costos_activos,
        c.costo_operativo_neto,
        s.conteo_ventas_confirmadas,
        s.cantidad_vendida_total,
        s.ingreso_ventas_total
    FROM cost_agg c
    FULL OUTER JOIN sales_agg s
        ON s.organizacion_id = c.organizacion_id
       AND s.ciclo_produccion_id = c.ciclo_produccion_id
       AND s.codigo_moneda = c.codigo_moneda
)
SELECT
    COALESCE(h.organizacion_id, f.organizacion_id)         AS organizacion_id,
    CASE
        WHEN h.conteo_fincas_cosecha = 1 THEN h.fincas_cosecha_ids[1]
        ELSE NULL
    END                                                    AS finca_unica_id,
    h.fincas_cosecha_ids,
    COALESCE(h.ciclo_produccion_id, f.ciclo_produccion_id) AS ciclo_produccion_id,
    f.codigo_moneda,

    h.conteo_cosechas_confirmadas,
    h.conteo_lotes_cosecha,
    h.unidad_cosecha_unica_id,
    (COALESCE(h.conteo_unidades_cosecha, 0) > 1)       AS tiene_unidades_cosecha_mixtas,
    h.cantidad_producida_total,
    h.cantidad_comercializable_total,
    h.cantidad_rechazada_total,
    h.cantidad_merma_total,
    CASE
        WHEN h.conteo_unidades_cosecha = 1 AND h.cantidad_producida_total > 0
            THEN ROUND(
                ((h.cantidad_rechazada_total + h.cantidad_merma_total)
                 / NULLIF(h.cantidad_producida_total, 0)) * 100,
                4
            )
        ELSE NULL
    END                                                    AS tasa_merma_y_rechazo_pct,
    h.primera_fecha_cosecha,
    h.ultima_fecha_cosecha,

    f.conteo_costos_activos,
    f.costo_operativo_neto,
    f.conteo_ventas_confirmadas,
    f.cantidad_vendida_total,
    f.ingreso_ventas_total,

    CASE
        WHEN f.costo_operativo_neto IS NULL THEN NULL
        WHEN h.conteo_unidades_cosecha <> 1 THEN NULL
        WHEN h.cantidad_comercializable_total IS NULL OR h.cantidad_comercializable_total <= 0 THEN NULL
        ELSE ROUND(f.costo_operativo_neto / NULLIF(h.cantidad_comercializable_total, 0), 4)
    END                                                    AS costo_por_unidad_comercial,

    CASE
        WHEN f.ingreso_ventas_total IS NOT NULL AND f.costo_operativo_neto IS NOT NULL
            THEN ROUND(f.ingreso_ventas_total - f.costo_operativo_neto, 4)
        ELSE NULL
    END                                                    AS margen_operativo_descriptivo,

    (h.conteo_unidades_cosecha = 1 AND h.cantidad_comercializable_total IS NOT NULL AND h.cantidad_comercializable_total > 0) AS tiene_linea_base_cosecha,
    (f.costo_operativo_neto IS NOT NULL)                                                                                AS tiene_costos_confirmados,
    (f.ingreso_ventas_total IS NOT NULL)                                                                                 AS tiene_ventas_confirmadas,
    CASE
        WHEN h.conteo_cosechas_confirmadas IS NULL THEN 'linea_base_produccion_insuficiente'
        WHEN h.conteo_unidades_cosecha <> 1 THEN 'requiere_conversion_unidades_mixtas'
        WHEN h.cantidad_comercializable_total IS NULL OR h.cantidad_comercializable_total <= 0 THEN 'linea_base_produccion_insuficiente'
        WHEN f.costo_operativo_neto IS NULL THEN 'linea_base_costos_insuficiente'
        ELSE 'calculable'
    END                                                    AS estado_costo_unitario,
    CASE
        WHEN f.ingreso_ventas_total IS NULL AND f.costo_operativo_neto IS NULL THEN 'datos_financieros_insuficientes'
        WHEN f.ingreso_ventas_total IS NULL THEN 'linea_base_ventas_insuficiente'
        WHEN f.costo_operativo_neto IS NULL THEN 'linea_base_costos_insuficiente'
        ELSE 'calculable_solo_descriptivo'
    END                                                    AS estado_margen
FROM harvest_agg h
FULL OUTER JOIN financial_agg f
    ON f.organizacion_id = h.organizacion_id
   AND f.ciclo_produccion_id = h.ciclo_produccion_id;

-- Vista 2: Posición de inventario y alertas de umbral mínimo (FR-035, FR-036, FR-037, FR-051)
CREATE OR REPLACE VIEW public.v_posicion_inventario
WITH (security_invoker = true) AS
SELECT
    ib.organizacion_id,
    il.finca_id,
    ib.id                                                  AS saldo_inventario_id,
    ib.ubicacion_id,
    il.codigo                                                AS codigo_ubicacion,
    il.nombre                                                AS nombre_ubicacion,
    ib.articulo_catalogo_id,
    ci.sku,
    ci.nombre                                                AS nombre_articulo,
    ci.tipo_articulo,
    ci.categoria                                            AS categoria_articulo,
    ib.lote_cosecha_id,
    hl.codigo_lote                                            AS codigo_lote_cosecha,
    ib.codigo_lote_proveedor,
    ib.fecha_vencimiento,
    ib.unidad_medida_id,
    ib.cantidad_existencia,
    ib.cantidad_reservada,
    ib.cantidad_bloqueada,
    ib.cantidad_disponible,
    CASE
        WHEN ib.umbral_stock_minimo IS NOT NULL THEN ib.umbral_stock_minimo
        WHEN ci.umbral_stock_minimo IS NOT NULL AND ib.unidad_medida_id = ci.unidad_predeterminada_id
            THEN ci.umbral_stock_minimo
        ELSE NULL
    END                                                    AS umbral_stock_minimo_efectivo,
    ib.costo_unitario_promedio,
    ib.codigo_moneda,
    CASE
        WHEN ib.costo_unitario_promedio IS NOT NULL
            THEN ROUND(ib.cantidad_existencia * ib.costo_unitario_promedio, 4)
        ELSE NULL
    END                                                    AS valor_inventario_referencia,
    CASE
        WHEN ib.cantidad_disponible <= 0 AND ib.cantidad_existencia = 0
            THEN 'sin_existencia'
        WHEN ib.cantidad_disponible <= 0 AND ib.cantidad_existencia > 0
            THEN 'totalmente_comprometido_o_bloqueado'
        WHEN ib.umbral_stock_minimo IS NULL
         AND ci.umbral_stock_minimo IS NOT NULL
         AND ib.unidad_medida_id <> ci.unidad_predeterminada_id
            THEN 'unidad_distinta_a_umbral_catalogo'
        WHEN COALESCE(
                ib.umbral_stock_minimo,
                CASE WHEN ib.unidad_medida_id = ci.unidad_predeterminada_id THEN ci.umbral_stock_minimo ELSE NULL END
             ) IS NULL
            THEN 'sin_umbral_configurado'
        WHEN ib.cantidad_disponible <= COALESCE(
                ib.umbral_stock_minimo,
                CASE WHEN ib.unidad_medida_id = ci.unidad_predeterminada_id THEN ci.umbral_stock_minimo ELSE NULL END
             )
            THEN 'bajo_minimo'
        ELSE 'saludable'
    END                                                    AS estado_alerta_stock,
    ib.fecha_ultimo_movimiento,
    ib.version_fila
FROM public.saldos_inventario ib
INNER JOIN public.articulos_catalogo ci
    ON ci.organizacion_id = ib.organizacion_id
   AND ci.id = ib.articulo_catalogo_id
INNER JOIN public.ubicaciones_inventario il
    ON il.organizacion_id = ib.organizacion_id
   AND il.id = ib.ubicacion_id
LEFT JOIN public.lotes_cosecha hl
    ON hl.organizacion_id = ib.organizacion_id
   AND hl.id = ib.lote_cosecha_id;

-- Vista 3: Huella productiva y comercial longitudinal por lote cosechado (FR-029, FR-045, FR-046, FR-052, FR-053)
CREATE OR REPLACE VIEW public.v_huella_productiva_trazable
WITH (security_invoker = true) AS
WITH lot_sales_agg AS (
    SELECT
        si.organizacion_id,
        si.lote_cosecha_id,
        COUNT(DISTINCT s.id)                               AS conteo_ventas_confirmadas,
        COUNT(DISTINCT s.comprador_id)                         AS conteo_compradores_distintos,
        COUNT(DISTINCT s.codigo_moneda)                    AS conteo_monedas_venta,
        CASE
            WHEN COUNT(DISTINCT s.codigo_moneda) = 1
                THEN (ARRAY_AGG(DISTINCT s.codigo_moneda ORDER BY s.codigo_moneda))[1]
            ELSE NULL
        END                                                AS moneda_venta_unica,
        COUNT(DISTINCT si.unidad_medida_id)              AS conteo_unidades_venta,
        CASE
            WHEN COUNT(DISTINCT si.unidad_medida_id) = 1
                THEN (ARRAY_AGG(DISTINCT si.unidad_medida_id ORDER BY si.unidad_medida_id))[1]
            ELSE NULL
        END                                                AS unidad_venta_unica_id,
        CASE
            WHEN COUNT(DISTINCT si.unidad_medida_id) = 1
                THEN SUM(si.cantidad)
            ELSE NULL
        END                                                AS cantidad_vendida,
        CASE
            WHEN COUNT(DISTINCT s.codigo_moneda) = 1
                THEN ROUND(
                    SUM(
                        CASE
                            WHEN s.monto_subtotal > 0
                                THEN si.monto_subtotal - (s.monto_descuento * (si.monto_subtotal / NULLIF(s.monto_subtotal, 0)))
                            ELSE si.monto_subtotal
                        END
                    ),
                    4
                )
            ELSE NULL
        END                                                AS ingreso_vendido,
        MIN(s.fecha_venta)                                     AS primera_fecha_venta,
        MAX(s.fecha_venta)                                     AS ultima_fecha_venta
    FROM public.detalles_venta si
    INNER JOIN public.ventas s
        ON s.organizacion_id = si.organizacion_id
       AND s.id = si.venta_id
    WHERE s.estado = 'confirmado'
      AND si.lote_cosecha_id IS NOT NULL
    GROUP BY si.organizacion_id, si.lote_cosecha_id
)
SELECT
    h.organizacion_id,
    h.finca_id,
    h.ciclo_produccion_id,
    h.unidad_productiva_id,
    h.cultivo_unidad_ciclo_id,
    h.id                                                   AS cosecha_id,
    h.codigo_cosecha,
    h.tipo_cosecha,
    h.fecha_cosecha,
    h.usuario_responsable_id                                  AS responsable_cosecha_id,
    h.origen_datos                                          AS origen_datos_cosecha,

    hl.id                                                  AS lote_cosecha_id,
    hl.codigo_lote,
    hl.articulo_catalogo_id,
    ci.sku,
    ci.nombre                                                AS nombre_producto,
    hl.grado_calidad,
    hl.clasificacion_calibre,
    hl.unidad_medida_id,
    hl.cantidad_producida,
    hl.cantidad_comercializable,
    hl.cantidad_rechazada,
    hl.cantidad_merma,
    hl.motivo_merma,

    hl.ubicacion_destino_id,
    il.nombre                                                AS nombre_ubicacion_destino,
    hl.movimiento_inventario_id                               AS movimiento_entrada_id,
    im.fecha_ocurrencia                                         AS fecha_entrada_inventario,
    im.ejecutado_por_usuario_id                                AS usuario_entrada_inventario_id,

    ls.conteo_ventas_confirmadas,
    ls.conteo_compradores_distintos,
    ls.moneda_venta_unica,
    ls.cantidad_vendida,
    ls.ingreso_vendido,
    CASE
        WHEN ls.cantidad_vendida IS NOT NULL
         AND ls.cantidad_vendida > 0
         AND ls.conteo_monedas_venta = 1
         AND ls.conteo_unidades_venta = 1
            THEN ROUND(ls.ingreso_vendido / NULLIF(ls.cantidad_vendida, 0), 4)
        ELSE NULL
    END                                                    AS precio_venta_promedio_ponderado,
    CASE
        WHEN hl.cantidad_comercializable > 0
         AND ls.cantidad_vendida IS NOT NULL
         AND ls.conteo_unidades_venta = 1
         AND ls.unidad_venta_unica_id = hl.unidad_medida_id
            THEN ROUND((ls.cantidad_vendida / NULLIF(hl.cantidad_comercializable, 0)) * 100, 4)
        ELSE NULL
    END                                                    AS tasa_colocacion_venta_pct,
    ls.primera_fecha_venta,
    ls.ultima_fecha_venta,
    CASE
        WHEN hl.cantidad_comercializable = 0 THEN 'lote_no_comercializable'
        WHEN ls.conteo_ventas_confirmadas IS NULL THEN 'sin_vender_en_stock_o_pendiente'
        WHEN ls.conteo_unidades_venta <> 1
          OR ls.unidad_venta_unica_id <> hl.unidad_medida_id THEN 'vendido_con_unidades_mixtas'
        WHEN ls.cantidad_vendida >= hl.cantidad_comercializable THEN 'vendido_totalmente'
        ELSE 'vendido_parcialmente'
    END                                                    AS estado_comercializacion
FROM public.cosechas h
INNER JOIN public.lotes_cosecha hl
    ON hl.organizacion_id = h.organizacion_id
   AND hl.cosecha_id = h.id
INNER JOIN public.articulos_catalogo ci
    ON ci.organizacion_id = hl.organizacion_id
   AND ci.id = hl.articulo_catalogo_id
INNER JOIN public.ubicaciones_inventario il
    ON il.organizacion_id = hl.organizacion_id
   AND il.id = hl.ubicacion_destino_id
LEFT JOIN public.movimientos_inventario im
    ON im.organizacion_id = hl.organizacion_id
   AND im.id = hl.movimiento_inventario_id
LEFT JOIN lot_sales_agg ls
    ON ls.organizacion_id = hl.organizacion_id
   AND ls.lote_cosecha_id = hl.id
WHERE h.estado = 'confirmado';

-- Vista 4: Rendimiento comercializable por superficie asignada (FR-031 · integración Dominios 2 y 3)
CREATE OR REPLACE VIEW public.v_rendimiento_superficie_ciclo
WITH (security_invoker = true) AS
WITH cycle_harvest_agg AS (
    SELECT
        h.organizacion_id,
        h.ciclo_produccion_id,
        ARRAY_AGG(DISTINCT h.finca_id ORDER BY h.finca_id)              AS fincas_cosecha_ids,
        COUNT(DISTINCT h.id)                                          AS conteo_cosechas_confirmadas,
        COUNT(DISTINCT hl.unidad_medida_id)                         AS conteo_unidades_cosecha,
        CASE
            WHEN COUNT(DISTINCT hl.unidad_medida_id) = 1
                THEN (ARRAY_AGG(DISTINCT hl.unidad_medida_id ORDER BY hl.unidad_medida_id))[1]
            ELSE NULL
        END                                                           AS unidad_cosecha_unica_id,
        CASE
            WHEN COUNT(DISTINCT hl.unidad_medida_id) = 1
                THEN SUM(hl.cantidad_comercializable)
            ELSE NULL
        END                                                           AS cantidad_comercializable_total
    FROM public.cosechas h
    INNER JOIN public.lotes_cosecha hl
        ON hl.organizacion_id = h.organizacion_id
       AND hl.cosecha_id = h.id
    WHERE h.estado = 'confirmado'
    GROUP BY h.organizacion_id, h.ciclo_produccion_id
),
cycle_area_agg AS (
    SELECT
        cu.organizacion_id,
        cu.ciclo_produccion_id,
        COUNT(cuc.id) FILTER (WHERE cuc.valor_area_asignada IS NOT NULL) AS filas_cultivo_con_area,
        COUNT(cuc.id)                                                     AS total_filas_cultivo,
        COUNT(DISTINCT cuc.unidad_area_asignada_id)
            FILTER (WHERE cuc.unidad_area_asignada_id IS NOT NULL)         AS conteo_unidades_area_distintas,
        CASE
            WHEN COUNT(DISTINCT cuc.unidad_area_asignada_id)
                 FILTER (WHERE cuc.unidad_area_asignada_id IS NOT NULL) = 1
                THEN (ARRAY_AGG(DISTINCT cuc.unidad_area_asignada_id ORDER BY cuc.unidad_area_asignada_id)
                      FILTER (WHERE cuc.unidad_area_asignada_id IS NOT NULL))[1]
            ELSE NULL
        END                                                               AS unidad_area_unica_id,
        CASE
            WHEN COUNT(cuc.id) > 0
             AND COUNT(cuc.id) FILTER (WHERE cuc.valor_area_asignada IS NOT NULL) = COUNT(cuc.id)
             AND COUNT(DISTINCT cuc.unidad_area_asignada_id)
                 FILTER (WHERE cuc.unidad_area_asignada_id IS NOT NULL) = 1
                THEN SUM(cuc.valor_area_asignada)
            ELSE NULL
        END                                                               AS area_asignada_total,
        BOOL_AND(
            cuc.valor_area_asignada IS NOT NULL
            AND u.numerador_factor IS NOT NULL
            AND u.denominador_factor IS NOT NULL
            AND u.dimension = 'area'
        )                                                                 AS todas_areas_convertibles_m2,
        SUM(
            CASE
                WHEN cuc.valor_area_asignada IS NOT NULL
                 AND u.numerador_factor IS NOT NULL
                 AND u.denominador_factor IS NOT NULL
                 AND u.dimension = 'area'
                    THEN cuc.valor_area_asignada * (u.numerador_factor / NULLIF(u.denominador_factor, 0))
                ELSE NULL
            END
        )                                                                 AS area_asignada_total_m2
    FROM public.unidades_ciclo cu
    INNER JOIN public.cultivos_unidad_ciclo cuc
        ON cuc.organizacion_id = cu.organizacion_id
       AND cuc.unidad_ciclo_id = cu.id
    LEFT JOIN public.unidades_medida u
        ON u.organizacion_id = cuc.organizacion_id
       AND u.id = cuc.unidad_area_asignada_id
    GROUP BY cu.organizacion_id, cu.ciclo_produccion_id
)
SELECT
    h.organizacion_id,
    h.ciclo_produccion_id,
    h.fincas_cosecha_ids,
    h.unidad_cosecha_unica_id,
    (COALESCE(h.conteo_unidades_cosecha, 0) > 1)                      AS tiene_unidades_cosecha_mixtas,
    h.cantidad_comercializable_total,
    a.unidad_area_unica_id,
    a.area_asignada_total,
    CASE
        WHEN COALESCE(a.total_filas_cultivo, 0) > 0
         AND a.filas_cultivo_con_area = a.total_filas_cultivo
         AND COALESCE(a.todas_areas_convertibles_m2, false)
            THEN ROUND(a.area_asignada_total_m2, 4)
        ELSE NULL
    END                                                                   AS area_asignada_total_m2,
    CASE
        WHEN COALESCE(h.conteo_unidades_cosecha, 0) <> 1 THEN NULL
        WHEN h.cantidad_comercializable_total IS NULL THEN NULL
        WHEN a.area_asignada_total IS NULL OR a.area_asignada_total <= 0 THEN NULL
        ELSE ROUND(h.cantidad_comercializable_total / NULLIF(a.area_asignada_total, 0), 4)
    END                                                                   AS rendimiento_por_unidad_area,
    CASE
        WHEN COALESCE(h.conteo_unidades_cosecha, 0) <> 1 THEN NULL
        WHEN h.cantidad_comercializable_total IS NULL THEN NULL
        WHEN COALESCE(a.total_filas_cultivo, 0) = 0 OR a.filas_cultivo_con_area <> a.total_filas_cultivo THEN NULL
        WHEN NOT COALESCE(a.todas_areas_convertibles_m2, false) THEN NULL
        WHEN a.area_asignada_total_m2 IS NULL OR a.area_asignada_total_m2 <= 0 THEN NULL
        ELSE ROUND(h.cantidad_comercializable_total / NULLIF(a.area_asignada_total_m2 / 10000.0, 0), 4)
    END                                                                   AS rendimiento_por_hectarea,
    CASE
        WHEN COALESCE(h.conteo_unidades_cosecha, 0) > 1 THEN 'cosecha_unidades_mixtas'
        WHEN h.cantidad_comercializable_total IS NULL THEN 'linea_base_produccion_insuficiente'
        WHEN COALESCE(a.total_filas_cultivo, 0) = 0 OR COALESCE(a.filas_cultivo_con_area, 0) = 0 THEN 'linea_base_area_insuficiente'
        WHEN a.filas_cultivo_con_area < a.total_filas_cultivo THEN 'linea_base_area_parcial'
        WHEN a.conteo_unidades_area_distintas > 1 AND NOT COALESCE(a.todas_areas_convertibles_m2, false)
            THEN 'area_unidades_mixtas'
        ELSE 'calculable'
    END                                                                   AS estado_linea_base_rendimiento
FROM cycle_harvest_agg h
LEFT JOIN cycle_area_agg a
    ON a.organizacion_id = h.organizacion_id
   AND a.ciclo_produccion_id = h.ciclo_produccion_id;

-- =============================================================================
-- Privilegios de mínimo privilegio para app_ejecucion (39 tablas, 4 vistas, funciones)
-- __EFMigrationsHistory permanece sin permisos para app_ejecucion.
-- =============================================================================

-- Dominio 1: Identidad, multi-tenant y gobernanza (13 tablas)
GRANT SELECT ON public.usuarios TO app_ejecucion;
GRANT INSERT (
    id, nombre_usuario, nombre_usuario_normalizado, correo, correo_normalizado,
    correo_confirmado, numero_telefono, telefono_confirmado, nombre_visible,
    hash_contrasena, sello_seguridad, mfa_habilitado, bloqueo_habilitado,
    fin_bloqueo, conteo_intentos_fallidos, estado, fecha_deshabilitacion,
    fecha_ultimo_acceso
) ON public.usuarios TO app_ejecucion;
GRANT UPDATE (
    nombre_usuario, nombre_usuario_normalizado, correo, correo_normalizado, correo_confirmado,
    numero_telefono, telefono_confirmado, nombre_visible, hash_contrasena,
    sello_seguridad, mfa_habilitado, bloqueo_habilitado, fin_bloqueo,
    conteo_intentos_fallidos, estado, fecha_deshabilitacion, fecha_ultimo_acceso
) ON public.usuarios TO app_ejecucion;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.sesiones_usuario TO app_ejecucion;

GRANT SELECT ON public.organizaciones TO app_ejecucion;
GRANT INSERT (
    id, nombre, tipo_organizacion, estado, fecha_suspension, fecha_cierre,
    estado_configuracion, fecha_configuracion_completada, codigo_pais,
    zona_horaria, moneda_predeterminada, creado_por_usuario_id
) ON public.organizaciones TO app_ejecucion;
GRANT UPDATE (
    nombre, tipo_organizacion, estado, fecha_suspension, fecha_cierre,
    estado_configuracion, fecha_configuracion_completada, codigo_pais, zona_horaria, moneda_predeterminada
) ON public.organizaciones TO app_ejecucion;

GRANT SELECT                         ON public.roles                          TO app_ejecucion;
GRANT SELECT                         ON public.permisos                    TO app_ejecucion;
GRANT SELECT                         ON public.permisos_rol               TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.membresias_organizacion       TO app_ejecucion;
GRANT SELECT, INSERT                 ON public.auditoria_membresias          TO app_ejecucion;
GRANT SELECT, INSERT                 ON public.registros_auditoria                     TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.claves_idempotencia               TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.lotes_importacion                 TO app_ejecucion;
GRANT SELECT, INSERT, DELETE         ON public.errores_importacion            TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.adjuntos                    TO app_ejecucion;

-- Dominio 2: Estructura agrícola, ciclos y operaciones (15 tablas)
GRANT SELECT                         ON public.estandares_medida     TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.unidades_medida               TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.fincas                          TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.unidades_productivas               TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.cultivos                          TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.variedades_cultivo                 TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.ciclos_produccion              TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.unidades_ciclo                    TO app_ejecucion;
GRANT SELECT                         ON public.eventos_estado_ciclo TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.cultivos_unidad_ciclo               TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.labores_campo               TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.insumos_labor                TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.mano_obra_labor                 TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.incidencias_operativas          TO app_ejecucion;
GRANT SELECT, INSERT, DELETE         ON public.evidencias_operacion             TO app_ejecucion;

-- Dominio 3: Cosecha, inventario, costos y ventas (11 tablas)
GRANT SELECT, INSERT, UPDATE         ON public.ubicaciones_inventario            TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.articulos_catalogo                  TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.cosechas                       TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.lotes_cosecha                   TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.saldos_inventario             TO app_ejecucion;
GRANT SELECT, INSERT                 ON public.movimientos_inventario            TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.categorias_costo                TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.costos_operativos              TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.compradores                         TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE         ON public.ventas                          TO app_ejecucion;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.detalles_venta                     TO app_ejecucion;

-- Vistas analíticas (solo lectura; todas con security_invoker = true)
GRANT SELECT ON public.v_resumen_economico_ciclo TO app_ejecucion;
GRANT SELECT ON public.v_posicion_inventario              TO app_ejecucion;
GRANT SELECT ON public.v_huella_productiva_trazable        TO app_ejecucion;
GRANT SELECT ON public.v_rendimiento_superficie_ciclo                  TO app_ejecucion;

-- Funciones: revocar EXECUTE a PUBLIC y habilitar solo aprovisionar_unidades_estandar para app_ejecucion
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.aprovisionar_unidades_estandar(uuid) TO app_ejecucion;

COMMIT;
