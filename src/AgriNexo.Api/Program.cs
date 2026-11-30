using AgriNexo.Api.Infrastructure;

var app = ApiHost.CreateBuilder(args).Build();
ApiHost.Configure(app);

app.Run();
