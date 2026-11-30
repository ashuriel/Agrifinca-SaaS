using Microsoft.AspNetCore.Mvc;

namespace AgriNexo.Api.Modules.Operations;

[ApiController]
[Route("api/v1/status")]
public sealed class StatusController : ControllerBase
{
    [HttpGet]
    public ActionResult<ApiStatus> GetStatus() => new ApiStatus("ok");
}

public sealed record ApiStatus(string Status);
