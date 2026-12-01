# Tasks

## 1. Acuerdos de integración

- [ ] 1.1 Backend y DBA acuerdan entidades, claves, restricciones y estados, y registran quién genera, revisa y aplica las migraciones EF Core. Verificar el acuerdo contra el contrato de persistencia del diseño.
- [ ] 1.2 Backend confirma con el equipo la opción de identidad y sesión y registra la decisión, el origen de integración y la protección CSRF aplicable.
- [ ] 1.3 DBA prepara la instancia compartida y entrega los parámetros de conexión por los canales acordados. Verificar la conectividad desde el entorno de integración. El trabajo local puede avanzar en paralelo.

## 2. Estructura y convenciones de API

- [x] 2.1 Backend crea la solución .NET 10, el host ASP.NET Core, el módulo inicial y el proyecto de pruebas xUnit con ASP.NET TestHost. Verificar que `dotnet build` pasa y que el host arranca con configuración local.
- [x] 2.2 Backend configura validación, Problem Details, manejo de excepciones, correlación y logging estructurado. Verificar HTTP 400 y 500 con pruebas del host y confirmar que el 500 devuelve un detalle genérico y se puede localizar en el log.
- [x] 2.3 Backend configura OpenAPI bajo las convenciones de la API v1 y documenta cómo ejecutar el host y consultar el contrato. Verificar que el documento se obtiene en desarrollo.
- [x] 2.4 Backend publica un contrato OpenAPI de sesión y consultas de organización, con ejemplos de éxito y error. Validar el documento y contrastar el contrato de identidad con el código y las pruebas de TestHost.
- [x] 2.5 Backend habilita el primer flujo de identidad y consulta de organizaciones en Development con datos en memoria y documenta el arranque para frontend. Verificar por HTTPS el inicio, la sesión, el listado, el detalle, el cierre y las respuestas 401 y 404. Verificar que las rutas quedan deshabilitadas sin configuración y en Production.

## 3. Persistencia e identidad

- [ ] 3.1 Backend implementa los mapeos EF Core con Npgsql. DBA y Backend revisan la migración inicial conforme al modelo acordado. Verificar con Testcontainers que la migración se aplica sobre PostgreSQL vacío y que la unicidad y las referencias de organización se respetan.
- [ ] 3.2 Backend implementa autenticación y sesiones y documenta cómo aprovisionar cuentas de prueba. Verificar por API el inicio válido, el rechazo genérico, la expiración, el cierre de sesión y el rechazo posterior con HTTP 401.
- [ ] 3.3 Backend documenta en OpenAPI las operaciones HTTP de identidad, sus requisitos de autenticación y sus errores. Verificar el contrato generado contra las respuestas de las pruebas.

## 4. Organizaciones, membresías y aislamiento

- [ ] 4.1 Backend implementa alta de organización con administrador inicial y listado de organizaciones del usuario. Verificar que el alta guarda ambos registros de forma atómica y el listado incluye únicamente organizaciones con membresía activa.
- [ ] 4.2 Backend implementa resolución del ámbito organizacional, roles y gestión de membresías con auditoría. Verificar que un administrador en A y miembro en B puede administrar en A, recibe 403 en B y pierde acceso al desactivarse su membresía aun con sesión vigente.
- [ ] 4.3 Backend comprueba el ámbito en las lecturas y escrituras y documenta las operaciones de organización en OpenAPI. Verificar con dos organizaciones que el acceso a una ajena y el acceso a un recurso ajeno desde un ámbito autorizado devuelven 404, sin datos ni cambios ajenos.
- [ ] 4.4 Backend documenta cómo incorporar un módulo al host y reutilizar la autorización, el ámbito de organización y los errores comunes. Verificar que las instrucciones corresponden a un endpoint de organización existente.

## 5. Integración y entrega

- [ ] 5.1 DBA y Backend aplican la migración según el reparto acordado, inician el backend contra la base compartida y confirman que responde con los datos de prueba esperados.
- [ ] 5.2 Backend ejecuta `dotnet test` y realiza la demostración de inicio de sesión, cambio de organización, denegaciones de acceso y validación. Verificar que otra persona puede reproducir el arranque y consultar el contrato OpenAPI siguiendo la documentación.
