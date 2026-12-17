# Build Angular frontend
FROM node:22-bookworm AS frontend-builder
WORKDIR /app/web
COPY web/package*.json ./
RUN if [ -f package-lock.json ]; then npm ci --no-audit --omit=optional; else npm install --no-audit --omit=optional; fi
COPY web/ ./
RUN npm run build

# Build .NET backend and bundle frontend assets
FROM mcr.microsoft.com/dotnet/sdk:9.0 AS backend-builder
WORKDIR /src
COPY server/TrackerApi/TrackerApi.csproj ./
RUN dotnet restore
COPY server/TrackerApi/ ./
COPY --from=frontend-builder /app/web/dist/tracker/browser ./wwwroot
RUN dotnet publish TrackerApi.csproj -c Release -o /app/publish /p:UseAppHost=false

# Final image
FROM mcr.microsoft.com/dotnet/aspnet:9.0 AS final
# ffmpeg : lecture web (conversion du son en AAC, pistes audio/sous-titres, transcodage HEVC → H.264).
# Sur amd64, pilote VAAPI Intel (iHD, dépôt non-free) pour l'encodage Quick Sync optionnel : il ne sert
# que si /dev/dri est passé au conteneur et que l'encodeur « Intel Quick Sync » est choisi dans les réglages.
RUN if [ "$(dpkg --print-architecture)" = "amd64" ]; then \
        sed -i 's/^Components: main$/Components: main non-free non-free-firmware/' /etc/apt/sources.list.d/debian.sources; \
        extra="intel-media-va-driver-non-free"; \
    fi \
    && apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg ${extra:-} \
    && rm -rf /var/lib/apt/lists/*
ENV LIBVA_DRIVER_NAME=iHD
WORKDIR /app
COPY --from=backend-builder /app/publish .
ENV ASPNETCORE_URLS=http://+:8080
EXPOSE 8080
ENTRYPOINT ["dotnet", "TrackerApi.dll"]
