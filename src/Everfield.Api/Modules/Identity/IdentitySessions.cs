using System.ComponentModel.DataAnnotations;
using System.Security.Claims;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.Extensions.Options;

namespace Everfield.Api.Modules.Identity;

// The account adapter is responsible for verifying credentials without revealing
// whether an account exists and returning only enabled accounts.
public interface IIdentityAccounts
{
    Task<string?> VerifyAsync(string username, string password, CancellationToken cancellationToken);
    Task<bool> IsEnabledAsync(string userId, CancellationToken cancellationToken);
}

public static class IdentitySessions
{
    private const string Scheme = "Everfield.Session";
    private const string LoginLimit = "identity-login";

    // Composition requires IIdentityAccounts and an ITicketStore that revokes
    // sessions when removed and honors AuthenticationProperties.ExpiresUtc.
    public static void AddIdentitySessions(this IServiceCollection services)
    {
        services.AddAuthentication(Scheme).AddCookie(Scheme, options =>
        {
            options.Cookie.Name = "__Host-Everfield.Session";
            options.Cookie.Path = "/";
            options.Cookie.HttpOnly = true;
            options.Cookie.SecurePolicy = CookieSecurePolicy.Always;
            options.Cookie.SameSite = SameSiteMode.Lax;
            options.ExpireTimeSpan = TimeSpan.FromHours(8);
            options.SlidingExpiration = false;
            options.Events.OnRedirectToLogin = context =>
            {
                context.Response.StatusCode = StatusCodes.Status401Unauthorized;
                return Task.CompletedTask;
            };
            options.Events.OnRedirectToAccessDenied = context =>
            {
                context.Response.StatusCode = StatusCodes.Status403Forbidden;
                return Task.CompletedTask;
            };
            options.Events.OnValidatePrincipal = async context =>
            {
                var userId = context.Principal?.FindFirstValue(ClaimTypes.NameIdentifier);
                var accounts = context.HttpContext.RequestServices.GetRequiredService<IIdentityAccounts>();
                if (userId is null || !await accounts.IsEnabledAsync(userId, context.HttpContext.RequestAborted))
                {
                    context.RejectPrincipal();
                    await context.HttpContext.SignOutAsync(Scheme);
                }
            };
        });
        services.AddOptions<CookieAuthenticationOptions>(Scheme)
            .Configure<ITicketStore>((options, store) => options.SessionStore = store);
        services.AddAuthorization();
        services.AddAntiforgery(options =>
        {
            options.HeaderName = "X-CSRF-Token";
            options.Cookie.Name = "__Host-Everfield.Csrf";
            options.Cookie.Path = "/";
            options.Cookie.HttpOnly = true;
            options.Cookie.SecurePolicy = CookieSecurePolicy.Always;
            options.Cookie.SameSite = SameSiteMode.Strict;
        });
        services.AddRateLimiter(options =>
        {
            options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
            options.AddPolicy(LoginLimit, context =>
                RateLimitPartition.GetFixedWindowLimiter(context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
                    _ => new FixedWindowRateLimiterOptions
                    {
                        PermitLimit = 10,
                        Window = TimeSpan.FromMinutes(1),
                        QueueLimit = 0
                    }));
        });
    }

    public static void MapIdentitySessions(this IEndpointRouteBuilder routes)
    {
        var group = routes.MapGroup("/api/v1/identity");
        group.MapGet("/csrf", (HttpContext context, IAntiforgery antiforgery) =>
        {
            var tokens = antiforgery.GetAndStoreTokens(context);
            return TypedResults.Ok(new CsrfToken(tokens.RequestToken!));
        }).WithName("getCsrfToken").AllowAnonymous();

        group.MapPost("/login", LoginAsync).WithName("login").AllowAnonymous()
            .RequireRateLimiting(LoginLimit)
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status401Unauthorized)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .ProducesProblem(StatusCodes.Status429TooManyRequests);
        group.MapGet("/session", (HttpContext context) =>
            TypedResults.Ok(new IdentitySession(context.User.FindFirstValue(ClaimTypes.NameIdentifier)!)))
            .WithName("getSession").RequireAuthorization()
            .ProducesProblem(StatusCodes.Status401Unauthorized);
        group.MapPost("/logout", LogoutAsync).WithName("logout").RequireAuthorization()
            .Produces(StatusCodes.Status204NoContent)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status401Unauthorized);
    }

    private static async Task<IResult> LoginAsync(HttpContext context, IAntiforgery antiforgery,
        IIdentityAccounts accounts, LoginRequest request)
    {
        if (!await antiforgery.IsRequestValidAsync(context))
        {
            return TypedResults.Problem(statusCode: StatusCodes.Status400BadRequest,
                detail: "A valid CSRF token is required.");
        }

        if (context.User.Identity?.IsAuthenticated == true)
        {
            return TypedResults.Problem(statusCode: StatusCodes.Status409Conflict,
                detail: "Sign out before starting another session.");
        }

        var errors = new List<ValidationResult>();
        if (!Validator.TryValidateObject(request, new ValidationContext(request), errors, validateAllProperties: true))
        {
            return TypedResults.ValidationProblem(errors
                .SelectMany(error => error.MemberNames.Select(name => (name, error.ErrorMessage!)))
                .GroupBy(error => error.name)
                .ToDictionary(group => group.Key, group => group.Select(error => error.Item2).ToArray()));
        }

        var userId = await accounts.VerifyAsync(request.Username, request.Password, context.RequestAborted);
        if (userId is null)
        {
            return TypedResults.Problem(statusCode: StatusCodes.Status401Unauthorized,
                detail: "Invalid credentials.");
        }

        var identity = new ClaimsIdentity([new Claim(ClaimTypes.NameIdentifier, userId)], Scheme);
        await context.SignInAsync(Scheme, new ClaimsPrincipal(identity));
        return TypedResults.NoContent();
    }

    private static async Task<IResult> LogoutAsync(HttpContext context, IAntiforgery antiforgery)
    {
        if (!await antiforgery.IsRequestValidAsync(context))
        {
            return TypedResults.Problem(statusCode: StatusCodes.Status400BadRequest,
                detail: "A valid CSRF token is required.");
        }

        await context.SignOutAsync(Scheme);
        return TypedResults.NoContent();
    }

    private sealed record LoginRequest(
        [property: Required, StringLength(256)] string Username,
        [property: Required, StringLength(256)] string Password);

    private sealed record CsrfToken(string Token);
    private sealed record IdentitySession(string UserId);
}
