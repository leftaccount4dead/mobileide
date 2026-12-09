FROM node:22-bookworm

RUN apt-get update \
  && apt-get install -y --no-install-recommends git bash python3 make g++ openssh-client \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY package.json package-lock.json ./
# Some npm versions block install scripts for native modules; rebuild node-pty
# explicitly so the PTY binding is present regardless of npm policy.
RUN npm ci --no-audit --no-fund && npm rebuild node-pty

COPY tsconfig.json ./
COPY src ./src
RUN npm run build && npm prune --omit=dev

ENV NODE_ENV=production \
    PORT=8080 \
    MOBILEIDE_DATA_DIR=/data \
    MOBILEIDE_HOST=0.0.0.0

VOLUME ["/data"]
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||8080)+'/api/health',{headers:{Authorization:'Bearer '+process.env.MOBILEIDE_TOKEN}}).then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "dist/index.js"]
