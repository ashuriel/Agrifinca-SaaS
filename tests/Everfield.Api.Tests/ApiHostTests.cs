using System.Collections.Concurrent;
using System.ComponentModel.DataAnnotations;
using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Everfield.Api.Infrastructure;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace Everfield.Api.Tests;

public sealed class ApiHostTests
{
    [Fact]
    public async Task StatusIsAvailable()
    {
        await using var app = await StartAsync();
        using var client = app.GetTestClient();

        var body = await client.GetFromJsonAsync<JsonElement>("/api/v1/status");

        Assert.Equal("ok", body.GetProperty("status").GetString());
    }

    [Fact]
    public async Task InvalidInputReturnsFieldErrorsAndCorrelationId()
    {
        await using var app = await StartAsync();
        using var client = app.GetTestClient();
        using var response = await client.PostAsJsonAsync("/test/validate", new { });

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        Assert.True(problem.GetProperty("errors").TryGetProperty("Name", out _));
        Assert.False(string.IsNullOrWhiteSpace(problem.GetProperty("traceId").GetString()));
    }

    [Fact]
    public async Task ExceptionReturnsGenericErrorAndLogsSameCorrelationId()
    {
        using var logs = new FailureLogProvider();
        await using var app = await StartAsync(logs: logs);
        using var client = app.GetTestClient();
        using var response = await client.GetAsync("/test/fail");

        Assert.Equal(HttpStatusCode.InternalServerError, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal("An unexpected error occurred.", problem.GetProperty("detail").GetString());
        Assert.DoesNotContain(ProbeController.InternalMessage, problem.GetRawText());
        var traceId = problem.GetProperty("traceId").GetString();
        Assert.False(string.IsNullOrWhiteSpace(traceId));
        Assert.Equal(traceId, Assert.Single(logs.TraceIds));
    }

    [Theory]
    [InlineData("/test/unauthenticated", HttpStatusCode.Unauthorized)]
    [InlineData("/test/forbidden", HttpStatusCode.Forbidden)]
    [InlineData("/missing", HttpStatusCode.NotFound)]
    public async Task EmptyErrorResponsesUseProblemDetails(string path, HttpStatusCode status)
    {
        await using var app = await StartAsync();
        using var client = app.GetTestClient();
        using var response = await client.GetAsync(path);

        Assert.Equal(status, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal((int)status, problem.GetProperty("status").GetInt32());
        Assert.False(string.IsNullOrWhiteSpace(problem.GetProperty("traceId").GetString()));
    }

    [Fact]
    public async Task OpenApiDescribesV1StatusInDevelopment()
    {
        await using var app = await StartAsync("Development");
        using var client = app.GetTestClient();

        var document = await client.GetFromJsonAsync<JsonElement>("/openapi/v1.json");
        var paths = document.GetProperty("paths");
        Assert.True(paths.GetProperty("/api/v1/status").TryGetProperty("get", out _));
        Assert.False(paths.TryGetProperty("/test/fail", out _));
    }

    [Fact]
    public async Task OpenApiIsDisabledInProduction()
    {
        await using var app = await StartAsync();
        using var client = app.GetTestClient();
        using var response = await client.GetAsync("/openapi/v1.json");

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    private static async Task<WebApplication> StartAsync(
        string environment = "Production", ILoggerProvider? logs = null)
    {
        var builder = ApiHost.CreateBuilder([], environment);
        builder.WebHost.UseTestServer();
        builder.Services.AddControllers().AddApplicationPart(typeof(ProbeController).Assembly);
        if (logs is not null)
        {
            builder.Logging.AddProvider(logs);
        }

        var app = builder.Build();
        ApiHost.Configure(app);
        await app.StartAsync();
        return app;
    }

    private sealed class FailureLogProvider : ILoggerProvider
    {
        public ConcurrentQueue<string> TraceIds { get; } = new();

        public ILogger CreateLogger(string categoryName) => new FailureLogger(TraceIds);
        public void Dispose() { }

        private sealed class FailureLogger(ConcurrentQueue<string> traceIds) : ILogger
        {
            public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
            public bool IsEnabled(LogLevel logLevel) => logLevel == LogLevel.Error;

            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state,
                Exception? exception, Func<TState, Exception?, string> formatter)
            {
                if (IsEnabled(logLevel) && state is IEnumerable<KeyValuePair<string, object?>> properties)
                {
                    foreach (var property in properties)
                    {
                        if (property.Key == "TraceId" && property.Value is string traceId)
                        {
                            traceIds.Enqueue(traceId);
                        }
                    }
                }
            }
        }
    }
}

[ApiController]
[ApiExplorerSettings(IgnoreApi = true)]
[Route("test")]
public sealed class ProbeController : ControllerBase
{
    internal const string InternalMessage = "Internal failure details.";

    [HttpPost("validate")]
    public IActionResult Validate(ProbeRequest request) => NoContent();

    [HttpGet("fail")]
    public IActionResult Fail() => throw new InvalidOperationException(InternalMessage);

    [HttpGet("unauthenticated")]
    public IActionResult Unauthenticated() => Unauthorized();

    [HttpGet("forbidden")]
    public IActionResult Forbidden() => StatusCode(403);
}

public sealed record ProbeRequest
{
    [Required]
    public string? Name { get; init; }
}
