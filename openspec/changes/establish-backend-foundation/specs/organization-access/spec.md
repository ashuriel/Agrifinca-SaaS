# Acceso a organizaciones

## Purpose

Permitir que una identidad trabaje en varias organizaciones con permisos independientes y acceso limitado a los recursos autorizados.

## ADDED Requirements

### Requirement: Gestión autorizada de organizaciones y miembros

El backend SHALL permitir la creación de organizaciones a identidades autorizadas y reservar la gestión de sus datos y membresías a usuarios con el permiso correspondiente en esa organización.

#### Scenario: Alta inicial
- **WHEN** una identidad autorizada crea una organización
- **THEN** el backend registra la organización y su administrador inicial

#### Scenario: Gestión de una membresía
- **WHEN** un administrador autorizado incorpora a un usuario existente, cambia su rol o desactiva su membresía
- **THEN** el cambio se aplica en esa organización y queda registrado con actor, acción y fecha

### Requirement: Selección de organización

El backend SHALL permitir que el usuario consulte y utilice únicamente organizaciones con membresía activa y evalúa los permisos según la membresía de la organización seleccionada para la solicitud.

#### Scenario: Distintos roles para una misma identidad
- **WHEN** un usuario administrador en A y miembro ordinario en B solicita administrar miembros en A y luego en B
- **THEN** el backend permite la operación en A y devuelve HTTP 403 en B sin aplicar cambios

#### Scenario: Membresía desactivada con sesión vigente
- **WHEN** un usuario intenta acceder a una organización cuya membresía fue desactivada después del inicio de sesión
- **THEN** el backend deniega el acceso y excluye esa organización de la lista de organizaciones disponibles

### Requirement: Aislamiento de recursos

El backend SHALL limitar las lecturas y escrituras al ámbito de la organización autorizada y evitar divulgar la existencia de recursos protegidos de otras organizaciones.

#### Scenario: Organización ajena
- **WHEN** un usuario con membresía únicamente en A solicita un listado o una modificación en B
- **THEN** el backend deniega el acceso sin devolver datos ni modificar registros de B

#### Scenario: Recurso ajeno en un contexto autorizado
- **WHEN** un usuario autorizado en A solicita dentro de A un recurso que pertenece a B
- **THEN** el backend devuelve HTTP 404 y deja intacto el recurso
