using System.Diagnostics;
using Everfield.Api.Modules.Identity;

namespace Everfield.Api.Infrastructure;

public static class ApiHost
{
    public static WebApplicationBuilder CreateBuilder(string[] args, string? environmentName = null)
    {
        var builder = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            Args = args,
            ApplicationName = typeof(ApiHost).Assembly.GetName().Name,
            EnvironmentName = environmentName
        });

        builder.Logging.ClearProviders();
        builder.Logging.AddJsonConsole();
        builder.Services.AddControllers();
        builder.Services.AddOpenApi("v1");
        builder.Services.AddProblemDetails(options =>
        {
            options.CustomizeProblemDetails = context =>
            {
                context.ProblemDetails.Extensions["traceId"] =
                    Activity.Current?.Id ?? context.HttpContext.TraceIdentifier;
            };
        });
        builder.Services.AddExceptionHandler<ApiExceptionHandler>();
        if (builder.Environment.IsDevelopment() &&
            builder.Configuration["DevelopmentIntegration:Password"] is { Length: > 0 } password)
        {
            DevelopmentIntegration.Add(builder.Services, password);
        }
        return builder;
    }

    public static void Configure(WebApplication app)
    {
        app.UseExceptionHandler();
        app.UseStatusCodePages();
        app.MapControllers();
        if (app.Environment.IsDevelopment())
        {
            app.MapOpenApi();
            if (app.Services.GetService<DevelopmentIntegration>() is not null)
            {
                app.UseAuthentication();
                app.UseRateLimiter();
                app.UseAuthorization();
                app.MapIdentitySessions();
                DevelopmentIntegration.MapOrganizations(app);
            }
        }
    }
}
