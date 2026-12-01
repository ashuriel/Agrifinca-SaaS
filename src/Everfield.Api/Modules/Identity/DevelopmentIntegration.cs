using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.AspNetCore.Http.HttpResults;

namespace Everfield.Api.Modules.Identity;

internal sealed class DevelopmentIntegration(string password) : IIdentityAccounts
{
    private const string ProducerId = "user-1";
    private const string EmptyAccountId = "user-2";
    private readonly byte[] passwordHash = SHA256.HashData(Encoding.UTF8.GetBytes(password));
    private static readonly Organization[] ProducerOrganizations =
    [
        new("org-1", "Finca Los Pinos", "admin"),
        new("org-2", "Cooperativa del Valle", "member")
    ];

    public static void Add(IServiceCollection services, string password)
    {
        if (password.Length is < 12 or > 256 || string.IsNullOrWhiteSpace(password))
        {
            throw new InvalidOperationException("The development password must contain 12 to 256 characters.");
        }
        services.AddSingleton(new DevelopmentIntegration(password));
        services.AddSingleton<IIdentityAccounts>(provider => provider.GetRequiredService<DevelopmentIntegration>());
        services.AddSingleton<ITicketStore, DevelopmentTicketStore>();
        services.AddIdentitySessions();
    }

    public static void MapOrganizations(IEndpointRouteBuilder routes)
    {
        var group = routes.MapGroup("/api/v1/organizations").RequireAuthorization();
        group.MapGet("", (ClaimsPrincipal user) => TypedResults.Ok(ListOrganizations(user)))
            .WithName("listOrganizations")
            .ProducesProblem(StatusCodes.Status401Unauthorized);
        group.MapGet("/{organizationId}", GetOrganization)
            .WithName("getOrganization")
            .ProducesProblem(StatusCodes.Status401Unauthorized)
            .ProducesProblem(StatusCodes.Status404NotFound);
    }

    public Task<string?> VerifyAsync(string username, string suppliedPassword, CancellationToken cancellationToken)
    {
        var matches = CryptographicOperations.FixedTimeEquals(
            passwordHash, SHA256.HashData(Encoding.UTF8.GetBytes(suppliedPassword)));
        return Task.FromResult(matches ? username switch
        {
            "productor.demo" => ProducerId,
            "sin-organizaciones.demo" => EmptyAccountId,
            _ => null
        } : null);
    }

    public Task<bool> IsEnabledAsync(string userId, CancellationToken cancellationToken) =>
        Task.FromResult(userId is ProducerId or EmptyAccountId);

    private static Organization[] ListOrganizations(ClaimsPrincipal user) =>
        user.FindFirstValue(ClaimTypes.NameIdentifier) == ProducerId ? ProducerOrganizations : [];

    private static Results<Ok<Organization>, ProblemHttpResult>
        GetOrganization(ClaimsPrincipal user, string organizationId)
    {
        var organization = ListOrganizations(user).FirstOrDefault(item => item.Id == organizationId);
        return organization is null
            ? TypedResults.Problem(statusCode: StatusCodes.Status404NotFound)
            : TypedResults.Ok(organization);
    }

    private sealed record Organization(string Id, string Name, string Role);

    private sealed class DevelopmentTicketStore : ITicketStore, IDisposable
    {
        private readonly MemoryCache tickets = new(new MemoryCacheOptions { SizeLimit = 1024 });

        public Task<string> StoreAsync(AuthenticationTicket ticket)
        {
            var key = Guid.NewGuid().ToString("N");
            tickets.Set(key, ticket, new MemoryCacheEntryOptions
            {
                AbsoluteExpiration = ticket.Properties.ExpiresUtc,
                Size = 1
            });
            return Task.FromResult(key);
        }

        // Sliding expiration is disabled for this module.
        public Task RenewAsync(string key, AuthenticationTicket ticket) => Task.CompletedTask;

        public Task<AuthenticationTicket?> RetrieveAsync(string key) =>
            Task.FromResult(tickets.Get<AuthenticationTicket>(key));

        public Task RemoveAsync(string key)
        {
            tickets.Remove(key);
            return Task.CompletedTask;
        }

        public void Dispose() => tickets.Dispose();
    }
}
