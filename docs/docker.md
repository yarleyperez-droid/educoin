# Guía de Docker Compose

Arranque del stack completo de EduCoins (API + frontend + PostgreSQL) con un solo
comando. Es una alternativa al flujo manual de `README.md` (`pnpm start:dev`,
`pnpm dev:web` y el contenedor `educoin-db`).

## Qué levanta

| Servicio | Imagen / Dockerfile | Puerto host | función |
|---|---|---|---|
| `postgres` | `postgres:16` | `5434 → 5432` | Base de datos `educoins` |
| `api` | `Dockerfile` (raíz) → `educoin-api` | `3000` | NestJS, rutas bajo `/api/v1` |
| `web` | `frontend/Dockerfile` → `educoin-web` | `3001` | Next.js 16 |

Dentro de la red de compose la API conecta a **`postgres:5432`** (el compose
sobrescribe `DATABASE_URL`), no al puerto publicado en el host.

Requisitos: Docker con Compose v2. No hace falta Node ni pnpm en el host para
usar el compose; las imágenes ya traen Node 24 y pnpm 11.

## Puesta en marcha

```bash
# 1. Variables de entorno (ambos archivos están gitignorados)
cp .env.example .env
cp frontend/.env.example frontend/.env.local
# Rellena JWT_ACCESS_SECRET y JWT_REFRESH_SECRET (mínimo 16 caracteres cada uno)
# y DATABASE_URL en .env. NUNCA subas estos archivos al repo.

# 2. Construir y arrancar
docker compose up -d --build

# 3. Estado y logs
docker compose ps
docker compose logs -f api      # también: web / postgres
```

Apagado:

```bash
docker compose down          # conserva los volúmenes (BD y archivos subidos)
docker compose down -v       # Borra también los volúmenes: PÉRDIDA DE DATOS
```

## Base de datos

El volumen `postgres_data` guarda la BD. En el **primer arranque** (volumen
vacío), el entrypoint de PostgreSQL aplica **solo** `db/001_schema.sql` desde
`/docker-entrypoint-initdb.d/01_schema.sql`. La sonda `pg_isready` marca el
servicio como healthy antes de arrancar la API.

**No se aplica `db/002_seed.sql`**: la decisión actual es arrancar con el
esquema pero sin datos de prueba. Si los necesitas, cárgalos a mano:

```bash
psql -U educoins -h localhost -p 5434 -d educoins -v ON_ERROR_STOP=1 -f db/002_seed.sql
```

Si el volumen ya existe, el script de esquema **no se vuelve a ejecutar**. Para
volver a aplicarlo desde cero, habría que borrar el volumen (`down -v`), con
pérdida de datos.

## Healthchecks y URLs útiles

- API: `GET http://localhost:3000/api/v1/` → `200` (`Hello World!`). El prefijo
  global `/api/v1` también alcanza al controlador raíz, así que `GET /` da 404;
  el healthcheck del compose usa la ruta correcta.
- Swagger UI: <http://localhost:3000/api>; spec JSON: <http://localhost:3000/api-json>.
- Frontend: <http://localhost:3001>.
- BD: `localhost:5434`, usuario `educoins`, contraseña `educoins_dev`, BD `educoins`.

## Si el puerto 5434 está ocupado

El puerto host de PostgreSQL es configurable y por defecto vale 5434:

```yaml
ports:
  - "${POSTGRES_HOST_PORT:-5434}:5432"
```

Si otro proceso o el contenedor manual `educoin-db` del README ya lo ocupa:

```bash
POSTGRES_HOST_PORT=5435 docker compose up -d --build
```

Esto cambia solo el puerto publicado en el host; la API sigue conectando a
`postgres:5432` dentro de la red de compose.

## Cómo están construidas las imágenes

**Backend** (`Dockerfile`, multi-etapa):

- Builder: `python3`/`make`/`g++` para el módulo nativo de `argon2`, pnpm 11 vía
  corepack, `pnpm install --frozen-lockfile` (el `postinstall` ejecuta
  `prisma generate`) y `pnpm build` (`nest build` → `dist/`).
- Runner: solo `package.json`, `node_modules` y `dist/`; arranca con
  `node dist/main` y `NODE_ENV=production`.
- `pnpm-workspace.yaml` se copia al builder porque contiene los `allowBuilds`
  necesarios para que `pnpm install` no falle.
- `tsconfig.json` y `tsconfig.build.json` se copian **antes** de la instalación:
  Prisma 7 decide las extensiones de import del cliente generado según el
  tsconfig; sin ellos emite imports `.ts` que no existen en `dist/`.
- `prisma/schema.prisma` declara `moduleFormat = "cjs"` en el bloque
  `generator client`. Sin eso, el cliente generado usa `import.meta` y Node lo
  carga como ESM dentro de un build CommonJS de Nest, con el error
  `ReferenceError: exports is not defined in ES module scope`.

**Frontend** (`frontend/Dockerfile`, multi-etapa):

- Builder: pnpm 11, `pnpm install --frozen-lockfile`, `next build`.
  `NEXT_PUBLIC_API_URL` se pasa como build-arg y se **hornea en el bundle**:
  cambiarlo en runtime no tiene efecto; hay que reconstruir.
- Runner: `package.json`, `node_modules`, `.next/` y `public/`; arranca con
  `node_modules/.bin/next start --port 3001` (sin pnpm en runtime).

## Volúmenes

| Volumen | Destino | Contenido |
|---|---|---|
| `postgres_data` | `/var/lib/postgresql/data` | Datos de PostgreSQL |
| `uploads_data` | `/app/.data/uploads` | Archivos adjuntos de entregas (`UPLOAD_DIR`) |

Sobreviven a `docker compose down`. El directorio de subidas se crea vacío en
el runner; los archivos se escriben con `UUID` generado por el servidor.

## Verificación rápida

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:3000/api/v1/   # 200
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:3001/          # 200
docker compose exec -T postgres psql -U educoins -d educoins \
  -tAc "select count(*) from information_schema.tables where table_schema='public'"  # > 0
```

## Problemas frecuentes

- **`address already in use` en 5434**: usa `POSTGRES_HOST_PORT=5435` (o para
  el contenedor `educoin-db` manual antes de arrancar el compose).
- **`api` queda `unhealthy`**: `docker compose logs api`. Si aparece el error
  ESM de Prisma, comprueba que `moduleFormat = "cjs"` sigue en
  `prisma/schema.prisma` y reconstruye con `docker compose up -d --build`.
- **`web` no responde apenas arrancar**: espera a `✓ Ready` en
  `docker compose logs -f web`; `next start` tarda unos segundos en abrir el
  puerto.
- **Cambiaste `NEXT_PUBLIC_API_URL` y el frontend sigue apuntando al value
  valor anterior**: es normal, se hornea en `next build`; reconstruye la imagen.
