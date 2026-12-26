import { defineConfig } from 'vite';

export default defineConfig({
  root: '.',
  publicDir: 'public',
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    rollupOptions: {
      input: {
        index: new URL('index.html', import.meta.url).pathname,
        'medicine-stock': new URL('medicine-stock.html', import.meta.url).pathname,
      },
    },
  },
  server: {
    port: 5173,
    open: true,
  },
});
