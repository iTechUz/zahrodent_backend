# syntax=docker/dockerfile:1

ARG TARGETPLATFORM=linux/arm64

FROM --platform=$TARGETPLATFORM node:20-bookworm-slim AS base

RUN apt-get update && \
    apt-get upgrade -y && \
    apt-get install -y --no-install-recommends openssl && \
    rm -rf /var/lib/apt/lists/*

# ==================== LIBSSL ====================
FROM base AS libssl

RUN mkdir -p /out/var/lib/dpkg/status.d && \
    dpkg -L libssl3 | while read -r f; do \
      if [ -f "$f" ]; then \
        mkdir -p "/out$(dirname "$f")" && \
        cp -a "$f" "/out$f"; \
      fi; \
    done && \
    dpkg -s libssl3 | grep -v '^Status:' \
      > /out/var/lib/dpkg/status.d/libssl3 && \
    cp /var/lib/dpkg/info/libssl3:*.md5sums \
      /out/var/lib/dpkg/status.d/libssl3.md5sums

# ==================== BUILD ====================
FROM base AS builder

WORKDIR /app

COPY package*.json ./

RUN npm ci --no-audit --no-fund

COPY prisma ./prisma/

RUN npm run prisma:generate

COPY . .

RUN npm run build

# ==================== PROD DEPS ====================
FROM base AS prod-deps

WORKDIR /app

COPY package*.json ./

RUN npm ci --omit=dev --no-audit --no-fund

# ==================== PRODUCTION ====================
FROM --platform=$TARGETPLATFORM gcr.io/distroless/nodejs20-debian12:nonroot AS runner

WORKDIR /app

COPY --from=libssl /out/ /

COPY --from=prod-deps /app/node_modules ./node_modules
COPY --from=builder /app/node_modules/.prisma ./node_modules/.prisma
COPY --from=builder /app/dist ./dist
COPY --from=builder /app/prisma ./prisma
COPY package.json ./

ENV NODE_ENV=production
ENV TZ=Asia/Tashkent

USER nonroot

HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
  CMD ["/nodejs/bin/node", "-e", "fetch('http://localhost:'+process.env.PORT+'/health').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"]

CMD ["dist/src/main.js"]