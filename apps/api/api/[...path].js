// Vercel catch-all function adapter for the existing Express application.
// Keep all API routes and middleware in src/app.js so local and hosted behavior match.
const { createApp } = require('../src/app');

module.exports = createApp();
