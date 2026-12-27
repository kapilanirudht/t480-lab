# The upstream image (microsoft/dotnet) is gone. The 2.1 SDK builds this 2.0 app,
# and its host rolls forward to the 2.1 runtime.
FROM mcr.microsoft.com/dotnet/core/sdk:2.1
ENV ASPNETCORE_URLS=http://0.0.0.0:5000 ASPNETCORE_ENVIRONMENT=Development DOTNET_CLI_TELEMETRY_OPTOUT=1
COPY . /app
WORKDIR /app
RUN dotnet restore && dotnet build -c Debug && dotnet ef database update
EXPOSE 5000
CMD ["dotnet", "run", "--no-build"]
