# Modelo de datos relacional y ERD del MVP (KAN-23)

**Proyecto:** AgriNexo / Everfield-SaaS  
**Tarea Jira:** KAN-23 (Database Modeling & Data Dictionary)  
**Autor y responsable:** Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)  
**Versión:** v1.0  
**Fecha:** 4 de diciembre de 2026  
**Estado:** En revisión (Tech Lead y Systems Architect)  
**Motor objetivo:** PostgreSQL 17 sobre Neon (EF Core 10 + Npgsql 10)  

---

## 1. Propósito y resumen ejecutivo

Este documento define el modelo de datos relacional del MVP Functional Alpha de AgriNexo / Everfield-SaaS conforme al **Product Requirements Document (INI-13)**, el **Software Architecture Document (INI-17)**, el **Product Roadmap (INI-14)** y la especificación técnica de arranque del backend (`Everfield-SaaS`).

El modelo comprende **39 tablas**, **173 claves foráneas**, **4 vistas analíticas** con `security_invoker = true` y **2 roles de base de datos** (`migrador_bd` y `app_ejecucion`) organizados en tres dominios:

| Dominio | Alcance | Tablas / Vistas | Artefactos relacionados |
| :--- | :--- | :--- | :--- |
| **Dominio 1: Núcleo multi-tenant, identidad y auditoría** | Identidad global, sesiones revocables, organizaciones, RBAC, membresías, auditoría inmutable, idempotencia, lotes de importación y adjuntos | 13 tablas | [Contrato de persistencia](KAN-23_Contrato_Persistencia_Backend.md), [00_roles_neon.sql](sql/00_roles_neon.sql) |
| **Dominio 2: Estructura agrícola, ciclos y operaciones** | Unidades de medida dominicanas, fincas, unidades productivas jerárquicas, cultivos, variedades, ciclos, policultivo, labores, insumos, mano de obra e incidencias | 15 tablas | [Diccionario de datos](KAN-23_Diccionario_de_Datos.md) |
| **Dominio 3: Cosecha, inventario, costos, ventas y analítica** | Cosechas parciales y totales, lotes clasificados, catálogo de ítems, almacenes, saldos sin stock negativo, ledger inmutable, costos operativos, compradores, ventas y huella productiva | 11 tablas y 4 vistas | [01..04 DDL modular](sql/01_dominio1_identidad_multitenant.sql), [05_catalogos_semilla.sql](sql/05_catalogos_semilla.sql) |

### Convenciones transversales de diseño

0. **Nomenclatura física en español ASCII:** todas las tablas, vistas, columnas, restricciones, índices, funciones, roles y estados de dominio usan español en `snake_case` sin tildes y con `ñ` normalizada a `n` (por ejemplo `organizaciones`, `ciclos_produccion`, `tamano_bytes`, `hash_contrasena`), respetando el límite de 63 bytes de PostgreSQL.

1. **Aislamiento multi-tenant estructural (Pool-first Hybrid Tenancy):** toda tabla de ámbito organizacional incluye `organizacion_id uuid NOT NULL` y declara `UNIQUE (organizacion_id, id)`. Las tablas operativas y de gobierno referencian directamente `organizaciones(id)`, mientras que `auditoria_membresias` e `errores_importacion` llegan a la organización mediante clave foránea compuesta hacia su tabla padre (`membresias_organizacion` e `lotes_importacion`). Todas las claves foráneas dentro del mismo tenant son compuestas `(organizacion_id, <referencia_id>)`, impidiendo relaciones cruzadas entre organizaciones en el motor. En Alpha el aislamiento de lectura depende de los filtros obligatorios del servidor sobre `organizacion_id`, con `app_ejecucion` en `NOBYPASSRLS` preparado para activar RLS.
2. **Claves primarias y concurrencia optimista:** 38 tablas usan `id uuid NOT NULL DEFAULT gen_random_uuid()` compatible con UUIDv7 generado en la aplicación (`permisos_rol` usa clave primaria compuesta `(rol_id, permiso_id)`). Las tablas mutables con `version_fila` usan el trigger `public.actualizar_fila()`, que fija `fecha_modificacion = now()` e incrementa `version_fila = OLD.version_fila + 1` para soportar ETag e `If-Match`; `roles` usa `public.actualizar_fecha_modificacion()`.
3. **Registros inmutables (append-only):** las cuatro bitácoras críticas (`auditoria_membresias`, `registros_auditoria`, `eventos_estado_ciclo` e `movimientos_inventario`) comparten el trigger `public.impedir_mutacion()` en eventos `BEFORE UPDATE OR DELETE` y `BEFORE TRUNCATE`, impidiendo mutación o truncado incluso para `migrador_bd`. Además, `app_ejecucion` no tiene permisos `UPDATE`, `DELETE` ni `TRUNCATE` sobre ninguna de ellas, y en `eventos_estado_ciclo` solo posee `SELECT` (la escritura ocurre mediante el trigger `SECURITY DEFINER` de `ciclos_produccion`).
4. **Precisión numérica, moneda y unidades explícitas:** cantidades, superficies e importes usan `numeric(18,4)`. Las monedas usan `char(3)` ISO 4217 con valor predeterminado `'DOP'`. Toda superficie, consumo, cosecha y venta referencia una unidad explícita mediante clave foránea compuesta hacia `unidades_medida(organizacion_id, id)`.
5. **Procedencia y fechas UTC:** toda marca de tiempo usa `timestamptz` en UTC. Los Dominios 2 y 3 registran `origen_datos` (`manual`, `importado`, `derivado_sistema`, `externo`); las entidades importables del Dominio 2 enlazan además `lote_importacion_id` hacia `lotes_importacion(organizacion_id, id)` con `CHECK` de consistencia.

---

## 2. Arquitectura global del modelo (vista entre dominios)

```mermaid
erDiagram
    organizaciones ||--o{ membresias_organizacion : "agrupa miembros"
    usuarios ||--o{ membresias_organizacion : "pertenece"
    roles ||--o{ membresias_organizacion : "asigna rol"
    organizaciones ||--o{ unidades_medida : "usa medidas"
    organizaciones ||--o{ fincas : "administra"
    fincas ||--o{ unidades_productivas : "contiene"
    organizaciones ||--o{ ciclos_produccion : "ejecuta"
    ciclos_produccion ||--o{ unidades_ciclo : "abarca"
    unidades_productivas ||--o{ unidades_ciclo : "participa"
    unidades_ciclo ||--o{ cultivos_unidad_ciclo : "policultivo"
    unidades_ciclo |o--o{ labores_campo : "registra labores"
    labores_campo ||--o{ insumos_labor : "consume insumos"
    organizaciones ||--o{ articulos_catalogo : "cataloga"
    articulos_catalogo ||--o{ saldos_inventario : "controla saldo"
    saldos_inventario ||--o{ movimientos_inventario : "ledger inmutable"
    insumos_labor |o--o| movimientos_inventario : "salida insumo"
    ciclos_produccion ||--o{ cosechas : "produce"
    cosechas ||--o{ lotes_cosecha : "clasifica lotes"
    lotes_cosecha |o--o| movimientos_inventario : "entrada cosecha"
    ciclos_produccion |o--o{ costos_operativos : "acumula costos"
    organizaciones ||--o{ compradores : "comercializa con"
    compradores ||--o{ ventas : "compra"
    ventas ||--o{ detalles_venta : "detalla"
    detalles_venta |o--o| movimientos_inventario : "salida venta"
```

---

## 3. Trazabilidad con PRD, SAD y OpenSpec

### 3.1 Dominio 1: Núcleo multi-tenant, identidad y auditoría


#### 1.1 Alcance

Incluido en este dominio:

- Identidad global del usuario y sesiones revocables en servidor (respaldo del `ITicketStore` de la cookie `__Host-Everfield.Session`).
- Directorio de organizaciones (tenants) con estado, tipo, setup mínimo y ubicación de datos (pool/silo).
- Catálogo global de roles y permisos; membresías usuario↔organización con estado y auditoría propia.
- Auditoría transversal de cambios críticos (SEC-004), claves de idempotencia por tenant, lotes de importación con errores por fila y metadatos de adjuntos (binario en Azure Blob Storage).

Fuera de este dominio (se modelan en Dominios 2 y 3 o en etapas posteriores):

- Fincas, unidades productivas, cultivos y ciclos (Dominio 2), y con ellos el ámbito de permisos por finca (`alcances_finca_membresia`, FR-004 nivel finca).
- Operaciones, cosecha, inventario, costos y ventas (Dominios 2 y 3). Esos módulos **consumen** `registros_auditoria`, `claves_idempotencia`, `lotes_importacion` y `adjuntos` según el contrato de §5.4.
- Invitaciones por correo a personas sin cuenta (`invitaciones_organizacion`, BETA con INT-004), inicios de sesión externos OIDC (`accesos_externos_usuario`), elevación de soporte (`permisos_acceso_soporte`, RC), consentimientos (RC/GA) y planes/suscripción (GA).

#### 1.2 Matriz de trazabilidad

| Requisito | Fuente | Cobertura en el modelo | Tablas |
| :---- | :---- | :---- | :---- |
| FR-001 Identidad multi-organización | PRD §5.1 | Identidad global separada de la membresía; una persona tiene N membresías con roles distintos. | `usuarios`, `membresias_organizacion` |
| FR-002 Tenant y finca | PRD §5.1 · SAD §6 | `organizaciones` es el tenant lógico; `organizacion_id` en todo recurso organizacional; FK compuestas. | `organizaciones` + todas las tablas de tenant |
| FR-003 Invitaciones y desactivación auditadas | PRD §5.1 · OpenSpec `organization-access` | Estados `invited/active/inactive`; desactivar no borra la fila ni la autoría; cada cambio genera fila de auditoría en la misma transacción. | `membresias_organizacion`, `auditoria_membresias` |
| FR-004 Permisos por función y ámbito | PRD §5.1 · SAD §8 | RBAC: rol por membresía, permisos por rol. Ámbito organización en este dominio; ámbito finca/unidad en Dominio 2. | `roles`, `permisos`, `permisos_rol`, `membresias_organizacion` |
| FR-007 Alta y setup mínimo | PRD §5.2 | `estado_configuracion` (`borrador`/`completado`) independiente de `estado`; el borrador se conserva y se reanuda. | `organizaciones` |
| FR-012 Importación tabular | PRD §5.2 · SAD §10 | Lote con mapeo, versión de plantilla, hash del archivo, contadores y errores por fila; el archivo fuente es un adjunto. | `lotes_importacion`, `errores_importacion`, `adjuntos` |
| FR-022 Notas y evidencias adjuntas | PRD §5.4 · SAD §7 | Metadatos del archivo en BD, binario en almacenamiento privado, ruta prefijada por tenant. Los vínculos con labores/incidencias se definen en Dominio 2. | `adjuntos` |
| FR-053 Huella productiva trazable | PRD §5.9 | Autor, fuente (`origen`), fecha UTC, versión y motivo en cada cambio crítico; historial no destructivo. | `registros_auditoria` |
| FR-077 / SEC-006 Soporte con elevación auditada | PRD §5.14, §6.2 | `tipo_actor = 'soporte'` con motivo obligatorio en `registros_auditoria`; `usuarios.es_personal_plataforma` exige MFA. La concesión temporal se modela en RC. | `registros_auditoria`, `usuarios` |
| FR-078 / FR-079 Planes y ciclo de vida (GA) | PRD §5.14 | Preparado: `organizaciones.codigo_plan`, `estado` (`active/suspended/closed`). Suscripción detallada en GA. | `organizaciones` |
| FR-080 Importación segura y rollback lógico | PRD §5.14 | Estados `committed/rolled_back`, motivo de rollback, unicidad de archivo confirmado por tipo de entidad; los registros importados referencian el lote. | `lotes_importacion`, `registros_auditoria` |
| SEC-001 Autenticación y recuperación | PRD §6.2 · SAD §8 | Hash de contraseña (ASP.NET Core Identity), `sello_seguridad`, bloqueo por intentos, MFA; nunca se guarda la contraseña ni el token de sesión en claro. | `usuarios`, `sesiones_usuario` |
| SEC-002 Autorización en servidor | PRD §6.2 | La membresía y sus permisos se leen en cada solicitud; índices diseñados para esa consulta. | `membresias_organizacion`, `permisos_rol` |
| SEC-003 Segregación hybrid tenancy | PRD §6.2 · SAD §6 | FK compuestas por tenant; `modo_tenancy` y `ubicacion_datos` en el directorio; RLS preparada (el [Contrato de persistencia](KAN-23_Contrato_Persistencia_Backend.md#7-evolución-a-row-level-security)). | Todas |
| SEC-004 Auditoría de registros | PRD §6.2 · SAD §7 | Tablas de auditoría solo-inserción, protegidas por grants y trigger. | `registros_auditoria`, `auditoria_membresias` |
| SEC-005 Secretos | PRD §6.2 | Ninguna tabla guarda secretos en claro: `hash_token` (SHA-256), ticket protegido por Data Protection, `ubicacion_datos` es una clave lógica, no una cadena de conexión. | `sesiones_usuario`, `organizaciones` |
| SEC-007 Archivos | PRD §6.2 · SAD §8 | Tipo MIME, tamaño, SHA-256 y estado de cuarentena verificados antes de habilitar descarga. | `adjuntos` |
| DATA-004 Fuente y linaje | PRD §6.3 | Dominio `origen` común (`manual/import/system/external/sensor`). | `registros_auditoria`, `adjuntos` |
| NFR-005 Escalabilidad sin fugas | PRD §6.1 | Índices con `organizacion_id` como primera columna; mismo esquema en pool y silo. | Todas |
| NFR-010 / Regla 7.2 Idempotencia | PRD §6.1, §7.2 · SAD §7, §10 | Clave única por `(organizacion_id, operacion, clave_idempotencia)` + hash de la solicitud + respuesta registrada. | `claves_idempotencia` |
| INT-001 Import/export versionado | PRD §6.4 | `version_plantilla` y registro de errores por lote. | `lotes_importacion`, `errores_importacion` |
| OpenSpec `user-authentication` | Spec | Sesión revocable con vigencia absoluta (8 h), rechazo genérico, `401` tras cierre o expiración. | `usuarios`, `sesiones_usuario` |
| OpenSpec `organization-access` | Spec | Unicidad usuario–organización, lista de organizaciones activas con membresía activa, `403` vs `404`, desactivación efectiva con sesión vigente. | `organizaciones`, `membresias_organizacion`, `roles` |
| OpenSpec `design.md` · Contrato de persistencia | Design | Identidad global, sesión, organización, membresía, rol y auditoría de membresía; FK con `organizacion_id`; roles Neon separados; migraciones únicas EF Core. | Dominio 1 y contrato de persistencia + §5 |
| OpenSpec tareas 1.1, 1.3, 3.1, 4.1, 4.2 | Tasks | Acuerdo de entidades y responsables, roles Neon pooled/directo, migración inicial verificable, alta atómica org + admin, auditoría de membresías. | §4, §5 |

---

### 3.2 Dominio 2: Estructura agrícola, ciclos y operaciones de campo


El esquema usa PostgreSQL 17 sobre Neon con Hybrid Tenancy Pool-first. EF Core 10 y Npgsql 10 usan el mismo modelo en bases compartidas y dedicadas. El Functional Alpha incluye estructura de finca, catálogo de cultivos, ciclo de vida, policultivo, labores, consumos, mano de obra e incidencias. Las ampliaciones Beta y RC de la tabla definen contratos de evolución.

| Requisito | Etapa | Tablas y comportamiento |
| --- | --- | --- |
| FR-008 | Alpha | `fincas`, `unidades_medida`. Finca con responsable, localidad y superficie aproximada. El GPS es opcional. |
| FR-009 | Alpha | `unidades_productivas`. Varias unidades activas por finca, físicas o lógicas, con jerarquía opcional. |
| FR-010 | Alpha | `cultivos`, `variedades_cultivo`, `unidades_medida`. Catálogo genérico por organización, variedad opcional y unidad de producción explícita. |
| FR-011 | Beta | `cultivos`, `cultivos_unidad_ciclo`, `labores_campo`. Añadir plantillas versionadas que copien valores editables a las nuevas filas. Una edición de la plantilla solo afecta aplicaciones futuras. |
| FR-014 | Alpha | `ciclos_produccion`, `unidades_ciclo`, `unidades_productivas`. Un ciclo agrupa varias unidades y puede operar sobre una unidad lógica. |
| FR-015 | Alpha | `unidades_ciclo`, `cultivos_unidad_ciclo`. Una unidad admite varios cultivos, variedades y ciclos concurrentes, con superficie o proporción opcionales. |
| FR-016 | Alpha | `cultivos_unidad_ciclo`. Registra variedad, fecha de establecimiento, superficie, densidad, método y estimación de cosecha. La validación agronómica depende del tipo de unidad y del método. |
| FR-017 | Alpha | `ciclos_produccion`, `eventos_estado_ciclo`. Transiciones válidas, motivos de suspensión, cancelación y reapertura, y bitácora con actor. El servicio comprueba el permiso de reapertura. |
| FR-018 | Beta | `labores_campo`, `unidades_ciclo`. Calcular vencimientos con la fecha planificada y la ausencia de ejecución. Conservar fechas planificadas y reales para comparar. |
| FR-019 | Beta | `ciclos_produccion`, `unidades_ciclo`, `cultivos_unidad_ciclo`, `labores_campo`. Clonar configuración y tareas planificadas con nuevos identificadores. Las comparativas usan unidades normalizadas y hechos confirmados del Dominio 3. |
| FR-020 | Alpha | `labores_campo`, `unidades_productivas`, `unidades_ciclo`. Tipo canónico, responsable, fechas y estado de la labor, con contexto de unidad o de ciclo y unidad. |
| FR-021 | Alpha | `insumos_labor`, `mano_obra_labor`, `unidades_medida`, `articulos_catalogo`, `movimientos_inventario`. Cantidades, horas, participantes, importes y consumo trazable. |
| FR-022 | Alpha | `labores_campo`, `incidencias_operativas`, `evidencias_operacion`, `adjuntos`. Notas, autoría, fecha, GPS opcional y varias evidencias por registro. |
| FR-023 | Beta | `labores_campo`, `unidades_ciclo`. Añadir series con zona horaria, frecuencia y ocurrencias con clave única para programar tareas y recordatorios sin duplicar ejecuciones. |
| FR-024 | Beta | `labores_campo`. Añadir un catálogo organizacional de tipos personalizados y conservar `tipo_labor` como clasificación canónica de cada labor. |
| FR-025 | RC | `labores_campo`, `evidencias_operacion`, `adjuntos`. Añadir reglas por organización y tipo, evidencias tipificadas y decisiones de aprobación. El servicio valida estos requisitos antes de confirmar. |
| FR-064 | Beta | `incidencias_operativas`, `evidencias_operacion`. Reusar período, fenómeno, unidad, notas, fotos y GPS. Añadir filas de impacto que distingan daños declarados de mediciones validadas. |

El diseño sigue los límites de *Farm & Cycle Management* y *Agricultural Operations* del SAD §5. Aplica la segregación por organización del SAD §6 y el contrato de consistencia, auditoría y procedencia del SAD §7. Las etapas corresponden al mapa del roadmap §3 y al Functional Alpha §4.1. **PRD (INI-13)**, **SAD (INI-17)**, **Product Roadmap (INI-14)**

### 3.3 Dominio 3: Cosecha, inventario, costos, ventas y huella productiva


#### 1.1 Módulos SAD cubiertos

De acuerdo con `INI-17_SAD.md` (§ 5 Arquitectura lógica y módulos), este dominio materializa la persistencia relacional de cinco módulos del Functional Alpha y deja preparados los puntos de extensión para Beta, RC y GA sin requerir migraciones disruptivas:

1. **Production & Harvest** (`cosechas`, `lotes_cosecha`).
2. **Inventory Management** (`articulos_catalogo`, `ubicaciones_inventario`, `saldos_inventario`, `movimientos_inventario`).
3. **Operational Costs** (`categorias_costo`, `costos_operativos`).
4. **Sales Management** (`compradores`, `ventas`, `detalles_venta`).
5. **Analytics & Reporting** (`v_resumen_economico_ciclo`, `v_posicion_inventario`, `v_huella_productiva_trazable` y patrón de rendimiento por superficie).

#### 1.2 Matriz de trazabilidad FR → Tablas / Vistas

| FR / CAP | Stage | Requisito resumido | Tablas / Vistas en Dominio 3 | Cobertura y notas de diseño |
| :--- | :---: | :--- | :--- | :--- |
| **FR-026 · CAP-05** | ALPHA | Eventos de cosecha parciales o totales por ciclo/unidad | `cosechas` | `tipo_cosecha` (`parcial`/`final`), vínculo a `ciclos_produccion`, `unidades_productivas`, `cultivos_unidad_ciclo`, `labores_campo`, responsable y estado. |
| **FR-027 · CAP-05** | ALPHA | Clasificación de producto (categoría, calidad, tamaño, condición) | `lotes_cosecha`, `cosechas` | Lotes por evento con `grado_calidad`, `clasificacion_calibre`, `clasificacion_condicion`; `cosechas.cantidad_total_reportada` permite detectar discrepancias contra la suma de lotes. |
| **FR-028 · CAP-05** | ALPHA | Distinguir producido, comercializable, rechazado y merma con causa y disposición | `lotes_cosecha` | `CHECK (cantidad_comercializable + cantidad_rechazada + cantidad_merma = cantidad_producida)` y exigencia de `motivo_merma` cuando hay rechazo o merma. |
| **FR-029 · CAP-05** | ALPHA | Entrada de inventario trazable y única desde cosecha confirmada | `lotes_cosecha`, `movimientos_inventario`, `saldos_inventario` | Enlace bidireccional (`lotes_cosecha.movimiento_inventario_id` y `movimientos_inventario.tipo_origen = 'lote_cosecha'`) + índice único parcial por `origen_id`. |
| **FR-030 · CAP-05** | BETA | Unidades métricas/locales y conversiones compatibles | `cosechas`, `lotes_cosecha`, `articulos_catalogo`, `movimientos_inventario`, `detalles_venta` | Referencia compuesta `FOREIGN KEY (organizacion_id, <unidad>) -> unidades_medida(organizacion_id, id)` y congelamiento de `factor_conversion_unidad` en `lotes_cosecha`; vistas bloquean divisiones entre unidades heterogéneas. |
| **FR-031 · CAP-05** | BETA | Rendimiento por superficie/unidad y por ciclo | `v_resumen_economico_ciclo` + vista `v_rendimiento_superficie_ciclo` (sección 4 del Diccionario de datos) | Cálculo con `NULLIF`/guardas explícitas y estado de línea base; evita `0` ficticio ante superficie faltante. |
| **FR-032 · CAP-06** | ALPHA | Catálogo de existencias (insumos y productos agrícolas sin duplicar identidad) | `articulos_catalogo`, `ubicaciones_inventario` | `tipo_articulo` soporta `insumo`, `producto_agricola` y `doble_proposito` (ej. semilla producida y reutilizada). |
| **FR-033 · CAP-06** | ALPHA | Movimientos auditables vinculados a origen | `movimientos_inventario` | Ledger inmutable (`append-only`) con `tipo_movimiento`, `cantidad`, `variacion_cantidad`, `tipo_origen`, `origen_id`, `motivo`, `ejecutado_por_usuario_id` y `fecha_ocurrencia`. |
| **FR-034 · CAP-06** | ALPHA | Consumo único de insumos al confirmar labor | `movimientos_inventario`, `saldos_inventario` | `tipo_origen = 'labor_campo'`, `origen_id = labor_campo_id` + `UNIQUE (organizacion_id, clave_idempotencia)`. |
| **FR-035 · CAP-06** | ALPHA | Prevención de inventario negativo por defecto | `saldos_inventario`, `movimientos_inventario` | `CHECK (cantidad_existencia >= 0)`, `CHECK (saldo_posterior >= 0)` y actualización condicionada/bloqueada. |
| **FR-036 · CAP-06** | BETA | Multi-almacén, lotes, proveedor, costo de referencia y vencimiento | `ubicaciones_inventario`, `saldos_inventario`, `movimientos_inventario`, `articulos_catalogo` | Ubicaciones por finca/org, `lote_cosecha_id`, `codigo_lote_proveedor`, `nombre_proveedor`, `fecha_vencimiento`, `grupo_transferencia_id` y `costo_unitario_promedio`. |
| **FR-037 · CAP-06** | BETA | Stock mínimo y disponibilidad (`físico - reservado - bloqueado`) | `saldos_inventario`, `articulos_catalogo`, `v_posicion_inventario` | Columna generada `cantidad_disponible`, `CHECK (cantidad_reservada + cantidad_bloqueada <= cantidad_existencia)` y umbrales `umbral_stock_minimo`. |
| **FR-038 · CAP-06** | BETA | Devoluciones y conciliación con saldo anterior/nuevo y motivo | `movimientos_inventario` | Tipos `devolucion_entrada`, `devolucion_salida`, `ajuste_entrada`, `ajuste_salida`, `reversion`, snapshot `saldo_anterior`/`saldo_posterior` y `motivo NOT NULL`. |
| **FR-039 · CAP-07** | ALPHA | Costos operativos vinculados (insumos, mano de obra, maquinaria, combustible, transporte) | `categorias_costo`, `costos_operativos` | `categoria_canonica` en `categorias_costo`; vínculos opcionales compuestos a finca, unidad, ciclo, labor, ítem y movimiento. |
| **FR-040 · CAP-07** | ALPHA | Costos operativos descriptivos (sin libro mayor, fiscalidad ni nómina) | `costos_operativos`, `v_resumen_economico_ciclo` | Modelo operativo sin cuentas GL ni asientos fiscales; vistas etiquetadas como indicadores operativos descriptivos. |
| **FR-041 · CAP-07** | ALPHA | Costo de producción por ciclo y costo unitario sin división por cero | `costos_operativos`, `v_resumen_economico_ciclo` | Agregación sin *fan-out*, `NULL` ante denominador cero o unidades mixtas, y columna `estado_costo_unitario`. |
| **FR-042 · CAP-07** | BETA | Asignación de costos comunes sin sobrescribir importe original | `costos_operativos` | Campos `alcance_asignacion` y `base_prorrateo` listos para tabla hija `operational_cost_allocations` en Beta sin alterar `monto`. |
| **FR-043 · CAP-07** | BETA | Ingresos y margen operacional descriptivo sin credit scoring | `ventas`, `detalles_venta`, `costos_operativos`, `v_resumen_economico_ciclo` | `margen_operativo_descriptivo` y banderas `tiene_costos_confirmados` / `tiene_ventas_confirmadas`; nunca produce score crediticio. |
| **FR-044 · CAP-08** | ALPHA | Directorio de compradores con identificación operativa, contactos y condiciones | `compradores` | `tipo_comprador`, `tipo_identificacion_operativa/number`, contacto y `notas_condiciones_comerciales`. |
| **FR-045 · CAP-08** | ALPHA | Venta simple sin pedido con impacto único en inventario y vínculo a ciclo/lote | `ventas`, `detalles_venta`, `movimientos_inventario` | Confirmación atómica que vincula `detalles_venta.movimiento_inventario_id` con `tipo_movimiento = 'despacho_venta'` único por línea. |
| **FR-046 · CAP-08** | ALPHA | Historial consultable de precios, cantidades, fechas y compradores | `ventas`, `detalles_venta`, `compradores`, `v_huella_productiva_trazable` | Índices compuestos por fecha, comprador y producto para reconstrucción histórica rápida. |
| **FR-047 · CAP-08** | BETA | Estado informativo de pago (`pendiente`/`parcial`/`pagado`) sin reemplazar CxC | `ventas` | `estado_pago`, `monto_pagado_reportado` y `notas_pago` diferenciados del `monto_total` comercial. |
| **FR-048 · CAP-08** | BETA | Pedidos y reservas sin inventario negativo | `ventas`, `saldos_inventario` | `saldos_inventario.cantidad_reservada` y `ventas.estado_cumplimiento` preparan el flujo de reserva y backorder de Beta. |
| **FR-049 · CAP-08** | BETA | Despacho, entrega total/parcial y devoluciones | `ventas`, `movimientos_inventario` | `estado_cumplimiento` (`parcialmente_despachado`, `despachado`, `entregado`, `devuelto`) y `devolucion_entrada` en ledger. |
| **FR-050 · CAP-08** | GA | Documentación operativa comercial interna, diferenciada expresamente de e-CF | `ventas` | `codigo_referencia_interna`, `clasificacion_documento = 'interno_no_fiscal'` y `CHECK (es_documento_fiscal = false)`. |
| **FR-051 · CAP-09** | ALPHA | Panel de estado agrícola basado en registros confirmados | `v_resumen_economico_ciclo`, `v_posicion_inventario` | Filtra estrictamente registros confirmados y expone `organizacion_id` y `finca_id` con `security_invoker = true`. |
| **FR-052 · CAP-09** | ALPHA | Reportes exportables por ciclo, producción, inventario y ventas | Vistas sección 4 del Diccionario de datos | Proyecciones deterministas con moneda, unidad, periodo y estado de completitud listos para CSV/XLSX/PDF. |
| **FR-053 · CAP-09** | ALPHA | Huella productiva trazable longitudinal con autor, fuente y ciclos cerrados | `v_huella_productiva_trazable` | Cadena `ciclos_produccion -> cosechas -> lotes_cosecha -> movimientos_inventario -> detalles_venta -> ventas` preservando `origen_datos` y autoría. |
| **FR-054 · CAP-09** | BETA | Comparación y brechas; ausencia de línea base produce estado explícito, nunca `0` | `v_resumen_economico_ciclo` + patrón sección 4 del Diccionario de datos | Columnas `estado_costo_unitario` y `estado_margen` devuelven `'insufficient_*_baseline'` y métricas `NULL`. |
| **FR-055 · CAP-09** | BETA | Calidad y completitud de datos diferenciada de desempeño financiero | `v_resumen_economico_ciclo` | Banderas explícitas `tiene_linea_base_cosecha`, `tiene_costos_confirmados`, `tiene_ventas_confirmadas`, `tiene_unidades_cosecha_mixtas`. |
| **FR-056 · CAP-09** | RC | Panel multi-finca y agregados autorizados sin fuga entre tenants | Vistas sección 4 del Diccionario de datos | `WITH (security_invoker = true)` + proyección de `organizacion_id` y `finca_id` compatible con RLS y servicio de compartición. |
| **FR-057 · CAP-09** | GA | Reportes programados respetando permisos vigentes | Vistas sección 4 del Diccionario de datos | Sin `SECURITY DEFINER`; la ejecución programada evalúa siempre el contexto de organización y permisos vigentes. |

---

### 3.4 Requisitos Alpha transversales sin tablas dedicadas

| Requisito | Etapa | Impacto en base de datos |
| :--- | :--- | :--- |
| **FR-058 · CAP-11** | ALPHA | Validación de interfaz web responsive en móvil y escritorio. No exige tablas propias; consume directamente los flujos operativos de `labores_campo`, `cosechas` y `ventas` respetando concurrencia (`version_fila`) e idempotencia. |

---

## 4. Diagramas entidad-relación por dominio

### 4.1 ERD Dominio 1: Identidad, sesiones, organizaciones y auditoría


Las relaciones marcadas como compuestas usan `(organizacion_id, <ref>_id)`. Las referencias a `usuarios` son simples porque la identidad es global.

```mermaid
erDiagram
    usuarios ||--o{ sesiones_usuario : "abre"
    usuarios ||--o{ membresias_organizacion : "pertenece"
    usuarios ||--o{ organizaciones : "crea (created_by)"
    organizaciones ||--o{ membresias_organizacion : "tiene"
    roles ||--o{ membresias_organizacion : "asignado a"
    roles ||--o{ permisos_rol : "concede"
    permisos ||--o{ permisos_rol : "incluida en"
    membresias_organizacion ||--o{ auditoria_membresias : "historial (FK compuesta)"
    usuarios ||--o{ auditoria_membresias : "actor"
    organizaciones |o--o{ registros_auditoria : "eventos de tenant"
    usuarios |o--o{ registros_auditoria : "actor"
    lotes_importacion |o--o{ registros_auditoria : "origen importación (FK compuesta)"
    organizaciones ||--o{ claves_idempotencia : "operaciones"
    usuarios ||--o{ claves_idempotencia : "solicitante"
    organizaciones ||--o{ adjuntos : "archivos"
    usuarios ||--o{ adjuntos : "sube"
    organizaciones ||--o{ lotes_importacion : "lotes"
    adjuntos |o--o{ lotes_importacion : "archivo fuente (FK compuesta)"
    usuarios ||--o{ lotes_importacion : "crea"
    lotes_importacion ||--o{ errores_importacion : "errores por fila (FK compuesta)"

    usuarios {
        uuid id PK
        text nombre_usuario
        text nombre_usuario_normalizado UK
        text correo
        text correo_normalizado UK
        text hash_contrasena
        text sello_seguridad
        text estado
        boolean es_personal_plataforma
        integer version_fila
    }
    sesiones_usuario {
        uuid id PK
        uuid usuario_id FK
        bytea hash_token UK
        bytea ticket_sesion
        timestamptz fecha_expiracion
        timestamptz fecha_revocacion
    }
    organizaciones {
        uuid id PK
        text nombre
        text tipo_organizacion
        text estado
        text estado_configuracion
        text modo_tenancy
        text ubicacion_datos
        uuid creado_por_usuario_id FK
        integer version_fila
    }
    roles {
        uuid id PK
        text codigo UK
        text nombre
        boolean es_asignable
    }
    permisos {
        uuid id PK
        text codigo UK
        text modulo
    }
    permisos_rol {
        uuid rol_id PK, FK
        uuid permiso_id PK, FK
    }
    membresias_organizacion {
        uuid id PK
        uuid organizacion_id FK
        uuid usuario_id FK
        uuid rol_id FK
        text estado
        integer version_fila
    }
    auditoria_membresias {
        uuid id PK
        uuid organizacion_id FK
        uuid membresia_id FK
        uuid usuario_actor_id FK
        text accion
        timestamptz fecha_ocurrencia
    }
    registros_auditoria {
        uuid id PK
        uuid organizacion_id FK
        text tipo_entidad
        uuid entidad_id
        text accion
        text tipo_actor
        text origen
        uuid lote_importacion_id FK
        timestamptz fecha_ocurrencia
    }
    claves_idempotencia {
        uuid id PK
        uuid organizacion_id FK
        text operacion
        text clave_idempotencia
        bytea hash_solicitud
        text estado
        timestamptz fecha_expiracion
    }
    adjuntos {
        uuid id PK
        uuid organizacion_id FK
        text clave_almacenamiento UK
        text tipo_contenido
        bigint tamano_bytes
        bytea sha256
        text estado
    }
    lotes_importacion {
        uuid id PK
        uuid organizacion_id FK
        text tipo_entidad
        integer version_plantilla
        uuid adjunto_origen_id FK
        bytea sha256_archivo
        text estado
        integer version_fila
    }
    errores_importacion {
        uuid id PK
        uuid organizacion_id FK
        uuid lote_importacion_id FK
        integer numero_fila
        text codigo_error
    }
```

---

### 4.2 ERD Dominio 2: Fincas, parcelas, cultivos, ciclos y operaciones


Cada FK organizacional usa `organizacion_id` y el identificador del padre. El diagrama omite las relaciones repetidas hacia `organizaciones` y `lotes_importacion`. El diccionario documenta ambas.

```mermaid
erDiagram
    estandares_medida |o..o{ unidades_medida : "define unidad estándar"
    organizaciones ||..o{ fincas : administra
    usuarios ||..o{ fincas : "es responsable"
    unidades_medida |o..o{ fincas : "mide superficie"
    fincas ||..o{ unidades_productivas : contiene
    unidades_productivas |o..o{ unidades_productivas : agrupa
    unidades_medida |o..o{ unidades_productivas : "mide superficie"
    unidades_medida ||..o{ cultivos : "mide producción"
    cultivos ||..o{ variedades_cultivo : ofrece
    ciclos_produccion |o..o{ ciclos_produccion : "origina clon"
    ciclos_produccion ||..o{ unidades_ciclo : abarca
    unidades_productivas ||..o{ unidades_ciclo : participa
    ciclos_produccion ||..o{ eventos_estado_ciclo : registra
    usuarios ||..o{ eventos_estado_ciclo : ejecuta
    unidades_ciclo ||..o{ cultivos_unidad_ciclo : distribuye
    cultivos ||..o{ cultivos_unidad_ciclo : identifica
    variedades_cultivo |o..o{ cultivos_unidad_ciclo : especifica
    unidades_medida |o..o{ cultivos_unidad_ciclo : "mide superficie y producción"
    unidades_productivas |o..o{ labores_campo : "ubica sin ciclo"
    unidades_ciclo |o..o{ labores_campo : "ubica en ciclo"
    usuarios ||..o{ labores_campo : "es responsable"
    usuarios |o..o{ labores_campo : confirma
    labores_campo ||..o{ insumos_labor : consume
    articulos_catalogo ||..o{ insumos_labor : identifica
    movimientos_inventario |o..o| insumos_labor : contabiliza
    unidades_medida ||..o{ insumos_labor : "mide consumo"
    labores_campo ||..o{ mano_obra_labor : ocupa
    usuarios |o..o{ mano_obra_labor : participa
    unidades_productivas |o..o{ incidencias_operativas : "ubica sin ciclo"
    unidades_ciclo |o..o{ incidencias_operativas : "ubica en ciclo"
    usuarios ||..o{ incidencias_operativas : registra
    labores_campo |o..o{ evidencias_operacion : "documenta labor"
    incidencias_operativas |o..o{ evidencias_operacion : "documenta incidencia"
    adjuntos ||..o{ evidencias_operacion : aporta
    usuarios ||..o{ evidencias_operacion : vincula
```

### 4.3 ERD Dominio 3: Cosecha, inventario, costos y ventas


```mermaid
erDiagram
    organizaciones ||--o{ ubicaciones_inventario : "tenant"
    organizaciones ||--o{ articulos_catalogo : "tenant"
    organizaciones ||--o{ cosechas : "tenant"
    organizaciones ||--o{ lotes_cosecha : "tenant"
    organizaciones ||--o{ saldos_inventario : "tenant"
    organizaciones ||--o{ movimientos_inventario : "tenant"
    organizaciones ||--o{ categorias_costo : "tenant"
    organizaciones ||--o{ costos_operativos : "tenant"
    organizaciones ||--o{ compradores : "tenant"
    organizaciones ||--o{ ventas : "tenant"
    organizaciones ||--o{ detalles_venta : "tenant"

    fincas |o--o{ ubicaciones_inventario : "ubica"
    fincas ||--o{ cosechas : "produce"
    fincas |o--o{ costos_operativos : "imputa"
    fincas |o--o{ ventas : "origina"

    ciclos_produccion ||--o{ cosechas : "agrupa"
    ciclos_produccion |o--o{ costos_operativos : "acumula"
    ciclos_produccion |o--o{ detalles_venta : "atribuye"
    unidades_productivas |o--o{ cosechas : "delimita"
    unidades_productivas |o--o{ costos_operativos : "imputa"
    cultivos_unidad_ciclo |o--o{ cosechas : "detalla"
    labores_campo |o--o{ cosechas : "ejecuta"
    labores_campo |o--o{ costos_operativos : "genera"

    cultivos |o--o{ articulos_catalogo : "clasifica"
    variedades_cultivo |o--o{ articulos_catalogo : "especifica"
    unidades_medida ||--o{ articulos_catalogo : "unidad_base"

    ubicaciones_inventario |o--o{ articulos_catalogo : "ubicacion_default"
    ubicaciones_inventario ||--o{ lotes_cosecha : "recibe"
    ubicaciones_inventario ||--o{ saldos_inventario : "almacena"
    ubicaciones_inventario ||--o{ movimientos_inventario : "registra"
    ubicaciones_inventario |o--o{ detalles_venta : "despacha"

    articulos_catalogo ||--o{ lotes_cosecha : "producto"
    articulos_catalogo ||--o{ saldos_inventario : "saldo"
    articulos_catalogo ||--o{ movimientos_inventario : "movimiento"
    articulos_catalogo |o--o{ costos_operativos : "insumo"
    articulos_catalogo ||--o{ detalles_venta : "vendido"

    cosechas ||--o{ lotes_cosecha : "clasifica_en"
    lotes_cosecha |o--o{ saldos_inventario : "lote_stock"
    lotes_cosecha |o--o{ movimientos_inventario : "traza_lote"
    lotes_cosecha |o--o| movimientos_inventario : "entrada_unica"
    lotes_cosecha |o--o{ detalles_venta : "origen_venta"

    saldos_inventario ||--o{ movimientos_inventario : "libro_mayor"
    movimientos_inventario |o--o| movimientos_inventario : "revierte_a"
    movimientos_inventario |o--o{ costos_operativos : "costea_consumo"

    categorias_costo ||--o{ costos_operativos : "categoriza"
    costos_operativos |o--o| costos_operativos : "revierte_costo"

    compradores ||--o{ ventas : "compra"
    ventas ||--o{ detalles_venta : "detalla"
    detalles_venta |o--o| movimientos_inventario : "despacho_unico"

    ubicaciones_inventario {
        uuid id PK
        uuid organizacion_id FK
        uuid finca_id FK
        varchar codigo UK
        varchar nombre
        varchar tipo_ubicacion
        boolean es_predeterminada
        boolean esta_activo
        integer version_fila
    }

    articulos_catalogo {
        uuid id PK
        uuid organizacion_id FK
        varchar sku UK
        varchar nombre
        varchar tipo_articulo
        varchar categoria
        uuid unidad_predeterminada_id FK
        uuid cultivo_id FK
        uuid variedad_cultivo_id FK
        numeric umbral_stock_minimo
        char codigo_moneda
        boolean esta_activo
        integer version_fila
    }

    cosechas {
        uuid id PK
        uuid organizacion_id FK
        uuid finca_id FK
        uuid ciclo_produccion_id FK
        uuid unidad_productiva_id FK
        uuid cultivo_unidad_ciclo_id FK
        varchar codigo_cosecha UK
        varchar tipo_cosecha
        varchar estado
        timestamptz fecha_cosecha
        numeric cantidad_total_reportada
        uuid unidad_medida_id FK
        integer version_fila
    }

    lotes_cosecha {
        uuid id PK
        uuid organizacion_id FK
        uuid cosecha_id FK
        uuid articulo_catalogo_id FK
        uuid ubicacion_destino_id FK
        varchar codigo_lote UK
        varchar grado_calidad
        numeric cantidad_producida
        numeric cantidad_comercializable
        numeric cantidad_rechazada
        numeric cantidad_merma
        uuid movimiento_inventario_id FK
        integer version_fila
    }

    saldos_inventario {
        uuid id PK
        uuid organizacion_id FK
        uuid articulo_catalogo_id FK
        uuid ubicacion_id FK
        uuid lote_cosecha_id FK
        varchar codigo_lote_proveedor
        numeric cantidad_existencia
        numeric cantidad_reservada
        numeric cantidad_bloqueada
        numeric cantidad_disponible
        numeric costo_unitario_promedio
        integer version_fila
    }

    movimientos_inventario {
        uuid id PK
        uuid organizacion_id FK
        uuid saldo_inventario_id FK
        uuid articulo_catalogo_id FK
        uuid ubicacion_id FK
        uuid lote_cosecha_id FK
        varchar tipo_movimiento
        numeric cantidad
        numeric variacion_cantidad
        numeric saldo_anterior
        numeric saldo_posterior
        varchar tipo_origen
        uuid origen_id
        uuid reversion_de_movimiento_id FK
        varchar clave_idempotencia UK
        timestamptz fecha_ocurrencia
    }

    categorias_costo {
        uuid id PK
        uuid organizacion_id FK
        varchar codigo UK
        varchar nombre
        varchar categoria_canonica
        boolean es_predeterminada_sistema
        boolean esta_activo
        integer version_fila
    }

    costos_operativos {
        uuid id PK
        uuid organizacion_id FK
        uuid categoria_costo_id FK
        uuid finca_id FK
        uuid ciclo_produccion_id FK
        uuid labor_campo_id FK
        uuid movimiento_inventario_id FK
        varchar tipo_asiento
        uuid reversion_de_costo_id FK
        varchar estado
        numeric monto
        char codigo_moneda
        timestamptz fecha_incurrido
        integer version_fila
    }

    compradores {
        uuid id PK
        uuid organizacion_id FK
        varchar codigo_comprador UK
        varchar nombre_visible
        varchar tipo_comprador
        varchar numero_identificacion_operativa
        boolean esta_activo
        integer version_fila
    }

    ventas {
        uuid id PK
        uuid organizacion_id FK
        uuid finca_id FK
        uuid comprador_id FK
        varchar codigo_referencia_interna UK
        varchar clasificacion_documento
        boolean es_documento_fiscal
        varchar estado
        varchar estado_cumplimiento
        varchar estado_pago
        numeric monto_total
        numeric monto_pagado_reportado
        char codigo_moneda
        timestamptz fecha_venta
        integer version_fila
    }

    detalles_venta {
        uuid id PK
        uuid organizacion_id FK
        uuid venta_id FK
        integer numero_linea
        uuid articulo_catalogo_id FK
        uuid lote_cosecha_id FK
        uuid ciclo_produccion_id FK
        uuid movimiento_inventario_id FK
        numeric cantidad
        numeric precio_unitario
        numeric monto_subtotal
        integer version_fila
    }
```

---

---

## 5. Decisiones clave de modelado e integridad

### 5.1 Dominio 2: Policultivo, medidas dominicanas y ciclo de vida


#### Policultivo, superficie y jerarquía

- `unidades_ciclo` identifica la pareja ciclo–unidad. `cultivos_unidad_ciclo` añade una fila por cultivo y variedad dentro de la pareja. Una labor o incidencia referida a esa pareja hereda la unidad y el ciclo. Para registros independientes, se indica directamente la unidad. La base exige exactamente una ruta.
- Una unidad lógica puede carecer de superficie. Un ciclo puede agrupar unidades físicas, lógicas o ambas. Antes de pasar a `activo`, el servicio exige al menos una unidad. Conserva las asociaciones con hechos registrados para mantener la trazabilidad.
- `fraccion_asignada` expresa una fracción entre 0 y 1. Si también se captura el área, el servicio comprueba su consistencia con la superficie de la unidad cuando esta es conocida. La suma de áreas o proporciones puede superar el 100 % en cultivos intercalados o superpuestos. Al consolidar superficie física, cuenta cada unidad una vez y evita sumar un padre y los descendientes que cubren la misma superficie.
- Si hay `variedad_cultivo_id`, el servicio comprueba que la variedad pertenece a `cultivo_id`. Admite cultivos diferentes con fechas y estimaciones independientes. En vivero o hidroponía permite omitir superficie y densidad. La densidad, cuando se informa, se expresa en plantas por metro cuadrado.
- `unidad_padre_id` modela la jerarquía. PostgreSQL impide la autorreferencia y los enlaces entre organizaciones. Antes de cambiar la jerarquía, el servicio bloquea la finca y valida que el padre pertenezca a esa finca y que su cadena de ancestros no alcance a la unidad editada. Ejecuta el recorrido después de obtener el bloqueo, dentro de la misma transacción. Una unidad referenciada conserva su finca y su identidad.

#### Unidades dominicanas y conservación histórica

- `estandares_medida` contiene definiciones globales. Cada organización recibe sus propias filas en `unidades_medida` y puede añadir otras. Toda referencia operativa apunta a la copia de su organización, incluso para unidades estándar. El aprovisionamiento llama a `aprovisionar_unidades_estandar(organizacion_id)` después de crear la organización y dentro de la misma transacción. La función admite reintentos y alta de nuevos estándares por migración.
- Los factores son racionales respecto de la unidad base de su dimensión. Las bases son metro cuadrado, kilogramo, litro y unidad. El catálogo usa 1 tarea dominicana = 628,86 m², 1 hectárea = 10 000 m², 1 libra = 0,45359237 kg y 1 quintal dominicano = 100 libras. La relación racional conserva estos factores con columnas `numeric(18,4)`. Guarda el valor y la unidad de captura. Convierte con precisión intermedia y redondea en la salida según el indicador. [Referencia para tarea y quintal dominicanos](https://www.fontagro.org/wp-content/uploads/2018/09/DR-L1120-DomincanRepublic.pdf#page=9)
- El saco es un empaque de conteo. Su peso depende del producto y la presentación. El servicio usa la equivalencia del artículo solo cuando está definida en el Dominio 3. El saco genérico carece de factor universal.
- El servicio valida la dimensión de las superficies y la compatibilidad de cada cantidad con su cultivo o artículo. Después del primer uso, conserva el código, la dimensión y el factor de la unidad. Para cambiar una equivalencia se crea una unidad nueva y se inactiva la anterior.

#### Ciclo de vida

| Estado | Significado | Destinos permitidos |
| --- | --- | --- |
| `borrador` | Borrador. | `planificado`, `cancelado` |
| `planificado` | Planificado. | `borrador`, `programado`, `activo`, `cancelado` |
| `programado` | Programado. | `planificado`, `activo`, `cancelado` |
| `activo` | En producción. | `en_cosecha`, `cosechado`, `suspendido`, `cerrado`, `cancelado` |
| `en_cosecha` | En cosecha. Admite cosechas parciales. | `cosechado`, `suspendido`, `cancelado` |
| `cosechado` | Cosecha finalizada. | `cerrado` |
| `suspendido` | Operación suspendida. | `activo`, `en_cosecha`, `cancelado` |
| `cerrado` | Completado. | `archivado`, `activo` |
| `archivado` | Archivado. | Estado terminal. |
| `cancelado` | Cancelado. | Estado terminal. |

El servicio permite cerrar desde `activo` cuando el tipo de producción no exige cosecha. La reapertura desde `cerrado` exige permiso y motivo. Una cosecha parcial del Dominio 3 no cambia por sí sola el estado del ciclo. El trigger registra el estado anterior y el nuevo en la misma transacción. El servicio proporciona actor autenticado, motivo cuando aplica y versión actualizada. Los cambios sobre otros datos críticos se registran en la auditoría transversal de Alpha.

#### Confirmación de labores e inventario

- El servicio resuelve la organización activa y comprueba la membresía de cada actor antes de escribir. Configura `version_fila` como token de concurrencia en EF Core. Cada modificación incluye el valor esperado en el filtro, incrementa la versión y actualiza `fecha_modificacion` cuando la tabla lo tiene. Una actualización que afecta cero filas se trata como conflicto o reintento idempotente.
- Confirma la labor, sus consumos y la auditoría en una sola transacción. Bloquea la actividad durante la confirmación. Usa una clave idempotente con ámbito de organización y conserva los identificadores de las líneas entre reintentos. El Dominio 3 debe registrar un origen único por línea `insumos_labor.id` al contabilizar un movimiento de consumo. Antes de asociarlo, comprueba que el artículo, la cantidad convertida y el sentido de salida coincidan. La operación de inventario bloquea o actualiza condicionalmente la existencia para impedir saldo negativo.
- La FK de movimiento acepta `NULL` durante registro y planificación. En la confirmación, el servicio exige un movimiento para cada línea de consumo y comprueba que la labor cumpla los requisitos habilitados para su etapa. La restricción única de `movimiento_inventario_id` impide asociar el mismo movimiento a dos líneas. Ante un reintento confirmado, el servicio devuelve el resultado existente. Corrige hechos confirmados mediante operaciones auditadas y, cuando aplica, movimientos de reversión.
- La aplicación aplica filtros de organización y autorización de servidor en toda lectura y escritura. Las FK compuestas protegen la integridad referencial. La política RLS transversal del SAD, cuando se active, usa el contexto validado de cada transacción para el rol de aplicación y debe probarse con conexiones reutilizadas. Las migraciones de este dominio se aplican tanto en pool como en silo.
- Los adjuntos conservan sus bytes en almacenamiento privado. `evidencias_operacion` enlaza los metadatos del adjunto y el registro operativo. El servicio valida pertenencia al tenant, acceso y tipo de evidencia. La latitud y longitud se capturan como coordenadas WGS 84. `texto_geojson` admite texto GeoJSON validado en la aplicación para intercambio. El Alpha usa el pin y deja la edición de perímetros para la evolución de FR-013.

#### Ampliaciones Beta y RC

- **Plantillas y clonación.** Versionar plantillas por organización y copiar únicamente campos de configuración al destino. La clonación conserva la procedencia del ciclo original por una FK compuesta opcional. Genera nuevos ciclos, enlaces, asignaciones y tareas planificadas. Los estados, fechas reales, consumos, costos, cosechas y evidencias del original quedan asociados a su ciclo. Compara hechos confirmados por cultivo, unidad de producción compatible y período comparable.
- **Planificación y recurrencia.** Una labor pendiente vence cuando pasa `fecha_fin_planificada` o, si está vacío, `fecha_inicio_planificada`. El cálculo excluye cancelaciones y diferencia labores vencidas de ejecuciones tardías comparando la fecha límite con `fecha_inicio_real`. Una serie guarda zona horaria y regla de recurrencia. La generación usa una clave única por organización, serie e instante programado y conserva esa clave aunque se cambie la fecha planificada de la ocurrencia. Los recordatorios usan la misma identidad de ocurrencia.
- **Tipos y aprobación.** Cada tipo personalizado referencia una categoría canónica. La labor conserva la categoría aplicada para que una edición de catálogo no reclasifique el historial. En RC, versionar reglas de evidencia y aprobación por organización y tipo. La confirmación comprueba que existan evidencias válidas y, cuando se exige aprobación, una decisión favorable registrada por un actor autorizado. Guarda la versión de la regla evaluada junto con la decisión.
- **Eventos adversos.** Beta reutiliza `incidencias_operativas` con `tipo_incidencia = 'evento_adverso'`, `fenomeno`, período, contexto y fotografías. Añade impactos por incidencia con cantidad, unidad y clase de daño, con FK compuestas hacia la incidencia y unidad de medida. Registra por separado la declaración y la medición validada, con actor, fuente y fecha de validación. Los impactos pueden vincular unidades afectadas adicionales mediante FK compuestas. El identificador y las evidencias de la incidencia se conservan durante la ampliación.

### 5.2 Dominio 3: Integridad transaccional, inventario sin saldo negativo y analítica


Las siguientes reglas materializan `INI-17_SAD.md` (§ 7 Consistencia de operaciones) y `INI-13_PRD.md` (§ 7.2 Reglas transversales verificables) sobre PostgreSQL 17 + EF Core 10 / Npgsql 10.

#### 5.1 Confirmación atómica de cosecha → entrada de inventario (FR-029, SAD Figura 5)

La confirmación de un evento de cosecha (`cosechas` + `lotes_cosecha`) y la entrada de cada lote comercializable en el inventario se ejecutan dentro de **una única transacción ACID** (`READ COMMITTED` con bloqueo pesimista de filas en el saldo destino):

1. **Verificación de idempotencia:** comprobar `claves_idempotencia` (Dominio 1) para `(organizacion_id, operacion, clave_idempotencia)` y validar `hash_solicitud` antes de devolver la respuesta almacenada sin tocar el inventario (HTTP `409 Conflict` si el cuerpo difiere).
2. **Bloqueo de la cabecera de cosecha:** `SELECT ... FROM cosechas WHERE organizacion_id = $org AND id = $cosecha_id FOR UPDATE`. Validar que `estado IN ('borrador', 'pendiente_aprobacion')` y que exista al menos un lote en `lotes_cosecha`.
3. **Resolución determinista de cubos de saldo (ordenados por `(articulo_catalogo_id, ubicacion_destino_id, id)` para prevenir deadlocks):**
   - Para cada `lote_cosecha` con `cantidad_comercializable > 0`:
     - Calcular `cantidad_stock = ROUND(cantidad_comercializable * factor_conversion_unidad, 4)`.
     - Asegurar la existencia del cubo mediante `INSERT INTO saldos_inventario (...) VALUES (..., 0, 0, 0) ON CONFLICT (organizacion_id, articulo_catalogo_id, ubicacion_id, lote_cosecha_id, codigo_lote_proveedor) DO NOTHING`.
     - Bloquear el cubo con `SELECT id, cantidad_existencia, version_fila FROM saldos_inventario WHERE organizacion_id = $org AND id = $saldo_id FOR UPDATE`.
     - Actualizar saldo: `UPDATE saldos_inventario SET cantidad_existencia = cantidad_existencia + $delta, fecha_ultimo_movimiento = now() WHERE organizacion_id = $org AND id = $saldo_id` (el trigger `actualizar_fila` actualiza `version_fila` y `fecha_modificacion`).
     - Insertar fila inmutable en `movimientos_inventario` con `tipo_movimiento = 'entrada_cosecha'`, `tipo_origen = 'lote_cosecha'`, `origen_id = lote.id`, `saldo_anterior`, `saldo_posterior = saldo_anterior + $delta`, `clave_idempotencia = 'entrada-cosecha:' || lote.id`.
     - Enlazar `UPDATE lotes_cosecha SET movimiento_inventario_id = $mov_id WHERE organizacion_id = $org AND id = $lote_id`.
4. **Cierre de confirmación:** `UPDATE cosechas SET estado = 'confirmado', fecha_confirmacion = now(), confirmado_por_usuario_id = $usuario_id WHERE organizacion_id = $org AND id = $cosecha_id` y registrar auditoría + resultado en `claves_idempotencia`.
5. **Rollback total:** si cualquier validación o restricción falla (ej. unidad incompatible o intento duplicado capturado por `uq_movimientos_inventario_entrada_lote_cosecha`), PostgreSQL deshace toda la transacción; jamás queda una cosecha confirmada sin entrada de inventario ni una entrada huérfana.
6. **Anulación posterior de cosecha confirmada:** nunca se borra ni se edita el movimiento original; la transacción valida stock suficiente, inserta un movimiento `tipo_movimiento = 'reversion'` con `reversion_de_movimiento_id = lot.movimiento_inventario_id` y marca `cosechas.estado = 'anulado'` registrando `fecha_anulacion`, `anulado_por_usuario_id` y `motivo_anulacion`.

#### 5.2 Confirmación de venta → salida de inventario sin stock negativo (FR-035, FR-045)

La confirmación de una venta simple sigue una estrategia de doble defensa (bloqueo pesimista + actualización condicionada + `CHECK` en motor):

1. **Bloqueo ordenado de cubos de inventario:** si la venta tiene múltiples líneas en `detalles_venta`, ordenarlas deterministamente por `(articulo_catalogo_id, ubicacion_id, lote_cosecha_id)` antes de ejecutar `SELECT ... FROM saldos_inventario ... FOR UPDATE`. Este ordenamiento canónico elimina la posibilidad de *deadlocks* entre ventas concurrentes sobre los mismos productos.
2. **Validación de stock utilizable (`cantidad_disponible >= cantidad_solicitada`):**
   - Ejecutar la actualización atómica condicionada (el trigger `actualizar_fila` mantiene `version_fila` y `fecha_modificacion`):
     ```sql
     UPDATE saldos_inventario
        SET cantidad_existencia     = cantidad_existencia - $cantidad,
            fecha_ultimo_movimiento = now()
      WHERE organizacion_id     = $org_id
        AND id                  = $saldo_id
        AND cantidad_disponible >= $cantidad
     RETURNING cantidad_existencia, version_fila;
     ```
   - Si la sentencia afecta `0` filas, la transacción hace `ROLLBACK` y retorna HTTP `409 Conflict` (Problem Details) explicando el déficit exacto por producto/almacén, sin permitir stock negativo ni tocar reservas comprometidas de terceros pedidos.
3. **Defensa en profundidad en PostgreSQL:** incluso ante un error de programación en el backend, las restricciones `ck_saldos_inventario_existencia_no_neg`, `ck_saldos_inventario_comp_le_exist` y `ck_movimientos_inventario_saldo_posterior_no_neg` rechazan la transacción a nivel de motor.
4. **Asiento único de despacho:** se inserta el movimiento `tipo_movimiento = 'despacho_venta'`, `tipo_origen = 'detalle_venta'`, `origen_id = detalle_venta.id`, `clave_idempotencia = 'sale-dispatch:' || detalle_venta.id` y se vincula a `detalles_venta.movimiento_inventario_id`. El índice `uq_movimientos_inventario_despacho_detalle_venta` impide físicamente un doble descuento por la misma línea.
5. **Garantía no fiscal (FR-050):** `ventas.clasificacion_documento = 'interno_no_fiscal'` y `ventas.es_documento_fiscal = false` aseguran a nivel de esquema que ningún comprobante generado desde `ventas` pueda clasificarse ni numerarse como factura fiscal / e-CF.

#### 5.3 Idempotencia en operaciones críticas (FR-029, FR-034, FR-060, SAD § 7)

La idempotencia se implementa en **dos capas complementarias**:

- **Capa HTTP / Comando (Dominio 1 `claves_idempotencia`):** toda mutación crítica (confirmar cosecha, registrar consumo de labor, registrar costo, confirmar venta, `importaciones.commit`) exige el encabezado `Idempotency-Key` asociado a `(organizacion_id, operacion, clave_idempotencia)` con verificación posterior de `hash_solicitud` y referenciado mediante `clave_idempotencia_id`. Si una solicitud móvil se corta por conectividad intermitente y se reintenta con la misma clave y payload, el servidor devuelve el resultado ya confirmado sin re-ejecutar el comando.
- **Capa de Dominio / Base de Datos (Dominio 3):**
  - `uq_movimientos_inventario_org_idempotencia` en `(organizacion_id, clave_idempotencia)`.
  - Índices únicos parciales por entidad origen (`uq_movimientos_inventario_entrada_lote_cosecha`, `uq_movimientos_inventario_despacho_detalle_venta`, `uq_costos_operativos_cargo_movimiento_inv`, `uq_movimientos_inventario_reversion_unica`, `uq_costos_operativos_reversion_unica`).
  - Para consumos derivados de `labores_campo` (FR-034), el backend construye `clave_idempotencia = 'consumo-labor:' || labor_campo_id || ':' || insumos_labor.id`, manteniendo `origen_id = labor_campo_id` y actualizando `insumos_labor.movimiento_inventario_id` en la misma transacción, garantizando que confirmar o re-sincronizar una labor jamás produzca un doble descuento de insumos.

#### 5.4 Control de concurrencia y compatibilidad con EF Core 10 + Npgsql 10

- **Concurrencia optimista (`version_fila` + HTTP `ETag` / `If-Match`):**
  - Todas las tablas mutables exponen `version_fila integer NOT NULL DEFAULT 1`, mapeado en EF Core 10 con `.IsConcurrencyToken()`.
  - Si dos dispositivos editan la misma cosecha en borrador, el mismo catálogo o la misma venta (o al sincronizar cambios offline en Beta, FR-061), el segundo `UPDATE ... WHERE organizacion_id = @org AND id = @id AND version_fila = @expected` actualiza `0` filas; EF Core lanza `DbUpdateConcurrencyException`, que la API traduce a HTTP `409 Conflict` con estado remoto actual (nunca *last-write-wins* silencioso).
- **Concurrencia pesimista en puntos calientes (`saldos_inventario`):**
  - Los descuentos y entradas de inventario usan bloqueo explícito `FOR UPDATE` sobre los cubos afectados dentro de transacciones cortas y ordenadas, evitando fallos innecesarios por reintento optimista bajo contención concurrente y preservando la secuencia exacta `saldo_anterior -> saldo_posterior` en el ledger `movimientos_inventario`.
- **Reutilización de conexiones en Neon / Npgsql 10:**
  - Al habilitar RLS en el pool compartido, el `Tenant Resolver` debe fijar el contexto con `SELECT set_config('app.organizacion_id', '<uuid>', true)` dentro de cada transacción (nunca `SET` a nivel de sesión) para evitar contaminación entre requests bajo *connection pooling* de Npgsql / PgBouncer de Neon.

#### 5.5 Protección contra división por cero y ausencia de línea base (FR-041, FR-054, FR-055)

1. **Sin denominadores cero:** toda división analítica (costo por unidad comercializable, porcentaje de merma/rechazo, precio promedio ponderado, tasa de colocación comercial y rendimiento por superficie) combina una guarda explícita `CASE WHEN denominador > 0` con `NULLIF(denominador, 0)` para prevenir excepciones `22012 (division_by_zero)` en PostgreSQL.
2. **`NULL` en lugar de `0` ficticio:** cuando un ciclo no tiene cosechas confirmadas, no tiene costos confirmados, carece de ventas o carece de superficie sembrada, las métricas derivadas (`costo_por_unidad_comercial`, `margen_operativo_descriptivo`, `marketable_yield_per_area_unit`, `precio_venta_promedio_ponderado`) retornan `NULL` , jamás `0.0000` , acompañadas de columnas de estado explícitas (`estado_costo_unitario`, `estado_margen`, `estado_linea_base_rendimiento`) para que la UI muestre `"Datos insuficientes"` y explique qué insumo falta.
3. **Homogeneidad de unidades y monedas:**
   - Los costos e ingresos nunca se suman entre monedas distintas (`GROUP BY codigo_moneda`); en `v_huella_productiva_trazable`, el precio promedio ponderado solo se calcula cuando `conteo_monedas_venta = 1`.
   - El costo unitario por ciclo solo se calcula cuando todas las cosechas confirmadas del ciclo comparten unidad homogénea (`conteo_unidades_cosecha = 1`); si existen unidades mezcladas sin conversión consolidada, el indicador devuelve `NULL` y `estado_costo_unitario = 'requiere_conversion_unidades_mixtas'`.
4. **Cero *fan-out* en agregaciones multi-hecho:** `v_resumen_economico_ciclo` y `v_huella_productiva_trazable` agregan cada tabla de hechos (`lotes_cosecha`, `costos_operativos`, `detalles_venta`) en CTEs independientes antes de combinarlas, evitando la duplicación silenciosa de montos o cantidades al cruzar ciclos con múltiples cosechas, múltiples gastos y múltiples ventas.

---

## 6. Verificación en PostgreSQL 17

El esquema de referencia ([00_roles_neon.sql](sql/00_roles_neon.sql), [01_dominio1_identidad_multitenant.sql](sql/01_dominio1_identidad_multitenant.sql), [02_dominio2_fincas_ciclos_operaciones.sql](sql/02_dominio2_fincas_ciclos_operaciones.sql), [03_dominio3_cosecha_inventario_ventas.sql](sql/03_dominio3_cosecha_inventario_ventas.sql) y [04_vistas_y_privilegios.sql](sql/04_vistas_y_privilegios.sql) y [05_catalogos_semilla.sql](sql/05_catalogos_semilla.sql)) fue validado sobre **PostgreSQL 17.12** reproduciendo la separación de roles de Neon (`neondb_owner`, `migrador_bd` y `app_ejecucion`):

- **Catálogo e integridad:** 39 tablas, 4 vistas con `security_invoker = true` y 173 claves foráneas creadas sin errores ni identificadores mayores a 63 bytes. Todas las FK entre tablas de tenant usan el par compuesto `(organizacion_id, id)`.
- **Idempotencia de catálogos semilla:** `05_catalogos_semilla.sql` ejecutado dos veces consecutivas con código de salida 0.
- **Flujo agrícola completo como `app_ejecucion`:** alta de usuario, dos organizaciones, aprovisionamiento de unidades dominicanas (`tarea_do`, `quintal_do`), finca, parcela, cultivo y variedad, transición auditada de ciclo (`planificado` a `activo`), policultivo, compra y consumo de fertilizante en labor, cosecha con clasificación y merma, entrada a inventario, costo operativo, comprador, venta confirmada y consulta de las 4 vistas analíticas (`costo_por_unidad_comercial = 250.0000 DOP/qq`, `margen_operativo_descriptivo = 47000.0000 DOP`, `rendimiento_por_hectarea = 39.7545 qq/ha`, `estado_comercializacion = vendido_parcialmente`, `cantidad_disponible = 40.0000 qq`).
- **Prueba multi-finca y multi-moneda:** un ciclo con cosechas en dos fincas (100 kg en 0.5 ha cada una), costos en DOP (1,000) y USD (50), y venta con descuento de cabecera (subtotal 2,000, descuento 200, total 1,800 DOP) devolvió exactamente 2 filas en `v_resumen_economico_ciclo` (una por moneda, ingreso DOP = `1800.0000`, margen DOP = `800.0000`) y 1 fila en `v_rendimiento_superficie_ciclo` con rendimiento exacto `200.0000 kg/ha`.
- **Pruebas negativas verificadas:** rechazo de FK cruzada entre organizaciones hacia `unidades_medida` y `fincas`; rechazo de saldo negativo en `saldos_inventario`; rechazo de `UPDATE` en columnas privilegiadas (`organizaciones.modo_tenancy`, `organizaciones.ubicacion_datos`, `usuarios.puede_crear_organizaciones`, `usuarios.es_personal_plataforma`); rechazo de `INSERT` directo de `app_ejecucion` en `eventos_estado_ciclo`; rechazo de arrastre de `motivo_estado` obsoleto entre `suspendido` y `cancelado`; y rechazo de `UPDATE`, `DELETE` y `TRUNCATE` en las cuatro tablas inmutables.
- **Verificación pendiente en Backend (`KAN-25`):** prueba de aislamiento de lectura, escritura y exportación entre dos organizaciones usando `app_ejecucion` en Testcontainers para confirmar que los filtros de consulta del servidor cumplen SEC-003 antes de activar RLS.
