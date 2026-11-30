# Convenciones de API

## Purpose

Ofrecer contratos HTTP coherentes y errores que los consumidores puedan interpretar y que el equipo pueda diagnosticar.

## ADDED Requirements

### Requirement: Validación de solicitudes

La API SHALL validar las solicitudes antes de ejecutar cambios y devolver HTTP 400 con detalles de los campos cuando corresponda.

#### Scenario: Entrada inválida
- **WHEN** una solicitud autorizada omite un campo obligatorio o envía un valor inválido
- **THEN** la API devuelve HTTP 400 con el detalle de validación y no aplica cambios

### Requirement: Errores HTTP y diagnóstico

La API SHALL responder con Problem Details en los errores de sus operaciones REST, con el estado HTTP correspondiente y un identificador de correlación. Los fallos internos SHALL quedar registrados sin exponer secretos ni detalles de implementación en la respuesta.

#### Scenario: Excepción inesperada
- **WHEN** un fallo inesperado interrumpe la operación
- **THEN** el cliente recibe HTTP 500 con un detalle genérico y el equipo puede localizar el error en el log mediante el identificador de correlación

#### Scenario: Permiso insuficiente
- **WHEN** una solicitud autenticada carece del permiso necesario en una organización a la que pertenece
- **THEN** la API devuelve HTTP 403 en el formato común de error

### Requirement: Contrato OpenAPI

El backend SHALL documentar las operaciones REST de identidad y organizaciones en OpenAPI, incluidos los modelos de entrada y salida, los requisitos de autenticación y las respuestas de error pertinentes.

#### Scenario: Consulta del contrato
- **WHEN** un desarrollador consulta la documentación publicada en el entorno de desarrollo
- **THEN** puede identificar cómo invocar las operaciones y qué resultados esperar
