using System.Diagnostics;
using Microsoft.AspNetCore.Diagnostics;

namespace Everfield.Api.Infrastructure;

internal sealed class ApiExceptionHandler(ILogger<ApiExceptionHandler> logger) : IExceptionHandler
{
    public async ValueTask<bool> TryHandleAsync(
        HttpContext context, Exception exception, CancellationToken cancellationToken)
    {
        var traceId = Activity.Current?.Id ?? context.TraceIdentifier;
        logger.LogError("Unhandled API failure {ExceptionType} with trace ID {TraceId}",
            exception.GetType().Name, traceId);

        await Results.Problem(
            statusCode: StatusCodes.Status500InternalServerError,
            detail: "An unexpected error occurred.").ExecuteAsync(context);
        return true;
    }
}
