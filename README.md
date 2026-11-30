# AgriNexo

## Ejecutar el backend

Desde la raíz del repositorio, con el SDK de .NET 10 instalado:

```powershell
dotnet restore AgriNexo.slnx
dotnet run --project src/AgriNexo.Api -- --urls http://localhost:5187
```

El perfil local inicia el backend en Development. El estado está disponible en
`http://localhost:5187/api/v1/status` y el contrato OpenAPI en
`http://localhost:5187/openapi/v1.json`.

## Ejecutar las pruebas

```powershell
dotnet test AgriNexo.slnx
```

Las pruebas de la infraestructura HTTP usan ASP.NET TestHost. El host y estas
pruebas pueden ejecutarse antes de que esté disponible PostgreSQL.

## Estado del módulo de identidad

El módulo de sesiones por cookie se ejecuta en TestHost con cuentas y
sesiones de prueba. El host habitual habilitará sus rutas cuando se integre
un adaptador de cuentas y un almacén revocable de sesiones. La composición
del módulo registra `AddIdentitySessions`, usa `UseRateLimiter` y mapea
`MapIdentitySessions`. El entorno que lo exponga necesita HTTPS para las
cookies seguras.

El flujo probado obtiene un token en `GET /api/v1/identity/csrf` y lo envía
en `X-CSRF-Token` al iniciar o cerrar sesión. Después de iniciar sesión, el
cliente obtiene un token asociado al usuario antes de cerrar sesión. Una
sesión activa debe cerrarse antes de iniciar otra en el mismo navegador.

## Diagnosticar errores HTTP

Las respuestas Problem Details incluyen `traceId`. Para un error 500, buscar
el mismo valor en el campo `TraceId` del registro JSON de la aplicación.
