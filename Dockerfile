# Multi-stage Dockerfile for cloud-hosted Agent Chat Aggregator (API + SPA).
FROM node:24-slim AS web
RUN corepack enable && corepack prepare pnpm@11.22.0 --activate
WORKDIR /app
COPY pnpm-workspace.yaml package.json ./
COPY packages/a2ui-solid ./packages/a2ui-solid
COPY desktop/package.json desktop/tsconfig.json desktop/vite.config.ts desktop/index.html ./desktop/
COPY desktop/public ./desktop/public
COPY desktop/src ./desktop/src
RUN pnpm install --no-frozen-lockfile && pnpm --filter agent-chat-aggregator-desktop build

FROM debian:bookworm-slim AS engine
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl libsqlite3-0 libsqlite3-dev xz-utils build-essential git && rm -rf /var/lib/apt/lists/*
RUN curl -fsS https://dlang.org/install.sh | bash -s ldc
ENV PATH="/root/dlang/ldc-latest/bin:${PATH}"
WORKDIR /src
COPY VERSION dub.sdl help.kdl ./
COPY source ./source
RUN . /root/dlang/ldc-latest/activate && dub build --compiler=ldc2 --build=release --config=application

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl libsqlite3-0 && rm -rf /var/lib/apt/lists/*
WORKDIR /srv/aca
COPY --from=engine /src/agent-chat-aggregator /usr/local/bin/agent-chat-aggregator
COPY --from=web /app/desktop/dist /srv/aca/web
ENV ACA_DATA_DIR=/data
ENV ACA_HTTP_PORT=17390
VOLUME ["/data"]
EXPOSE 17390
CMD ["agent-chat-aggregator", "serve", "--host", "0.0.0.0", "--port", "17390", "--static-dir", "/srv/aca/web", "--auth-token-env", "ACA_AUTH_TOKEN"]
