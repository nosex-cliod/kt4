const express = require('express');
const client = require('prom-client');

const app = express();

// Метрики процесса по умолчанию (CPU, память, event loop и т.д.)
client.collectDefaultMetrics();

// Счётчик HTTP-запросов
const httpRequestsTotal = new client.Counter({
  name: 'http_requests_total',
  help: 'Total number of HTTP requests',
  labelNames: ['method', 'route', 'status_code'],
});

// Middleware: считаем каждый запрос после отправки ответа
app.use((req, res, next) => {
  res.on('finish', () => {
    // Для неизвестных путей используем фиксированный label,
    // чтобы не плодить кардинальность метрик
    const route = req.route ? req.route.path : 'unmatched';
    httpRequestsTotal.inc({
      method: req.method,
      route,
      status_code: res.statusCode,
    });
  });
  next();
});

app.get('/', (req, res) => {
  res.type('text/plain').send('DevOps Final Project');
});

app.get('/health', (req, res) => {
  res.json({ status: 'ok' });
});

app.get('/metrics', async (req, res) => {
  res.set('Content-Type', client.register.contentType);
  res.end(await client.register.metrics());
});

module.exports = app;
