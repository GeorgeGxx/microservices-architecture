ARG NODE_VERSION=24.15-alpine
FROM node:${NODE_VERSION}

RUN apk upgrade --no-cache

ENV NODE_ENV=production
WORKDIR /app-portal

USER 10001:10001

CMD ["node"]
