# Everfield

## Ejecutar el backend

Desde la raíz del repositorio, con el SDK de .NET 10 instalado:

```powershell
dotnet restore Everfield.slnx
dotnet run --project src/Everfield.Api -- --urls http://localhost:5187
```

El perfil local inicia el backend en Development. El estado está disponible en
`http://localhost:5187/api/v1/status` y el contrato OpenAPI en
`http://localhost:5187/openapi/v1.json`.

## Ejecutar las pruebas

```powershell
dotnet test Everfield.slnx
```

Las pruebas de la infraestructura HTTP usan ASP.NET TestHost. El host y estas
pruebas pueden ejecutarse antes de que esté disponible PostgreSQL.

## Integración local de identidad y organizaciones

El [contrato OpenAPI](docs/openapi/identity-organizations.v1.yaml) incluye los DTO,
las cookies, el encabezado CSRF y los ejemplos de respuesta. Para probar las seis
rutas con datos en memoria, ejecutar desde la raíz en PowerShell 7:

```powershell
dotnet dev-certs https --trust
$env:DevelopmentIntegration__Password = Read-Host 'Contraseña local de prueba (12 a 256 caracteres)' -MaskInput
dotnet run --project src/Everfield.Api --launch-profile integration
```

La API escucha en `https://localhost:7230`. El frontend usa rutas relativas
`/api/v1/...` desde el mismo origen. Si el frontend corre en otro puerto,
configurar su proxy de desarrollo para dirigir esas rutas a la API, conservar
las cookies y servir el frontend por HTTPS. El documento generado por el host
está disponible en `https://localhost:7230/openapi/v1.json`.

- `productor.demo` tiene rol `admin` en `org-1` y `member` en `org-2`.
- `sin-organizaciones.demo` recibe un listado vacío. Consultar `org-1` con
  esta cuenta devuelve `404`.

Ambas cuentas usan la contraseña local configurada. El cliente consulta
`GET /api/v1/identity/csrf`, envía el token en `X-CSRF-Token` al hacer
`POST /api/v1/identity/login`, y después puede consultar la sesión,
`GET /api/v1/organizations` y `GET /api/v1/organizations/org-1`. El navegador
gestiona las cookies. Para cerrar sesión, obtener un nuevo token con la sesión
activa y enviarlo en `POST /api/v1/identity/logout`.

Se requiere Development y una contraseña local configurada para habilitar
las rutas. Las sesiones se pierden al reiniciar. Después de detener el host,
quitar la contraseña de la terminal con
`Remove-Item Env:DevelopmentIntegration__Password`.

## Diagnosticar errores HTTP

Las respuestas Problem Details incluyen `traceId`. Para un error 500, buscar
el mismo valor en el campo `TraceId` del registro JSON de la aplicación.
