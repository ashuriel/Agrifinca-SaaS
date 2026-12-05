# Diccionario de datos del MVP (KAN-23)

**Proyecto:** AgriNexo / Everfield-SaaS  
**Tarea Jira:** KAN-23 (Database Modeling & Data Dictionary)  
**Autor y responsable:** Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)  
**Versión:** v1.0  
**Fecha:** 4 de diciembre de 2026  
**Estado:** En revisión (Tech Lead y Systems Architect)  
**Referencia DDL:** [01_dominio1_identidad_multitenant.sql](sql/01_dominio1_identidad_multitenant.sql), [02_dominio2_fincas_ciclos_operaciones.sql](sql/02_dominio2_fincas_ciclos_operaciones.sql), [03_dominio3_cosecha_inventario_ventas.sql](sql/03_dominio3_cosecha_inventario_ventas.sql) y [04_vistas_y_privilegios.sql](sql/04_vistas_y_privilegios.sql)  

---

## 1. Dominio 1: Núcleo multi-tenant, identidad, sesiones, auditoría y adjuntos (13 tablas)


Abreviaturas: **N** = admite nulo; **PK/FK/UQ/CK** = clave primaria, foránea, única, check. Todas las columnas `fecha_creacion`/`fecha_modificacion` son `timestamptz NOT NULL DEFAULT now()`; `fecha_modificacion` y `version_fila` los mantiene el trigger `trg_<tabla>__touch` (ver §4).

### 1.1 `usuarios`: identidad global

Identidad personal, independiente de cualquier organización (FR-001). Compatible con `UserManager<TUser>` de ASP.NET Core Identity mediante un store propio (§5.2). No es tabla de tenant.

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | Identificador estable. Se expone en `Session.userId` como valor opaco. |
| `nombre_usuario` | `text` | No | - | CK 3–256 caracteres y `^[A-Za-z0-9._@+-]+$` | Nombre de inicio de sesión tal como lo escribió el usuario (contrato `LoginRequest.username`). Caracteres permitidos = `UserOptions.AllowedUserNameCharacters` por defecto de Identity. |
| `nombre_usuario_normalizado` | `text` | No | - | UQ | Valor normalizado por `ILookupNormalizer` (mayúsculas invariantes). La búsqueda de login se hace siempre por esta columna. Lo calcula la aplicación, no PostgreSQL, para evitar diferencias de colación. |
| `correo` | `text` | Sí | - | CK longitud ≤ 320 y contiene `@` | Correo opcional: un productor puede no tener correo. |
| `correo_normalizado` | `text` | Sí | - | UQ parcial (`WHERE correo_normalizado IS NOT NULL`); CK nulo si y solo si `correo` es nulo | Unicidad del correo entre cuentas. |
| `correo_confirmado` | `boolean` | No | `false` | - | Correo verificado (SEC-001). |
| `numero_telefono` | `text` | Sí | - | CK `^\+[1-9][0-9]{6,14}$` (E.164) | Teléfono opcional, útil para recuperación en campo. |
| `telefono_confirmado` | `boolean` | No | `false` | - | Teléfono verificado. |
| `nombre_visible` | `text` | No | - | CK 1–200 caracteres sin espacios extremos | Nombre visible en autoría e historial. |
| `hash_contrasena` | `text` | Sí | - | - | Hash en formato `PasswordHasher` V3 de Identity (PBKDF2). Nulo solo para cuentas sin contraseña local (futuro OIDC). Nunca se registra en logs ni auditoría. |
| `sello_seguridad` | `text` | No | `gen_random_uuid()::text` | CK no vacío | Se regenera al cambiar contraseña, correo, MFA o al deshabilitar; invalida tokens de recuperación. |
| `mfa_habilitado` | `boolean` | No | `false` | - | MFA activo. |
| `bloqueo_habilitado` | `boolean` | No | `true` | - | La cuenta participa en bloqueo por intentos fallidos. |
| `fin_bloqueo` | `timestamptz` | Sí | - | - | Fin del bloqueo temporal; nulo = sin bloqueo. |
| `conteo_intentos_fallidos` | `integer` | No | `0` | CK ≥ 0 | Intentos fallidos consecutivos. |
| `estado` | `text` | No | `'activo'` | CK `IN ('activo','deshabilitado')` | Solo `activo` puede iniciar sesión y conservar sesiones (`IIdentityAccounts.IsEnabledAsync`). |
| `fecha_deshabilitacion` | `timestamptz` | Sí | - | CK `estado='deshabilitado'` ⇔ `fecha_deshabilitacion IS NOT NULL` | Momento de la deshabilitación. Al deshabilitar se revocan todas las sesiones abiertas. |
| `es_personal_plataforma` | `boolean` | No | `false` | CK `NOT es_personal_plataforma OR mfa_habilitado` | Personal interno de AgriNexo (soporte). Exige MFA (SEC-001, SEC-006). No otorga acceso a tenants por sí mismo. |
| `puede_crear_organizaciones` | `boolean` | No | `false` | - | Política explícita del diseño: solo cuentas autorizadas pueden crear organizaciones. |
| `fecha_ultimo_acceso` | `timestamptz` | Sí | - | - | Último inicio de sesión exitoso. |
| `version_fila` | `integer` | No | `1` | CK ≥ 1 | Concurrencia optimista. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | Alta de la cuenta. |
| `fecha_modificacion` | `timestamptz` | No | `now()` | - | Última modificación. |

Índices: `uq_usuarios__nombre_usuario_normalizado`, `uq_usuarios__correo_normalizado` (parcial).

### 1.2 `sesiones_usuario`: sesiones revocables

Persistencia del `ITicketStore` usado por la cookie `__Host-Everfield.Session` (8 h de vigencia absoluta, sin renovación deslizante). La cookie solo transporta un token aleatorio; la BD guarda su hash. No es tabla de tenant: la sesión pertenece a la identidad y la organización se resuelve por ruta en cada solicitud.

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | Identificador interno de la sesión (diagnóstico, auditoría). No viaja en la cookie. |
| `usuario_id` | `uuid` | No | - | FK → `usuarios(id)` | Titular de la sesión. |
| `hash_token` | `bytea` | No | - | UQ; CK `octet_length = 32` | SHA-256 del token aleatorio (≥ 32 bytes) que `ITicketStore.StoreAsync` devuelve como clave. Una fuga de la BD no permite reconstruir cookies. |
| `ticket_sesion` | `bytea` | No | - | CK `octet_length` entre 1 y 16384 | `AuthenticationTicket` serializado con `TicketSerializer` y protegido con `IDataProtector` (propósito `Everfield.Session.Ticket`). |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | Inicio de sesión. |
| `fecha_ultima_renovacion` | `timestamptz` | Sí | - | - | Última llamada a `RenewAsync`. |
| `fecha_expiracion` | `timestamptz` | No | - | CK `fecha_expiracion > fecha_creacion` | `AuthenticationProperties.ExpiresUtc`. Una sesión con `fecha_expiracion <= now()` se trata como inexistente (`401`). |
| `fecha_revocacion` | `timestamptz` | Sí | - | CK `fecha_revocacion` y `motivo_revocacion` ambos nulos o ambos no nulos | Revocación explícita. `RemoveAsync` marca la fila en lugar de borrarla. |
| `motivo_revocacion` | `text` | Sí | - | CK `IN ('cierre_sesion','usuario_deshabilitado','cambio_contrasena','revocado_admin','evento_seguridad')` | Motivo de la revocación. |
| `ip_cliente` | `inet` | Sí | - | - | IP de origen (dato personal: retención según DATA-005). |
| `agente_usuario` | `text` | Sí | - | CK longitud ≤ 512 | Agente de usuario truncado. |

Índices: `uq_sesiones_usuario__hash_token`; `ix_sesiones_usuario__usuario_id_activo (usuario_id) WHERE fecha_revocacion IS NULL` para revocar todas las sesiones de una cuenta; `ix_sesiones_usuario__fecha_expiracion` para la purga. Retención: un job elimina filas con `fecha_expiracion < now() - interval '30 days'` (plazo TBD con DATA-005).

### 1.3 `organizaciones`: directorio de tenants

Tenant lógico (FR-002) y entrada del directorio de organizaciones del SAD §6: estado, tipo, ubicación de almacenamiento y versión de esquema. No guarda secretos. Es la raíz del aislamiento: su `id` es el `organizacion_id` del resto de tablas.

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | Identificador estable del tenant; aparece en `/api/v1/organizations/{organizationId}`. |
| `nombre` | `text` | No | - | CK 1–200 caracteres sin espacios extremos | Nombre visible (p. ej., "Finca Los Pinos"). No es único globalmente. |
| `tipo_organizacion` | `text` | No | `'productor'` | CK `IN ('productor','agroempresa','asociacion','cooperativa','distribuidor')` | Tipo de cliente; determina experiencia inicial y módulos visibles (SAD §6 "Configuración por tipo de cliente"). `agroempresa` cubre empresa multi-finca. |
| `estado` | `text` | No | `'activo'` | CK `IN ('activo','suspendido','cerrado')` | Disponibilidad del tenant. Solo `activo` aparece en el selector y admite operaciones (OpenSpec "organizaciones activas"). `suspendido` reservado para FR-079. |
| `fecha_suspension` | `timestamptz` | Sí | - | CK `estado='suspendido'` ⇒ no nulo | Momento de suspensión. |
| `fecha_cierre` | `timestamptz` | Sí | - | CK `estado='cerrado'` ⇒ no nulo | Momento de cierre. Una organización nunca se borra físicamente. |
| `estado_configuracion` | `text` | No | `'borrador'` | CK `IN ('borrador','completado')` | Setup mínimo de FR-007. En `borrador` el onboarding se puede reanudar; los módulos operativos exigen `completado`. Ortogonal a `estado`. |
| `fecha_configuracion_completada` | `timestamptz` | Sí | - | CK `estado_configuracion='completado'` ⇔ no nulo | Momento en que se validó el setup mínimo. |
| `codigo_pais` | `char(2)` | No | `'DO'` | CK `^[A-Z]{2}$` (ISO 3166-1) | País de operación. |
| `zona_horaria` | `text` | No | `'America/Santo_Domingo'` | CK no vacío | Zona IANA para presentar fechas; el almacenamiento sigue en UTC. |
| `moneda_predeterminada` | `char(3)` | No | `'DOP'` | CK `^[A-Z]{3}$` (ISO 4217) | Moneda por defecto para costos y ventas (Dominio 3). |
| `modo_tenancy` | `text` | No | `'compartido'` | CK `IN ('compartido','dedicado')` | Ubicación lógica del tenant (Hybrid Tenancy). |
| `ubicacion_datos` | `text` | No | `'compartido-base'` | CK `^[a-z0-9][a-z0-9-]{1,62}$` | Clave lógica de la ubicación de datos. El Tenant Resolver la traduce a una cadena de conexión guardada en el gestor de secretos. Nunca contiene credenciales. |
| `version_esquema` | `text` | Sí | - | - | Última migración EF Core aplicada a la ubicación del tenant; relevante cuando `modo_tenancy='dedicado'`. |
| `codigo_plan` | `text` | Sí | - | CK `^[a-z][a-z0-9_]{1,62}$` | Plan comercial (FR-078, GA). Nulo en Alpha. |
| `creado_por_usuario_id` | `uuid` | No | - | FK → `usuarios(id)` | Creador; recibe la membresía `admin` en la misma transacción. |
| `version_fila` | `integer` | No | `1` | CK ≥ 1 | Concurrencia optimista / ETag. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | Alta. |
| `fecha_modificacion` | `timestamptz` | No | `now()` | - | Última modificación. |

Índices: `ix_organizaciones__creado_por_usuario_id`; `ix_organizations__data_location (ubicacion_datos) WHERE modo_tenancy = 'dedicado'`.

### 1.4 `roles`: catálogo global de roles

Catálogo de funciones de acceso del PRD §2.2. Global y administrado por migraciones; la aplicación lo lee con `SELECT`. Roles personalizados por organización quedan fuera de Alpha (ver §5.7).

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | Los roles sembrados usan UUID fijos para que todas las ramas de Neon y los tests coincidan. |
| `codigo` | `text` | No | - | UQ; CK `^[a-z][a-z0-9_]{1,62}$` | Código estable usado por la aplicación y la API (`admin`, `miembro`). |
| `nombre` | `text` | No | - | CK 1–100 caracteres | Nombre legible. |
| `descripcion` | `text` | Sí | - | CK ≤ 1000 caracteres | Alcance y restricción central del rol. |
| `es_asignable` | `boolean` | No | `true` | - | Si es `false`, el rol existe en catálogo pero no se puede asignar todavía (roles de etapas posteriores). |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | - |
| `fecha_modificacion` | `timestamptz` | No | `now()` | - | - |

Siembra Alpha: `admin` (Owner / Org Admin) y `miembro` (miembro ordinario), alineados con el enum `role` del contrato OpenAPI. Roles previstos (se sembrarán con `es_asignable=false` cuando su módulo exista): `farm_manager`, `technician`, `field_operator`, `inventory_sales`, `viewer`, `association_manager`, `financial_viewer`.

### 1.5 `permisos`: catálogo global de permisos

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | UUID fijo en la siembra. |
| `codigo` | `text` | No | - | UQ; CK `^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$` | Permiso con formato `<módulo>.<recurso>[.<acción>]`, p. ej. `organizacion.miembros.gestionar`. Las políticas de ASP.NET Core se nombran igual. |
| `modulo` | `text` | No | - | CK `^[a-z][a-z0-9_]{1,62}$` | Módulo dueño del permiso (SAD §5). |
| `descripcion` | `text` | Sí | - | CK ≤ 1000 caracteres | Qué autoriza. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | - |

Siembra Alpha: `organizacion.leer`, `organizacion.actualizar`, `organizacion.miembros.leer`, `organizacion.miembros.gestionar`, `auditoria.leer`, `importaciones.gestionar`, `adjuntos.leer`, `adjuntos.escribir`.

### 1.6 `permisos_rol`: permisos por rol

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `rol_id` | `uuid` | No | - | PK (1/2); FK → `roles(id)` `ON DELETE CASCADE` | Rol. |
| `permiso_id` | `uuid` | No | - | PK (2/2); FK → `permisos(id)` `ON DELETE CASCADE` | Permiso concedido. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | - |

Índice adicional: `ix_permisos_rol__permiso_id`. Siembra: `admin` recibe todos los permisos; `miembro` recibe `organizacion.leer`, `organizacion.miembros.leer`, `adjuntos.leer`, `adjuntos.escribir`.

### 1.7 `membresias_organizacion`: pertenencia usuario↔organización

Vínculo autorizado entre identidad y tenant (FR-001, FR-003, FR-004). Tabla de tenant.

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | Identificador de la membresía. |
| `organizacion_id` | `uuid` | No | - | FK → `organizaciones(id)`; UQ `(organizacion_id, id)` | Tenant. |
| `usuario_id` | `uuid` | No | - | FK → `usuarios(id)`; UQ `(organizacion_id, usuario_id)` | Miembro. Una sola membresía por usuario y organización; reactivar reutiliza la fila. |
| `rol_id` | `uuid` | No | - | FK → `roles(id)` | Rol vigente. Que el rol sea asignable lo valida la aplicación. |
| `estado` | `text` | No | `'activo'` | CK `IN ('invitado','activo','inactivo')` | Solo `activo` concede permisos. `invitado` queda para el flujo de aceptación (BETA). |
| `invitado_por_usuario_id` | `uuid` | Sí | - | FK → `usuarios(id)` | Quien incorporó al miembro; nulo para el creador de la organización. |
| `fecha_activacion` | `timestamptz` | Sí | - | CK `estado='activo'` ⇒ no nulo | Última activación. |
| `fecha_desactivacion` | `timestamptz` | Sí | - | CK `estado='inactivo'` ⇔ no nulo | Desactivación; no borra autoría histórica (FR-003). |
| `desactivado_por_usuario_id` | `uuid` | Sí | - | FK → `usuarios(id)`; CK nulo si `fecha_desactivacion` es nulo | Actor de la desactivación. |
| `version_fila` | `integer` | No | `1` | CK ≥ 1 | Concurrencia optimista: evita que dos administradores cambien el rol a la vez sin notarlo. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | - |
| `fecha_modificacion` | `timestamptz` | No | `now()` | - | - |

Índices: `uq_membresias_organizacion__organizacion_id_usuario_id` (también resuelve la autorización por solicitud: org de la ruta + usuario de la sesión); `ix_membresias_organizacion__usuario_id_activo (usuario_id, organizacion_id) WHERE estado = 'activo'` para el selector; `ix_membresias_organizacion__rol_id`.

Reglas de negocio que aplica la aplicación (con test de integración): una organización activa conserva al menos una membresía `activo` con rol `admin`; un usuario no puede desactivarse a sí mismo si es el último administrador; cada cambio inserta una fila en `auditoria_membresias` en la misma transacción.

### 1.8 `auditoria_membresias`: auditoría de membresías

Registro estructurado exigido por OpenSpec (actor, acción, fecha) para cada alta, cambio de rol o desactivación. Solo inserción.

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | - |
| `organizacion_id` | `uuid` | No | - | UQ `(organizacion_id, id)`; parte de FK compuesta | Tenant. |
| `membresia_id` | `uuid` | No | - | FK `(organizacion_id, membresia_id)` → `membresias_organizacion(organizacion_id, id)` | Membresía afectada; la FK compuesta impide auditar una membresía de otro tenant. |
| `usuario_actor_id` | `uuid` | No | - | FK → `usuarios(id)` | Quién ejecutó el cambio. |
| `accion` | `text` | No | - | CK `IN ('creado','invitado','aceptado','cambio_rol','desactivado','reactivado')` | Acción. |
| `rol_anterior_id` | `uuid` | Sí | - | FK → `roles(id)` | Rol anterior (nulo en `creado`/`invitado`). |
| `rol_nuevo_id` | `uuid` | Sí | - | FK → `roles(id)` | Rol resultante. |
| `estado_previo_var` | `text` | Sí | - | CK mismo dominio que `membresias_organizacion.estado` | Estado anterior. |
| `estado_nuevo` | `text` | No | - | CK mismo dominio | Estado resultante. |
| `motivo` | `text` | Sí | - | CK ≤ 1000 caracteres | Motivo declarado (recomendado al desactivar). |
| `id_correlacion` | `text` | Sí | - | CK ≤ 128 caracteres | `traceId` de la solicitud para cruzar con logs. |
| `fecha_ocurrencia` | `timestamptz` | No | `now()` | - | Fecha UTC del cambio. |

Índices: `ix_auditoria_membresias__membership_fecha_ocurrencia`, `ix_auditoria_membresias__usuario_actor_id`. Protección: trigger `impedir_mutacion` y grants `SELECT, INSERT` para `app_ejecucion`.

### 1.9 `registros_auditoria`: auditoría transversal

Bitácora de cambios críticos y accesos sensibles (SEC-004, FR-053, regla 7.2). La usan todos los módulos. Solo inserción.

**Excepción documentada:** `organizacion_id` es nulo únicamente para eventos de plataforma (`alcance = 'plataforma'`: alta de cuenta, deshabilitación de usuario, acciones de soporte sin tenant). Todo evento sobre datos de un tenant usa `alcance = 'organizacion'` y `organizacion_id` no nulo. Con RLS (§5.6), las filas de plataforma quedan fuera de las políticas de tenant.

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK; UQ `(organizacion_id, id)` | - |
| `alcance` | `text` | No | `'organizacion'` | CK `IN ('organizacion','plataforma')`; CK `alcance='organizacion'` ⇔ `organizacion_id IS NOT NULL` | Ámbito del evento. |
| `organizacion_id` | `uuid` | Sí | - | FK → `organizaciones(id)` | Tenant del evento. |
| `tipo_entidad` | `text` | No | - | CK `^[a-z][a-z0-9_]{1,62}$` | Nombre de la tabla o agregado afectado (`organizaciones`, `cosechas`, …). |
| `entidad_id` | `uuid` | Sí | - | - | Registro afectado; nulo para acciones sin entidad (p. ej., exportación). Sin FK: la auditoría sobrevive al cambio de estado del registro. |
| `version_entidad` | `integer` | Sí | - | CK ≥ 1 | `version_fila` resultante del registro (SEC-004 "versión"). |
| `accion` | `text` | No | - | CK `^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)*$` | Verbo estable: `creado`, `updated`, `confirmado`, `anulado`, `corregido`, `exported`, `soporte.accessed`, … |
| `tipo_actor` | `text` | No | - | CK `IN ('usuario','sistema','soporte','importacion','integracion')` | Naturaleza del actor. |
| `usuario_actor_id` | `uuid` | Sí | - | FK → `usuarios(id)`; CK no nulo si `tipo_actor IN ('usuario','soporte','importacion')` | Autor humano. |
| `origen` | `text` | No | `'manual'` | CK `IN ('manual','importacion','sistema','externo','sensor')` | Origen del dato (DATA-004). |
| `motivo` | `text` | Sí | - | CK ≤ 2000 caracteres; CK no nulo si `tipo_actor='soporte'` o `accion` en (`anulado`,`corregido`) | Motivo obligatorio para soporte, anulaciones y correcciones (regla 7.2). |
| `cambios` | `jsonb` | Sí | - | CK `jsonb_typeof(cambios)='object'` | Diferencias `{campo: {old, new}}`. No debe incluir contraseñas, tokens ni campos clasificados como secretos. |
| `lote_importacion_id` | `uuid` | Sí | - | FK `(organizacion_id, lote_importacion_id)` → `lotes_importacion(organizacion_id, id)` | Lote que originó el cambio (rollback lógico FR-080). |
| `id_correlacion` | `text` | Sí | - | CK ≤ 128 caracteres | `traceId` de la solicitud. |
| `ip_cliente` | `inet` | Sí | - | - | IP del actor cuando aplica. |
| `fecha_ocurrencia` | `timestamptz` | No | `now()` | - | Fecha UTC. |

Índices: `ix_registros_auditoria__organizacion_id_entity (organizacion_id, tipo_entidad, entidad_id, fecha_ocurrencia DESC)` para la historia de un registro; `ix_registros_auditoria__organizacion_id_fecha_ocurrencia (organizacion_id, fecha_ocurrencia DESC)` para exportar por período; `ix_registros_auditoria__usuario_actor_id_fecha_ocurrencia`; `ix_registros_auditoria__import_lote (organizacion_id, lote_importacion_id) WHERE lote_importacion_id IS NOT NULL`. Cuando el volumen lo justifique se particionará por mes sobre `fecha_ocurrencia` (cambio de PK a `(id, fecha_ocurrencia)`).

### 1.10 `claves_idempotencia`: idempotencia por tenant

Garantiza que un reintento de una operación crítica no duplique su efecto (regla 7.2, SAD §7 y §10, NFR-010).

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK; UQ `(organizacion_id, id)` | - |
| `organizacion_id` | `uuid` | No | - | FK → `organizaciones(id)` | Tenant: la misma clave en dos tenants no colisiona. |
| `operacion` | `text` | No | - | CK `^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$` | Operación lógica (`cosechas.confirm`, `importaciones.commit`). |
| `clave_idempotencia` | `text` | No | - | CK 8–255 caracteres imprimibles ASCII; UQ `(organizacion_id, operacion, clave_idempotencia)` | Valor del encabezado `Idempotency-Key` (UUID generado por el cliente u offline). |
| `hash_solicitud` | `bytea` | No | - | CK `octet_length = 32` | SHA-256 del cuerpo canónico + ruta. Misma clave con distinto hash ⇒ `422 Unprocessable Content` (o `409`) sin ejecutar. |
| `solicitado_por_usuario_id` | `uuid` | No | - | FK → `usuarios(id)` | Solicitante. |
| `estado` | `text` | No | `'en_progreso'` | CK `IN ('en_progreso','completado','fallido')` | Estado de la ejecución. |
| `bloqueado_hasta` | `timestamptz` | Sí | - | CK no nulo si `estado='en_progreso'` | Lease para detectar ejecuciones huérfanas; tras vencer, otro intento puede reclamar la clave. |
| `codigo_estado_respuesta` | `smallint` | Sí | - | CK entre 100 y 599; CK no nulo si `estado='completado'` | Código HTTP devuelto la primera vez. |
| `cuerpo_respuesta` | `jsonb` | Sí | - | - | Cuerpo de respuesta a repetir (sin datos de sesión). |
| `tipo_recurso` | `text` | Sí | - | CK `^[a-z][a-z0-9_]{1,62}$` | Tipo del recurso creado. |
| `recurso_id` | `uuid` | Sí | - | - | Recurso creado o afectado. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | Primera recepción. |
| `fecha_completado` | `timestamptz` | Sí | - | CK no nulo si `estado<>'en_progreso'` | Fin de la ejecución. |
| `fecha_expiracion` | `timestamptz` | No | `now() + interval '7 days'` | CK `fecha_expiracion > fecha_creacion` | Retención (SAD: TBD). 7 días cubre reintentos de campo; se revisará con la sincronización offline de BETA. |

Índices: `uq_claves_idempotencia__org_operacion_clave`; `ix_claves_idempotencia__fecha_expiracion` para la purga.

Algoritmo (en la misma transacción que la operación de negocio):

1. `INSERT ... ON CONFLICT (organizacion_id, operacion, clave_idempotencia) DO NOTHING RETURNING id`.
2. Si inserta: ejecutar la operación, actualizar `estado='completado'`, respuesta y recurso, y confirmar todo junto. Si la transacción falla, la clave tampoco queda (no hay efecto parcial).
3. Si no inserta: `SELECT ... FOR UPDATE` de la fila existente. Si `hash_solicitud` difiere ⇒ error de contrato. Si `completado` ⇒ devolver la respuesta registrada. Si `en_progreso` con lease vigente ⇒ `409 Conflict` con `Retry-After`.

### 1.11 `adjuntos`: metadatos de archivos

Metadatos de evidencias, fotos, documentos y archivos de importación (FR-022, FR-012, SEC-007). El binario vive en Azure Blob Storage privado; la descarga se hace con un enlace firmado de corta duración tras verificar permisos.

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK; UQ `(organizacion_id, id)` | - |
| `organizacion_id` | `uuid` | No | - | FK → `organizaciones(id)` | Tenant propietario. |
| `proposito` | `text` | No | - | CK `IN ('evidencia','foto','documento','archivo_importacion','exportacion')` | Uso del archivo; determina tipos y tamaños permitidos en la aplicación. |
| `proveedor_almacenamiento` | `text` | No | `'azure_blob'` | CK `IN ('azure_blob')` | Proveedor de almacenamiento. |
| `contenedor_almacenamiento` | `text` | No | - | CK `^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$` | Contenedor de Blob. |
| `clave_almacenamiento` | `text` | No | - | UQ `(contenedor_almacenamiento, clave_almacenamiento)`; CK empieza por `<organizacion_id>/`; CK ≤ 1024 caracteres | Ruta del blob. El prefijo del tenant evita que una ruta de otro tenant se registre aquí. |
| `nombre_archivo_original` | `text` | No | - | CK 1–255 caracteres | Nombre original (solo presentación; nunca se usa como ruta). |
| `tipo_contenido` | `text` | No | - | CK `^[a-z]+/[a-z0-9.+-]+$` | MIME verificado por contenido, no por extensión. |
| `tamano_bytes` | `bigint` | No | - | CK `> 0 AND <= 104857600` (100 MiB) | Tamaño real. El límite por `proposito` lo aplica la aplicación. |
| `sha256` | `bytea` | Sí | - | CK `octet_length = 32` | Hash del contenido; detecta duplicados y verifica integridad. Nulo mientras `pendiente_carga`. |
| `estado` | `text` | No | `'pendiente_carga'` | CK `IN ('pendiente_carga','disponible','en_cuarentena','rechazado','eliminado')` | Solo `disponible` permite descarga. CK `estado IN ('disponible','en_cuarentena')` ⇒ `sha256` no nulo. |
| `origen` | `text` | No | `'manual'` | CK `IN ('manual','importacion','sistema','externo','sensor')` | Origen (DATA-004). |
| `fecha_captura` | `timestamptz` | Sí | - | - | Fecha de captura declarada (p. ej., EXIF de una foto), distinta de la carga. |
| `subido_por_usuario_id` | `uuid` | No | - | FK → `usuarios(id)` | Autor de la carga. |
| `fecha_eliminacion` | `timestamptz` | Sí | - | CK `estado='eliminado'` ⇔ no nulo | Retiro lógico (el blob se elimina por política de retención). |
| `eliminado_por_usuario_id` | `uuid` | Sí | - | FK → `usuarios(id)`; CK nulo si `fecha_eliminacion` es nulo | Actor del retiro. |
| `version_fila` | `integer` | No | `1` | CK ≥ 1 | - |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | - |
| `fecha_modificacion` | `timestamptz` | No | `now()` | - | - |

Índices: `uq_adjuntos__contenedor_almacenamiento_clave_almacenamiento`; `ix_adjuntos__organizacion_id_fecha_creacion`; `ix_adjuntos__organizacion_id_sha256 WHERE sha256 IS NOT NULL`; `ix_adjuntos__subido_por_usuario_id`.

`adjuntos` no tiene un vínculo polimórfico a su entidad dueña. los Dominios 2 y 3 crean tablas de enlace con FK compuestas, p. ej. `activity_attachments (organizacion_id, activity_id, adjunto_id)` → `adjuntos(organizacion_id, id)`.

### 1.12 `lotes_importacion`: lotes de importación

Lote de importación CSV/XLSX con mapeo, validación previa y confirmación (FR-012, FR-080, INT-001).

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK; UQ `(organizacion_id, id)` | - |
| `organizacion_id` | `uuid` | No | - | FK → `organizaciones(id)` | Tenant. |
| `tipo_entidad` | `text` | No | - | CK `^[a-z][a-z0-9_]{1,62}$` | Entidad destino (`fincas`, `production_units`, `cultivos`, …). El catálogo lo cierran los Dominios 2 y 3. |
| `version_plantilla` | `integer` | No | `1` | CK ≥ 1 | Versión del esquema de importación (INT-001). |
| `formato_archivo` | `text` | No | - | CK `IN ('csv','xlsx')` | Formato. |
| `adjunto_origen_id` | `uuid` | Sí | - | FK `(organizacion_id, adjunto_origen_id)` → `adjuntos(organizacion_id, id)` | Archivo original guardado como adjunto `archivo_importacion`. |
| `nombre_archivo_original` | `text` | No | - | CK 1–255 caracteres | Nombre mostrado en el historial. |
| `sha256_archivo` | `bytea` | No | - | CK `octet_length = 32`; UQ parcial `(organizacion_id, tipo_entidad, sha256_archivo) WHERE estado = 'confirmado_lote'` | Impide confirmar dos veces el mismo archivo para la misma entidad (FR-080). |
| `mapeo_columnas` | `jsonb` | No | `'{}'::jsonb` | CK `jsonb_typeof = 'object'` | Mapeo columna del archivo → campo canónico. |
| `estado` | `text` | No | `'cargado'` | CK `IN ('cargado','mapeado','validando','validado','confirmando_lote','confirmado_lote','fallido','cancelado','revertido_lote')` | Máquina de estados (§3.12.1). |
| `total_filas` | `integer` | Sí | - | CK ≥ 0 | Filas de datos leídas. |
| `filas_validas` | `integer` | Sí | - | CK ≥ 0 | Filas sin errores. |
| `filas_con_error` | `integer` | Sí | - | CK ≥ 0 | Filas con al menos un error. CK `filas_validas + filas_con_error <= total_filas`. |
| `filas_confirmadas` | `integer` | Sí | - | CK ≥ 0 y ≤ `filas_validas` | Registros creados al confirmar. |
| `creado_por_usuario_id` | `uuid` | No | - | FK → `usuarios(id)` | Quien cargó el archivo. |
| `confirmado_lote_por_usuario_id` | `uuid` | Sí | - | FK → `usuarios(id)` | Quien confirmó. |
| `fecha_confirmacion_lote` | `timestamptz` | Sí | - | CK `estado IN ('confirmado_lote','revertido_lote')` ⇒ no nulo | Confirmación. |
| `fecha_reversion` | `timestamptz` | Sí | - | CK `estado='revertido_lote'` ⇔ no nulo | Rollback lógico: los registros del lote se anulan con auditoría; no se borran. |
| `motivo_reversion` | `text` | Sí | - | CK no nulo si `estado='revertido_lote'`; ≤ 1000 caracteres | Motivo del rollback. |
| `version_fila` | `integer` | No | `1` | CK ≥ 1 | Concurrencia: evita doble confirmación simultánea. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | - |
| `fecha_modificacion` | `timestamptz` | No | `now()` | - | - |

Índices: `ix_lotes_importacion__organizacion_id_fecha_creacion`; `uq_lotes_importacion__archivo_confirmado` (parcial); `ix_lotes_importacion__creado_por_usuario_id`.

#### 3.12.1 Estados del lote

`cargado → mapeado → validando → validado → confirmando_lote → confirmado_lote → revertido_lote`; desde cualquier estado previo a `confirmado_lote` se puede pasar a `cancelado` o `fallido`. La confirmación usa además una clave de idempotencia (`operacion = 'importaciones.commit'`). Cada registro creado por el lote guarda `origen = 'importacion'` e `lote_importacion_id` ([Contrato de persistencia](KAN-23_Contrato_Persistencia_Backend.md#5-contrato-hacia-los-dominios-2-y-3)), lo que permite revertirlo y evita duplicados en reintentos.

### 1.13 `errores_importacion`: errores por fila

| Columna | Tipo | N | Default | Restricciones | Descripción y reglas |
| :---- | :---- | :-: | :---- | :---- | :---- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK; UQ `(organizacion_id, id)` | - |
| `organizacion_id` | `uuid` | No | - | parte de FK compuesta | Tenant. |
| `lote_importacion_id` | `uuid` | No | - | FK `(organizacion_id, lote_importacion_id)` → `lotes_importacion(organizacion_id, id)` `ON DELETE CASCADE` | Lote. Los lotes no se borran en operación normal; el `CASCADE` solo aplica a purgas controladas de lotes cancelados. |
| `numero_fila` | `integer` | No | - | CK ≥ 1 | Fila del archivo (1 = primera fila de datos tras el encabezado). |
| `nombre_columna` | `text` | Sí | - | CK ≤ 255 caracteres | Columna del archivo; nulo si el error afecta a la fila completa. |
| `severidad` | `text` | No | `'error'` | CK `IN ('error','advertencia')` | `error` rechaza la fila; `advertencia` la acepta con aviso. |
| `codigo_error` | `text` | No | - | CK `^[a-z][a-z0-9_.]{1,62}$` | Código estable (`required`, `invalid_unit`, `duplicate_in_file`, `duplicate_existing`). |
| `mensaje` | `text` | No | - | CK 1–1000 caracteres | Mensaje para el usuario. |
| `valor_crudo` | `text` | Sí | - | CK ≤ 1000 caracteres | Valor recibido (truncado). Puede contener datos personales: se retiene con el lote. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | - |

Índice: `ix_errores_importacion__lote_fila (organizacion_id, lote_importacion_id, numero_fila)`.

---

---

## 2. Dominio 2: Estructura agrícola, cultivos, ciclos y operaciones de campo (15 tablas)


Las filas de la tabla de columnas comunes forman parte de cada tabla según el conjunto indicado. `-` indica que la columna carece de valor predeterminado. Todas las FK usan `NO ACTION` en actualizaciones y eliminaciones.

### Columnas comunes

Toda tabla organizacional tiene `UNIQUE (organizacion_id, id)`. La columna `organizacion_id` referencia `organizaciones(id)`. Las tablas con lote usan `FOREIGN KEY (organizacion_id, lote_importacion_id) REFERENCES lotes_importacion(organizacion_id, id)`. Un lote informado exige `origen_datos = 'importado'`. Cada FK hacia otra tabla organizacional sigue el mismo patrón. `usuarios` y `estandares_medida` tienen identidad global.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `id` | `uuid` | No | `gen_random_uuid()` | PK | Identificador estable. Admite UUIDv7 generado en la aplicación. Conjuntos: Todas las tablas. |
| `organizacion_id` | `uuid` | No | - | FK → organizaciones(id) | Organización propietaria. Integra la UQ de referencia y todas las FK organizacionales. Conjuntos: Organizacional, organizacional con lote y bitácora. |
| `origen_datos` | `text` | No | `'manual'` | CHECK de origen | Origen de captura: manual, importado, derivado_sistema o externo. Conjuntos: Organizacional, organizacional con lote y bitácora. |
| `lote_importacion_id` | `uuid` | Sí | - | FK → lotes_importacion · CHECK de origen | Lote organizacional cuando se importó el registro mediante un lote. Conjuntos: Organizacional con lote. |
| `fecha_creacion` | `timestamptz` | No | `now()` | - | Fecha de inserción. El motor almacena un instante UTC. Conjuntos: Organizacional, organizacional con lote y bitácora. |
| `fecha_modificacion` | `timestamptz` | No | `now()` | - | Última modificación UTC. El trigger `public.actualizar_fila()` actualiza el valor automáticamente en cada `UPDATE`. Conjuntos: Organizacional y organizacional con lote. |
| `version_fila` | `integer` | No | `1` | CHECK > 0 | Token de concurrencia optimista. El trigger `public.actualizar_fila()` incrementa `OLD.version_fila + 1` en cada `UPDATE`. Conjuntos: Organizacional y organizacional con lote. |

La bitácora usa `origen_datos DEFAULT 'derivado_sistema'` y se escribe por inserción. `version_fila` en la bitácora se refiere al ciclo mediante `version_fila_ciclo`.

### `estandares_medida`

Definiciones globales de medida que se replican al aprovisionar una organización. Conjunto global.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `codigo` | `text` | No | - | UQ · CHECK | Código estable en minúsculas ASCII. |
| `nombre` | `text` | No | - | CHECK | Nombre de la medida. |
| `dimension` | `text` | No | - | CHECK | Dimensión de la unidad. |
| `numerador_factor` | `numeric(18,4)` | Sí | - | CHECK | Numerador del factor de conversión a la unidad base. |
| `denominador_factor` | `numeric(18,4)` | Sí | - | CHECK | Denominador del factor de conversión a la unidad base. |

Restricciones de tabla.

- `ck_estandares_medida_factor_par`. Se registran ambos componentes del factor o se dejan vacíos.

### `unidades_medida`

Unidades estándar y propias disponibles para una organización. Conjunto organizacional.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `estandar_id` | `uuid` | Sí | - | FK → estandares_medida(id) | Definición global de origen para una unidad estándar. |
| `codigo` | `text` | No | - | CHECK | Código estable en minúsculas ASCII. |
| `nombre` | `text` | No | - | CHECK | Nombre visible de la medida. |
| `dimension` | `text` | No | - | CHECK | Dimensión de la unidad. |
| `numerador_factor` | `numeric(18,4)` | Sí | - | CHECK | Numerador del factor de conversión a la unidad base. |
| `denominador_factor` | `numeric(18,4)` | Sí | - | CHECK | Denominador del factor de conversión a la unidad base. |
| `esta_activo` | `boolean` | No | `true` | - | Habilitado para nuevas referencias. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, codigo)`.
- `UNIQUE (organizacion_id, estandar_id)`.
- `ck_unidades_medida_factor_par`. Se registran ambos componentes del factor o se dejan vacíos.

### `fincas`

Unidad administrativa con ubicación y una superficie orientativa. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `nombre` | `text` | No | - | CHECK | Nombre de la finca. |
| `usuario_responsable_id` | `uuid` | No | - | FK → users(id) | Identidad del responsable con membresía válida. |
| `localidad` | `text` | No | - | CHECK | Localidad registrada por la organización. |
| `valor_area` | `numeric(18,4)` | Sí | - | CHECK | Superficie en la unidad declarada. |
| `unidad_area_id` | `uuid` | Sí | - | FK → unidades_medida | Unidad de superficie. |
| `latitud` | `numeric(18,4)` | Sí | - | CHECK | Latitud WGS 84 en grados decimales. |
| `longitud` | `numeric(18,4)` | Sí | - | CHECK | Longitud WGS 84 en grados decimales. |
| `esta_activo` | `boolean` | No | `true` | - | Habilitado para nuevas referencias. |

Restricciones de tabla.

- `ck_fincas_area_par`. Superficie y unidad se registran en pareja.
- `ck_fincas_gps_par`. Las coordenadas se registran en pareja.

### `unidades_productivas`

Unidad física o lógica perteneciente a una finca. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `finca_id` | `uuid` | No | - | FK → farms | Finca que contiene la unidad. |
| `unidad_padre_id` | `uuid` | Sí | - | FK → unidades_productivas | Padre opcional de la misma finca. |
| `codigo` | `text` | No | - | CHECK | Código estable en minúsculas ASCII. |
| `nombre` | `text` | No | - | CHECK | Nombre visible de la unidad. |
| `clase_unidad` | `text` | No | - | CHECK | Clase de unidad. |
| `tipo_unidad` | `text` | No | - | CHECK | Tipo operativo, por ejemplo parcela, invernadero, vivero, hidroponía o centro de costos. |
| `valor_area` | `numeric(18,4)` | Sí | - | CHECK | Superficie en la unidad declarada. |
| `unidad_area_id` | `uuid` | Sí | - | FK → unidades_medida | Unidad de superficie. |
| `latitud` | `numeric(18,4)` | Sí | - | CHECK | Latitud WGS 84 en grados decimales. |
| `longitud` | `numeric(18,4)` | Sí | - | CHECK | Longitud WGS 84 en grados decimales. |
| `texto_geojson` | `text` | Sí | - | - | Texto GeoJSON opcional validado en la aplicación. |
| `esta_activo` | `boolean` | No | `true` | - | Habilitado para nuevas referencias. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, finca_id, codigo)`.
- `ck_unidades_productivas_area_par`. Superficie y unidad se registran en pareja.
- `ck_unidades_productivas_gps_par`. Las coordenadas se registran en pareja.
- `ck_unidades_productivas_padre_no_mismo`. Una unidad no puede ser su propio padre.

### `cultivos`

Catálogo de cultivos de propósito general por organización. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `codigo` | `text` | No | - | CHECK | Código estable en minúsculas ASCII. |
| `nombre` | `text` | No | - | CHECK | Nombre común del cultivo. |
| `nombre_cientifico` | `text` | Sí | - | - | Nombre científico si está disponible. |
| `unidad_produccion_id` | `uuid` | No | - | FK → unidades_medida | Unidad de producción predeterminada. |
| `esta_activo` | `boolean` | No | `true` | - | Habilitado para nuevas referencias. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, codigo)`.

### `variedades_cultivo`

Cultivares configurables dentro de un cultivo. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `cultivo_id` | `uuid` | No | - | FK → crops | Cultivo al que pertenece la variedad. |
| `codigo` | `text` | No | - | CHECK | Código estable en minúsculas ASCII. |
| `nombre` | `text` | No | - | CHECK | Nombre de cultivar o variedad. |
| `notas` | `text` | Sí | - | - | Observaciones de catálogo. |
| `esta_activo` | `boolean` | No | `true` | - | Habilitado para nuevas referencias. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, cultivo_id, codigo)`.

### `ciclos_produccion`

Ciclo productivo de la organización. Las unidades se asocian en unidades_ciclo. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `codigo` | `text` | No | - | CHECK | Código estable en minúsculas ASCII. |
| `nombre` | `text` | No | - | CHECK | Nombre visible del ciclo. |
| `estado` | `text` | No | `'planificado'` | CHECK | Estado de la producción. |
| `usuario_estado_id` | `uuid` | No | - | FK → users(id) | Actor de alta o de la última transición de estado. |
| `motivo_estado` | `text` | Sí | - | - | Motivo de la última transición cuando aplica. |
| `clonado_de_ciclo_id` | `uuid` | Sí | - | FK → ciclos_produccion | Ciclo de origen en una clonación de configuración. |
| `fecha_inicio_prevista` | `date` | Sí | - | - | Fecha local de inicio prevista. |
| `fecha_fin_prevista` | `date` | Sí | - | - | Fecha local de cierre prevista. |
| `notas` | `text` | Sí | - | - | Observaciones del ciclo. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, codigo)`.
- `ck_ciclos_produccion_fechas_plan`. El cierre planificado requiere fecha de inicio y es igual o posterior.
- `ck_ciclos_produccion_clon_no_mismo`. Un ciclo no puede ser su propio origen.
- `ck_ciclos_produccion_motivo_estado_no_blanco`. El motivo, cuando existe, contiene texto.

### `unidades_ciclo`

Pareja entre un ciclo y una unidad. Puede existir antes de capturar un cultivo. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `ciclo_produccion_id` | `uuid` | No | - | FK → ciclos_produccion | Ciclo que abarca la unidad. |
| `unidad_productiva_id` | `uuid` | No | - | FK → unidades_productivas | Unidad abarcada por el ciclo. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, ciclo_produccion_id, unidad_productiva_id)`.

### `eventos_estado_ciclo`

Bitácora de alta y cambios de estado escrita por el trigger de producción. Conjunto bitácora.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `ciclo_produccion_id` | `uuid` | No | - | FK → ciclos_produccion | Ciclo al que corresponde el evento. |
| `estado_anterior` | `text` | Sí | - | CHECK | Estado anterior. Vacío durante el alta. |
| `estado_destino` | `text` | No | - | CHECK | Estado tras la transición. |
| `usuario_actor_id` | `uuid` | No | - | FK → users(id) | Identidad que ejecutó la operación. |
| `motivo` | `text` | Sí | - | - | Motivo conservado al registrar el evento. |
| `version_fila_ciclo` | `integer` | No | - | CHECK | Versión del ciclo guardada al registrar el evento. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, ciclo_produccion_id, version_fila_ciclo)`.
- `ck_eventos_estado_ciclo_cambio_estado`. El evento inicial o de transición cambia efectivamente de estado.

### `cultivos_unidad_ciclo`

Asignación de un cultivo y una variedad opcional dentro de la pareja ciclo–unidad. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `unidad_ciclo_id` | `uuid` | No | - | FK → unidades_ciclo | Pareja ciclo–unidad a la que pertenece la asignación. |
| `cultivo_id` | `uuid` | No | - | FK → crops | Cultivo asignado. |
| `variedad_cultivo_id` | `uuid` | Sí | - | FK → variedades_cultivo | Variedad del cultivo asignado. |
| `fecha_establecimiento` | `date` | Sí | - | - | Fecha local de siembra, trasplante o establecimiento. |
| `metodo_establecimiento` | `text` | Sí | - | - | Método de establecimiento o producción. |
| `valor_area_asignada` | `numeric(18,4)` | Sí | - | CHECK | Superficie asignada para el cultivo. |
| `unidad_area_asignada_id` | `uuid` | Sí | - | FK → unidades_medida | Unidad de la superficie asignada. |
| `fraccion_asignada` | `numeric(18,4)` | Sí | - | CHECK | Fracción de superficie asignada. El valor 1 equivale al 100 %. |
| `densidad_plantas_m2` | `numeric(18,4)` | Sí | - | CHECK | Densidad en plantas por metro cuadrado. |
| `fecha_cosecha_estimada` | `date` | Sí | - | - | Fecha local estimada de cosecha. |
| `valor_rendimiento_estimado` | `numeric(18,4)` | Sí | - | CHECK | Cantidad de cosecha estimada, con cero explícito cuando corresponde. |
| `unidad_rendimiento_estimado_id` | `uuid` | Sí | - | FK → unidades_medida | Unidad de la cosecha estimada. |

Restricciones de tabla.

- `UNIQUE NULLS NOT DISTINCT (organizacion_id, unidad_ciclo_id, cultivo_id, variedad_cultivo_id)`.
- `ck_cultivos_unidad_ciclo_allocated_area_par`. La superficie asignada y su unidad se registran en pareja.
- `ck_cultivos_unidad_ciclo_expected_yield_par`. La cantidad estimada y su unidad se registran en pareja.
- `ck_cultivos_unidad_ciclo_cosecha_post_siembra`. Si se conocen ambas fechas, la cosecha estimada no precede al establecimiento.

### `labores_campo`

Labor planificada o ejecutada con una ubicación y un responsable. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `unidad_productiva_id` | `uuid` | Sí | - | FK → unidades_productivas | Unidad cuando el registro es independiente de un ciclo. |
| `unidad_ciclo_id` | `uuid` | Sí | - | FK → unidades_ciclo | Pareja ciclo–unidad cuando el registro pertenece a un ciclo. |
| `tipo_labor` | `text` | No | - | CHECK | Tipo canónico de labor. |
| `estado` | `text` | No | `'planificado'` | CHECK | Estado operativo. |
| `usuario_actor_id` | `uuid` | No | - | FK → users(id) | Identidad responsable de la labor. |
| `fecha_inicio_planificada` | `timestamptz` | Sí | - | - | Inicio previsto. |
| `fecha_fin_planificada` | `timestamptz` | Sí | - | - | Fin previsto. |
| `fecha_inicio_real` | `timestamptz` | Sí | - | - | Inicio real. |
| `fecha_fin_real` | `timestamptz` | Sí | - | - | Fin real. |
| `fecha_confirmacion` | `timestamptz` | Sí | - | - | Instante de confirmación. |
| `confirmado_por_usuario_id` | `uuid` | Sí | - | FK → users(id) | Identidad que confirmó la labor. |
| `notas` | `text` | Sí | - | - | Notas de ejecución y observaciones. |
| `latitud` | `numeric(18,4)` | Sí | - | CHECK | Latitud WGS 84 en grados decimales. |
| `longitud` | `numeric(18,4)` | Sí | - | CHECK | Longitud WGS 84 en grados decimales. |

Restricciones de tabla.

- `ck_labores_campo_ubicacion_xor`. Se registra exactamente una ruta a la unidad.
- `ck_labores_campo_gps_par`. Las coordenadas se registran en pareja.
- `ck_labores_campo_planned_periodo`. El fin previsto requiere un inicio previsto igual o anterior.
- `ck_labores_campo_actual_periodo`. El fin real requiere un inicio real igual o anterior.
- `ck_labores_campo_inicio_ejecucion`. La ejecución requiere un inicio real.
- `ck_labores_campo_confirmacion`. La labor confirmada registra fecha y autor de confirmación.
- `ck_labores_campo_confirmacion_tiempo`. Si se confirmó, la confirmación ocurre a partir del fin real, o del inicio real si falta el fin.

### `insumos_labor`

Líneas de insumos previstos o consumidos por labor. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `labor_campo_id` | `uuid` | No | - | FK → labores_campo | Labor a la que corresponde el insumo. |
| `articulo_catalogo_id` | `uuid` | No | - | FK → articulos_catalogo | Artículo del catálogo de inventario (Dominio 3). |
| `cantidad` | `numeric(18,4)` | No | - | CHECK | Cantidad prevista o efectivamente utilizada según el estado de la labor. |
| `unidad_medida_id` | `uuid` | No | - | FK → unidades_medida | Unidad en que se registró la cantidad. |
| `movimiento_inventario_id` | `uuid` | Sí | - | FK → movimientos_inventario | Salida confirmada de inventario. Vacío mientras no se contabiliza. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, movimiento_inventario_id)`.

### `mano_obra_labor`

Aporte individual o de cuadrilla dentro de una labor. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `labor_campo_id` | `uuid` | No | - | FK → labores_campo | Labor a la que corresponde el aporte. |
| `usuario_trabajador_id` | `uuid` | Sí | - | FK → users(id) | Identidad del participante cuando tiene cuenta. |
| `nombre_participante` | `text` | Sí | - | - | Nombre del trabajador sin cuenta o identificador visible de la cuadrilla. |
| `cantidad_trabajadores` | `integer` | No | `1` | CHECK | Número de trabajadores representados por la línea. |
| `horas_persona` | `numeric(18,4)` | Sí | - | CHECK | Total de horas-persona observadas en la línea. Admite cero explícito. |
| `monto_jornal_diario` | `numeric(18,4)` | Sí | - | CHECK | Jornal diario por trabajador, en la moneda indicada. |
| `monto_costo_mano_obra` | `numeric(18,4)` | Sí | - | CHECK | Importe operativo total registrado para la línea. |
| `codigo_moneda` | `text` | Sí | - | CHECK | Código de moneda ISO 4217, por ejemplo DOP. |

Restricciones de tabla.

- `ck_mano_obra_labor_identidad_trabajador`. Una cuenta representa a un trabajador. Una persona sin cuenta o una cuadrilla requiere nombre.
- `ck_mano_obra_labor_moneda_montos`. Los importes llevan moneda y la moneda acompaña al menos un importe.

### `incidencias_operativas`

Bitácora de incidencias observadas en campo. Conjunto organizacional con lote.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `unidad_productiva_id` | `uuid` | Sí | - | FK → unidades_productivas | Unidad cuando el registro es independiente de un ciclo. |
| `unidad_ciclo_id` | `uuid` | Sí | - | FK → unidades_ciclo | Pareja ciclo–unidad cuando el registro pertenece a un ciclo. |
| `tipo_incidencia` | `text` | No | - | CHECK | Categoría de incidencia. |
| `fenomeno` | `text` | Sí | - | - | Fenómeno, agente o causa observada. Obligatorio para evento adverso. |
| `fecha_ocurrencia` | `timestamptz` | No | - | - | Inicio del hecho reportado. |
| `fecha_fin` | `timestamptz` | Sí | - | - | Fin del hecho, si se conoce. |
| `usuario_autor_id` | `uuid` | No | - | FK → users(id) | Identidad que registra el hecho. |
| `descripcion` | `text` | No | - | CHECK | Observación, daño declarado o desviación reportada. |
| `latitud` | `numeric(18,4)` | Sí | - | CHECK | Latitud WGS 84 en grados decimales. |
| `longitud` | `numeric(18,4)` | Sí | - | CHECK | Longitud WGS 84 en grados decimales. |

Restricciones de tabla.

- `ck_incidencias_operativas_ubicacion_xor`. Se registra exactamente una ruta a la unidad.
- `ck_incidencias_operativas_gps_par`. Las coordenadas se registran en pareja.
- `ck_incidencias_operativas_incidencia_periodo`. El fin, cuando existe, es igual o posterior al inicio.
- `ck_incidencias_operativas_fenomeno_adverso`. Un evento adverso identifica su fenómeno.

### `evidencias_operacion`

Vínculo entre un adjunto privado y su registro operativo. Conjunto organizacional.

| Columna | Tipo PostgreSQL | Admite NULL | Default | Llaves y controles | Descripción |
| --- | --- | --- | --- | --- | --- |
| `labor_campo_id` | `uuid` | Sí | - | FK → labores_campo | Labor documentada, cuando corresponde. |
| `incidencia_operativa_id` | `uuid` | Sí | - | FK → incidencias_operativas | Incidencia documentada, cuando corresponde. |
| `adjunto_id` | `uuid` | No | - | FK → attachments | Metadatos organizacionales del adjunto (Dominio 1). |
| `vinculado_por_usuario_id` | `uuid` | No | - | FK → users(id) | Identidad que vinculó el adjunto. |

Restricciones de tabla.

- `UNIQUE (organizacion_id, labor_campo_id, adjunto_id)`.
- `UNIQUE (organizacion_id, incidencia_operativa_id, adjunto_id)`.
- `ck_evidencias_operacion_propietario_xor`. La evidencia enlaza una labor o una incidencia.

---

## 3. Dominio 3: Cosecha, inventario, costos operativos y ventas (11 tablas)


### 3.1 `ubicaciones_inventario`

Almacenes, depósitos, cuartos fríos, centros de acopio o vehículos donde se resguardan insumos y productos cosechados por organización o finca (FR-032, FR-036).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único del almacén/ubicación (compatible con UUIDv7). |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, codigo)` | Tenant propietario del punto de almacenamiento. |
| `finca_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, finca_id) -> fincas(organizacion_id, id)` | Finca asociada; `NULL` indica almacén central compartido a nivel organización. |
| `codigo` | `varchar(40)` | NO | - | `UQ(organizacion_id, codigo)`, `CHECK (length(trim(codigo)) > 0)` | Código operativo corto único por organización (ej. `ALM-CENTRAL`, `F1-GALPON`). |
| `nombre` | `varchar(150)` | NO | - | `CHECK (length(trim(nombre)) > 0)` | Nombre legible del almacén o punto de acopio. |
| `tipo_ubicacion` | `varchar(32)` | NO | `'almacen'` | `CHECK (tipo_ubicacion IN ('almacen','galpon_almacen','cuarto_frio','empacadora','acopio_campo','vehiculo','otro'))` | Clasificación física/operativa del punto de almacenamiento. |
| `direccion_referencia` | `text` | SÍ | `NULL` | - | Referencia física o dirección interna dentro o fuera de la finca. |
| `es_predeterminada` | `boolean` | NO | `false` | Índice único parcial por `(organizacion_id, COALESCE(finca_id, uuid_nil))` cuando `es_predeterminada AND esta_activo` | Marca la ubicación predeterminada para agilizar captura móvil en Alpha. |
| `esta_activo` | `boolean` | NO | `true` | - | Desactivar impide nuevos movimientos sin eliminar historial previo. |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Procedencia del registro (PRD § 7.2). |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Versión de concurrencia optimista (ETag / EF Core `IsConcurrencyToken`). |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Usuario que creó el registro. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Último usuario que modificó el registro. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora de creación en UTC. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora de última actualización en UTC. |

---

### 3.2 `articulos_catalogo`

Catálogo unificado de ítems inventariables: insumos agrícolas, productos cosechados o ítems de doble propósito sin duplicar identidad (FR-032, FR-036, FR-037).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único del ítem de catálogo. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, sku)` | Tenant propietario del catálogo. |
| `sku` | `varchar(64)` | NO | - | `UQ(organizacion_id, sku)`, `CHECK (length(trim(sku)) > 0)` | Código único del ítem dentro de la organización. |
| `nombre` | `varchar(180)` | NO | - | `CHECK (length(trim(nombre)) > 0)` | Nombre comercial u operativo del insumo o producto. |
| `descripcion` | `text` | SÍ | `NULL` | - | Especificaciones técnicas, concentración o presentación. |
| `tipo_articulo` | `varchar(24)` | NO | - | `CHECK (tipo_articulo IN ('insumo','producto_agricola','doble_proposito'))` | Permite que un mismo ítem (ej. semilla cosechada) actúe como producto e insumo (FR-032). |
| `categoria` | `varchar(64)` | NO | - | `CHECK (length(trim(categoria)) > 0)` | Categoría funcional (ej. `seed`, `fertilizer`, `agrochemical`, `combustible`, `packaging`, `fresh_produce`, `grain`). |
| `unidad_predeterminada_id` | `uuid` | NO | - | `FK(organizacion_id, unidad_predeterminada_id) -> unidades_medida(organizacion_id, id) ON DELETE RESTRICT` | Unidad canónica en la que se lleva el saldo de inventario en `saldos_inventario`. |
| `cultivo_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, cultivo_id) -> cultivos(organizacion_id, id)` | Cultivo vinculado cuando corresponde a un producto agrícola o semilla. |
| `variedad_cultivo_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, variedad_cultivo_id) -> variedades_cultivo(organizacion_id, id)`, `CHECK (variedad_cultivo_id IS NULL OR cultivo_id IS NOT NULL)` | Variedad específica del cultivo; exige que `cultivo_id` esté informado. |
| `ubicacion_predeterminada_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, ubicacion_predeterminada_id) -> ubicaciones_inventario(organizacion_id, id)` | Almacén sugerido por defecto en recepciones o entradas de cosecha. |
| `controla_lotes` | `boolean` | NO | `false` | - | Indica si el ítem requiere seguimiento por lote de cosecha o lote de proveedor (FR-036). |
| `controla_vencimiento` | `boolean` | NO | `false` | - | Indica si los lotes del ítem requieren fecha de vencimiento (FR-036). |
| `umbral_stock_minimo` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (umbral_stock_minimo IS NULL OR umbral_stock_minimo >= 0)` | Umbral organizacional de alerta de stock mínimo (FR-037); `NULL` = sin alerta configurada. |
| `costo_unitario_referencia` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (costo_unitario_referencia IS NULL OR costo_unitario_referencia >= 0)` | Costo unitario de referencia para insumos o valoración orientativa (FR-036). |
| `codigo_moneda` | `char(3)` | NO | `'DOP'` | `CHECK (codigo_moneda ~ '^[A-Z]{3}$')` | Moneda ISO 4217 del `costo_unitario_referencia`. |
| `esta_activo` | `boolean` | NO | `true` | - | Estado operativo; inactivar no borra movimientos ni ventas pasadas. |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Origen del registro. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Autor de la creación. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Autor de la última actualización. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Marca de tiempo UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Marca de tiempo UTC de actualización. |

---

### 3.3 `cosechas`

Cabecera de eventos de cosecha parciales o finales ligados a un ciclo productivo y opcionalmente a una parcela/unidad lógica o cultivo específico en policultivo (FR-026, FR-029).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único del evento de cosecha. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, codigo_cosecha)` | Tenant propietario del registro. |
| `finca_id` | `uuid` | NO | - | `FK(organizacion_id, finca_id) -> fincas(organizacion_id, id)` | Finca donde ocurrió la cosecha; acelera filtrado por alcance de finca (FR-004/FR-051). |
| `ciclo_produccion_id` | `uuid` | NO | - | `FK(organizacion_id, ciclo_produccion_id) -> ciclos_produccion(organizacion_id, id)` | Ciclo productivo al que se acumula la cosecha. |
| `unidad_productiva_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, unidad_productiva_id) -> unidades_productivas(organizacion_id, id)` | Parcela física o unidad lógica cosechada; `NULL` admitido en ciclos generales (FR-014). |
| `cultivo_unidad_ciclo_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, cultivo_unidad_ciclo_id) -> cultivos_unidad_ciclo(organizacion_id, id)` | Vínculo exacto al cultivo dentro de una unidad con policultivo (FR-015). |
| `labor_campo_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, labor_campo_id) -> labores_campo(organizacion_id, id)` | Labor de campo tipo cosecha que originó el evento, cuando aplique (FR-020). |
| `codigo_cosecha` | `varchar(40)` | NO | - | `UQ(organizacion_id, codigo_cosecha)`, `CHECK (length(trim(codigo_cosecha)) > 0)` | Código legible único por tenant (ej. `COS-2026-00012`). |
| `tipo_cosecha` | `varchar(16)` | NO | `'parcial'` | `CHECK (tipo_cosecha IN ('parcial','final'))` | Distingue cosechas parciales acumulables de la cosecha de cierre; `parcial` nunca cierra el ciclo (FR-026). |
| `estado` | `varchar(24)` | NO | `'borrador'` | `CHECK (estado IN ('borrador','pendiente_aprobacion','confirmado','anulado'))` | Ciclo de vida: solo `confirmado` genera entradas de inventario y cuenta en analítica; `pendiente_aprobacion` prepara FR-005 (Beta). |
| `fecha_cosecha` | `timestamptz` | NO | - | - | Fecha y hora efectiva de recolección en campo (UTC). |
| `cantidad_total_reportada` | `numeric(18,4)` | NO | - | `CHECK (cantidad_total_reportada > 0)` | Cantidad bruta total declarada en el evento para conciliar contra `SUM(lotes_cosecha.cantidad_producida)` y evidenciar discrepancias (FR-027). |
| `unidad_medida_id` | `uuid` | NO | - | `FK(organizacion_id, unidad_medida_id) -> unidades_medida(organizacion_id, id) ON DELETE RESTRICT` | Unidad de medida de `cantidad_total_reportada`. |
| `usuario_responsable_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Responsable operativo de la cosecha. |
| `notas` | `text` | SÍ | `NULL` | - | Observaciones de campo, clima local o incidencias de recolección. |
| `adjunto_evidencia_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, adjunto_evidencia_id) -> adjuntos(organizacion_id, id)` | Evidencia fotográfica o soporte adjunto (Dominio 1). |
| `fecha_confirmacion` | `timestamptz` | SÍ | `NULL` | `CHECK (estado <> 'confirmado' OR (fecha_confirmacion IS NOT NULL AND confirmado_por_usuario_id IS NOT NULL))` | Momento exacto de confirmación atómica. |
| `confirmado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Usuario que confirmó la cosecha. |
| `fecha_anulacion` | `timestamptz` | SÍ | `NULL` | `CHECK (estado <> 'anulado' OR (fecha_anulacion IS NOT NULL AND anulado_por_usuario_id IS NOT NULL AND length(trim(COALESCE(motivo_anulacion,''))) > 0))` | Marca de tiempo de anulación no destructiva (SEC-004). |
| `anulado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Usuario autorizado que anuló el evento. |
| `motivo_anulacion` | `text` | SÍ | `NULL` | Obligatorio cuando `estado = 'anulado'` | Justificación auditable de la anulación. |
| `clave_idempotencia_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, clave_idempotencia_id) -> claves_idempotencia(organizacion_id, id)` | Referencia al registro de idempotencia del comando de creación/confirmación. |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Procedencia del registro. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Autor del registro. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Último editor. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de última actualización. |

---

### 3.4 `lotes_cosecha`

Detalle clasificado de producto cosechado por calidad, tamaño y condición, separando producido, comercializable, rechazado y merma, y vinculando de forma única la entrada a inventario (FR-027, FR-028, FR-029, FR-030).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único del lote cosechado. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, codigo_lote)` | Tenant propietario del lote. |
| `cosecha_id` | `uuid` | NO | - | `FK(organizacion_id, cosecha_id) -> cosechas(organizacion_id, id)` | Evento de cosecha padre. |
| `articulo_catalogo_id` | `uuid` | NO | - | `FK(organizacion_id, articulo_catalogo_id) -> articulos_catalogo(organizacion_id, id)` | Ítem agrícola resultante (`producto_agricola` o `doble_proposito`, validado por dominio). |
| `ubicacion_destino_id` | `uuid` | NO | - | `FK(organizacion_id, ubicacion_destino_id) -> ubicaciones_inventario(organizacion_id, id)` | Almacén o punto de acopio donde ingresa el volumen comercializable. |
| `codigo_lote` | `varchar(64)` | NO | - | `UQ(organizacion_id, codigo_lote)`, `CHECK (length(trim(codigo_lote)) > 0)` | Código de lote trazable desde campo hasta venta (FR-036, FR-053). |
| `grado_calidad` | `varchar(40)` | NO | `'standard'` | `CHECK (length(trim(grado_calidad)) > 0)` | Grado de calidad configurable por producto (ej. `extra`, `first`, `second`, `standard`, `industrial`). |
| `clasificacion_calibre` | `varchar(40)` | SÍ | `NULL` | - | Calibre o tamaño del producto (FR-027). |
| `clasificacion_condicion` | `varchar(40)` | SÍ | `NULL` | - | Condición física/madurez del lote (ej. `verde`, `pintón`, `maduro`, `seco`). |
| `unidad_medida_id` | `uuid` | NO | - | `FK(organizacion_id, unidad_medida_id) -> unidades_medida(organizacion_id, id) ON DELETE RESTRICT` | Unidad de medida declarada en la clasificación del lote. |
| `factor_conversion_unidad` | `numeric(18,6)` | NO | `1.000000` | `CHECK (factor_conversion_unidad > 0)` | Factor congelado para convertir `unidad_medida_id` a `articulos_catalogo.unidad_predeterminada_id` (FR-030); `1.000000` si coinciden. |
| `cantidad_producida` | `numeric(18,4)` | NO | - | `CHECK (cantidad_producida > 0)` | Cantidad total clasificada en este lote. |
| `cantidad_comercializable` | `numeric(18,4)` | NO | - | `CHECK (cantidad_comercializable >= 0)` | Cantidad apta para comercialización que ingresa al inventario utilizable (puede ser `0` si el 100 % fue pérdida). |
| `cantidad_rechazada` | `numeric(18,4)` | NO | `0` | `CHECK (cantidad_rechazada >= 0)` | Cantidad rechazada en clasificación (FR-028). |
| `cantidad_merma` | `numeric(18,4)` | NO | `0` | `CHECK (cantidad_merma >= 0)`, `CHECK (cantidad_comercializable + cantidad_rechazada + cantidad_merma = cantidad_producida)` | Merma física (peso perdido, daño, descarte); la suma exacta con comercializable y rechazado equivale a `cantidad_producida`. |
| `motivo_merma` | `varchar(120)` | SÍ | `NULL` | `CHECK ((cantidad_rechazada = 0 AND cantidad_merma = 0) OR (motivo_merma IS NOT NULL AND length(trim(motivo_merma)) > 0))` | Causa obligatoria cuando existe rechazo o merma (ej. plaga, humedad, daño mecánico). |
| `disposicion_merma` | `varchar(64)` | SÍ | `NULL` | `CHECK (disposicion_merma IS NULL OR disposicion_merma IN ('descartado','compost','alimento_animal','reprocesado','autoconsumo','otro'))` | Destino físico dado a los rechazos o mermas (FR-028). |
| `fecha_vencimiento` | `date` | SÍ | `NULL` | - | Fecha estimada de vencimiento o vida útil postcosecha (FR-036). |
| `movimiento_inventario_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, movimiento_inventario_id) -> movimientos_inventario(organizacion_id, id)`, `UQ parcial` | Enlace único al movimiento `entrada_cosecha` generado al confirmar la cosecha (FR-029); `NULL` mientras está en borrador o si `cantidad_comercializable = 0`. |
| `notas` | `text` | SÍ | `NULL` | - | Observaciones específicas del lote. |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Procedencia del dato. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Autor de la creación. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Autor de la última actualización. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de actualización. |

---

### 3.5 `saldos_inventario`

Saldo materializado actual por ítem, ubicación y lote (de cosecha o de proveedor). Garantiza a nivel de base de datos que no exista stock negativo ni compromisos por encima del físico (FR-035, FR-036, FR-037).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único del cubo de saldo (*stock bucket*). |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ NULLS NOT DISTINCT` | Tenant propietario del saldo. |
| `articulo_catalogo_id` | `uuid` | NO | - | `FK(organizacion_id, articulo_catalogo_id) -> articulos_catalogo(organizacion_id, id)` | Ítem inventariado. |
| `ubicacion_id` | `uuid` | NO | - | `FK(organizacion_id, ubicacion_id) -> ubicaciones_inventario(organizacion_id, id)` | Almacén o ubicación física. |
| `lote_cosecha_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, lote_cosecha_id) -> lotes_cosecha(organizacion_id, id)` | Lote de cosecha asociado cuando el saldo proviene de producción propia. |
| `codigo_lote_proveedor` | `varchar(64)` | SÍ | `NULL` | `CHECK (codigo_lote_proveedor IS NULL OR length(trim(codigo_lote_proveedor)) > 0)` | Código de lote del proveedor para insumos comprados (FR-036). |
| `nombre_proveedor` | `varchar(150)` | SÍ | `NULL` | - | Nombre referencial del proveedor del lote. |
| `fecha_vencimiento` | `date` | SÍ | `NULL` | - | Fecha de vencimiento del lote en esta ubicación. |
| `unidad_medida_id` | `uuid` | NO | - | `FK(organizacion_id, unidad_medida_id) -> unidades_medida(organizacion_id, id) ON DELETE RESTRICT` | Unidad de inventario del saldo. El servicio de aplicación verifica la coincidencia con `articulos_catalogo.unidad_predeterminada_id`; si difiere, `v_posicion_inventario` reporta `unidad_distinta_a_umbral_catalogo`. |
| `cantidad_existencia` | `numeric(18,4)` | NO | `0` | `CHECK (cantidad_existencia >= 0)` | Existencia física actual; prohíbe stock negativo por defecto (FR-035). |
| `cantidad_reservada` | `numeric(18,4)` | NO | `0` | `CHECK (cantidad_reservada >= 0)`, `CHECK (cantidad_reservada <= cantidad_existencia)` | Existencia comprometida por pedidos/reservas (FR-037, FR-048). |
| `cantidad_bloqueada` | `numeric(18,4)` | NO | `0` | `CHECK (cantidad_bloqueada >= 0)`, `CHECK (cantidad_reservada + cantidad_bloqueada <= cantidad_existencia)` | Existencia retenida/cuarentena no utilizable (FR-037). |
| `cantidad_disponible` | `numeric(18,4)` | NO | *Generated* | `GENERATED ALWAYS AS (cantidad_existencia - cantidad_reservada - cantidad_bloqueada) STORED` | Stock disponible calculado automáticamente (`físico - reservado - bloqueado >= 0`). |
| `umbral_stock_minimo` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (umbral_stock_minimo IS NULL OR umbral_stock_minimo >= 0)` | Sobrescritura local de stock mínimo para esta ubicación; si es `NULL` aplica el de `articulos_catalogo`. |
| `costo_unitario_promedio` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (costo_unitario_promedio IS NULL OR costo_unitario_promedio >= 0)` | Costo unitario promedio ponderado operativo; `NULL` si nunca se informó costo. |
| `codigo_moneda` | `char(3)` | NO | `'DOP'` | `CHECK (codigo_moneda ~ '^[A-Z]{3}$')` | Moneda ISO 4217 del `costo_unitario_promedio`. |
| `fecha_ultimo_movimiento` | `timestamptz` | SÍ | `NULL` | - | Fecha UTC del último movimiento asentado en este cubo. |
| `origen_datos` | `varchar(20)` | NO | `'derivado_sistema'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | El saldo se deriva sistemáticamente del ledger `movimientos_inventario`. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Token de concurrencia optimista incrementado en cada actualización de saldo. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación del cubo. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de última actualización. |

> **Clave de unicidad de cubo (`uq_saldos_inventario_bucket`):** `UNIQUE NULLS NOT DISTINCT (organizacion_id, articulo_catalogo_id, ubicacion_id, lote_cosecha_id, codigo_lote_proveedor)`. Aprovecha `NULLS NOT DISTINCT` nativo de PostgreSQL 15–17 para impedir filas duplicadas cuando un ítem no utiliza lotes (`lote_cosecha_id IS NULL AND codigo_lote_proveedor IS NULL`).

---

### 3.6 `movimientos_inventario`

Libro mayor (*ledger*) inmutable y `append-only` de todos los movimientos de inventario: recepciones, entradas por cosecha, consumos por labor, despachos de venta, mermas, transferencias, devoluciones, ajustes y reversiones (FR-029, FR-033, FR-034, FR-035, FR-036, FR-038).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único e inmutable del movimiento. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, clave_idempotencia)` | Tenant propietario del movimiento. |
| `saldo_inventario_id` | `uuid` | NO | - | `FK(organizacion_id, saldo_inventario_id) -> saldos_inventario(organizacion_id, id)` | Cubo de existencia exacto afectado por el movimiento. |
| `articulo_catalogo_id` | `uuid` | NO | - | `FK(organizacion_id, articulo_catalogo_id) -> articulos_catalogo(organizacion_id, id)` | Ítem afectado (denormalizado y validado contra el cubo para consultas directas de kardex). |
| `ubicacion_id` | `uuid` | NO | - | `FK(organizacion_id, ubicacion_id) -> ubicaciones_inventario(organizacion_id, id)` | Almacén afectado. |
| `lote_cosecha_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, lote_cosecha_id) -> lotes_cosecha(organizacion_id, id)` | Lote de cosecha asociado cuando aplica. |
| `tipo_movimiento` | `varchar(24)` | NO | - | `CHECK (tipo_movimiento IN ('entrada','entrada_cosecha','consumo','despacho_venta','merma','ajuste_entrada','ajuste_salida','transferencia_entrada','transferencia_salida','devolucion_entrada','devolucion_salida','reversion'))` | Naturaleza operativa del movimiento. |
| `cantidad` | `numeric(18,4)` | NO | - | `CHECK (cantidad > 0)` | Magnitud absoluta siempre positiva del movimiento. |
| `variacion_cantidad` | `numeric(18,4)` | NO | - | `CHECK (variacion_cantidad <> 0)`, `CHECK (abs(variacion_cantidad) = cantidad)`, signo consistente con `tipo_movimiento` | Variación firmada aplicada sobre `cantidad_existencia` (`+` entradas, `-` salidas, signo opuesto en `reversion`). |
| `unidad_medida_id` | `uuid` | NO | - | `FK(organizacion_id, unidad_medida_id) -> unidades_medida(organizacion_id, id) ON DELETE RESTRICT` | Unidad de medida de `cantidad` y `variacion_cantidad` (en unidad base del saldo). |
| `saldo_anterior` | `numeric(18,4)` | NO | - | `CHECK (saldo_anterior >= 0)` | Saldo físico antes de aplicar el movimiento (requisito de conciliación FR-038). |
| `saldo_posterior` | `numeric(18,4)` | NO | - | `CHECK (saldo_posterior >= 0)`, `CHECK (saldo_anterior + variacion_cantidad = saldo_posterior)` | Saldo físico resultante; impide inconsistencias aritméticas y saldos negativos. |
| `costo_unitario` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (costo_unitario IS NULL OR costo_unitario >= 0)` | Costo unitario de referencia al momento del movimiento. |
| `costo_total` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (costo_total IS NULL OR costo_total >= 0)` | Costo total del movimiento cuando es conocido. |
| `codigo_moneda` | `char(3)` | NO | `'DOP'` | `CHECK (codigo_moneda ~ '^[A-Z]{3}$')` | Moneda ISO 4217 del costo informado. |
| `tipo_origen` | `varchar(32)` | NO | - | `CHECK (tipo_origen IN ('lote_cosecha','labor_campo','detalle_venta','recepcion_compra','conteo_inventario','transferencia','devolucion','ajuste_manual','reversion'))` | Tipo de hecho o documento operativo que disparó el movimiento. |
| `origen_id` | `uuid` | SÍ | `NULL` | `CHECK (tipo_origen NOT IN ('lote_cosecha','labor_campo','detalle_venta','reversion') OR origen_id IS NOT NULL)` | Identificador del registro origen (`lotes_cosecha.id`, `labores_campo.id`, `detalles_venta.id`, etc.). |
| `grupo_transferencia_id` | `uuid` | SÍ | `NULL` | `CHECK (tipo_movimiento NOT IN ('transferencia_entrada','transferencia_salida') OR grupo_transferencia_id IS NOT NULL)` | UUID de correlación que empareja una salida y entrada entre almacenes (FR-036). |
| `reversion_de_movimiento_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, reversion_de_movimiento_id) -> movimientos_inventario(organizacion_id, id)`, `UQ parcial`, `<> id` | Referencia al movimiento original revertido; obligatorio si y solo si `tipo_movimiento = 'reversion'`. |
| `motivo` | `text` | NO | - | `CHECK (length(trim(motivo)) > 0)` | Motivo operativo o justificación auditable obligatoria (FR-033, FR-038). |
| `clave_idempotencia` | `varchar(128)` | NO | - | `UQ(organizacion_id, clave_idempotencia)`, `CHECK (length(trim(clave_idempotencia)) > 0)` | Clave de idempotencia determinista por tenant para evitar duplicación en reintentos o sincronización offline (FR-034, FR-060). |
| `clave_idempotencia_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, clave_idempotencia_id) -> claves_idempotencia(organizacion_id, id)` | Vínculo opcional a la tabla central de idempotencia de Dominio 1. |
| `fecha_ocurrencia` | `timestamptz` | NO | - | - | Fecha/hora operativa del movimiento en UTC. |
| `ejecutado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Actor responsable de ejecutar o confirmar el movimiento. |
| `origen_datos` | `varchar(20)` | NO | `'derivado_sistema'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Procedencia del movimiento. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila = 1)` | Refuerza contractualmente que las filas del ledger nunca se mutan tras su inserción. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de registro en base de datos. |

---

### 3.7 `categorias_costo`

Catálogo por organización de categorías de costos operativos, preservando una taxonomía canónica obligatoria para comparabilidad entre ciclos y organizaciones (FR-039, FR-040).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único de la categoría de costo. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, codigo)` | Tenant propietario (facilita migración futura Pool → Silo sin tablas compartidas mutables). |
| `codigo` | `varchar(40)` | NO | - | `UQ(organizacion_id, codigo)`, `CHECK (length(trim(codigo)) > 0)` | Código único dentro de la organización (ej. `INSUMOS`, `JORNAL`, `COMBUSTIBLE`). |
| `nombre` | `varchar(120)` | NO | - | `CHECK (length(trim(nombre)) > 0)` | Nombre visible de la categoría. |
| `categoria_canonica` | `varchar(24)` | NO | - | `CHECK (categoria_canonica IN ('insumo','mano_obra','maquinaria','combustible','transporte','servicios','mantenimiento','otro'))` | Categoría base estandarizada para reportes comparables (FR-039). |
| `descripcion` | `text` | SÍ | `NULL` | - | Guía operativa sobre qué gastos clasificar aquí. |
| `es_predeterminada_sistema` | `boolean` | NO | `false` | - | Marca categorías sembradas automáticamente durante el onboarding de la organización. |
| `esta_activo` | `boolean` | NO | `true` | - | Permite retirar categorías personalizadas sin afectar costos históricos. |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Procedencia (`derivado_sistema` en siembra inicial). |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Usuario creador. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Último editor. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de actualización. |

---

### 3.8 `costos_operativos`

Registro de costos operativos descriptivos vinculados a finca, unidad, ciclo, labor, insumo o movimiento de inventario, con soporte de reversión y anulación no destructiva (FR-039, FR-040, FR-041, FR-042).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único del asiento de costo operativo. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)` | Tenant propietario. |
| `categoria_costo_id` | `uuid` | NO | - | `FK(organizacion_id, categoria_costo_id) -> categorias_costo(organizacion_id, id)` | Categoría de costo operativo. |
| `finca_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, finca_id) -> fincas(organizacion_id, id)` | Finca imputada (obligatoria salvo costo compartido organizacional). |
| `unidad_productiva_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, unidad_productiva_id) -> unidades_productivas(organizacion_id, id)` | Parcela o unidad lógica imputada. |
| `ciclo_produccion_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, ciclo_produccion_id) -> ciclos_produccion(organizacion_id, id)` | Ciclo productivo imputado para cálculo de costo por ciclo/unidad (FR-041). |
| `labor_campo_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, labor_campo_id) -> labores_campo(organizacion_id, id)` | Labor agrícola generadora del costo (FR-021, FR-039). |
| `articulo_catalogo_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, articulo_catalogo_id) -> articulos_catalogo(organizacion_id, id)` | Insumo o ítem asociado al gasto. |
| `movimiento_inventario_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, movimiento_inventario_id) -> movimientos_inventario(organizacion_id, id)`, `UQ parcial en cargo` | Movimiento de consumo/salida que originó automáticamente el costo; el índice único parcial impide duplicar el cargo por el mismo movimiento. |
| `tipo_asiento` | `varchar(16)` | NO | `'cargo'` | `CHECK (tipo_asiento IN ('cargo','reversion'))` | Distingue cargo operativo (`monto > 0`) de reversión compensatoria (`monto < 0`). |
| `reversion_de_costo_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, reversion_de_costo_id) -> costos_operativos(organizacion_id, id)`, `UQ parcial`, `<> id` | Referencia al costo confirmado que esta fila neutraliza; impide revertir dos veces el mismo costo. |
| `estado` | `varchar(24)` | NO | `'confirmado'` | `CHECK (estado IN ('borrador','pendiente_aprobacion','confirmado','revertido','anulado'))` | `borrador`/`pendiente_aprobacion` no suman; `anulado` descarta borradores antes de confirmar; al revertir un cargo confirmado, este pasa a `revertido` y la reversión se inserta `confirmado`, manteniendo suma neta exacta igual a `0` al agregar `estado IN ('confirmado','revertido')`. |
| `fecha_incurrido` | `timestamptz` | NO | - | - | Fecha operativa en que se incurrió el costo (UTC). |
| `descripcion` | `varchar(300)` | NO | - | `CHECK (length(trim(descripcion)) > 0)` | Detalle legible del gasto operativo. |
| `cantidad` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (cantidad IS NULL OR cantidad > 0)` | Cantidad opcional (horas, jornales, litros, kg); si se informa exige `unidad_medida_id`. |
| `unidad_medida_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, unidad_medida_id) -> unidades_medida(organizacion_id, id) ON DELETE RESTRICT`, par consistente con `cantidad` | Unidad de medida de `cantidad`. |
| `costo_unitario` | `numeric(18,4)` | SÍ | `NULL` | `CHECK (costo_unitario IS NULL OR costo_unitario >= 0)` | Costo unitario referencial del gasto. |
| `monto` | `numeric(18,4)` | NO | - | `CHECK ((tipo_asiento='cargo' AND monto > 0 AND reversion_de_costo_id IS NULL) OR (tipo_asiento='reversion' AND monto < 0 AND reversion_de_costo_id IS NOT NULL))` | Importe operativo exacto; positivo en cargos, negativo en reversiones. |
| `codigo_moneda` | `char(3)` | NO | `'DOP'` | `CHECK (codigo_moneda ~ '^[A-Z]{3}$')` | Moneda ISO 4217 del importe. |
| `alcance_asignacion` | `varchar(24)` | NO | `'directo'` | `CHECK (alcance_asignacion IN ('directo','compartido_finca','compartido_organizacion'))` | Define si el costo es directo o candidato a reparto proporcional en Beta (FR-042). |
| `base_prorrateo` | `varchar(24)` | NO | `'ninguno'` | `CHECK (base_prorrateo IN ('ninguno','proporcion_area','volumen_produccion','reparto_igualitario','porcentaje_manual'))` | Criterio explícito de distribución cuando es costo común sin sobrescribir `monto` (FR-042). |
| `usuario_responsable_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Responsable que registra o autoriza el gasto. |
| `adjunto_evidencia_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, adjunto_evidencia_id) -> adjuntos(organizacion_id, id)` | Recibo o comprobante operativo adjunto (no fiscal). |
| `fecha_anulacion` | `timestamptz` | SÍ | `NULL` | Obligatorio cuando `estado IN ('anulado','revertido')` | Fecha UTC de anulación o reversión. |
| `anulado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Usuario que ejecutó la anulación o reversión. |
| `motivo_anulacion` | `text` | SÍ | `NULL` | Obligatorio cuando `estado IN ('anulado','revertido')` | Justificación auditable. |
| `clave_idempotencia_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, clave_idempotencia_id) -> claves_idempotencia(organizacion_id, id)` | Clave de idempotencia del comando. |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Distingue carga manual, importación o costo derivado de consumo de stock. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Usuario creador. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Último editor. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de actualización. |

---

### 3.9 `compradores`

Directorio operativo de compradores comerciales con identificación operativa, datos de contacto y condiciones comerciales básicas (FR-044, FR-046).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único del comprador. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, codigo_comprador)` | Tenant propietario del directorio. |
| `codigo_comprador` | `varchar(40)` | NO | - | `UQ(organizacion_id, codigo_comprador)`, `CHECK (length(trim(codigo_comprador)) > 0)` | Código operativo único del comprador dentro de la organización. |
| `nombre_visible` | `varchar(180)` | NO | - | `CHECK (length(trim(nombre_visible)) > 0)` | Nombre personal, comercial o razón social del comprador. |
| `tipo_comprador` | `varchar(24)` | NO | `'individual'` | `CHECK (tipo_comprador IN ('individual','mayorista','minorista','cooperativa','agroindustria','exportador','otro'))` | Tipo de comprador agrícola/comercial. |
| `tipo_identificacion_operativa` | `varchar(24)` | SÍ | `NULL` | `CHECK (tipo_identificacion_operativa IS NULL OR tipo_identificacion_operativa IN ('cedula','rnc','pasaporte','codigo_interno','otro'))` | Tipo de identificación operativa opcional (uso informativo, no fiscal). |
| `numero_identificacion_operativa` | `varchar(50)` | SÍ | `NULL` | `CHECK ((tipo_identificacion_operativa IS NULL AND numero_identificacion_operativa IS NULL) OR (tipo_identificacion_operativa IS NOT NULL AND numero_identificacion_operativa IS NOT NULL AND length(trim(numero_identificacion_operativa)) > 0))` | Número de identificación operativa; exige par completo tipo + número. |
| `nombre_contacto` | `varchar(150)` | SÍ | `NULL` | - | Persona de contacto comercial. |
| `telefono` | `varchar(40)` | SÍ | `NULL` | - | Teléfono de contacto. |
| `correo` | `varchar(254)` | SÍ | `NULL` | - | Correo electrónico operativo. |
| `direccion` | `text` | SÍ | `NULL` | - | Dirección o punto de entrega habitual. |
| `notas_condiciones_comerciales` | `text` | SÍ | `NULL` | - | Condiciones comerciales básicas (acuerdos de recepción, plazo de pago referencial, empaque). |
| `esta_activo` | `boolean` | NO | `true` | - | Desactivar preserva integridad de ventas históricas (FR-044). |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Procedencia del registro. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Usuario creador. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Último editor. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de actualización. |

---

### 3.10 `ventas`

Cabecera de ventas operativas confirmadas o en borrador, con referencia comercial interna expresamente separada de facturación fiscal / e-CF y campos extensibles para cobro informativo y despacho en Beta (FR-045, FR-046, FR-047, FR-048, FR-049, FR-050).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único de la venta. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, codigo_referencia_interna)` | Tenant propietario. |
| `finca_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, finca_id) -> fincas(organizacion_id, id)` | Finca principal asociada a la venta; `NULL` si consolida productos de múltiples fincas. |
| `comprador_id` | `uuid` | NO | - | `FK(organizacion_id, comprador_id) -> compradores(organizacion_id, id)` | Comprador comercial vinculado. |
| `codigo_referencia_interna` | `varchar(40)` | NO | - | `UQ(organizacion_id, codigo_referencia_interna)`, `CHECK (length(trim(codigo_referencia_interna)) > 0)` | Referencia comercial interna única por tenant (ej. `VTA-2026-00045`); nunca corresponde a NCF ni e-CF. |
| `clasificacion_documento` | `varchar(32)` | NO | `'interno_no_fiscal'` | `CHECK (clasificacion_documento = 'interno_no_fiscal')` | Etiqueta dura que garantiza separación explícita frente a comprobantes fiscales / e-CF (FR-050, PRD § 1.2). |
| `es_documento_fiscal` | `boolean` | NO | `false` | `CHECK (es_documento_fiscal = false)` | Salvaguarda booleana explícita en esquema: AgriNexo no emite facturas fiscales ni e-CF. |
| `estado` | `varchar(24)` | NO | `'borrador'` | `CHECK (estado IN ('borrador','confirmado','cancelado'))` | Estado comercial; al confirmar se ejecutan los despachos atómicos de inventario; cancelar una venta confirmada dispara movimientos `reversion` / `devolucion_entrada`. |
| `estado_cumplimiento` | `varchar(24)` | NO | `'despachado'` | `CHECK (estado_cumplimiento IN ('no_aplica','pendiente_despacho','parcialmente_despachado','despachado','entregado','devuelto'))` | Estado de entrega/despacho extensible para pedidos y entregas parciales en Beta (FR-048, FR-049). |
| `estado_pago` | `varchar(20)` | NO | `'no_registrado'` | `CHECK (estado_pago IN ('no_registrado','pendiente','parcial','pagado'))` | Estado informativo de cobro extensible para Beta (FR-047); no sustituye CxC contables. |
| `fecha_venta` | `timestamptz` | NO | - | - | Fecha/hora de la operación comercial (UTC). |
| `codigo_moneda` | `char(3)` | NO | `'DOP'` | `CHECK (codigo_moneda ~ '^[A-Z]{3}$')` | Moneda ISO 4217 de la venta. |
| `monto_subtotal` | `numeric(18,4)` | NO | `0` | `CHECK (monto_subtotal >= 0)` | Suma de `detalles_venta.monto_subtotal`. |
| `monto_descuento` | `numeric(18,4)` | NO | `0` | `CHECK (monto_descuento >= 0)`, `CHECK (monto_descuento <= monto_subtotal)` | Descuento global adicional de cabecera (`0` si solo existen descuentos por línea). |
| `monto_total` | `numeric(18,4)` | NO | `0` | `CHECK (monto_total >= 0)`, `CHECK (monto_total = monto_subtotal - monto_descuento)` | Monto comercial total de la venta. |
| `monto_pagado_reportado` | `numeric(18,4)` | NO | `0` | `CHECK (monto_pagado_reportado >= 0)`, `CHECK (monto_pagado_reportado <= monto_total)` | Importe cobrado informado por el usuario (solo informativo, FR-047). |
| `notas_pago` | `text` | SÍ | `NULL` | - | Notas informativas sobre forma o fecha de cobro. |
| `notas` | `text` | SÍ | `NULL` | - | Observaciones comerciales generales. |
| `usuario_responsable_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Usuario responsable de la operación comercial. |
| `fecha_confirmacion` | `timestamptz` | SÍ | `NULL` | `CHECK (estado <> 'confirmado' OR (fecha_confirmacion IS NOT NULL AND confirmado_por_usuario_id IS NOT NULL))` | Fecha/hora UTC de confirmación. |
| `confirmado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Usuario que confirmó la venta. |
| `fecha_cancelacion` | `timestamptz` | SÍ | `NULL` | `CHECK (estado <> 'cancelado' OR (fecha_cancelacion IS NOT NULL AND cancelado_por_usuario_id IS NOT NULL AND length(trim(COALESCE(motivo_cancelacion,''))) > 0))` | Fecha/hora UTC de cancelación no destructiva. |
| `cancelado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Usuario que canceló la venta. |
| `motivo_cancelacion` | `text` | SÍ | `NULL` | Obligatorio cuando `estado = 'cancelado'` | Motivo auditable de la cancelación. |
| `clave_idempotencia_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, clave_idempotencia_id) -> claves_idempotencia(organizacion_id, id)` | Clave de idempotencia de confirmación/creación. |
| `origen_datos` | `varchar(20)` | NO | `'manual'` | `CHECK (origen_datos IN ('manual','importado','derivado_sistema','externo'))` | Procedencia del registro. |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `creado_por_usuario_id` | `uuid` | NO | - | `FK -> usuarios(id)` | Usuario creador. |
| `modificado_por_usuario_id` | `uuid` | SÍ | `NULL` | `FK -> usuarios(id)` | Último editor. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de actualización. |

---

### 3.11 `detalles_venta`

Líneas de producto vendidas dentro de una venta, con trazabilidad hacia catálogo, almacén de salida, lote de cosecha, ciclo productivo y movimiento único de despacho en inventario (FR-045, FR-046, FR-053).

| Columna | Tipo PostgreSQL | Null | Default | Restricciones (PK/FK/UQ/CHECK) | Descripción y reglas de negocio |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `id` | `uuid` | NO | `gen_random_uuid()` | `PK`, `UQ(organizacion_id, id)` | Identificador único de la línea de venta. |
| `organizacion_id` | `uuid` | NO | - | `FK -> organizaciones(id)`, `UQ(organizacion_id, id)`, `UQ(organizacion_id, venta_id, numero_linea)` | Tenant propietario. |
| `venta_id` | `uuid` | NO | - | `FK(organizacion_id, venta_id) -> ventas(organizacion_id, id)` | Venta padre. |
| `numero_linea` | `integer` | NO | - | `CHECK (numero_linea >= 1)`, `UQ(organizacion_id, venta_id, numero_linea)` | Número secuencial estable de línea dentro de la venta. |
| `articulo_catalogo_id` | `uuid` | NO | - | `FK(organizacion_id, articulo_catalogo_id) -> articulos_catalogo(organizacion_id, id)` | Producto agrícola o ítem vendido. |
| `ubicacion_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, ubicacion_id) -> ubicaciones_inventario(organizacion_id, id)` | Almacén desde donde se descuenta el stock (obligatorio si la línea despacha inventario). |
| `lote_cosecha_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, lote_cosecha_id) -> lotes_cosecha(organizacion_id, id)` | Lote de cosecha vendido; cierra la trazabilidad campo → stock → comprador (FR-053). |
| `ciclo_produccion_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, ciclo_produccion_id) -> ciclos_produccion(organizacion_id, id)` | Ciclo productivo atribuido (poblado automáticamente desde el lote cuando existe, o directo en venta simple). |
| `movimiento_inventario_id` | `uuid` | SÍ | `NULL` | `FK(organizacion_id, movimiento_inventario_id) -> movimientos_inventario(organizacion_id, id)`, `UQ parcial` | Enlace único 1:1 al movimiento `despacho_venta` generado al confirmar la venta (FR-045). |
| `unidad_medida_id` | `uuid` | NO | - | `FK(organizacion_id, unidad_medida_id) -> unidades_medida(organizacion_id, id) ON DELETE RESTRICT` | Unidad de medida comercializada. |
| `cantidad` | `numeric(18,4)` | NO | - | `CHECK (cantidad > 0)` | Cantidad vendida. |
| `precio_unitario` | `numeric(18,4)` | NO | - | `CHECK (precio_unitario >= 0)` | Precio unitario comercial pactado en la moneda de `ventas.codigo_moneda`. |
| `monto_descuento_linea` | `numeric(18,4)` | NO | `0` | `CHECK (monto_descuento_linea >= 0)` | Descuento específico de la línea. |
| `monto_subtotal` | `numeric(18,4)` | NO | - | `CHECK (monto_subtotal >= 0)`, `CHECK (monto_subtotal = ROUND(cantidad * precio_unitario, 4) - monto_descuento_linea)` | Subtotal aritméticamente verificado por la base de datos. |
| `notas` | `text` | SÍ | `NULL` | - | Observaciones específicas de la línea (calidad entregada, empaque). |
| `version_fila` | `integer` | NO | `1` | `CHECK (version_fila >= 1)` | Control de concurrencia optimista. |
| `fecha_creacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de creación. |
| `fecha_modificacion` | `timestamptz` | NO | `now()` | - | Fecha/hora UTC de actualización. |

---

---

## 4. Vistas analíticas del MVP (4 vistas con `security_invoker = true`)

| Vista | Granularidad | Tablas fuente | Propósito y reglas clave |
| :--- | :--- | :--- | :--- |
| `v_resumen_economico_ciclo` | `(organizacion_id, ciclo_produccion_id, codigo_moneda)` | `cosechas`, `lotes_cosecha`, `costos_operativos`, `ventas`, `detalles_venta` | Consolida por ciclo y moneda la producción confirmada, mermas, costos netos e ingresos sin fan-out multi-finca (expone `finca_unica_id` y `fincas_cosecha_ids` ordenados). Prorratea `ventas.monto_descuento` sobre las líneas de venta. Si existen unidades de cosecha mixtas devuelve `NULL` en totales, tasa de merma y costo unitario junto con `estado_costo_unitario = 'requiere_conversion_unidades_mixtas'`. El margen descriptivo se calcula a partir de ingresos y costos independientemente de la unidad de cosecha. |
| `v_posicion_inventario` | `(organizacion_id, saldo_inventario_id)` | `saldos_inventario`, `articulos_catalogo`, `ubicaciones_inventario`, `lotes_cosecha` | Expone existencia física, reservada, bloqueada, disponible (`cantidad_disponible`), umbral mínimo efectivo (solo hereda `articulos_catalogo.umbral_stock_minimo` si la unidad del saldo coincide con `articulos_catalogo.unidad_predeterminada_id`), valoración referencial (`NULL` si falta costo promedio) y `estado_alerta_stock` (`sin_existencia`, `totalmente_comprometido_o_bloqueado`, `unidad_distinta_a_umbral_catalogo`, `sin_umbral_configurado`, `bajo_minimo`, `saludable`). |
| `v_huella_productiva_trazable` | `(organizacion_id, lote_cosecha_id)` | `cosechas`, `lotes_cosecha`, `articulos_catalogo`, `ubicaciones_inventario`, `movimientos_inventario`, `detalles_venta`, `ventas` | Reconstruye la huella productiva y comercial por lote cosechado, preservando lotes no vendidos y ciclos cerrados, con ingresos ajustados por descuento de cabecera, precio promedio ponderado, tasa de venta (`tasa_colocacion_venta_pct`) y estado `estado_comercializacion`. |
| `v_rendimiento_superficie_ciclo` | `(organizacion_id, ciclo_produccion_id)` | `cosechas`, `lotes_cosecha`, `unidades_ciclo`, `cultivos_unidad_ciclo`, `unidades_medida` | Calcula una única fila por ciclo sin dependencia de monedas ni multiplicación por fincas. Obtiene rendimiento comercializable por unidad de área declarada y normalizado por hectárea (`rendimiento_por_hectarea`) usando los factores de `unidades_medida`. Exige cobertura total de área (`filas_cultivo_con_area = total_filas_cultivo`); si falta línea base o es parcial devuelve `NULL` con `estado_linea_base_rendimiento` (`cosecha_unidades_mixtas`, `linea_base_produccion_insuficiente`, `linea_base_area_insuficiente`, `linea_base_area_parcial`, `area_unidades_mixtas`, `calculable`). |
