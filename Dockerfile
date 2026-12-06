FROM node:20-alpine

WORKDIR /app


COPY package*.json ./


RUN npm install --omit=dev && npm cache clean --force


COPY src ./src

ENV NODE_ENV=production \
    PORT=3000

EXPOSE 3000


USER node

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://127.0.0.1:3000/health || exit 1

CMD ["node", "src/server.js"]
