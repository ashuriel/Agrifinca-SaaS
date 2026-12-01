# Autenticación de usuarios

## Purpose

Establecer una identidad personal y una sesión verificable para acceder a las operaciones protegidas de Everfield.

## ADDED Requirements

### Requirement: Autenticación de una cuenta activa

El backend SHALL establecer una sesión cuando se autentique correctamente una cuenta habilitada y SHALL rechazar intentos inválidos sin revelar si la cuenta existe.

#### Scenario: Inicio de sesión válido

- **WHEN** una cuenta habilitada completa correctamente el inicio de sesión
- **THEN** el backend establece una sesión asociada a la identidad del usuario

#### Scenario: Intento rechazado

- **WHEN** el inicio de sesión falla por una cuenta inexistente, deshabilitada o una prueba de identidad inválida
- **THEN** el backend rechaza el intento con un mensaje genérico y no establece una sesión

### Requirement: Vigencia de la sesión

El backend SHALL exigir una sesión vigente para acceder a las operaciones protegidas y SHALL invalidar la sesión actual al cerrar sesión.

#### Scenario: Acceso sin sesión vigente

- **WHEN** se solicita una operación protegida sin sesión o con una sesión expirada
- **THEN** el backend devuelve HTTP 401 y no ejecuta la operación

#### Scenario: Cierre de sesión

- **WHEN** el usuario cierra sesión y posteriormente vuelve a presentar la sesión cerrada
- **THEN** el backend devuelve HTTP 401 al solicitar una operación protegida
