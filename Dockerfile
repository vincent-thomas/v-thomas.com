# syntax=docker/dockerfile:1

FROM oven/bun:1-alpine AS builder
WORKDIR /app

COPY package.json bun.lock ./
RUN bun install --frozen-lockfile

COPY . .
ARG SITE_URL=""
ARG NO_INDEX=""
ENV SITE_URL=${SITE_URL}
ENV NO_INDEX=${NO_INDEX}
RUN bun run build

FROM nginxinc/nginx-unprivileged:1-alpine AS runtime
ENV PORT=8080

COPY docker/nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=builder /app/dist /usr/share/nginx/html

EXPOSE 8080
