# ---- Stage 1: Build React 19 SPA with Vite ----
ARG NODE_VERSION=24.15-alpine
FROM node:${NODE_VERSION} AS build
ARG NPM_VERSION=11.19.1

WORKDIR /app

RUN npm install --global "npm@${NPM_VERSION}"

# Copy package manifests first for optimal Docker layer caching
COPY package*.json ./
RUN npm ci --prefer-offline --no-audit

# Copy source and build
COPY . .
ARG VITE_GLITCHTIP_DSN
ARG VITE_APP_RELEASE=unknown
ENV VITE_GLITCHTIP_DSN=${VITE_GLITCHTIP_DSN} VITE_APP_RELEASE=${VITE_APP_RELEASE}
RUN npm run build

# ---- Stage 2: Distroless Nginx minimal non-root runtime ----
FROM cgr.dev/chainguard/nginx:latest

# Copy the Vite production bundle (owned by root with read/execute permissions for non-root runtime)
COPY --from=build --chown=root:root --chmod=755 /app/dist /usr/share/nginx/html
COPY rate-limit.conf /etc/nginx/conf.d/00-rate-limit.conf
COPY nginx.conf /etc/nginx/conf.d/nginx.default.conf
COPY dns-resolver.inc /etc/nginx/conf.d/dns-resolver.inc

USER 65532

EXPOSE 8080

CMD ["-e", "/dev/stderr", "-g", "daemon off;"]
