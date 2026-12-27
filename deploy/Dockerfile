FROM node:24-bookworm-slim
WORKDIR /opt/timelog
COPY server/package*.json ./server/
RUN cd server && npm ci --omit=dev --ignore-scripts --no-fund --no-audit && mkdir /data && chown node:node /data
COPY server/*.mjs ./server/
COPY web/ ./web/
RUN node --test server/*.test.mjs
RUN chmod -R a+rX /opt/timelog/server /opt/timelog/web
USER node
ENV NODE_ENV=production DATA_DIR=/data PORT=4317
EXPOSE 4317
CMD ["node", "server/main.mjs"]
