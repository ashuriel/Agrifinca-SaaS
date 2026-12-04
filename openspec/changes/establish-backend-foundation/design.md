# Design

## Context

El repositorio parte de una inicialización de OpenSpec. El equipo eligió ASP.NET Core sobre .NET 10 LTS con PostgreSQL para el monolito modular. Este diseño desarrolla las capacidades de [la propuesta](proposal.md) para la primera semana. El DBA es responsable del diseño y la creación de la base de datos. Backend integra la persistencia y verifica los contratos mediante las APIs.

## Goals / Non-Goals

- Establecer puntos de extensión para incorporar módulos al mismo proceso y reutilizar autenticación, autorización, contexto de organización y convenciones HTTP.
- Definir el contrato de persistencia necesario para que Backend y DBA puedan trabajar en paralelo.
- Acotar este incremento a una base compartida y al alcance de organización. El almacenamiento dedicado y los permisos específicos de fincas se concretarán cuando sus módulos los necesiten.

## Decisions

### Composición del backend

Usar una aplicación ASP.NET Core con un punto de composición para el registro de servicios y rutas. Agrupar identidad y acceso organizacional en un módulo con contratos explícitos. Centralizar el contexto autorizado de organización, la validación, Problem Details, logging y OpenAPI. Los DTO HTTP mantienen el contrato separado del modelo EF Core.

### Identidad y sesión

La opción propuesta para la primera semana es ASP.NET Core Identity con cookie de sesión. El navegador accede a la API desde el mismo origen que el frontend mediante la reescritura de rutas de Vercel. Confirmar el proveedor de identidad con el equipo antes de implementar la autenticación persistente. Un proveedor OIDC gestionado es una alternativa si ya está disponible y el equipo acuerda su integración.

Configurar cookies con HttpOnly, Secure y SameSite, proteger operaciones que modifican estado frente a CSRF y aplicar controles de frecuencia al inicio de sesión. Usar un registro de sesión revocable en servidor y comprobar la vigencia de la sesión y del usuario en cada solicitud protegida. Al cerrar sesión, revocar el registro y retirar la cookie. Para la demostración, aprovisionar cuentas de prueba mediante un mecanismo de desarrollo. La propuesta inicial permite crear organizaciones a cuentas habilitadas autorizadas mediante una política explícita. El creador y su membresía administradora se guardan en la misma transacción.

### Organización y autorización

Listar las organizaciones activas del usuario y usar rutas explícitas como `/api/v1/organizations/{organizationId}/...` para que cada solicitud identifique su contexto. La selección se expresa en la ruta del recurso. Backend valida el identificador, el estado de la organización y la membresía vigente antes de establecer el contexto y resolver permisos. Las políticas revisan los permisos de esa membresía. Usar roles iniciales de administrador y miembro para verificar el contrato. El ámbito de organización acompaña todas las lecturas y escrituras de sus recursos.

Para operaciones protegidas, usar 401 sin sesión, 403 para permisos insuficientes en una organización propia y 404 para una organización inexistente o ajena y para un recurso fuera de la organización autorizada. Registrar cambios de membresía con actor, acción y fecha en la misma transacción que el cambio.

### Contrato de persistencia

Modelar identidad global, sesión, organización, membresía, rol y auditoría de cambios de membresía. Acordar con el DBA tipos, claves, unicidad de membresía por usuario y organización, estados e índices. Las referencias entre recursos de ámbito organizacional deben incluir el identificador de organización en sus restricciones. Backend mantiene las consultas y escrituras acotadas a la organización autorizada. PostgreSQL RLS queda como defensa adicional pendiente de decisión y requeriría pruebas con conexiones reutilizadas.

El DBA prepara el esquema y aprovisiona PostgreSQL en Neon con un entorno de integración separado de producción. Backend prepara los mapeos EF Core. Ambos revisan el esquema generado frente al modelo acordado y designan responsables para generar, revisar y ejecutar las migraciones. Mantener una sola secuencia de cambios de esquema mediante migraciones EF Core.

La API usa Npgsql con el endpoint pooled de Neon y un rol de ejecución con los permisos necesarios para la aplicación. Las migraciones usan el endpoint directo y un rol separado con permisos de esquema. Configurar conexiones TLS con validación del certificado y del nombre del servidor. Guardar las credenciales de ejecución en el host de la API y las de migraciones en el entorno que las ejecuta. El aislamiento por organización se aplica por solicitud y no depende de conservar el estado de una conexión entre transacciones.

### Despliegue del MVP

El navegador accede al frontend en Vercel. Una regla de reescritura de Vercel envía `/api/v1/*` al host HTTPS de ASP.NET Core, conservando el prefijo. ASP.NET Core se despliega como un monolito modular y se conecta a Neon. La plataforma concreta de alojamiento de la API queda pendiente de selección.

El frontend llama a rutas relativas y mantiene el mismo origen en el navegador. Validar en Vercel Preview que `Set-Cookie`, las cookies de las solicitudes y `X-CSRF-Token` funcionan a través de la reescritura. Evitar el almacenamiento en caché de las respuestas de sesión y datos autenticados. Preview usa la API y Neon de integración con datos sintéticos.

### API y observabilidad

Utilizar rutas REST bajo `/api/v1` y validación nativa de ASP.NET Core. Configurar Problem Details y manejo centralizado de excepciones y respuestas de error, incluidas las generadas por autenticación y autorización. Registrar fallos de forma estructurada con el mismo identificador de correlación de la respuesta. Excluir credenciales y datos de sesión de los logs. Publicar OpenAPI en desarrollo para verificar contratos, requisitos de autenticación y errores.

Publicar primero el [contrato de sesión y selección de organización](../../../docs/openapi/identity-organizations.v1.yaml) para que frontend pueda trabajar en paralelo. El contrato describe la sesión por cookie que ya se prueba en TestHost. Los identificadores y roles de las respuestas se exponen como valores de API independientes del esquema físico de PostgreSQL.

Para el primer flujo, habilitar las rutas en el host existente de forma explícita en Development. Usar cuentas, membresías y sesiones de demostración en memoria. El frontend invoca las rutas por HTTPS desde el mismo origen, directamente o mediante su proxy de desarrollo. La persistencia y el proveedor definitivos se validan en las tareas de integración.

## Risks / Trade-offs

- Una membresía cambia durante una sesión → consultar su vigencia y permisos al autorizar cada solicitud de organización.
- Desfase entre el esquema y el modelo EF Core → revisar juntos las migraciones y ejecutar las pruebas con PostgreSQL real desde una base vacía.
- Dependencia del entorno de integración → desarrollar y probar sobre PostgreSQL local o Testcontainers mientras el DBA prepara la instancia compartida.

## Migration Plan

1. Revisar el esquema y las migraciones con el DBA y comprobar su aplicación sobre PostgreSQL de pruebas desde cero.
2. El responsable acordado aplica la migración inicial a Neon de integración mediante la conexión directa. Desplegar el backend con su conexión pooled y verificar el flujo con datos sintéticos antes de conectar Vercel Preview.
3. Si falla el despliegue inicial, retirar la versión de la aplicación y acordar con el DBA la restauración o corrección del esquema según el estado del entorno. Reservar la recreación de la base para entornos descartables.
