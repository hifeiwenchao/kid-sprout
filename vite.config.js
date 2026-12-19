import { defineConfig } from 'vite';

// Match the production web container during local preview. Dev/HMR never reports.
export default defineConfig({
  preview: {
    proxy: {
      '^/api/telemetry/v1/(report|crash)$': {
        target: 'https://www.feiwenchao.com',
        changeOrigin: true,
        bypass(req) {
          if (req.method !== 'POST' || !/^application\/json(;|$)/i.test(req.headers['content-type'] || '')) {
            return false;
          }
          req.headers = { 'content-type': 'application/json' };
        },
      },
    },
  },
});
