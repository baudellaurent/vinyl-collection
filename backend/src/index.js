require('dotenv').config();
const express = require('express');
const cors = require('cors');
const rateLimit = require('express-rate-limit');

const collectionRoutes = require('./routes/collection');
const searchRoutes = require('./routes/search');
const discographyRoutes = require('./routes/discography');
const maintenanceRoutes = require('./routes/maintenance');
const authRoutes = require('./routes/auth');
const recommendationsRoutes = require('./routes/recommendations');
const importRoutes = require('./routes/import');

const app = express();
const PORT = process.env.PORT || 3001;

// The API only listens on 127.0.0.1 behind nginx: trust its X-Forwarded-For so
// rate limits apply per client, not to the proxy as a whole.
app.set('trust proxy', 1);

// Middleware
app.use(cors({
  origin: process.env.CORS_ORIGIN || '*',
  methods: ['GET', 'POST', 'DELETE', 'PUT'],
  allowedHeaders: ['Content-Type', 'x-api-key', 'Authorization'],
}));
// 1 MB: room for POST /api/recommendations with a few thousand vinyls
// (nginx's default client_max_body_size is also 1 MB)
app.use(express.json({ limit: '1mb' }));

// Global rate limiter
const limiter = rateLimit({
  windowMs: 15 * 60 * 1000, // 15 minutes
  max: 200,
  standardHeaders: true,
  legacyHeaders: false,
  message: { error: 'Too many requests, please try again later.' },
});
app.use(limiter);

// Stricter limiter for external API routes
const apiLimiter = rateLimit({
  windowMs: 60 * 1000, // 1 minute
  max: 30,
  standardHeaders: true,
  legacyHeaders: false,
  message: { error: 'Too many API requests, please slow down.' },
});

// Health check (no auth required)
app.get('/api/health', (req, res) => {
  res.json({ status: 'ok', timestamp: new Date().toISOString() });
});

// Auth routes (no auth middleware)
app.use('/api/auth', authRoutes);

// Routes
app.use('/api/collection', collectionRoutes);
app.use('/api/search', apiLimiter, searchRoutes);
app.use('/api/discography', apiLimiter, discographyRoutes);
app.use('/api/recommendations', apiLimiter, recommendationsRoutes);
app.use('/api/import', apiLimiter, importRoutes);
app.use('/api/maintenance', maintenanceRoutes);

// 404 handler
app.use((req, res) => {
  res.status(404).json({ error: 'Route not found' });
});

// Global error handler
app.use((err, req, res, next) => {
  console.error('Unhandled error:', err);
  const status = err.status || 500;
  const message = process.env.NODE_ENV === 'production'
    ? 'Internal server error'
    : err.message;
  res.status(status).json({ error: message });
});

app.listen(PORT, () => {
  console.log(`Vinyl Collection API running on port ${PORT}`);
});

module.exports = app;
