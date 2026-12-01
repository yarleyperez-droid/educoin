# Backend NestJS — imagen multi-etapa.
# Requiere Node >= 24.9 (el build compila a CommonJS y usa require(esm) nativo).

FROM node:24-bookworm-slim AS builder
WORKDIR /app

# argon2 puede necesitar compilar su módulo nativo si no hay prebuild.
RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 make g++ ca-certificates \
    && rm -rf /var/lib/apt/lists/*

RUN corepack enable && corepack prepare pnpm@11 --activate

# Manifiestos primero para reutilizar la capa de dependencias.
# pnpm-workspace.yaml es obligatorio: sin allowBuilds, pnpm install falla.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY prisma ./prisma
# Prisma 7 decide las extensiones de import del cliente según el tsconfig:
# debe estar presente antes de que postinstall ejecute `prisma generate`.
COPY tsconfig.json tsconfig.build.json ./
RUN pnpm install --frozen-lockfile

COPY nest-cli.json ./
COPY src ./src
RUN pnpm build

FROM node:24-bookworm-slim AS runner
WORKDIR /app
ENV NODE_ENV=production

COPY --from=builder /app/package.json ./package.json
COPY --from=builder /app/node_modules ./node_modules
# dist/ incluye el cliente Prisma generado (dist/generated/prisma).
COPY --from=builder /app/dist ./dist

EXPOSE 3000
CMD ["node", "dist/main"]
