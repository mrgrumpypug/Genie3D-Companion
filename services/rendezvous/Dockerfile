FROM node:24-bookworm-slim
WORKDIR /app
COPY src/pairing-server.mjs ./server.mjs
RUN mkdir /data && chown node:node /data
ENV PORT=8787 PAIRING_DATABASE=/data/pairing.sqlite
USER node
EXPOSE 8787
VOLUME /data
HEALTHCHECK --interval=30s --timeout=5s CMD node -e "fetch('http://127.0.0.1:8787/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "server.mjs"]
