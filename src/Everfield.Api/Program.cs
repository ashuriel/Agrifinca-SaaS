using Everfield.Api.Infrastructure;

var app = ApiHost.CreateBuilder(args).Build();
ApiHost.Configure(app);

app.Run();
