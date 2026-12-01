using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Everfield.Api.Infrastructure;
using Everfield.Api.Modules.Identity;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;

namespace Everfield.Api.Tests;

public sealed class IdentitySessionTests
{
    private const string BasePath = "/api/v1/identity";
    private const string TestPassword = "test-only-password";

    [Fact]
    public async Task DevelopmentHostSupportsTheFrontendFlow()
    {
        await using var app = await StartIntegrationAsync("Development", TestPassword);
        using var client = app.GetTestClient();
        client.BaseAddress = new Uri("https://localhost");

        using var unauthenticated = await client.GetAsync("/api/v1/organizations");
        Assert.Equal(HttpStatusCode.Unauthorized, unauthenticated.StatusCode);
        Assert.Equal("application/problem+json", unauthenticated.Content.Headers.ContentType?.MediaType);

        var producer = await LoginAsync(client, "productor.demo");
        using var list = await GetOrganizationsAsync(client, "", producer);
        var organizations = await list.Content.ReadFromJsonAsync<JsonElement>();
        Assert.Collection(organizations.EnumerateArray(),
            organization => Assert.Equal("admin", organization.GetProperty("role").GetString()),
            organization => Assert.Equal("member", organization.GetProperty("role").GetString()));
        using var detail = await GetOrganizationsAsync(client, "/org-2", producer);
        Assert.Equal("org-2", (await detail.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("id").GetString());

        var emptyAccount = await LoginAsync(client, "sin-organizaciones.demo");
        using var emptyList = await GetOrganizationsAsync(client, "", emptyAccount);
        Assert.Equal(0, (await emptyList.Content.ReadFromJsonAsync<JsonElement>()).GetArrayLength());
        using var unavailable = await GetOrganizationsAsync(client, "/org-2", emptyAccount);
        using var missing = await GetOrganizationsAsync(client, "/missing", emptyAccount);
        Assert.Equal(HttpStatusCode.NotFound, unavailable.StatusCode);
        Assert.Equal(unavailable.StatusCode, missing.StatusCode);
        Assert.Equal("application/problem+json", unavailable.Content.Headers.ContentType?.MediaType);
        Assert.False(string.IsNullOrEmpty((await unavailable.Content.ReadFromJsonAsync<JsonElement>())
            .GetProperty("traceId").GetString()));

        using var csrf = await SendAsync(client, HttpMethod.Get, "/csrf", producer);
        var (csrfCookie, token) = await ReadCsrfAsync(csrf);
        using var logout = await SendAsync(client, HttpMethod.Post, "/logout", producer + "; " + csrfCookie, token);
        Assert.Equal(HttpStatusCode.NoContent, logout.StatusCode);
        using var revoked = await GetOrganizationsAsync(client, "", producer);
        Assert.Equal(HttpStatusCode.Unauthorized, revoked.StatusCode);

        var openApi = await client.GetFromJsonAsync<JsonElement>("/openapi/v1.json");
        var paths = openApi.GetProperty("paths");
        foreach (var path in new[] { "/identity/csrf", "/identity/login", "/identity/session", "/identity/logout",
                     "/organizations", "/organizations/{organizationId}" })
        {
            Assert.True(paths.TryGetProperty("/api/v1" + path, out _), path);
        }
    }

    [Theory]
    [InlineData("Development", null)]
    [InlineData("Production", TestPassword)]
    public async Task DemoRoutesRequireDevelopmentAndExplicitConfiguration(string environment, string? password)
    {
        await using var app = await StartIntegrationAsync(environment, password);
        using var client = app.GetTestClient();
        using var organization = await client.GetAsync("/api/v1/organizations");
        using var identity = await client.GetAsync(BasePath + "/csrf");
        Assert.Equal(HttpStatusCode.NotFound, organization.StatusCode);
        Assert.Equal(HttpStatusCode.NotFound, identity.StatusCode);
    }

    [Fact]
    public async Task LogoutRevokesPreviouslyIssuedCookie()
    {
        var accounts = new TestAccounts();
        await using var app = await StartAsync(accounts);
        using var client = app.GetTestClient();
        client.BaseAddress = new Uri("https://localhost");
        using var anonymous = await client.GetAsync(BasePath + "/session");
        Assert.Equal(HttpStatusCode.Unauthorized, anonymous.StatusCode);

        var cookie = await LoginAsync(client);
        using var session = await SendAsync(client, HttpMethod.Get, "/session", cookie);
        Assert.Equal("user-1", (await session.Content.ReadFromJsonAsync<JsonElement>())
            .GetProperty("userId").GetString());

        using var csrf = await SendAsync(client, HttpMethod.Get, "/csrf", cookie);
        var (csrfCookie, token) = await ReadCsrfAsync(csrf);
        using var denied = await SendAsync(client, HttpMethod.Post, "/logout", cookie);
        Assert.Equal(HttpStatusCode.BadRequest, denied.StatusCode);
        using var logout = await SendAsync(client, HttpMethod.Post, "/logout", cookie + "; " + csrfCookie, token);
        Assert.Equal(HttpStatusCode.NoContent, logout.StatusCode);
        using var revoked = await SendAsync(client, HttpMethod.Get, "/session", cookie);
        Assert.Equal(HttpStatusCode.Unauthorized, revoked.StatusCode);
    }

    [Fact]
    public async Task ExpiredAndDisabledSessionsAreRejected()
    {
        var accounts = new TestAccounts();
        var clock = new TestClock();
        await using var app = await StartAsync(accounts, clock);
        using var client = app.GetTestClient();
        client.BaseAddress = new Uri("https://localhost");

        var oldCookie = await LoginAsync(client);
        clock.Now = clock.Now.AddHours(9);
        using var expired = await SendAsync(client, HttpMethod.Get, "/session", oldCookie);
        Assert.Equal(HttpStatusCode.Unauthorized, expired.StatusCode);

        var cookie = await LoginAsync(client);
        accounts.Enabled = false;
        using var disabled = await SendAsync(client, HttpMethod.Get, "/session", cookie);
        Assert.Equal(HttpStatusCode.Unauthorized, disabled.StatusCode);
    }

    [Fact]
    public async Task LoginRequiresCsrfAndRejectsInvalidCredentialsGenerically()
    {
        await using var app = await StartAsync(new TestAccounts());
        using var client = app.GetTestClient();
        client.BaseAddress = new Uri("https://localhost");
        var login = new { username = "tester", password = "incorrect" };

        using var noToken = await SendAsync(client, HttpMethod.Post, "/login", body: login);
        Assert.Equal(HttpStatusCode.BadRequest, noToken.StatusCode);

        using var csrf = await SendAsync(client, HttpMethod.Get, "/csrf");
        var (cookie, token) = await ReadCsrfAsync(csrf);
        foreach (var username in new[] { "tester", "unknown" })
        {
            using var denied = await SendAsync(client, HttpMethod.Post, "/login", cookie, token,
                new { username, login.password });
            Assert.Equal(HttpStatusCode.Unauthorized, denied.StatusCode);
            Assert.Equal("Invalid credentials.", (await denied.Content.ReadFromJsonAsync<JsonElement>())
                .GetProperty("detail").GetString());
            Assert.False(denied.Headers.Contains("Set-Cookie"));
        }
    }

    private static async Task<string> LoginAsync(HttpClient client, string username = "tester")
    {
        using var csrf = await SendAsync(client, HttpMethod.Get, "/csrf");
        var (cookie, token) = await ReadCsrfAsync(csrf);
        using var response = await SendAsync(client, HttpMethod.Post, "/login", cookie, token,
            new { username, password = TestPassword });
        Assert.Equal(HttpStatusCode.NoContent, response.StatusCode);
        var header = Assert.Single(response.Headers.GetValues("Set-Cookie"));
        Assert.Contains("; secure", header, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("; httponly", header, StringComparison.OrdinalIgnoreCase);
        return header.Split(';', 2)[0];
    }

    private static async Task<HttpResponseMessage> GetOrganizationsAsync(HttpClient client, string path, string cookie)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/v1/organizations" + path);
        request.Headers.Add("Cookie", cookie);
        return await client.SendAsync(request);
    }

    private static async Task<WebApplication> StartIntegrationAsync(string environment, string? password)
    {
        var builder = ApiHost.CreateBuilder(["--DevelopmentIntegration:Password=" + password], environment);
        builder.WebHost.UseTestServer();
        var app = builder.Build();
        ApiHost.Configure(app);
        await app.StartAsync();
        return app;
    }

    private static async Task<(string Cookie, string Token)> ReadCsrfAsync(HttpResponseMessage response)
    {
        var cookie = Assert.Single(response.Headers.GetValues("Set-Cookie")).Split(';', 2)[0];
        var token = (await response.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("token").GetString()!;
        return (cookie, token);
    }

    private static async Task<HttpResponseMessage> SendAsync(HttpClient client, HttpMethod method,
        string path, string? cookie = null, string? csrf = null, object? body = null)
    {
        using var request = new HttpRequestMessage(method, BasePath + path);
        if (cookie is not null)
            request.Headers.Add("Cookie", cookie);
        if (csrf is not null)
            request.Headers.Add("X-CSRF-Token", csrf);
        if (body is not null)
            request.Content = JsonContent.Create(body);
        return await client.SendAsync(request);
    }

    private static async Task<WebApplication> StartAsync(TestAccounts accounts, TestClock? clock = null)
    {
        var builder = ApiHost.CreateBuilder([], "Testing");
        builder.WebHost.UseTestServer();
        builder.Services.AddSingleton<IIdentityAccounts>(accounts);
        builder.Services.AddSingleton<ITicketStore, TestTicketStore>();
        builder.Services.AddIdentitySessions();
        if (clock is not null)
            builder.Services.PostConfigureAll<CookieAuthenticationOptions>(options => options.TimeProvider = clock);

        var app = builder.Build();
        ApiHost.Configure(app);
        app.UseRateLimiter();
        app.MapIdentitySessions();
        await app.StartAsync();
        return app;
    }

    private sealed class TestAccounts : IIdentityAccounts
    {
        public bool Enabled { get; set; } = true;
        public Task<string?> VerifyAsync(string username, string password, CancellationToken cancellationToken) =>
            Task.FromResult(Enabled && username == "tester" && password == "test-only-password" ? "user-1" : null);
        public Task<bool> IsEnabledAsync(string userId, CancellationToken cancellationToken) =>
            Task.FromResult(Enabled && userId == "user-1");
    }

    private sealed class TestClock : TimeProvider
    {
        public DateTimeOffset Now { get; set; } = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class TestTicketStore : ITicketStore
    {
        private readonly ConcurrentDictionary<string, AuthenticationTicket> tickets = new();

        public Task<string> StoreAsync(AuthenticationTicket ticket)
        {
            var key = Guid.NewGuid().ToString("N");
            tickets[key] = ticket;
            return Task.FromResult(key);
        }

        public Task RenewAsync(string key, AuthenticationTicket ticket)
        {
            if (tickets.TryGetValue(key, out var current))
                tickets.TryUpdate(key, ticket, current);
            return Task.CompletedTask;
        }

        public Task<AuthenticationTicket?> RetrieveAsync(string key) =>
            Task.FromResult(tickets.GetValueOrDefault(key));

        public Task RemoveAsync(string key)
        {
            tickets.TryRemove(key, out _);
            return Task.CompletedTask;
        }
    }
}
