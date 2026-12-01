# Proposal

## Why

Los módulos funcionales de Everfield necesitan una base común para operar con datos de distintas organizaciones sin duplicar controles de acceso ni convenciones de API. La primera semana del MVP establece esa base y permite verificar el aislamiento antes de incorporar operaciones agrícolas.

## What Changes

- Establecer la estructura inicial del monolito modular y sus servicios compartidos sobre ASP.NET Core (.NET 10 LTS), con persistencia en PostgreSQL mediante Entity Framework Core, Npgsql y migraciones.
- Habilitar la autenticación y la gestión de sesiones, usuarios, organizaciones y membresías. Un usuario con varias membresías puede seleccionar una organización a la que pertenece.
- Aplicar aislamiento lógico de datos en la base compartida. El backend comprueba la membresía vigente y los permisos de la organización activa antes de conceder acceso a sus recursos.
- Unificar la validación de solicitudes, las respuestas de error, el registro centralizado de errores y la documentación del contrato mediante OpenAPI.
- Verificar con pruebas de integración sobre PostgreSQL el inicio de sesión, el acceso autorizado, la denegación por permisos insuficientes y el aislamiento entre dos organizaciones.
- Completar la entrega con las migraciones, las instrucciones para ejecutar el backend y sus pruebas, y la documentación de API necesaria para integrar nuevos módulos.

Los flujos agrícolas, la sincronización sin conexión y el almacenamiento dedicado por organización corresponden a etapas posteriores.

## Capabilities

### New Capabilities

- `user-authentication` — Identidad de usuario, autenticación y ciclo de vida de la sesión.
- `organization-access` — Gestión de organizaciones y membresías, selección de organización, roles, permisos y aislamiento de recursos entre tenants.
- `api-conventions` — Contratos HTTP documentados, validación de solicitudes, respuestas de error coherentes y correlación con los registros del backend.

### Modified Capabilities

## Impact

El cambio establece el backend, su esquema inicial de PostgreSQL, las APIs de identidad y organización, y los componentes transversales que utilizarán los módulos del MVP. El contrato OpenAPI servirá como referencia para integrar el frontend. La elección del proveedor de identidad y el mecanismo de sesión se tratará en el diseño.
