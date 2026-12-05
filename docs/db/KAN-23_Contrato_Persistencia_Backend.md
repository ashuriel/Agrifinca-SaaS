# Contrato de persistencia y operación Neon para Backend (KAN-23 / Tarea 1.1)

**Proyecto:** AgriNexo / Everfield-SaaS  
**Tarea Jira:** KAN-23 (desbloqueo directo de KAN-25 y OpenSpec `establish-backend-foundation`, tareas 1.1, 1.3, 3.1 y 5.1)  
**Autor y responsable:** Eduardo Antonio Alba Natera (Database Administrator / Business Analyst)  
**Destinatarios:** Xintao (Tech Lead / Backend) y Luis Aníbal Sánchez Liranzo (Systems Architect / PO)  
**Versión:** v1.0  
**Fecha:** 4 de diciembre de 2026  
**Estado:** Listo para alineación  

---

## 1. Artefactos de entrega y gobierno de despliegue

- [KAN-23_ERD_y_Modelo_Datos.md](KAN-23_ERD_y_Modelo_Datos.md): modelo relacional completo, trazabilidad PRD/SAD/OpenSpec y diagramas ER.
- [KAN-23_Diccionario_de_Datos.md](KAN-23_Diccionario_de_Datos.md): diccionario completo de las 39 tablas y 4 vistas analíticas.
- [00_roles_neon.sql](sql/00_roles_neon.sql): aprovisionamiento único de roles en Neon (`migrador_bd` para endpoint directo y `app_ejecucion` para endpoint pooled) con timeouts y `NOBYPASSRLS`, ejecutado por `neondb_owner`.
- [01_dominio1_identidad_multitenant.sql](sql/01_dominio1_identidad_multitenant.sql), [02_dominio2_fincas_ciclos_operaciones.sql](sql/02_dominio2_fincas_ciclos_operaciones.sql), [03_dominio3_cosecha_inventario_ventas.sql](sql/03_dominio3_cosecha_inventario_ventas.sql) y [04_vistas_y_privilegios.sql](sql/04_vistas_y_privilegios.sql): **DDL de referencia oficial** para contraste de la migración inicial de EF Core (`dotnet ef migrations script --idempotent`) y pruebas en Testcontainers. En ambientes compartidos no se ejecuta DDL manual fuera de la secuencia única de migraciones EF Core.
- [05_catalogos_semilla.sql](sql/05_catalogos_semilla.sql): **datos semilla idempotentes de referencia** para incorporar en la migración inicial EF Core y en pruebas automatizadas.

---

## 2. Acuerdos para la tarea 1.1

| Tema | Acuerdo propuesto | Responsable |
| :---- | :---- | :---- |
| Entidades y claves | Las 39 tablas del MVP en [01_dominio1_identidad_multitenant.sql](sql/01_dominio1_identidad_multitenant.sql), [02_dominio2_fincas_ciclos_operaciones.sql](sql/02_dominio2_fincas_ciclos_operaciones.sql), [03_dominio3_cosecha_inventario_ventas.sql](sql/03_dominio3_cosecha_inventario_ventas.sql) y [04_vistas_y_privilegios.sql](sql/04_vistas_y_privilegios.sql) (priorizando las 13 del Dominio 1 para la tarea 1.1 de `Everfield-SaaS`), con PK `uuid` y 173 FK. | DBA define; Backend mapea. |
| Estados | Los dominios `CHECK` en [KAN-23_Diccionario_de_Datos.md](KAN-23_Diccionario_de_Datos.md) y [01_dominio1_identidad_multitenant.sql](sql/01_dominio1_identidad_multitenant.sql), [02_dominio2_fincas_ciclos_operaciones.sql](sql/02_dominio2_fincas_ciclos_operaciones.sql), [03_dominio3_cosecha_inventario_ventas.sql](sql/03_dominio3_cosecha_inventario_ventas.sql) y [04_vistas_y_privilegios.sql](sql/04_vistas_y_privilegios.sql) son la lista cerrada. Ampliar un estado = migración nueva revisada por el DBA. | DBA |
| Generación de migraciones | Backend genera la migración EF Core a partir de los mapeos; el SQL de triggers, siembra y grants se incluye con `migrationBuilder.Sql` copiado desde [01_dominio1_identidad_multitenant.sql](sql/01_dominio1_identidad_multitenant.sql), [02_dominio2_fincas_ciclos_operaciones.sql](sql/02_dominio2_fincas_ciclos_operaciones.sql), [03_dominio3_cosecha_inventario_ventas.sql](sql/03_dominio3_cosecha_inventario_ventas.sql) y [04_vistas_y_privilegios.sql](sql/04_vistas_y_privilegios.sql) y [05_catalogos_semilla.sql](sql/05_catalogos_semilla.sql). | Backend (Xintao) |
| Revisión | El DBA revisa `dotnet ef migrations script --idempotent` contra este documento antes de fusionar; diferencias semánticas en tablas, columnas, tipos, índices o constraints bloquean la fusión; en la tarea 1.1 se fija una convención única de nombres de constraints EF Core para unificar el prefijo entre dominios (`ck_`/`chk_` y FK explícitas del Dominio 2). | DBA (Eduardo) |
| Aplicación | Integración: el DBA aplica con `migrador_bd` por el endpoint directo. Producción: pipeline de CI con aprobación, respaldo previo (branch de Neon) y la misma credencial separada. | DBA ejecuta; Tech Lead coordina (SAD §11) |
| Pruebas | Testcontainers `postgres:17` desde base vacía: aplicar migración, verificar unicidad de membresía, rechazo de FK cruzadas entre tenants y que `app_ejecucion` no puede `UPDATE`/`DELETE` en auditoría. | Backend + DBA |
| Una sola secuencia | No se ejecuta DDL manual en ningún entorno compartido. | Ambos |

## 3. ASP.NET Core Identity frente a identidad propia

El código actual (`IdentitySessions.cs`) usa un esquema de cookie propio (`Everfield.Session`), un `IIdentityAccounts` que verifica credenciales y un `ITicketStore` revocable. El modelo encaja con esa forma sin adoptar las tablas `AspNet*`:

| Opción | Implicaciones de esquema | Recomendación |
| :---- | :---- | :---- |
| **A. Identity como librería sobre `usuarios`** | Entidad `User` propia mapeada a `usuarios`; un `IUserStore<User>` delgado que implementa `IUserPasswordStore`, `IUserSecurityStampStore`, `IUserLockoutStore`, `IUserEmailStore` e `IUserTwoFactorStore`. Se reutilizan `UserManager<User>`, `PasswordHasher<User>`, `ILookupNormalizer` y la lógica de bloqueo. Sin `SignInManager` ni cookie `Identity.Application`. | **Recomendada.** Respeta el diseño (no construir identidad desde cero, SAD §9.1), conserva el esquema de cookie ya probado y evita tablas sin uso. `IIdentityAccounts.VerifyAsync` = buscar por `nombre_usuario_normalizado` + `CheckPasswordAsync` + bloqueo; `IsEnabledAsync` = `estado='activo'`. |
| B. `IdentityDbContext<User, Role, Guid>` completo | EF crea `AspNetUsers`, `AspNetRoles`, `AspNetUserRoles`, `AspNetUserClaims`, `AspNetUserLogins`, `AspNetUserTokens`, `AspNetRoleClaims`. Los roles de Identity son globales y no modelan membresía por organización. | No recomendada: duplica `roles` y no expresa el rol por organización. |
| C. `IdentityUserContext<User, Guid>` | Solo usuarios + claims/logins/tokens. Útil si se adoptan logins externos y tokens de autenticador. | Alternativa si Backend prefiere los stores de EF; renombrar a `user_claims`, `user_logins`, `user_tokens` en snake_case y revisarlas como tablas adicionales del dominio. |

Mapeo de columnas Identity → `usuarios`:

| Propiedad Identity | Columna | Nota |
| :---- | :---- | :---- |
| `Id` (`Guid`) | `id` | UUIDv7 generado por la app. |
| `UserName` / `NormalizedUserName` | `nombre_usuario` / `nombre_usuario_normalizado` | Normalización en la app. |
| `Email` / `NormalizedEmail` / `EmailConfirmed` | `correo` / `correo_normalizado` / `correo_confirmado` | Opcional. |
| `PasswordHash` | `hash_contrasena` | Formato V3 (`PasswordHasher`). |
| `SecurityStamp` | `sello_seguridad` | , |
| `ConcurrencyStamp` | , | Reemplazado por `version_fila` (ignorar la propiedad en el mapeo). |
| `PhoneNumber` / `PhoneNumberConfirmed` | `numero_telefono` / `telefono_confirmado` | E.164. |
| `TwoFactorEnabled` | `mfa_habilitado` | , |
| `LockoutEnd` (`DateTimeOffset?`) | `fin_bloqueo` | `timestamptz`; Npgsql exige offset 0 (UTC). |
| `LockoutEnabled` / `AccessFailedCount` | `bloqueo_habilitado` / `conteo_intentos_fallidos` | , |

`ITicketStore` sobre `sesiones_usuario`:

- `StoreAsync(ticket_sesion)`: generar 32 bytes aleatorios (`RandomNumberGenerator`), devolver su Base64Url como clave, insertar `hash_token = SHA256(clave)`, `ticket_sesion = Protect(TicketSerializer.Serialize(ticket_sesion))`, `fecha_expiracion = ticket_sesion.Properties.ExpiresUtc`.
- `RetrieveAsync(key)`: buscar por `hash_token`, rechazar si `fecha_revocacion IS NOT NULL` o `fecha_expiracion <= now()`; además, `OnValidatePrincipal` sigue comprobando `usuarios.estado`.
- `RenewAsync(key, ticket_sesion)`: actualizar `ticket_sesion`, `fecha_expiracion` (sin superar la vigencia absoluta de 8 h) y `fecha_ultima_renovacion`.
- `RemoveAsync(key)`: `UPDATE ... SET fecha_revocacion = now(), motivo_revocacion = 'cierre_sesion'` (no borrar).
- Deshabilitar usuario o cambiar contraseña: revocar todas sus sesiones activas (`ix_sesiones_usuario__usuario_id_activo`) en la misma transacción y regenerar `sello_seguridad`.

Pendiente de decisión con Backend: las claves de ASP.NET Core Data Protection (que cifran cookies y el `ticket_sesion`) deben persistir y compartirse entre instancias. Opciones: Azure Blob + Key Vault (preferida, fuera de la BD) o una tabla `claves_proteccion_datos` vía `PersistKeysToDbContext`. Si se elige la segunda, se añade a este dominio con acceso restringido.

## 4. Mapeo EF Core 10 / Npgsql 10

| Tema | Configuración |
| :---- | :---- |
| Nombres | `ToTable("...")` y `HasColumnName("...")` explícitos para mapear las entidades C# de `Everfield-SaaS` hacia las tablas y columnas en español ASCII (`organizaciones`, `usuarios`, `lotes_cosecha`). Los nombres de constraints e índices se fijan con `HasConstraintName`/`HasDatabaseName` acordando una convención única de prefijo (`ck_`, `fk_`, `uq_`, `ix_`) antes de generar la migración inicial; la validación revisa equivalencia estructural y unicidad. |
| Claves | `Guid` con generación en cliente. El proveedor Npgsql genera UUIDv7 para claves `Guid` por defecto desde la versión 9 (verificar en 10); alternativa explícita: `Guid.CreateVersion7()`. No declarar `HasDefaultValueSql("gen_random_uuid()")` en el modelo EF Core si la aplicación asigna `Guid.CreateVersion7()` (para evitar que EF trate la clave como generada en BD y produzca UUIDv4 aleatorios); conservar `DEFAULT gen_random_uuid()` únicamente en el DDL SQL de respaldo. |
| `version_fila` | `Property(x => x.RowVersion).IsConcurrencyToken().ValueGeneratedOnAddOrUpdate()`. El trigger `actualizar_fila` es la fuente de verdad; EF lee el nuevo valor con `RETURNING`. Para `If-Match`, asignar el valor recibido a `OriginalValue` antes de `SaveChanges`; un `DbUpdateConcurrencyException` se traduce a `412 Precondition Failed`. |
| `fecha_modificacion` | `ValueGeneratedOnAddOrUpdate()` (lo mantiene el trigger). `fecha_creacion` con `HasDefaultValueSql("now()")` y `ValueGeneratedOnAdd()`. |
| Fechas | `DateTimeOffset` o `DateTime` con `Kind=Utc` ↔ `timestamptz`. No activar `Npgsql.EnableLegacyTimestampBehavior`. |
| `bytea` / `inet` / `jsonb` | `byte[]` / `IPAddress` / `JsonDocument` o tipo propio con `ToJson()` o `HasColumnType("jsonb")`. |
| Enumeraciones | Propiedades `string` con `ValueConverter<TEnum, string>` bidireccional explícito entre los enums C# en inglés (`Active`, `Member`) y los valores persistidos en español ASCII (`activo`, `miembro`) para coincidir exactamente con los `CHECK`. No usar `HasConversion<string>()` directo ni enums nativos de PostgreSQL en Alpha (añadir valores exige DDL fuera de transacción). |
| FK compuestas | `HasOne(...).WithMany().HasForeignKey(x => new { x.OrganizationId, x.MembershipId }).HasPrincipalKey(m => new { m.OrganizationId, m.Id })`. La clave alterna `(organizacion_id, id)` se declara con `HasAlternateKey`. |
| Índices parciales | `HasIndex(...).HasFilter("estado = 'activo'")`, `.IsUnique()`. |
| Auditoría | Interceptor `SaveChangesInterceptor` que genera filas de `registros_auditoria` en la misma transacción para entidades marcadas como críticas. `auditoria_membresias` lo escribe explícitamente el servicio de membresías. |
| Conexión pooled | `Host=<ep>-pooler.<region>.aws.neon.tech;Database=neondb;Username=app_ejecucion;SSL Mode=VerifyFull;Max Auto Prepare=0;Maximum Pool Size=<n>`. `VerifyFull` valida certificado y nombre de host (requisito del diseño). Mantener `Max Auto Prepare=0` salvo que se compruebe el soporte de sentencias preparadas del pooler. |
| Conexión directa | Mismo host sin `-pooler`, `Username=migrador_bd`, `SSL Mode=VerifyFull`. Solo disponible en el entorno que ejecuta migraciones. |
| Resiliencia | `EnableRetryOnFailure()` con transacciones explícitas envueltas en `CreateExecutionStrategy().ExecuteAsync(...)`. |
| Arranque | Nunca `Database.Migrate()` en la API: `app_ejecucion` no tiene permisos DDL. |

## 5. Contrato hacia los Dominios 2 y 3

1. **Aislamiento multi-tenant:** toda tabla de tenant incluye `organizacion_id uuid NOT NULL` y `UNIQUE (organizacion_id, id)`. Todas las FK intra-tenant son compuestas `(organizacion_id, <ref_id>)`.
2. **Autoría y pertenencia de usuarios:** las tablas del Dominio 1 y Dominio 3 registran `creado_por_usuario_id` (con excepción de `detalles_venta`, heredada desde `ventas`); en el Dominio 2 la autoría operativa se modela mediante actores de rol explícito (`usuario_responsable_id`, `usuario_estado_id`, `usuario_actor_id`, `usuario_autor_id`, `vinculado_por_usuario_id`). Como `usuarios` es global, el servicio de aplicación verifica que todo usuario referenciado tenga membresía activa en la organización antes de persistir (endurecimiento opcional posterior: FK compuesta a `membresias_organizacion(organizacion_id, usuario_id)`).
3. **Linaje de datos (`origen_datos` vs. `registros_auditoria.origen`):** todas las tablas operativas de los Dominios 2 y 3 (excepto `detalles_venta`, heredada de `ventas`) usan `origen_datos` con el dominio `('manual', 'importado', 'derivado_sistema', 'externo')`. La bitácora `registros_auditoria.origen` usa `('manual', 'importacion', 'sistema', 'externo', 'sensor')`, reservando `'sensor'` para telemetría Post-GA; el interceptor mapea `importado -> importacion` y `derivado_sistema -> sistema` (en la tarea 1.1 se puede unificar ambos vocabularios si el equipo lo prefiere). Las tablas importables del Dominio 2 incluyen además `lote_importacion_id` con FK compuesta a `lotes_importacion(organizacion_id, id)`; el Dominio 3 no carga lotes tabulares en Alpha.
4. **Adjuntos y evidencias:** las evidencias operativas del Dominio 2 se vinculan mediante `evidencias_operacion` con FK compuestas a `labores_campo`/`incidencias_operativas` y `adjuntos(organizacion_id, id)`; en el Dominio 3, `costos_operativos` enlaza `adjunto_evidencia_id` directamente por FK compuesta.
5. **Operaciones de efecto único e idempotencia:** confirmar cosecha, movimientos de stock, ventas y `importaciones.commit` reservan `claves_idempotencia` por `(organizacion_id, operacion, clave_idempotencia)` en la misma transacción y validan `hash_solicitud` tras recuperar la fila.
6. **Notas EF Core para el Dominio 3:**
   - **Ciclo de FK nullable `lotes_cosecha` <-> `movimientos_inventario`:** EF Core no puede insertar ambas filas con ambos enlaces no nulos en un solo `SaveChanges`; realizar guardado en dos pasos dentro de la misma transacción (1: insertar `lotes_cosecha` con `movimiento_inventario_id = NULL`, 2: insertar `movimientos_inventario` referenciando `lote_cosecha_id`, 3: actualizar `lotes_cosecha.movimiento_inventario_id`).
   - **Índice de expresión `uq_ubicaciones_inventario_predet_alcance`:** crear mediante `migrationBuilder.Sql(...)` porque el índice usa `COALESCE(finca_id, '00000000-0000-0000-0000-000000000000'::uuid)` y EF Core no modela índices funcionales de forma fluida.
   - **Transiciones de `ciclos_produccion`:** `app_ejecucion` solo tiene `SELECT` en `eventos_estado_ciclo` (el trigger `SECURITY DEFINER` registra el evento automáticamente). El servicio debe enviar siempre `usuario_estado_id` y un `motivo_estado` nuevo al suspender, cancelar o reabrir, y fijar `SET LOCAL app.usuario_id` en la transacción cuando aplique.
7. **Seguridad de privilegios en `app_ejecucion`:** tanto `INSERT` como `UPDATE` en `usuarios` y `organizaciones` están restringidos a nivel de columna (excluyendo `es_personal_plataforma`, `puede_crear_organizaciones`, `modo_tenancy`, `ubicacion_datos`, `version_esquema` y `codigo_plan`, que toman sus valores `DEFAULT` seguros). `TRUNCATE` está bloqueado por trigger en las 4 tablas append-only incluso para `migrador_bd`.

## 6. Consultas de autorización de referencia

```sql
-- Selector de organizaciones (GET /api/v1/organizaciones)
SELECT o.id, o.nombre, r.codigo AS role
FROM membresias_organizacion m
JOIN organizaciones o ON o.id = m.organizacion_id
JOIN roles r         ON r.id = m.rol_id
WHERE m.usuario_id = @usuario_id
  AND m.estado = 'activo'
  AND o.estado = 'activo'
ORDER BY o.nombre;

-- Resolución del contexto en cada solicitud /organizaciones/{organizationId}/...
-- Sin fila => 404 (organización inexistente, ajena, inactiva o membresía desactivada).
-- Fila sin el permiso requerido => 403.
SELECT m.id AS membresia_id, r.codigo AS role,
       array_agg(p.codigo) FILTER (WHERE p.codigo IS NOT NULL) AS permisos
FROM membresias_organizacion m
JOIN organizaciones o          ON o.id = m.organizacion_id AND o.estado = 'activo'
JOIN roles r                  ON r.id = m.rol_id
LEFT JOIN permisos_rol rp ON rp.rol_id = r.id
LEFT JOIN permisos p       ON p.id = rp.permiso_id
WHERE m.organizacion_id = @organizacion_id
  AND m.usuario_id = @usuario_id
  AND m.estado = 'activo'
GROUP BY m.id, r.codigo;
```

La segunda consulta se ejecuta en cada solicitud (no se cachea en la sesión), lo que cumple el escenario "membresía desactivada con sesión vigente".

## 7. Evolución a Row-Level Security

RLS queda como defensa adicional pendiente de decisión (design.md). El modelo ya cumple sus precondiciones: `app_ejecucion` no es dueño de las tablas y tiene `NOBYPASSRLS`, y todas las tablas de tenant tienen `organizacion_id`. Plan cuando se active:

```sql
-- Por tabla de tenant (ejemplo):
ALTER TABLE public.adjuntos ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_attachments__tenant ON public.adjuntos
    USING      (organizacion_id = NULLIF(current_setting('app.organizacion_id', true), '')::uuid)
    WITH CHECK (organizacion_id = NULLIF(current_setting('app.organizacion_id', true), '')::uuid);
```

`NULLIF(..., '')` es obligatorio: después de la primera transacción que fija el valor con `set_config(..., true)`, la misma conexión física devuelve `''` (no `NULL`) para el parámetro, y el cast directo a `uuid` falla. Con `NULLIF` la política compara contra `NULL` y no devuelve filas. Comprobado en PostgreSQL 17.

- El contexto se fija por transacción con `SELECT set_config('app.organizacion_id', @org, true)` (equivalente a `SET LOCAL`), compatible con PgBouncer en modo transacción porque no deja estado en la conexión. Un `DbTransactionInterceptor` lo ejecuta al abrir cada transacción; sin transacción explícita no hay contexto y la política devuelve cero filas (denegación por defecto).
- `membresias_organizacion` necesita una segunda política por `app.usuario_id` para el selector de organizaciones, que consulta todos los tenants del usuario.
- Tablas globales (`usuarios`, `sesiones_usuario`, `organizaciones`, catálogos) no llevan RLS de tenant; `registros_auditoria` con `alcance='plataforma'` queda invisible para `app_ejecucion` bajo la política y se consulta con un rol de plataforma.
- Pruebas obligatorias antes de activarlo: reutilización de conexiones del pool, dos tenants, y verificación de que una transacción sin contexto no lee filas.

## 8. Evolución a bases dedicadas (silo) y otras extensiones

- **Directorio vs. datos de tenant.** Permanecen en la base del directorio: `usuarios`, `sesiones_usuario`, `organizaciones`, `roles`, `permisos`, `permisos_rol`, `membresias_organizacion`, `auditoria_membresias` y `registros_auditoria` de plataforma. Se mueven al silo: `registros_auditoria` del tenant, `claves_idempotencia`, `lotes_importacion`, `errores_importacion`, `adjuntos` y las tablas de Dominios 2 y 3.
- **FK hacia tablas globales en el silo.** Las FK a `usuarios(id)` y `organizaciones(id)` no pueden cruzar bases. En el silo se crea una proyección local (`organizaciones` con una sola fila y `usuarios` mínima con `id` y `nombre_visible`) que sincroniza el directorio, de modo que las FK y migraciones siguen siendo idénticas. Es la misma secuencia de migraciones EF Core aplicada a otra cadena de conexión.
- **Corte.** Copiar datos del tenant, verificar conteos y referencias, actualizar `organizaciones.modo_tenancy='dedicado'`, `ubicacion_datos` y `version_esquema` solo después de verificar (SAD §6).
- **Roles por organización.** Si se requieren roles personalizados, añadir `organizacion_id NULL` a `roles` (nulo = catálogo del sistema) con unicidad `(organizacion_id, codigo)` y validar en la aplicación que el rol de una membresía es del sistema o de la misma organización.
- **Ámbito por finca (Dominio 2).** `alcances_finca_membresia (organizacion_id, membresia_id, finca_id)` con FK compuestas a `membresias_organizacion(organizacion_id, id)` y `fincas(organizacion_id, id)`.
- **Tablas previstas** (no incluidas): `invitaciones_organizacion` (BETA), `accesos_externos_usuario` (si se adopta Entra External ID), `permisos_acceso_soporte` (RC, motivo, vigencia y aprobación de la elevación), `claves_proteccion_datos` (según sección 3).

## 9. Decisiones abiertas para la reunión de la tarea 1.1

0. **Nomenclatura física en español vs. código C#/OpenAPI en inglés:** la base de datos usa identificadores y estados en español ASCII (`organizaciones`, `usuarios`, `membresias_organizacion`, `miembro`, `activo`). Confirmar con Backend el mapeo explícito en EF Core mediante `ToTable(...)`, `HasColumnName(...)` y conversores de enumeraciones hacia los DTO de `Everfield-SaaS` (`admin`/`member`, `organizationId`, `userId`).

1. Confirmar la opción A de la sección 3 (Identity como librería sobre `usuarios`) frente a C.
2. Ubicación de las claves de Data Protection.
3. Retención de `claves_idempotencia` (propuesta 7 días) y de `sesiones_usuario` revocadas (propuesta 30 días).
4. Si el alta de organización exige `usuarios.puede_crear_organizaciones` o una política de configuración.
5. Fecha de decisión sobre RLS (antes de RC, cuando existan Dominios 2 y 3 en producción).
